package com.trungtn87.beartime.telegram

import android.content.Context
import android.content.SharedPreferences
import com.trungtn87.beartime.guard.DailyWalletTotals
import java.time.ZoneId

internal data class PersistedTelegramData(
    val config: TelegramConfig = TelegramConfig(),
    val queue: List<QueuedTelegramMessage> = emptyList(),
    val knownDedupeKeys: List<String> = emptyList(),
    val dailyStatsByDay: Map<String, DailyStudyStats> = emptyMap(),
    val scheduledDailySummaryAtMs: Long = 0L,
    val scheduledDailySummaryDay: String = "",
    val rateLimitedUntilWallMs: Long = 0L,
    val rateLimitedMaxWaitSeconds: Long = 0L,
)

internal interface TelegramStorageBackend {
    fun read(): PersistedTelegramData
    fun writeAtomic(data: PersistedTelegramData)
}

private class SharedPrefsTelegramBackend(
    private val prefs: SharedPreferences,
) : TelegramStorageBackend {
    override fun read(): PersistedTelegramData {
        val config = TelegramConfig(
            botToken = prefs.getString(KEY_BOT_TOKEN, "") ?: "",
            chatId = prefs.getString(KEY_CHAT_ID, "") ?: "",
            sendAfterSession = prefs.getBoolean(KEY_SEND_AFTER_SESSION, false),
            sendDailySummary = prefs.getBoolean(KEY_SEND_DAILY_SUMMARY, false),
            alertWrongPin = prefs.getBoolean(KEY_ALERT_WRONG_PIN, true),
            notifyParentLogin = prefs.getBoolean(KEY_NOTIFY_PARENT_LOGIN, true),
            sendBackup = prefs.getBoolean(KEY_SEND_BACKUP, true),
            hasCompletedInitialTest = prefs.getBoolean(KEY_HAS_COMPLETED_INITIAL_TEST, false),
            pausedError = prefs.getString(KEY_PAUSED_ERROR, null)?.takeIf { it.isNotBlank() },
            pausedErrorCode = if (prefs.contains(KEY_PAUSED_ERROR_CODE)) {
                prefs.getInt(KEY_PAUSED_ERROR_CODE, 0).takeIf { it > 0 }
            } else {
                null
            },
        )
        val queue = decodeQueue(prefs.getString(KEY_QUEUE_JSON, null))
        val dedupe = decodeStringList(prefs.getString(KEY_DEDUPE_JSON, null))
        val stats = decodeStatsMap(prefs.getString(KEY_STATS_JSON, null))
        return PersistedTelegramData(
            config = config,
            queue = queue,
            knownDedupeKeys = dedupe,
            dailyStatsByDay = stats,
            scheduledDailySummaryAtMs = prefs.getLong(KEY_SCHEDULED_DAILY_AT_MS, 0L),
            scheduledDailySummaryDay = prefs.getString(KEY_SCHEDULED_DAILY_DAY, "") ?: "",
            rateLimitedUntilWallMs = prefs.getLong(KEY_RATE_LIMITED_UNTIL_WALL_MS, 0L),
            rateLimitedMaxWaitSeconds = prefs.getLong(KEY_RATE_LIMITED_MAX_WAIT_SEC, 0L),
        )
    }

    override fun writeAtomic(data: PersistedTelegramData) {
        val editor = prefs.edit()
            .putString(KEY_BOT_TOKEN, data.config.botToken)
            .putString(KEY_CHAT_ID, data.config.chatId)
            .putBoolean(KEY_SEND_AFTER_SESSION, data.config.sendAfterSession)
            .putBoolean(KEY_SEND_DAILY_SUMMARY, data.config.sendDailySummary)
            .putBoolean(KEY_ALERT_WRONG_PIN, data.config.alertWrongPin)
            .putBoolean(KEY_NOTIFY_PARENT_LOGIN, data.config.notifyParentLogin)
            .putBoolean(KEY_SEND_BACKUP, data.config.sendBackup)
            .putBoolean(KEY_HAS_COMPLETED_INITIAL_TEST, data.config.hasCompletedInitialTest)
            .putString(KEY_QUEUE_JSON, encodeQueue(data.queue))
            .putString(KEY_DEDUPE_JSON, SimpleJson.encode(data.knownDedupeKeys))
            .putString(KEY_STATS_JSON, encodeStatsMap(data.dailyStatsByDay))
            .putLong(KEY_SCHEDULED_DAILY_AT_MS, data.scheduledDailySummaryAtMs)
            .putString(KEY_SCHEDULED_DAILY_DAY, data.scheduledDailySummaryDay)
            .putLong(KEY_RATE_LIMITED_UNTIL_WALL_MS, data.rateLimitedUntilWallMs)
            .putLong(KEY_RATE_LIMITED_MAX_WAIT_SEC, data.rateLimitedMaxWaitSeconds)
        if (data.config.pausedError != null) {
            editor.putString(KEY_PAUSED_ERROR, data.config.pausedError)
        } else {
            editor.remove(KEY_PAUSED_ERROR)
        }
        if (data.config.pausedErrorCode != null) {
            editor.putInt(KEY_PAUSED_ERROR_CODE, data.config.pausedErrorCode)
        } else {
            editor.remove(KEY_PAUSED_ERROR_CODE)
        }
        editor.commit()
    }

    private fun encodeQueue(queue: List<QueuedTelegramMessage>): String {
        val list = queue.map {
            mapOf(
                "dedupeKey" to it.dedupeKey,
                "text" to it.text,
                "createdAtMs" to it.createdAtMs,
            )
        }
        return SimpleJson.encode(list)
    }

    private fun decodeQueue(raw: String?): List<QueuedTelegramMessage> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val parsed = SimpleJson.parse(raw) as? List<*> ?: return emptyList()
            parsed.mapNotNull { item ->
                val map = item as? Map<*, *> ?: return@mapNotNull null
                val key = map["dedupeKey"] as? String ?: return@mapNotNull null
                val text = map["text"] as? String ?: return@mapNotNull null
                val created = (map["createdAtMs"] as? Number)?.toLong() ?: 0L
                QueuedTelegramMessage(key, text, created)
            }
        } catch (_: RuntimeException) {
            emptyList()
        }
    }

    private fun decodeStringList(raw: String?): List<String> {
        if (raw.isNullOrBlank()) return emptyList()
        return try {
            val parsed = SimpleJson.parse(raw) as? List<*> ?: return emptyList()
            parsed.mapNotNull { it as? String }
        } catch (_: RuntimeException) {
            emptyList()
        }
    }

    private fun encodeStatsMap(stats: Map<String, DailyStudyStats>): String {
        val encoded = stats.mapValues { (_, s) ->
            mapOf(
                "guardDay" to s.guardDay,
                "sessionCount" to s.sessionCount,
                "passedCount" to s.passedCount,
                "wrongWordCounts" to s.wrongWordCounts,
                "recordedSessionIds" to s.recordedSessionIds.toList(),
            )
        }
        return SimpleJson.encode(encoded)
    }

    private fun decodeStatsMap(raw: String?): Map<String, DailyStudyStats> {
        if (raw.isNullOrBlank()) return emptyMap()
        return try {
            val parsed = SimpleJson.parse(raw) as? Map<*, *> ?: return emptyMap()
            val out = linkedMapOf<String, DailyStudyStats>()
            for ((k, v) in parsed) {
                val day = k as? String ?: continue
                val map = v as? Map<*, *> ?: continue
                val wrongRaw = map["wrongWordCounts"] as? Map<*, *>
                val wrongCounts = linkedMapOf<String, Int>()
                if (wrongRaw != null) {
                    for ((wk, wv) in wrongRaw) {
                        val word = wk as? String ?: continue
                        val count = (wv as? Number)?.toInt() ?: continue
                        if (count > 0) wrongCounts[word] = count
                    }
                }
                val idsRaw = map["recordedSessionIds"] as? List<*>
                val ids = idsRaw?.mapNotNull { it as? String }?.toSet() ?: emptySet()
                out[day] = DailyStudyStats(
                    guardDay = day,
                    sessionCount = (map["sessionCount"] as? Number)?.toInt() ?: 0,
                    passedCount = (map["passedCount"] as? Number)?.toInt() ?: 0,
                    wrongWordCounts = wrongCounts,
                    recordedSessionIds = ids,
                )
            }
            out
        } catch (_: RuntimeException) {
            emptyMap()
        }
    }

    companion object {
        private const val KEY_BOT_TOKEN = "bot_token"
        private const val KEY_CHAT_ID = "chat_id"
        private const val KEY_SEND_AFTER_SESSION = "send_after_session"
        private const val KEY_SEND_DAILY_SUMMARY = "send_daily_summary"
        private const val KEY_ALERT_WRONG_PIN = "alert_wrong_pin"
        private const val KEY_NOTIFY_PARENT_LOGIN = "notify_parent_login"
        private const val KEY_SEND_BACKUP = "send_backup"
        private const val KEY_HAS_COMPLETED_INITIAL_TEST = "has_completed_initial_test"
        private const val KEY_PAUSED_ERROR = "paused_error"
        private const val KEY_PAUSED_ERROR_CODE = "paused_error_code"
        private const val KEY_QUEUE_JSON = "queue_json"
        private const val KEY_DEDUPE_JSON = "dedupe_json"
        private const val KEY_STATS_JSON = "stats_json"
        private const val KEY_SCHEDULED_DAILY_AT_MS = "scheduled_daily_at_ms"
        private const val KEY_SCHEDULED_DAILY_DAY = "scheduled_daily_day"
        private const val KEY_RATE_LIMITED_UNTIL_WALL_MS = "rate_limited_until_wall_ms"
        private const val KEY_RATE_LIMITED_MAX_WAIT_SEC = "rate_limited_max_wait_sec"
    }
}

