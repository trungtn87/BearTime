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
}

sealed class QueueProcessDecision {
    data object Done : QueueProcessDecision()
    data object Paused : QueueProcessDecision()
    data object RetryBackoff : QueueProcessDecision()
    data class RetryAfterDelay(val delaySeconds: Long) : QueueProcessDecision()
}

/**
 * Xử lý hàng đợi tin nhắn Telegram theo thứ tự FIFO với đúng luật thử lại / tạm dừng.
 */
object TelegramQueueProcessor {
    fun processQueue(
        store: TelegramStore,
        apiClient: TelegramApiClient,
    ): QueueProcessDecision {
        val config = store.getConfig()
        if (!config.isConfigured) return QueueProcessDecision.Done
        if (config.pausedError != null) return QueueProcessDecision.Paused

        while (true) {
            val next = store.peekOldest() ?: return QueueProcessDecision.Done
            when (val outcome = apiClient.sendMessage(config.botToken, config.chatId, next.text)) {
                is TelegramSendOutcome.Success -> {
                    store.markSentAndPop(next.dedupeKey)
                }
                is TelegramSendOutcome.NetworkError,
                is TelegramSendOutcome.ServerError,
                -> {
                    return QueueProcessDecision.RetryBackoff
                }
                is TelegramSendOutcome.RateLimited -> {
                    val waitSeconds = outcome.retryAfterSeconds.coerceIn(1L, 3_600L)
                    return QueueProcessDecision.RetryAfterDelay(waitSeconds)
                }
                is TelegramSendOutcome.PermanentClientError -> {
                    val safeMsg = TelegramSanitizer.safeHttpErrorMessage(outcome.httpCode)
                    store.setPausedError(outcome.httpCode, safeMsg)
                    return QueueProcessDecision.Paused
                }
            }
        }
    }
}
