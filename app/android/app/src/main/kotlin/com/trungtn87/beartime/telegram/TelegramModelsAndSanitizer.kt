package com.trungtn87.beartime.telegram

import com.trungtn87.beartime.guard.DailyWalletTotals
import com.trungtn87.beartime.guard.GuardClockPolicy
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

data class TelegramConfig(
    val botToken: String = "",
    val chatId: String = "",
    val sendAfterSession: Boolean = false,
    val sendDailySummary: Boolean = false,
    /** Mặc định bật: máy đã cấu hình Telegram từ bản trước cũng nhận cảnh báo ngay sau khi cập nhật. */
    val alertWrongPin: Boolean = true,
    val notifyParentLogin: Boolean = true,
    val hasCompletedInitialTest: Boolean = false,
    val pausedError: String? = null,
    val pausedErrorCode: Int? = null,
) {
    val isConfigured: Boolean
        get() = botToken.isNotBlank() && chatId.isNotBlank()
}

data class TelegramChatCandidate(
    val chatId: String,
    val displayName: String,
    val username: String?,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "chatId" to chatId,
        "displayName" to displayName,
        "username" to (username ?: ""),
    )
}

data class RecordedSessionInput(
    val sessionId: String,
    val lessonTitle: String,
    val guardDay: String,
    val totalQuestions: Int,
    val firstTryCorrect: Int,
    val fastGuessCount: Int,
    val wrongWords: List<String>,
    val passed: Boolean,
    val creditedSeconds: Int,
    val rewardReason: String,
    val remainingSeconds: Int,
)

data class DailyStudyStats(
    val guardDay: String,
    val sessionCount: Int = 0,
    val passedCount: Int = 0,
    val wrongWordCounts: Map<String, Int> = emptyMap(),
    val recordedSessionIds: Set<String> = emptySet(),
)

data class QueuedTelegramMessage(
    val dedupeKey: String,
    val text: String,
    val createdAtMs: Long,
)

/**
 * Làm sạch chuỗi lỗi và che bot token: TUYỆT ĐỐI không bao giờ đưa URL Telegram,
 * bot token hay nguyên văn exception ra log, UI hoặc trả về Dart.
 */
object TelegramSanitizer {
    fun maskToken(token: String?): String {
        val trimmed = token?.trim().orEmpty()
        if (trimmed.isEmpty()) return ""
        if (trimmed.length <= 4) return "••••"
        return "••••${trimmed.takeLast(4)}"
    }

    fun safeHttpErrorMessage(httpCode: Int): String = when (httpCode) {
        400 -> "Yêu cầu Telegram không hợp lệ (HTTP 400). Vui lòng kiểm tra lại Chat ID."
        401 -> "Bot token không hợp lệ hoặc đã bị thu hồi (HTTP 401)."
        403 -> "Bot không có quyền gửi tin tới Chat ID này (HTTP 403). Hãy nhắn /start cho bot trước."
        404 -> "Không tìm thấy bot hoặc cuộc trò chuyện Telegram (HTTP 404)."
        429 -> "Telegram đang giới hạn tốc độ gửi tin (HTTP 429). Sẽ tự thử lại."
        in 500..599 -> "Máy chủ Telegram tạm thời gặp lỗi (HTTP $httpCode). Sẽ tự thử lại."
        else -> "Gửi tin Telegram thất bại (HTTP $httpCode)."
    }

    fun safeNetworkErrorMessage(): String =
        "Không có kết nối mạng hoặc không thể kết nối tới Telegram."
}

/**
 * Định dạng tin nhắn tiếng Việt văn bản thuần (không `parse_mode`), tối đa 4096 ký tự,
 * không chứa tên bé hay danh sách ứng dụng.
 */
object TelegramMessageFormatter {
    const val MAX_MESSAGE_LENGTH = 4096
    const val MAX_TOP_WRONG_WORDS = 10