/**
 * Lưu trữ bền cấu hình Telegram, mốc lịch 21:00, mốc chờ 429, thống kê ngày và hàng đợi tối đa 50 tin.
 */
class TelegramStore internal constructor(
    private val backend: TelegramStorageBackend,
) {
    private val lock = Any()

    @Volatile
    private var cached: PersistedTelegramData? = null

    fun getConfig(): TelegramConfig = synchronized(lock) {
        readLocked().config
    }

    fun getQueueSnapshot(): List<QueuedTelegramMessage> = synchronized(lock) {
        readLocked().queue.toList()
    }

    fun getScheduledDailySummary(): Pair<Long, String> = synchronized(lock) {
        val data = readLocked()
        data.scheduledDailySummaryAtMs to data.scheduledDailySummaryDay
    }

    fun setScheduledDailySummary(triggerAtMs: Long, guardDay: String) = synchronized(lock) {
        val current = readLocked()
        if (current.scheduledDailySummaryAtMs == triggerAtMs &&
            current.scheduledDailySummaryDay == guardDay
        ) {
            return@synchronized
        }
        writeLocked(
            current.copy(
                scheduledDailySummaryAtMs = triggerAtMs,
                scheduledDailySummaryDay = guardDay,
            ),
        )
    }

    fun hasDailySummaryForDay(guardDay: String): Boolean = synchronized(lock) {
        if (guardDay.isBlank()) return@synchronized false
        val dedupeKey = "daily_$guardDay"
        val current = readLocked()
        dedupeKey in current.knownDedupeKeys || current.queue.any { it.dedupeKey == dedupeKey }
    }

    fun getRateLimitRemainingSeconds(nowWallMillis: Long): Long = synchronized(lock) {
        val current = readLocked()
        val until = current.rateLimitedUntilWallMs
        if (until <= 0L) return@synchronized 0L
        val rawRemainingMs = until - nowWallMillis
        if (rawRemainingMs <= 0L) {
            writeLocked(
                current.copy(
                    rateLimitedUntilWallMs = 0L,
                    rateLimitedMaxWaitSeconds = 0L,
                ),
            )
            return@synchronized 0L
        }
        val capSec = current.rateLimitedMaxWaitSeconds.coerceIn(1L, 3_600L)
        ((rawRemainingMs + 999L) / 1_000L).coerceIn(1L, capSec)
    }

    fun setRateLimitedUntil(nowWallMillis: Long, retryAfterSeconds: Long) = synchronized(lock) {
        val safeSec = retryAfterSeconds.coerceIn(1L, 3_600L)
        val current = readLocked()
        writeLocked(
            current.copy(
                rateLimitedUntilWallMs = nowWallMillis + safeSec * 1_000L,
                rateLimitedMaxWaitSeconds = safeSec,
            ),
        )
    }

    fun clearRateLimit() = synchronized(lock) {
        val current = readLocked()
        if (current.rateLimitedUntilWallMs == 0L && current.rateLimitedMaxWaitSeconds == 0L) {
            return@synchronized
        }
        writeLocked(
            current.copy(
                rateLimitedUntilWallMs = 0L,
                rateLimitedMaxWaitSeconds = 0L,
            ),
        )
    }

    fun toSafeMapForDart(): Map<String, Any> = synchronized(lock) {
        val data = readLocked()
        val cfg = data.config
        mapOf(
            "isConfigured" to cfg.isConfigured,
            "hasBotToken" to cfg.botToken.isNotBlank(),
            "maskedToken" to TelegramSanitizer.maskToken(cfg.botToken),
            "chatId" to cfg.chatId,
            "sendAfterSession" to cfg.sendAfterSession,
            "sendDailySummary" to cfg.sendDailySummary,
            "alertWrongPin" to cfg.alertWrongPin,
            "notifyParentLogin" to cfg.notifyParentLogin,
            "sendBackup" to cfg.sendBackup,
            "pausedError" to (cfg.pausedError ?: ""),
            "pendingQueueCount" to data.queue.size,
        )
    }

    fun saveConfig(
        botToken: String? = null,
        chatId: String? = null,
        sendAfterSession: Boolean? = null,
        sendDailySummary: Boolean? = null,
        alertWrongPin: Boolean? = null,
        notifyParentLogin: Boolean? = null,
        sendBackup: Boolean? = null,
        resumePaused: Boolean = true,
    ): TelegramConfig = synchronized(lock) {
        val current = readLocked()
        val oldCfg = current.config
        val nextToken = if (botToken != null) botToken.trim() else oldCfg.botToken
        val nextChatId = if (chatId != null) chatId.trim() else oldCfg.chatId
        val credentialsChanged = nextToken != oldCfg.botToken || nextChatId != oldCfg.chatId
        val shouldClearPause = credentialsChanged || resumePaused
        val nextDailyEnabled = sendDailySummary ?: oldCfg.sendDailySummary

        val nextCfg = oldCfg.copy(
            botToken = nextToken,
            chatId = nextChatId,
            sendAfterSession = sendAfterSession ?: oldCfg.sendAfterSession,
            sendDailySummary = nextDailyEnabled,
            alertWrongPin = alertWrongPin ?: oldCfg.alertWrongPin,
            notifyParentLogin = notifyParentLogin ?: oldCfg.notifyParentLogin,
            sendBackup = sendBackup ?: oldCfg.sendBackup,
            pausedError = if (shouldClearPause) null else oldCfg.pausedError,
            pausedErrorCode = if (shouldClearPause) null else oldCfg.pausedErrorCode,
        )
        val clearDailySchedule = !nextCfg.isConfigured || !nextDailyEnabled
        writeLocked(
            current.copy(
                config = nextCfg,
                scheduledDailySummaryAtMs = if (clearDailySchedule) 0L else current.scheduledDailySummaryAtMs,
                scheduledDailySummaryDay = if (clearDailySchedule) "" else current.scheduledDailySummaryDay,
                rateLimitedUntilWallMs = if (credentialsChanged) 0L else current.rateLimitedUntilWallMs,
                rateLimitedMaxWaitSeconds = if (credentialsChanged) 0L else current.rateLimitedMaxWaitSeconds,
            ),
        )
        nextCfg
    }

    fun markTestSucceeded(
        botToken: String,
        chatId: String,
    ): TelegramConfig = synchronized(lock) {
        val current = readLocked()
        val oldCfg = current.config
        val isFirstTest = !oldCfg.hasCompletedInitialTest
        val nextCfg = oldCfg.copy(
            botToken = botToken.trim(),
            chatId = chatId.trim(),
            // Chỉ tự bật mặc định cả 2 công tắc ở lần gửi thử thành công đầu tiên.
            sendAfterSession = if (isFirstTest) true else oldCfg.sendAfterSession,
            sendDailySummary = if (isFirstTest) true else oldCfg.sendDailySummary,
            hasCompletedInitialTest = true,
            pausedError = null,
            pausedErrorCode = null,
        )
        writeLocked(
            current.copy(
                config = nextCfg,
                rateLimitedUntilWallMs = 0L,
                rateLimitedMaxWaitSeconds = 0L,
            ),
        )
        nextCfg
    }

    fun clearConfig() = synchronized(lock) {
        val current = readLocked()
        writeLocked(
            current.copy(
                config = TelegramConfig(),
                queue = emptyList(),
                scheduledDailySummaryAtMs = 0L,
                scheduledDailySummaryDay = "",
                rateLimitedUntilWallMs = 0L,
                rateLimitedMaxWaitSeconds = 0L,
            ),
        )
    }

    fun recordSession(
        input: RecordedSessionInput,
        fallbackGuardDay: String,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(lock) {
        if (input.sessionId.isBlank()) return@synchronized false
        val current = readLocked()
        val guardDay = input.guardDay.ifBlank { fallbackGuardDay }
        val existingDayStats = current.dailyStatsByDay[guardDay] ?: DailyStudyStats(guardDay)

        val alreadyRecorded = current.dailyStatsByDay.values.any {
            input.sessionId in it.recordedSessionIds
        }
        if (alreadyRecorded) {
            return@synchronized false
        }

        val updatedWrong = existingDayStats.wrongWordCounts.toMutableMap()
        for (rawWord in input.wrongWords) {
            val w = rawWord.trim()
            if (w.isNotEmpty()) {
                updatedWrong[w] = (updatedWrong[w] ?: 0) + 1
            }
        }
        val updatedDayStats = existingDayStats.copy(
            sessionCount = existingDayStats.sessionCount + 1,
            passedCount = existingDayStats.passedCount + if (input.passed) 1 else 0,
            wrongWordCounts = updatedWrong,
            recordedSessionIds = existingDayStats.recordedSessionIds + input.sessionId,
        )

        val prunedStats = pruneOldDays(current.dailyStatsByDay + (guardDay to updatedDayStats))
        var nextData = current.copy(dailyStatsByDay = prunedStats)

        if (nextData.config.isConfigured && nextData.config.sendAfterSession) {
            val dedupeKey = "session_${input.sessionId}"
            val text = TelegramMessageFormatter.formatSessionReport(input)
            nextData = enqueueInto(nextData, QueuedTelegramMessage(dedupeKey, text, nowMs)).first
        }

        writeLocked(nextData)
        true
    }

    fun enqueueDailySummaryIfNeeded(
        guardDay: String,
        walletTotals: DailyWalletTotals,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(lock) {
        val current = readLocked()
        if (!current.config.isConfigured || !current.config.sendDailySummary) {
            return@synchronized false
        }
        val dedupeKey = "daily_$guardDay"
        if (dedupeKey in current.knownDedupeKeys || current.queue.any { it.dedupeKey == dedupeKey }) {
            return@synchronized false
        }
        val stats = current.dailyStatsByDay[guardDay] ?: DailyStudyStats(guardDay)
        val text = TelegramMessageFormatter.formatDailySummary(guardDay, stats, walletTotals)
        val (nextData, added) = enqueueInto(current, QueuedTelegramMessage(dedupeKey, text, nowMs))
        if (added) {
            writeLocked(nextData)
        }
        added
    }

    /**
     * Xếp tin cảnh báo bảo mật vào hàng đợi nếu đã cấu hình Telegram và phụ huynh bật loại tin đó.
     * Trả `true` khi có tin mới cần gửi.
     */
    fun recordSecurityEvent(
        event: SecurityEvent,
        nowMs: Long = System.currentTimeMillis(),
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): Boolean = synchronized(lock) {
        val config = readLocked().config
        if (!config.isConfigured || !SecurityAlertPolicy.shouldSend(event, config)) {
            return@synchronized false
        }
        enqueueMessage(
            dedupeKey = "security_${event.keyPrefix}_$nowMs",
            text = SecurityAlertFormatter.format(event, nowMs, zoneId),
            createdAtMs = nowMs,
        )
    }

    fun enqueueMessage(
        dedupeKey: String,
        text: String,
        createdAtMs: Long = System.currentTimeMillis(),
    ): Boolean = synchronized(lock) {
        val current = readLocked()
        val (nextData, added) = enqueueInto(
            current,
            QueuedTelegramMessage(dedupeKey, text, createdAtMs),
        )
        if (added) {
            writeLocked(nextData)
        }
        added
    }

    fun peekOldest(): QueuedTelegramMessage? = synchronized(lock) {
        readLocked().queue.firstOrNull()
    }

    fun markSentAndPop(dedupeKey: String) = synchronized(lock) {
        val current = readLocked()
        val remaining = current.queue.filterNot { it.dedupeKey == dedupeKey }
        val nextKeys = appendDedupeKey(current.knownDedupeKeys, dedupeKey)
        writeLocked(
            current.copy(
                config = current.config.copy(pausedError = null, pausedErrorCode = null),
                queue = remaining,
                knownDedupeKeys = nextKeys,
                rateLimitedUntilWallMs = 0L,
                rateLimitedMaxWaitSeconds = 0L,
            ),
        )
    }

    fun setPausedError(httpCode: Int, safeMessage: String) = synchronized(lock) {
        val current = readLocked()
        writeLocked(
            current.copy(
                config = current.config.copy(
                    pausedError = safeMessage,
                    pausedErrorCode = httpCode,
                ),
            ),
        )
    }

    private fun enqueueInto(
        data: PersistedTelegramData,
        msg: QueuedTelegramMessage,
    ): Pair<PersistedTelegramData, Boolean> {
        if (msg.dedupeKey in data.knownDedupeKeys || data.queue.any { it.dedupeKey == msg.dedupeKey }) {
            return data to false
        }
        val mutableQueue = data.queue.toMutableList()
        mutableQueue.add(msg)
        while (mutableQueue.size > MAX_QUEUE_SIZE) {
            mutableQueue.removeAt(0)
        }
        val nextKeys = appendDedupeKey(data.knownDedupeKeys, msg.dedupeKey)
        return data.copy(queue = mutableQueue, knownDedupeKeys = nextKeys) to true
    }

    private fun appendDedupeKey(existing: List<String>, key: String): List<String> {
        if (key in existing) return existing
        val next = existing.toMutableList()
        next.add(key)
        while (next.size > MAX_DEDUPE_HISTORY) {
            next.removeAt(0)
        }
        return next
    }

    private fun pruneOldDays(stats: Map<String, DailyStudyStats>): Map<String, DailyStudyStats> {
        if (stats.size <= MAX_DAYS_RETAINED) return stats
        val sortedKeys = stats.keys.sortedDescending().take(MAX_DAYS_RETAINED)
        return sortedKeys.associateWith { stats[it]!! }
    }

    private fun readLocked(): PersistedTelegramData {
        val existing = cached
        if (existing != null) return existing
        return backend.read().also { cached = it }
    }

    private fun writeLocked(data: PersistedTelegramData) {
        backend.writeAtomic(data)
        cached = data
    }

    companion object {
        private const val PREFS_NAME = "telegram_reports"
        const val MAX_QUEUE_SIZE = 50
        private const val MAX_DEDUPE_HISTORY = 200
        private const val MAX_DAYS_RETAINED = 7

        @Volatile
        private var instance: TelegramStore? = null

        fun getInstance(context: Context): TelegramStore {
            return instance ?: synchronized(this) {
                instance ?: TelegramStore(
                    backend = SharedPrefsTelegramBackend(
                        context.applicationContext.getSharedPreferences(
                            PREFS_NAME,
                            Context.MODE_PRIVATE,
                        ),
                    ),
                ).also { instance = it }
            }
        }
    }
}
