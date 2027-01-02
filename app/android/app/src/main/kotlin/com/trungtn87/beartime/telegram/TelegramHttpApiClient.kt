package com.trungtn87.beartime.telegram

import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * Gọi Telegram Bot API trực tiếp qua `HttpURLConnection` (không thêm thư viện HTTP ngoài).
 *
 * - Chỉ gửi văn bản thuần (KHÔNG truyền `parse_mode`) và file sao lưu tiến độ.
 * - KHÔNG bao giờ đưa URL, bot token hay nguyên văn exception ra log hoặc trả về lớp gọi.
 */
class TelegramHttpApiClient : TelegramApiClient {
    override fun sendMessage(botToken: String, chatId: String, text: String): TelegramSendOutcome {
        val token = botToken.trim()
        val targetChat = chatId.trim()
        if (token.isEmpty() || targetChat.isEmpty()) {
            return TelegramSendOutcome.PermanentClientError(400)
        }

        val payload = SimpleJson.encode(
            mapOf(
                "chat_id" to targetChat,
                "text" to text,
            ),
        ).toByteArray(Charsets.UTF_8)
        return post(token, "sendMessage", "application/json; charset=UTF-8", payload, TIMEOUT_MS)
    }

    override fun sendDocument(
        botToken: String,
        chatId: String,
        fileName: String,
        bytes: ByteArray,
        caption: String,
        silent: Boolean,
    ): TelegramSendOutcome {
        val token = botToken.trim()
        val targetChat = chatId.trim()
        if (token.isEmpty() || targetChat.isEmpty()) {
            return TelegramSendOutcome.PermanentClientError(400)
        }
        val boundary = "BearTime-${UUID.randomUUID()}"
        val payload = MultipartBody.encode(
            boundary = boundary,
            fields = mapOf(
                "chat_id" to targetChat,
                "caption" to caption,
                "disable_notification" to silent.toString(),
            ),
            fileField = "document",
            fileName = fileName,
            fileBytes = bytes,
        )
        return post(
            token,
            "sendDocument",
            "multipart/form-data; boundary=$boundary",
            payload,
            UPLOAD_TIMEOUT_MS,
        )
    }