    fun formatSessionReport(input: RecordedSessionInput): String {
        val wrongDistinct = input.wrongWords
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
        val wrongLine = if (wrongDistinct.isEmpty()) {
            "Từ làm sai: Không có"
        } else {
            "Từ làm sai: ${wrongDistinct.joinToString(", ")}"
        }

        val rewardLine = if (input.creditedSeconds > 0) {
            val base = "+${formatDurationVi(input.creditedSeconds)}"
            val extra = when (input.rewardReason) {
                "reducedByRepeat" -> " (học lại lần 2: 30%)"
                "reducedByDailyCap" -> " (chạm trần 60 phút/ngày)"
                "reducedByRepeatAndCap" -> " (lần 2 & chạm trần ngày)"
                else -> ""
            }
            "Phút được cộng: $base$extra"
        } else {
            "Phút được cộng: 0 phút (${rewardReasonVi(input.rewardReason)})"
        }

        val text = buildString {
            appendLine("[BearTime] Kết quả phiên học")
            appendLine("Bài học: ${input.lessonTitle.trim().ifEmpty { "Bài học tiếng Anh" }}")
            appendLine("Kết quả: ${input.firstTryCorrect}/${input.totalQuestions} câu đúng ngay lần đầu")
            appendLine("Bấm quá nhanh (< 1,2 giây): ${input.fastGuessCount} câu")
            appendLine(wrongLine)
            appendLine(rewardLine)
            append("Thời gian còn lại: ${formatDurationVi(input.remainingSeconds)}")
        }
        return truncateToMax(text)
    }

    fun formatDailySummary(
        guardDay: String,
        stats: DailyStudyStats,
        walletTotals: DailyWalletTotals,
    ): String {
        val topWrong = stats.wrongWordCounts.entries
            .filter { it.key.isNotBlank() && it.value > 0 }
            .sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
            .take(MAX_TOP_WRONG_WORDS)

        val text = buildString {
            appendLine("[BearTime] Tóm tắt cuối ngày $guardDay")
            appendLine("Số phiên học: ${stats.sessionCount}")
            appendLine("Số phiên đạt: ${stats.passedCount}")
            appendLine("Phút đã kiếm: ${formatDurationVi(walletTotals.earnedSeconds)}")
            appendLine("Phút đã dùng: ${formatDurationVi(walletTotals.usedSeconds)}")
            if (topWrong.isEmpty()) {
                append("Các từ sai nhiều nhất: Không có")
            } else {
                appendLine("Các từ sai nhiều nhất (tối đa 10):")
                topWrong.forEachIndexed { idx, entry ->
                    val line = "- ${entry.key} (${entry.value} lần)"
                    if (idx + 1 < topWrong.size) {
                        appendLine(line)
                    } else {
                        append(line)
                    }
                }
            }
        }
        return truncateToMax(text)
    }

    fun formatTestMessage(): String =
        "[BearTime] Tin nhắn thử kết nối Telegram thành công. Báo cáo học tập sẽ được gửi tại đây."

    fun formatDurationVi(seconds: Int): String {
        if (seconds <= 0) return "0 phút"
        val minutes = seconds / 60
        val rem = seconds % 60
        return when {
            rem == 0 -> "$minutes phút"
            rem == 30 -> "$minutes,5 phút"
            minutes == 0 -> "$rem giây"
            else -> "$minutes phút $rem giây"
        }
    }

    private fun rewardReasonVi(reason: String): String = when (reason) {
        "notEnoughCorrect" -> "chưa đạt ngưỡng 80% đúng ngay lần đầu"
        "repeatLimitReached" -> "đã hoàn thành bài này từ 3 lần trở lên hôm nay"
        "dailyCapReached" -> "đã đạt trần 60 phút hôm nay"
        "wallet_error" -> "lỗi cộng phút vào ví"
        else -> "không đủ điều kiện cộng phút"
    }

    private fun truncateToMax(text: String): String {
        if (text.length <= MAX_MESSAGE_LENGTH) return text
        return text.substring(0, MAX_MESSAGE_LENGTH - 3) + "..."
    }
}

