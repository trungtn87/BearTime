package com.trungtn87.beartime.telegram

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import com.trungtn87.beartime.guard.GuardStateStore
import java.time.ZoneId
import java.util.concurrent.TimeUnit

/**
 * Worker gửi hàng đợi tin nhắn Telegram lần lượt khi có kết nối mạng.
 */
class TelegramQueueWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    override fun doWork(): Result {
        val store = TelegramStore.getInstance(applicationContext)
        val decision = TelegramQueueProcessor.processQueue(
            store = store,
            apiClient = TelegramHttpApiClient(),
            nowWallMillis = System.currentTimeMillis(),
        )
        return when (decision) {
            is QueueProcessDecision.Done,
            is QueueProcessDecision.Paused,
            -> Result.success()
            is QueueProcessDecision.RetryBackoff -> Result.retry()
            is QueueProcessDecision.RetryAfterDelay -> {
                TelegramWorkScheduler.scheduleQueueDrainWithDelay(
                    applicationContext,
                    decision.delaySeconds,
                )
                Result.success()
            }
        }
    }
}

/**
 * Worker tạo và đẩy tin nhắn tóm tắt cuối ngày lúc 21:00 vào hàng đợi, sau đó đặt lịch ngày kế tiếp.
 */
class TelegramDailySummaryWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    override fun doWork(): Result {
        val now = System.currentTimeMillis()
        val zone = ZoneId.systemDefault()
        val store = TelegramStore.getInstance(applicationContext)
        val cfg = store.getConfig()

        if (cfg.isConfigured && cfg.sendDailySummary) {
            val (_, scheduledDay) = store.getScheduledDailySummary()
            val targetDay = scheduledDay.ifBlank {
                DailySummarySchedulePolicy.targetGuardDayForSummary(now, zone)
            }
            val walletTotals = GuardStateStore.getInstance(applicationContext)
                .getDailyTotals(targetDay, nowWallMillis = now)
            store.enqueueDailySummaryIfNeeded(targetDay, walletTotals, now)
            if (store.getQueueSnapshot().isNotEmpty() && store.getConfig().pausedError == null) {
                TelegramWorkScheduler.enqueueQueueDrain(applicationContext, now)
            }
            TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(applicationContext, now)
        }
        return Result.success()
    }
}

/** Worker gửi bản sao lưu tiến độ mới nhất lúc 21:00. */
class TelegramBackupWorker(
    appContext: Context,
    params: WorkerParameters,
) : Worker(appContext, params) {
    override fun doWork(): Result {
        val decision = ProgressBackupDelivery.sendPending(
            pendingStore = PendingBackupStore.of(applicationContext),
            telegramStore = TelegramStore.getInstance(applicationContext),
            apiClient = TelegramHttpApiClient(),
        )
        return when (decision) {
            BackupSendDecision.DONE -> Result.success()
            BackupSendDecision.RETRY -> Result.retry()
            BackupSendDecision.SEND_NEWER -> {
                TelegramWorkScheduler.scheduleBackup(
                    applicationContext,
                    ExistingWorkPolicy.APPEND_OR_REPLACE,
                )
                Result.success()
            }
        }
    }
}

/**
 * Điều phối WorkManager cho hàng đợi gửi tin và lịch tóm tắt cuối ngày 21:00.
 *
 * - Hàng đợi không dùng `REPLACE` để tránh hủy worker đang gửi (gây gửi trùng) và tránh bỏ qua mốc 429.
 * - Lịch 21:00 lưu mốc đã hẹn; nếu đã quá hạn mà chưa có `daily_<ngày>` thì tạo tin chạy ngay trước khi
 *   đặt lịch 21:00 kế tiếp; lần đầu bật không gửi bù.
 */
object TelegramWorkScheduler {
    private const val WORK_QUEUE = "beartime_telegram_queue"
    private const val WORK_DAILY_SUMMARY = "beartime_telegram_daily_summary"
    private const val WORK_BACKUP = "beartime_telegram_backup"

    private fun networkConstraints(): Constraints = Constraints.Builder()
        .setRequiredNetworkType(NetworkType.CONNECTED)
        .build()

