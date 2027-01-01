package com.trungtn87.beartime.guard

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeParseException

data class DailyWalletTotals(
    val guardDay: String,
    val earnedSeconds: Int,
    val usedSeconds: Int,
)

data class GuardWalletSnapshot(
    val state: GuardState,
    val remainderMillis: Long,
    val archivedDay: DailyWalletTotals? = null,
)

/**
 * Luật tính ngày reset lúc 05:00, chống vặn giờ làm tăng ví và trừ giờ giữ phần lẻ mili giây.
 * Thuần Kotlin để kiểm thử độc lập không cần Android framework.
 */
object GuardClockPolicy {
    const val RESET_HOUR_LOCAL = 5

    /**
     * Ngày logic của BearTime: từ 05:00 hôm nay đến 04:59:59 hôm sau thuộc cùng một ngày.
     */
    fun guardDayFor(
        wallTimeMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): String {
        val zoned = Instant.ofEpochMilli(wallTimeMillis).atZone(zoneId)
        val date = if (zoned.hour < RESET_HOUR_LOCAL) {
            zoned.toLocalDate().minusDays(1)
        } else {
            zoned.toLocalDate()
        }
        return date.toString()
    }

    /**
     * Reset lúc 05:00 khi sang ngày mới: đưa ví, phút kiếm và phút dùng về 0, giữ nguyên
     * [GuardState.isForceLocked].
     *
     * - Vặn giờ máy lùi (`currentDay < lastResetDate`): không reset, ví không tăng.
     * - Vặn giờ máy tới (`currentDay > lastResetDate`): reset về 0, ví không tăng.
     */
    fun applyDailyResetIfNeeded(
        snapshot: GuardWalletSnapshot,
        wallTimeMillis: Long,
        zoneId: ZoneId = ZoneId.systemDefault(),
    ): Pair<GuardWalletSnapshot, Boolean> {
        val currentDay = guardDayFor(wallTimeMillis, zoneId)
        val previousDay = snapshot.state.lastResetDate

        if (previousDay.isBlank()) {
            val initialized = snapshot.copy(
                state = snapshot.state.copy(lastResetDate = currentDay),
            )
            return initialized to true
        }

        val lastDate = try {
            LocalDate.parse(previousDay)
        } catch (_: DateTimeParseException) {
            val repaired = snapshot.copy(
                state = snapshot.state.copy(lastResetDate = currentDay),
            )
            return repaired to true
        }

        val nowDate = LocalDate.parse(currentDay)
        if (!nowDate.isAfter(lastDate)) {
            return snapshot to false
        }

        val archived = DailyWalletTotals(
            guardDay = previousDay,
            earnedSeconds = snapshot.state.earnedTodaySeconds,
            usedSeconds = snapshot.state.usedTodaySeconds,
        )
        val resetState = GuardState(
            remainingSeconds = 0,
            earnedTodaySeconds = 0,
            usedTodaySeconds = 0,
            isForceLocked = snapshot.state.isForceLocked,
            lastResetDate = currentDay,
        )
        return GuardWalletSnapshot(
            state = resetState,
            remainderMillis = 0L,
            archivedDay = archived,
        ) to true
    }

    /**
     * Tính khoảng trôi theo đồng hồ đơn điệu (`elapsedRealtime`).
     * Khi khởi động lại máy (`elapsedRealtime` về 0) hoặc chưa có mốc cũ, trả về 0.
     */
    fun computeElapsedDelta(previousElapsedMillis: Long?, nowElapsedMillis: Long): Long {
        if (previousElapsedMillis == null || nowElapsedMillis <= previousElapsedMillis) {
            return 0L
        }
        return nowElapsedMillis - previousElapsedMillis
    }

    /**
     * Trừ giờ theo mili giây, giữ phần lẻ mili giây giữa các nhịp hỏi 1,5 giây.
     * Không bao giờ làm tăng ví.
     */
    fun applyUsageDeduction(
        snapshot: GuardWalletSnapshot,
        deltaElapsedMillis: Long,
    ): Pair<GuardWalletSnapshot, Int> {
        if (deltaElapsedMillis <= 0L ||
            snapshot.state.remainingSeconds <= 0 ||
            snapshot.state.isForceLocked
        ) {
            return snapshot to 0
        }

        val safeRemainder = snapshot.remainderMillis.coerceIn(0L, 999L)
        val totalMillis = safeRemainder + deltaElapsedMillis
        val wholeSeconds = (totalMillis / 1_000L).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val deducted = minOf(wholeSeconds, snapshot.state.remainingSeconds)
        val newRemaining = snapshot.state.remainingSeconds - deducted
        val newUsed = snapshot.state.usedTodaySeconds + deducted
        val newRemainder = if (newRemaining <= 0) 0L else totalMillis % 1_000L

        val updated = GuardWalletSnapshot(
            state = snapshot.state.copy(
                remainingSeconds = newRemaining,
                usedTodaySeconds = newUsed,
            ),
            remainderMillis = newRemainder,
            archivedDay = snapshot.archivedDay,
        )
        return updated to deducted
    }
}
