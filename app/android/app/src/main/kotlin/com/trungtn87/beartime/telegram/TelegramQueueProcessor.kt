package com.trungtn87.beartime.telegram

sealed class TelegramSendOutcome {
    data object Success : TelegramSendOutcome()
    data object NetworkError : TelegramSendOutcome()
    data class ServerError(val httpCode: Int) : TelegramSendOutcome()
    data class RateLimited(val retryAfterSeconds: Long) : TelegramSendOutcome()
    data class PermanentClientError(val httpCode: Int) : TelegramSendOutcome()
}

sealed class TelegramUpdatesOutcome {
    data class Success(val candidates: List<TelegramChatCandidate>) : TelegramUpdatesOutcome()
    data class Failure(val safeErrorMessage: String, val httpCode: Int? = null) :
        TelegramUpdatesOutcome()
}

interface TelegramApiClient {
    fun sendMessage(botToken: String, chatId: String, text: String): TelegramSendOutcome
    fun getUpdates(botToken: String): TelegramUpdatesOutcome

    fun sendDocument(
        botToken: String,
        chatId: String,
        fileName: String,
        bytes: ByteArray,
        caption: String,
        silent: Boolean,
    ): TelegramSendOutcome
}

sealed class QueueProcessDecision {
    data object Done : QueueProcessDecision()
    data object Paused : QueueProcessDecision()
    data object RetryBackoff : QueueProcessDecision()
    data class RetryAfterDelay(val delaySeconds: Long) : QueueProcessDecision()
}

/**
 * Xử lý hàng đợi tin nhắn Telegram tuần tự trong một khóa duy nhất (chống hai luồng gửi trùng)
 * và tôn trọng mốc chờ 429 (`retry_after`) đã lưu bền.
 */
object TelegramQueueProcessor {
    private val processLock = Any()

    fun processQueue(
        store: TelegramStore,
        apiClient: TelegramApiClient,
        nowWallMillis: Long = System.currentTimeMillis(),
    ): QueueProcessDecision = synchronized(processLock) {
        val config = store.getConfig()
        if (!config.isConfigured) return@synchronized QueueProcessDecision.Done
        if (config.pausedError != null) return@synchronized QueueProcessDecision.Paused

        val remaining429 = store.getRateLimitRemainingSeconds(nowWallMillis)
        if (remaining429 > 0L) {
            return@synchronized QueueProcessDecision.RetryAfterDelay(remaining429)
        }

        while (true) {
            val latestConfig = store.getConfig()
            if (!latestConfig.isConfigured) return@synchronized QueueProcessDecision.Done
            if (latestConfig.pausedError != null) return@synchronized QueueProcessDecision.Paused

            val next = store.peekOldest() ?: return@synchronized QueueProcessDecision.Done
            when (
                val outcome = apiClient.sendMessage(
                    latestConfig.botToken,
                    latestConfig.chatId,
                    next.text,
                )
            ) {
                is TelegramSendOutcome.Success -> {
                    store.markSentAndPop(next.dedupeKey)
                }
                is TelegramSendOutcome.NetworkError,
                is TelegramSendOutcome.ServerError,
                -> {
                    return@synchronized QueueProcessDecision.RetryBackoff
                }
                is TelegramSendOutcome.RateLimited -> {
                    val waitSeconds = outcome.retryAfterSeconds.coerceIn(1L, 3_600L)
                    store.setRateLimitedUntil(nowWallMillis, waitSeconds)
                    return@synchronized QueueProcessDecision.RetryAfterDelay(waitSeconds)
                }
                is TelegramSendOutcome.PermanentClientError -> {
                    val safeMsg = TelegramSanitizer.safeHttpErrorMessage(outcome.httpCode)
                    store.setPausedError(outcome.httpCode, safeMsg)
                    return@synchronized QueueProcessDecision.Paused
                }
            }
        }
        @Suppress("UNREACHABLE_CODE")
        QueueProcessDecision.Done
    }
}