    private fun post(
        token: String,
        method: String,
        contentType: String,
        payload: ByteArray,
        readTimeoutMs: Int,
    ): TelegramSendOutcome {
        var conn: HttpURLConnection? = null
        return try {
            val url = URL("https://api.telegram.org/bot$token/$method")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = TIMEOUT_MS
                readTimeout = readTimeoutMs
                doOutput = true
                instanceFollowRedirects = false
                setRequestProperty("Content-Type", contentType)
            }

            conn.outputStream.use { out ->
                out.write(payload)
                out.flush()
            }

            val code = conn.responseCode
            val body = readBodySafely(
                if (code in 200..299) conn.inputStream else conn.errorStream,
            )

            when {
                code in 200..299 -> TelegramSendOutcome.Success
                code == 429 -> {
                    val retryAfter = parseRetryAfterSeconds(body, conn.getHeaderField("Retry-After"))
                    TelegramSendOutcome.RateLimited(retryAfter)
                }
                code == 400 || code == 401 || code == 403 || code == 404 -> {
                    TelegramSendOutcome.PermanentClientError(code)
                }
                code in 500..599 -> TelegramSendOutcome.ServerError(code)
                code in 400..499 -> TelegramSendOutcome.PermanentClientError(code)
                else -> TelegramSendOutcome.ServerError(code)
            }
        } catch (_: Exception) {
            TelegramSendOutcome.NetworkError
        } finally {
            conn?.disconnect()
        }
    }

    override fun getUpdates(botToken: String): TelegramUpdatesOutcome {
        val token = botToken.trim()
        if (token.isEmpty()) {
            return TelegramUpdatesOutcome.Failure("Vui lòng nhập Bot Token trước.", 400)
        }

        var conn: HttpURLConnection? = null
        return try {
            val url = URL("https://api.telegram.org/bot$token/getUpdates?limit=25")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = TIMEOUT_MS
                readTimeout = TIMEOUT_MS
                instanceFollowRedirects = false
            }

            val code = conn.responseCode
            val body = readBodySafely(
                if (code in 200..299) conn.inputStream else conn.errorStream,
            )

            if (code !in 200..299) {
                return TelegramUpdatesOutcome.Failure(
                    TelegramSanitizer.safeHttpErrorMessage(code),
                    code,
                )
            }

            val candidates = parseChatCandidates(body)
            TelegramUpdatesOutcome.Success(candidates)
        } catch (_: Exception) {
            TelegramUpdatesOutcome.Failure(TelegramSanitizer.safeNetworkErrorMessage())
        } finally {
            conn?.disconnect()
        }
    }

    private fun readBodySafely(stream: InputStream?): String {
        if (stream == null) return ""
        return try {
            BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                val sb = StringBuilder()
                val buf = CharArray(4096)
                var total = 0
                while (total < MAX_RESPONSE_CHARS) {
                    val n = reader.read(buf)
                    if (n <= 0) break
                    val take = minOf(n, MAX_RESPONSE_CHARS - total)
                    sb.append(buf, 0, take)
                    total += take
                }
                sb.toString()
            }
        } catch (_: Exception) {
            ""
        }
    }

    private fun parseRetryAfterSeconds(body: String, headerValue: String?): Long {
        try {
            val parsed = SimpleJson.parse(body) as? Map<*, *>
            val params = parsed?.get("parameters") as? Map<*, *>
            val retry = (params?.get("retry_after") as? Number)?.toLong()
            if (retry != null && retry > 0L) return retry
        } catch (_: Exception) {}
        val headerLong = headerValue?.trim()?.toLongOrNull()
        if (headerLong != null && headerLong > 0L) return headerLong
        return DEFAULT_RETRY_AFTER_SECONDS
    }

    internal fun parseChatCandidates(body: String): List<TelegramChatCandidate> {
        val parsed = try {
            SimpleJson.parse(body) as? Map<*, *>
        } catch (_: Exception) {
            null
        } ?: return emptyList()
        val updates = parsed["result"] as? List<*> ?: return emptyList()

        val byId = linkedMapOf<String, TelegramChatCandidate>()
        for (rawUpdate in updates) {
            val update = rawUpdate as? Map<*, *> ?: continue
            val msg = (update["message"] as? Map<*, *>)
                ?: (update["edited_message"] as? Map<*, *>)
                ?: (update["channel_post"] as? Map<*, *>)
                ?: continue
            val chat = msg["chat"] as? Map<*, *> ?: continue
            val idNum = (chat["id"] as? Number)?.toLong() ?: continue
            val chatIdStr = idNum.toString()

            val firstName = (chat["first_name"] as? String)?.trim().orEmpty()
            val lastName = (chat["last_name"] as? String)?.trim().orEmpty()
            val title = (chat["title"] as? String)?.trim().orEmpty()
            val username = (chat["username"] as? String)?.trim()?.takeIf { it.isNotEmpty() }

            val displayName = when {
                firstName.isNotEmpty() || lastName.isNotEmpty() ->
                    listOf(firstName, lastName).filter { it.isNotEmpty() }.joinToString(" ")
                title.isNotEmpty() -> title
                username != null -> "@$username"
                else -> "Chat $chatIdStr"
            }

            byId[chatIdStr] = TelegramChatCandidate(
                chatId = chatIdStr,
                displayName = displayName,
                username = username,
            )
        }
        return byId.values.toList()
    }

    companion object {
        private const val TIMEOUT_MS = 15_000
        private const val UPLOAD_TIMEOUT_MS = 60_000
        private const val MAX_RESPONSE_CHARS = 128 * 1024
        private const val DEFAULT_RETRY_AFTER_SECONDS = 30L
    }
}

internal object MultipartBody {
    fun encode(
        boundary: String,
        fields: Map<String, String>,
        fileField: String,
        fileName: String,
        fileBytes: ByteArray,
    ): ByteArray {
        val out = ByteArrayOutputStream(fileBytes.size + 1024)
        fun text(value: String) = out.write(value.toByteArray(Charsets.UTF_8))
        for ((name, value) in fields) {
            text("--$boundary\r\nContent-Disposition: form-data; name=\"$name\"\r\n\r\n$value\r\n")
        }
        val safeName = fileName.replace(Regex("[\"\\\\\\r\\n]"), "_")
        text("--$boundary\r\nContent-Disposition: form-data; name=\"$fileField\"; filename=\"$safeName\"\r\n")
        text("Content-Type: application/zip\r\n\r\n")
        out.write(fileBytes)
        text("\r\n--$boundary--\r\n")
        return out.toByteArray()
    }
}
