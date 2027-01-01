package com.trungtn87.beartime.guard

import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import com.trungtn87.beartime.MainActivity
import com.trungtn87.beartime.telegram.SecurityAlerts
import com.trungtn87.beartime.telegram.SecurityEvent
import com.trungtn87.beartime.telegram.TelegramWorkScheduler
import com.trungtn87.beartime.uninstall.UninstallGuard
import java.util.Locale

/**
 * Dịch vụ nền kiểu `specialUse` theo dõi ứng dụng đang mở và trừ phút sử dụng.
 *
 * - Mỗi 1,5 giây khi màn hình bật, đọc `UsageStatsManager.queryEvents`; nếu không có sự kiện mới
 *   thì giữ ứng dụng đã biết trước đó để xem video dài vẫn bị trừ giờ.
 * - Trừ theo `SystemClock.elapsedRealtime()` và giữ phần lẻ mili giây.
 * - Ngừng hỏi khi màn hình tắt; đăng ký động `SCREEN_ON`, `SCREEN_OFF`, `USER_PRESENT`.
 * - Không trừ giờ và không che màn hình khóa Family Link, cuộc gọi đến hay cuộc gọi khẩn cấp.
 */
class TimeGuardService : Service() {
    private lateinit var store: GuardStateStore
    private lateinit var overlayLockManager: OverlayLockManager
    private lateinit var exemptResolver: ExemptPackagesResolver
    private lateinit var workerThread: HandlerThread
    private lateinit var workerHandler: Handler

    private var powerManager: PowerManager? = null
    private var keyguardManager: KeyguardManager? = null
    private var audioManager: AudioManager? = null
    private var usageStatsManager: UsageStatsManager? = null
    private var notificationManager: NotificationManager? = null

    private var isPolling = false
    private var hadGuardPermissions = false
    private var lastTickElapsedMs: Long? = null
    private var lastEventQueryWallMs: Long = 0L
    private var lastKnownForegroundApp: ForegroundApp? = null
    private var lastNotificationText: String? = null

    private val stateListener: (GuardState) -> Unit = { updatedState ->
        if (::workerHandler.isInitialized) {
            workerHandler.post { onStoreStateChanged(updatedState) }
        }
    }

    private val pollRunnable = object : Runnable {
        override fun run() {
            if (!isPolling) return
            performTick()
            if (isPolling) {
                workerHandler.postDelayed(this, nextPollDelayMs())
            }
        }
    }

    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> {
                    workerHandler.post { handleScreenOff() }
                }
                Intent.ACTION_SCREEN_ON,
                Intent.ACTION_USER_PRESENT -> {
                    workerHandler.post { handleScreenActive() }
                }
                Intent.ACTION_TIME_CHANGED,
                Intent.ACTION_TIMEZONE_CHANGED -> {
                    workerHandler.post { handleClockChanged() }
                }
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        store = GuardStateStore.getInstance(applicationContext)
        overlayLockManager = OverlayLockManager(applicationContext)
        exemptResolver = ExemptPackagesResolver(applicationContext)

        powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
        keyguardManager = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        usageStatsManager = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
        notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager

        workerThread = HandlerThread("BearTimeGuardWorker").apply { start() }
        workerHandler = Handler(workerThread.looper)

        ensureNotificationChannel()
        startForegroundSafely(store.load())

        registerDynamicScreenReceiver()
        store.addListener(stateListener)
        UninstallGuard.onGateRequested = {
            workerHandler.post { if (isPolling) performTick() }
        }

