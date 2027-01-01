package com.trungtn87.beartime.telegram

import android.content.Context
import com.trungtn87.beartime.parent.PinLockoutPolicy
import com.trungtn87.beartime.parent.PinStatus
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/** Sự kiện ở chốt mã PIN phụ huynh có thể báo về Telegram. */
sealed class SecurityEvent(val keyPrefix: String) {
    /** [failedAttempts] là số lần sai liên tiếp tính cả lần này. */
    data class WrongPin(val failedAttempts: Int, val lockedOut: Boolean) :
        SecurityEvent("wrong_pin")

    data class ParentLogin(val failedAttemptsBefore: Int) : SecurityEvent("login")

    data object PinChanged : SecurityEvent("pin_changed")

    data object UninstallAttempt : SecurityEvent("uninstall_attempt")

    data object UninstallUnlocked : SecurityEvent("uninstall_unlocked")

    data object UninstallGuardRemoved : SecurityEvent("uninstall_guard_removed")

    data object GuardPermissionLost : SecurityEvent("permission_lost")
}

object SecurityAlertPolicy {
    /** Sai 1–2 lần thường là phụ huynh bấm nhầm; từ lần thứ 3 mới coi là đang mò. */
    const val WRONG_PIN_ALERT_AT = 3

    /**
     * Suy ra sự kiện từ trạng thái PIN trước và sau một lần kiểm tra mã đã được tính lượt.
     * Trả `null` nếu lúc đó đang bị khóa nhập (mã không được kiểm tra).
     */
    fun eventForCheck(before: PinStatus, after: PinStatus, matched: Boolean): SecurityEvent? {
        if (before.lockedRemainingMs > 0L) return null
        if (matched) {
            return SecurityEvent.ParentLogin(
                failedAttemptsBefore = PinLockoutPolicy.MAX_FAILED_ATTEMPTS - before.attemptsLeft,
            )
        }
        return SecurityEvent.WrongPin(
            failedAttempts = PinLockoutPolicy.MAX_FAILED_ATTEMPTS - after.attemptsLeft,
            lockedOut = after.lockedRemainingMs > 0L,
        )
    }

    fun shouldSend(event: SecurityEvent, config: TelegramConfig): Boolean = when (event) {
        is SecurityEvent.WrongPin ->
            config.alertWrongPin && (event.lockedOut || event.failedAttempts == WRONG_PIN_ALERT_AT)
        is SecurityEvent.UninstallAttempt,
        is SecurityEvent.UninstallGuardRemoved,
        is SecurityEvent.GuardPermissionLost,
        -> config.alertWrongPin
        is SecurityEvent.ParentLogin,
        is SecurityEvent.PinChanged,
        is SecurityEvent.UninstallUnlocked,
        -> config.notifyParentLogin
    }
}

/** Nội dung tin: không bao giờ chứa mã PIN đã nhập. Luôn ghi giờ xảy ra vì tin có thể gửi trễ khi mất mạng. */
object SecurityAlertFormatter {
    private val timeFormat = DateTimeFormatter.ofPattern("HH:mm:ss 'ngày' dd/MM/yyyy")

    fun format(event: SecurityEvent, atMs: Long, zoneId: ZoneId): String {
        val time = Instant.ofEpochMilli(atMs).atZone(zoneId).format(timeFormat)
        return when (event) {
            is SecurityEvent.WrongPin -> {
                val detail = if (event.lockedOut) {
                    val seconds = PinLockoutPolicy.LOCKOUT_DURATION_MS / 1_000L
                    "Nhập sai mã PIN phụ huynh ${event.failedAttempts} lần liên tiếp. " +
                        "Ô nhập mã đã bị khóa $seconds giây."
                } else {
                    "Có người đã nhập sai mã PIN phụ huynh ${event.failedAttempts} lần liên tiếp."
                }
                "⚠️ [BearTime] Có thể bé đang mò mã PIN\n$detail\nLúc: $time"
            }
            is SecurityEvent.ParentLogin -> buildString {
                appendLine("🔓 [BearTime] Khu vực phụ huynh vừa được mở")
                if (event.failedAttemptsBefore > 0) {
                    appendLine("Trước đó đã nhập sai ${event.failedAttemptsBefore} lần.")
                }
                appendLine("Lúc: $time")
                append("Nếu không phải bạn, hãy đổi mã PIN ngay.")
            }
            is SecurityEvent.PinChanged ->
                "🔑 [BearTime] Mã PIN phụ huynh vừa được đổi\nLúc: $time\n" +
                    "Nếu không phải bạn, hãy kiểm tra máy của bé ngay."
            is SecurityEvent.UninstallAttempt ->
                "⚠️ [BearTime] Có người đang thử gỡ BearTime\n" +
                    "Màn hình tắt bảo vệ vừa được mở và đang chờ mã PIN.\nLúc: $time"
            is SecurityEvent.UninstallUnlocked ->
                "🔓 [BearTime] Đã nhập đúng mã PIN để gỡ BearTime\nLúc: $time\n" +
                    "Nếu không phải bạn, hãy kiểm tra máy của bé ngay."
            is SecurityEvent.UninstallGuardRemoved ->
                "🚨 [BearTime] Khóa gỡ cài đặt đã bị tắt mà không có mã PIN\nLúc: $time\n" +
                    "BearTime có thể sắp bị gỡ. Hãy kiểm tra máy của bé ngay."
            is SecurityEvent.GuardPermissionLost ->
                "🚨 [BearTime] Quyền giám sát của BearTime vừa bị tắt\nLúc: $time\n" +
                    "BearTime không còn khóa máy được. Hãy bật lại quyền trong ứng dụng."
        }
    }
}

object SecurityAlerts {
    /** Xếp hàng và gửi ngay khi có mạng. Lỗi ở đây không bao giờ được làm hỏng chốt mã PIN. */
    fun report(context: Context, event: SecurityEvent?) {
        if (event == null) return
        try {
            val store = TelegramStore.getInstance(context)
            if (store.recordSecurityEvent(event) && store.getConfig().pausedError == null) {
                TelegramWorkScheduler.enqueueQueueDrain(context)
            }
        } catch (_: RuntimeException) {
            // Tin (nếu đã xếp hàng) sẽ được gửi ở lần xả hàng đợi kế tiếp.
        }
    }
}