data class DailySummarySchedulePlan(
    val isOverdueNow: Boolean,
    val overdueGuardDay: String?,
    val nextTriggerAtMs: Long,
    val nextGuardDay: String,
    val delayMs: Long,
)

/**
 * Tính lịch gửi tóm tắt cuối ngày lúc 21:00 giờ địa phương và ngày logic mục tiêu
 * (kể cả trường hợp bị gửi trễ sau mốc reset 05:00 sáng hôm sau hoặc máy tắt qua 21:00).
 */
object DailySummarySchedulePolicy {
    const val SUMMARY_HOUR_LOCAL = 21

    fun computeNextTriggerDelayMs(
        nowWallMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): Long {
        val (nextTriggerAtMs, _) = computeNextTriggerAt(nowWallMillis, zoneId)
        return (nextTriggerAtMs - nowWallMillis).coerceAtLeast(1_000L)
    }

    fun computeNextTriggerAt(
        nowWallMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): Pair<Long, String> {
        val nowZoned = Instant.ofEpochMilli(nowWallMillis).atZone(zoneId)
        val today21 = nowZoned.toLocalDate()
            .atTime(SUMMARY_HOUR_LOCAL, 0, 0)
            .atZone(zoneId)
        val nextRun = if (nowZoned.isBefore(today21)) {
            today21
        } else {
            today21.plusDays(1)
        }
        return nextRun.toInstant().toEpochMilli() to nextRun.toLocalDate().toString()
    }

    /**
     * Lập kế hoạch cho lần đặt lịch tóm tắt 21:00:
     * - Lần đầu bật (`scheduledAtMs <= 0L`): không gửi bù, hẹn 21:00 kế tiếp.
     * - Nếu mốc đã hẹn bị quá hạn (`nowWallMillis >= scheduledAtMs`) và chưa có `daily_<ngày>`:
     *   báo `isOverdueNow = true` với `overdueGuardDay = scheduledGuardDay` để chạy ngay lập tức,
     *   đồng thời trả mốc 21:00 kế tiếp.
     */
    fun planSchedule(
        nowWallMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
        scheduledAtMs: Long,
        scheduledGuardDay: String,
        hasSummaryForScheduledDay: Boolean,
    ): DailySummarySchedulePlan {
        val (nextTriggerAtMs, nextGuardDay) = computeNextTriggerAt(nowWallMillis, zoneId)
        val delayMs = (nextTriggerAtMs - nowWallMillis).coerceAtLeast(1_000L)
        val overdue = scheduledAtMs > 0L &&
            scheduledGuardDay.isNotBlank() &&
            nowWallMillis >= scheduledAtMs &&
            !hasSummaryForScheduledDay
        return DailySummarySchedulePlan(
            isOverdueNow = overdue,
            overdueGuardDay = if (overdue) scheduledGuardDay else null,
            nextTriggerAtMs = nextTriggerAtMs,
            nextGuardDay = nextGuardDay,
            delayMs = delayMs,
        )
    }

    /**
     * Xác định ngày logic cần tổng kết khi worker chạy ở thời điểm [nowWallMillis]:
     * - Từ 21:00 đến 04:59 sáng hôm sau: tổng kết `guardDayFor(now)` (ngày hôm đó).
     * - Từ 05:00 đến 20:59 (chạy trễ sau khi reset 05:00): tổng kết ngày logic liền trước.
     */
    fun targetGuardDayForSummary(
        nowWallMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): String {
        val zoned = Instant.ofEpochMilli(nowWallMillis).atZone(zoneId)
        val currentGuardDate = LocalDate.parse(GuardClockPolicy.guardDayFor(nowWallMillis, zoneId))
        val target = if (zoned.hour >= SUMMARY_HOUR_LOCAL || zoned.hour < GuardClockPolicy.RESET_HOUR_LOCAL) {
            currentGuardDate
        } else {
            currentGuardDate.minusDays(1)
        }
        return target.toString()
    }
}