        workerHandler.post {
            if (isScreenInteractive()) {
                startPolling(resetBaseline = true)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val resetBaseline = intent?.action == ACTION_RESET_BASELINE
        workerHandler.post {
            if (resetBaseline) {
                resetTrackingBaseline()
            }
            val current = store.load()
            updateNotificationIfNeeded(current)
            if (isScreenInteractive()) {
                startPolling(resetBaseline = resetBaseline)
            } else {
                stopPolling()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        store.removeListener(stateListener)
        UninstallGuard.onGateRequested = null
        try {
            unregisterReceiver(screenReceiver)
        } catch (_: IllegalArgumentException) {
            // Đã hủy đăng ký trước đó.
        }
        isPolling = false
        workerHandler.removeCallbacksAndMessages(null)
        overlayLockManager.hide()
        workerThread.quitSafely()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun registerDynamicScreenReceiver() {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenReceiver, filter)
        }
    }

    private fun handleScreenOff() {
        stopPolling()
        lastTickElapsedMs = null
        overlayLockManager.hide()
    }

    private fun handleScreenActive() {
        exemptResolver.getExemptPackages(forceRefresh = true)
        lastTickElapsedMs = SystemClock.elapsedRealtime()
        startPolling(resetBaseline = false)
    }

    private fun handleClockChanged() {
        lastEventQueryWallMs = 0L
        val updated = store.load()
        updateNotificationIfNeeded(updated)
        try {
            TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(applicationContext)
        } catch (_: RuntimeException) {
            // Bỏ qua an toàn nếu WorkManager chưa sẵn sàng.
        }
        if (isScreenInteractive()) {
            performTick()
        }
    }

    private fun resetTrackingBaseline() {
        lastTickElapsedMs = null
        lastEventQueryWallMs = 0L
        lastKnownForegroundApp = null
        exemptResolver.getExemptPackages(forceRefresh = true)
    }

    private fun startPolling(resetBaseline: Boolean) {
        if (resetBaseline) {
            lastTickElapsedMs = SystemClock.elapsedRealtime()
        }
        if (!isPolling) {
            isPolling = true
            workerHandler.removeCallbacks(pollRunnable)
            workerHandler.post(pollRunnable)
        }
    }

    private fun stopPolling() {
        isPolling = false
        workerHandler.removeCallbacks(pollRunnable)
    }

    private fun onStoreStateChanged(updatedState: GuardState) {
        updateNotificationIfNeeded(updatedState)
        if (!isScreenInteractive()) {
            overlayLockManager.hide()
            return
        }
        val env = buildTickEnvironment(queryUsageEvents = false)
        val decision = GuardDecisionEngine.evaluate(updatedState, env)
        if (decision.shouldShowOverlay) {
            overlayLockManager.show(isForceLocked = updatedState.isForceLocked)
        } else {
            overlayLockManager.hide()
        }
    }

    private fun performTick() {
        val nowElapsedMs = SystemClock.elapsedRealtime()
        val nowWallMs = System.currentTimeMillis()

        if (!isScreenInteractive()) {
            handleScreenOff()
            return
        }

        reportPermissionLoss()
        if (!GuardPermissionsHelper.hasUsageStatsPermission(applicationContext)) {
            lastTickElapsedMs = nowElapsedMs
            overlayLockManager.hide()
            return
        }

        var state = store.load(nowWallMs)
        val env = buildTickEnvironment(queryUsageEvents = true, nowWallMs = nowWallMs)
        if (!env.keyguardLocked && !env.inPhoneCall &&
            UninstallGuard.shouldGate(
                applicationContext,
                env.foregroundPackage,
                env.foregroundClassName,
            )
        ) {
            lastTickElapsedMs = nowElapsedMs
            overlayLockManager.hide()
            UninstallGuard.showGate(applicationContext)
            return
        }
        val initialDecision = GuardDecisionEngine.evaluate(state, env)

        if (initialDecision.shouldDeduct) {
            val deltaMs = GuardClockPolicy.computeElapsedDelta(lastTickElapsedMs, nowElapsedMs)
            if (deltaMs > 0L) {
                state = store.deductElapsedMillis(deltaMs, nowWallMs)
            }
        }
        lastTickElapsedMs = nowElapsedMs

        val postDecision = GuardDecisionEngine.evaluate(state, env)
        if (postDecision.shouldShowOverlay) {
            overlayLockManager.show(isForceLocked = state.isForceLocked)
        } else {
            overlayLockManager.hide()
        }
        updateNotificationIfNeeded(state)
    }

    private fun nextPollDelayMs(): Long =
        if (UninstallGuard.needsFastPolling(
                applicationContext,
                lastKnownForegroundApp?.packageName,
            )
        ) {
            FAST_POLL_INTERVAL_MS
        } else {
            POLL_INTERVAL_MS
        }

    /** Tắt quyền là cách vòng qua khóa gỡ cài đặt, nên báo phụ huynh khi quyền chuyển từ bật sang tắt. */
    private fun reportPermissionLoss() {
        val granted = GuardPermissionsHelper.hasUsageStatsPermission(applicationContext) &&
            GuardPermissionsHelper.hasOverlayPermission(applicationContext)
        if (hadGuardPermissions && !granted &&
            UninstallGuard.isWanted(applicationContext) &&
            !UninstallGuard.isAllowedNow()
        ) {
            SecurityAlerts.report(applicationContext, SecurityEvent.GuardPermissionLost)
        }
        hadGuardPermissions = granted
    }

    private fun buildTickEnvironment(
        queryUsageEvents: Boolean,
        nowWallMs: Long = System.currentTimeMillis(),
    ): TickEnvironment {
        val screenOn = isScreenInteractive()
        val keyguardLocked = keyguardManager?.isKeyguardLocked == true
        val inPhoneCall = isInPhoneCall()
        val foreground = if (queryUsageEvents && screenOn && !keyguardLocked) {
            queryCurrentForegroundApp(nowWallMs)
        } else {
            lastKnownForegroundApp
        }

        return TickEnvironment(
            screenOn = screenOn,
            keyguardLocked = keyguardLocked,
            inPhoneCall = inPhoneCall,
            foregroundPackage = foreground?.packageName,
            foregroundClassName = foreground?.className,
            exemptPackages = exemptResolver.getExemptPackages(),
        )
    }

    private fun queryCurrentForegroundApp(nowWallMs: Long): ForegroundApp? {
        val usm = usageStatsManager ?: return lastKnownForegroundApp
        val window = ForegroundAppTracker.computeQueryWindow(
            nowWallMillis = nowWallMs,
            lastQueryWallMillis = lastEventQueryWallMs,
        )

        val records = mutableListOf<UsageEventRecord>()
        try {
            val usageEvents = usm.queryEvents(window.beginTimeMillis, window.endTimeMillis)
            val event = UsageEvents.Event()
            while (usageEvents.hasNextEvent()) {
                usageEvents.getNextEvent(event)
                val pkg = event.packageName ?: continue
                records.add(
                    UsageEventRecord(
                        packageName = pkg,
                        className = event.className,
                        eventType = event.eventType,
                        timestampMillis = event.timeStamp,
                    ),
                )
            }
            lastEventQueryWallMs = window.endTimeMillis
        } catch (_: SecurityException) {
            return null
        } catch (_: RuntimeException) {
            return lastKnownForegroundApp
        }

        val resolved = ForegroundAppTracker.resolveForegroundApp(records, lastKnownForegroundApp)
        lastKnownForegroundApp = resolved
        return resolved
    }

    private fun isScreenInteractive(): Boolean = powerManager?.isInteractive == true

    private fun isInPhoneCall(): Boolean {
        val mode = audioManager?.mode ?: return false
        return mode == AudioManager.MODE_RINGTONE || mode == AudioManager.MODE_IN_CALL
    }

    private fun ensureNotificationChannel() {
        val nm = notificationManager ?: return
        val channel = NotificationChannel(
            NOTIFICATION_CHANNEL_ID,
            "Bộ đếm giờ BearTime",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Hiển thị trạng thái đếm phút sử dụng thiết bị của BearTime"
            setShowBadge(false)
        }
        nm.createNotificationChannel(channel)
    }

    private fun startForegroundSafely(state: GuardState) {
        val notification = buildNotification(state)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun updateNotificationIfNeeded(state: GuardState) {
        val text = formatNotificationText(state)
        if (text == lastNotificationText) return
        lastNotificationText = text
        try {
            notificationManager?.notify(NOTIFICATION_ID, buildNotification(state, text))
        } catch (_: SecurityException) {
            // Không có quyền POST_NOTIFICATIONS thì bỏ qua cập nhật thông báo.
        }
    }

    private fun buildNotification(
        state: GuardState,
        contentText: String = formatNotificationText(state),
    ): Notification {
        lastNotificationText = contentText
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        return Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
            .setContentTitle("BearTime đang bảo vệ")
            .setContentText(contentText)
            .setSmallIcon(applicationInfo.icon)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    private fun formatNotificationText(state: GuardState): String {
        if (state.isForceLocked) return "Phụ huynh đang khóa máy"
        if (state.remainingSeconds <= 0) return "Đã hết phút — học bài để mở thêm"
        val minutes = state.remainingSeconds / 60
        val seconds = state.remainingSeconds % 60
        return String.format(Locale.US, "Còn %02d:%02d sử dụng", minutes, seconds)
    }

    companion object {
        const val ACTION_START = "com.trungtn87.beartime.action.START_GUARD"
        const val ACTION_RESET_BASELINE = "com.trungtn87.beartime.action.RESET_BASELINE"

        private const val NOTIFICATION_CHANNEL_ID = "beartime_time_guard"
        private const val NOTIFICATION_ID = 1001
        private const val POLL_INTERVAL_MS = 1_500L
        private const val FAST_POLL_INTERVAL_MS = 400L

        fun start(context: Context, resetBaseline: Boolean = false): Boolean {
            val appContext = context.applicationContext
            val intent = Intent(appContext, TimeGuardService::class.java).apply {
                action = if (resetBaseline) ACTION_RESET_BASELINE else ACTION_START
            }
            return try {
                appContext.startForegroundService(intent)
                true
            } catch (_: SecurityException) {
                false
            } catch (_: IllegalStateException) {
                // Bao gồm ForegroundServiceStartNotAllowedException trên Android 12+.
                false
            }
        }
    }
}
