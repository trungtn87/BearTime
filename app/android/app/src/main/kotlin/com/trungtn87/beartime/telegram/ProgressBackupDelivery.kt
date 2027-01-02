package com.trungtn87.beartime.telegram

import android.content.Context
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Giữ đúng một bản sao lưu tiến độ mới nhất đang chờ gửi Telegram.
 *
 * Bé học thêm trước giờ gửi thì bản mới đè bản cũ, nên mỗi tối phụ huynh chỉ nhận một file.
 */
class PendingBackupStore(private val dir: File) {
    class Pending(val fileName: String, val bytes: ByteArray)

    fun put(fileName: String, bytes: ByteArray) = synchronized(LOCK) {
        dir.mkdirs()
        val name = fileName.toByteArray(Charsets.UTF_8)
        require(name.size in 1..MAX_NAME_BYTES)
        // Ghi file tạm rồi đổi tên để mất điện giữa chừng không làm hỏng bản đang chờ.
        val temp = File(dir, "$FILE_NAME.tmp")
        temp.outputStream().use { out ->
            out.write(name.size)
            out.write(name)
            out.write(bytes)
        }
        Files.move(
            temp.toPath(),
            File(dir, FILE_NAME).toPath(),
            StandardCopyOption.ATOMIC_MOVE,
            StandardCopyOption.REPLACE_EXISTING,
        )
        Unit
    }

    fun peek(): Pending? = synchronized(LOCK) {
        try {
            val raw = File(dir, FILE_NAME).readBytes()
            val nameSize = raw[0].toInt()
            Pending(
                fileName = String(raw, 1, nameSize, Charsets.UTF_8),
                bytes = raw.copyOfRange(1 + nameSize, raw.size),
            )
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }

    /** Xóa bản đã gửi; trả `false` nếu trong lúc gửi đã có bản mới hơn cần gửi tiếp. */
    fun removeIfUnchanged(sent: Pending): Boolean = synchronized(LOCK) {
        val current = peek() ?: return@synchronized true
        if (!current.bytes.contentEquals(sent.bytes)) return@synchronized false
        clear()
        true
    }

    fun clear() {
        synchronized(LOCK) { File(dir, FILE_NAME).delete() }
    }

    companion object {
        private val LOCK = Any()
        private const val FILE_NAME = "pending"
        private const val MAX_NAME_BYTES = 100

        fun of(context: Context) =
            PendingBackupStore(File(context.applicationContext.filesDir, "progress_backup"))
    }
}

enum class BackupSendDecision { DONE, RETRY, SEND_NEWER }

object ProgressBackupDelivery {
    const val CAPTION =
        "[BearTime] Bản sao lưu tiến độ học. Khi đổi máy: tải file này về máy mới, " +
            "mở BearTime, vào Phụ huynh, chọn Khôi phục từ file."

    fun sendPending(
        pendingStore: PendingBackupStore,
        telegramStore: TelegramStore,
        apiClient: TelegramApiClient,
    ): BackupSendDecision {
        val cfg = telegramStore.getConfig()
        if (!cfg.isConfigured || !cfg.sendBackup) {
            pendingStore.clear()
            return BackupSendDecision.DONE
        }
        // Telegram đang tạm dừng vì lỗi cấu hình: giữ file, buổi học sau sẽ hẹn gửi lại.
        if (cfg.pausedError != null) return BackupSendDecision.DONE
        val pending = pendingStore.peek() ?: return BackupSendDecision.DONE

        val outcome = apiClient.sendDocument(
            botToken = cfg.botToken,
            chatId = cfg.chatId,
            fileName = pending.fileName,
            bytes = pending.bytes,
            caption = CAPTION,
            silent = true,
        )
        return when (outcome) {
            is TelegramSendOutcome.Success ->
                if (pendingStore.removeIfUnchanged(pending)) {
                    BackupSendDecision.DONE
                } else {
                    BackupSendDecision.SEND_NEWER
                }
            is TelegramSendOutcome.NetworkError,
            is TelegramSendOutcome.ServerError,
            is TelegramSendOutcome.RateLimited,
            -> BackupSendDecision.RETRY
            is TelegramSendOutcome.PermanentClientError -> BackupSendDecision.DONE
        }
    }
}