    fun enqueueQueueDrain(
        context: Context,
        nowWallMillis: Long = System.currentTimeMillis(),
    ) {
        val appContext = context.applicationContext
        val store = TelegramStore.getInstance(appContext)
        val remaining429 = store.getRateLimitRemainingSeconds(nowWallMillis)
        if (remaining429 > 0L) {
            // Đang chờ 429: không hủy/đè lịch chờ; chỉ đảm bảo có lịch chờ đúng retry_after.
            val delayed = OneTimeWorkRequestBuilder<TelegramQueueWorker>()
                .setConstraints(networkConstraints())
                .setInitialDelay(remaining429, TimeUnit.SECONDS)
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
                .build()
            WorkManager.getInstance(appContext).enqueueUniqueWork(
                WORK_QUEUE,
                ExistingWorkPolicy.KEEP,
                delayed,
            )
            return
        }

        // Dùng APPEND_OR_REPLACE: không hủy worker đang chạy và không bỏ sót tin vừa thêm vào cuối hàng đợi.
        val request = OneTimeWorkRequestBuilder<TelegramQueueWorker>()
            .setConstraints(networkConstraints())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(appContext).enqueueUniqueWork(
            WORK_QUEUE,
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            request,
        )
    }

    fun scheduleQueueDrainWithDelay(context: Context, delaySeconds: Long) {
        val safeDelay = delaySeconds.coerceIn(1L, 3_600L)
        val request = OneTimeWorkRequestBuilder<TelegramQueueWorker>()
            .setConstraints(networkConstraints())
            .setInitialDelay(safeDelay, TimeUnit.SECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(context.applicationContext).enqueueUniqueWork(
            WORK_QUEUE,
            ExistingWorkPolicy.APPEND_OR_REPLACE,
            request,
        )
    }

    fun rescheduleDailySummaryIfEnabled(
        context: Context,
        nowWallMillis: Long = System.currentTimeMillis(),
    ) {
        val appContext = context.applicationContext
        val wm = WorkManager.getInstance(appContext)
        val store = TelegramStore.getInstance(appContext)
        val cfg = store.getConfig()
        if (!cfg.isConfigured || !cfg.sendDailySummary) {
            store.setScheduledDailySummary(0L, "")
            wm.cancelUniqueWork(WORK_DAILY_SUMMARY)
            return
        }

        val zone = ZoneId.systemDefault()
        val (scheduledAtMs, scheduledDay) = store.getScheduledDailySummary()
        val plan = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = nowWallMillis,
            zoneId = zone,
            scheduledAtMs = scheduledAtMs,
            scheduledGuardDay = scheduledDay,
            hasSummaryForScheduledDay = store.hasDailySummaryForDay(scheduledDay),
        )

        if (plan.isOverdueNow && plan.overdueGuardDay != null) {
            val totals = GuardStateStore.getInstance(appContext)
                .getDailyTotals(plan.overdueGuardDay, nowWallMillis = nowWallMillis)
            store.enqueueDailySummaryIfNeeded(plan.overdueGuardDay, totals, nowWallMillis)
            if (store.getQueueSnapshot().isNotEmpty() && store.getConfig().pausedError == null) {
                enqueueQueueDrain(appContext, nowWallMillis)
            }
        }

        store.setScheduledDailySummary(plan.nextTriggerAtMs, plan.nextGuardDay)
        val request = OneTimeWorkRequestBuilder<TelegramDailySummaryWorker>()
            .setInitialDelay(plan.delayMs, TimeUnit.MILLISECONDS)
            .build()
        wm.enqueueUniqueWork(
            WORK_DAILY_SUMMARY,
            ExistingWorkPolicy.REPLACE,
            request,
        )
    }

    /** Hẹn gửi bản sao lưu đang chờ vào 21:00 kế tiếp; đã hẹn rồi thì giữ nguyên lịch. */
    fun scheduleBackup(
        context: Context,
        policy: ExistingWorkPolicy = ExistingWorkPolicy.KEEP,
    ) {
        val delayMs = DailySummarySchedulePolicy.computeNextTriggerDelayMs(System.currentTimeMillis())
        val request = OneTimeWorkRequestBuilder<TelegramBackupWorker>()
            .setConstraints(networkConstraints())
            .setInitialDelay(delayMs, TimeUnit.MILLISECONDS)
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.SECONDS)
            .build()
        WorkManager.getInstance(context.applicationContext)
            .enqueueUniqueWork(WORK_BACKUP, policy, request)
    }

    fun cancelAll(context: Context) {
        val wm = WorkManager.getInstance(context.applicationContext)
        wm.cancelUniqueWork(WORK_QUEUE)
        wm.cancelUniqueWork(WORK_BACKUP)
        wm.cancelUniqueWork(WORK_DAILY_SUMMARY)
    }
}

/**
 * Tính lại lịch tóm tắt 21:00 khi người dùng đổi giờ máy hoặc đổi múi giờ.
 */
class TelegramTimeChangeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action == Intent.ACTION_TIME_CHANGED ||
            action == Intent.ACTION_TIMEZONE_CHANGED
        ) {
            TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(context)
        }
    }
}
