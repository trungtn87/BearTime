package com.trungtn87.beartime.parent

/**
 * Trạng thái khóa nhập mã PIN lưu bền giữa các lần đóng/mở app.
 */
data class PinLockoutState(
    val failedAttempts: Int = 0,
    val lockedUntilElapsedMs: Long = 0L,
    val lockBootCount: Int = -1,
)

/**
 * Kết quả chuẩn hóa trạng thái khóa tại một thời điểm `elapsedRealtime` và `BOOT_COUNT`.
 */
data class PinLockoutEvaluation(
    val state: PinLockoutState,
    val lockedRemainingMs: Long,
    val attemptsLeft: Int,
    val stateChanged: Boolean,
) {
    val isLocked: Boolean
        get() = lockedRemainingMs > 0L
}

/**
 * Quy tắc định dạng PIN và chống dò mã thuần Kotlin (không dùng đồng hồ tường của máy).
 *
 * - PIN 4–6 chữ số.
 * - Sai 5 lần liên tiếp -> khóa 120 giây theo `elapsedRealtime`, hết khóa đếm lại từ 0.
 * - Nhập đúng -> đặt số lần sai về 0.
 * - Khởi động lại máy khi đang khóa (`BOOT_COUNT` đổi) -> tính lại đủ 120 giây.
 */
object PinLockoutPolicy {
    const val MIN_PIN_LENGTH = 4
    const val MAX_PIN_LENGTH = 6
    const val MAX_FAILED_ATTEMPTS = 5
    const val LOCKOUT_DURATION_MS = 120_000L

    fun isValidPinFormat(pin: String?): Boolean {
        if (pin == null) return false
        if (pin.length !in MIN_PIN_LENGTH..MAX_PIN_LENGTH) return false
        return pin.all { it in '0'..'9' }
    }

    fun evaluate(
        current: PinLockoutState,
        nowElapsedMs: Long,
        currentBootCount: Int,
    ): PinLockoutEvaluation {
        val safeFailed = current.failedAttempts.coerceIn(0, MAX_FAILED_ATTEMPTS)

        if (current.lockedUntilElapsedMs > 0L) {
            if (current.lockBootCount != currentBootCount) {
                val restarted = PinLockoutState(
                    failedAttempts = 0,
                    lockedUntilElapsedMs = nowElapsedMs + LOCKOUT_DURATION_MS,
                    lockBootCount = currentBootCount,
                )
                return PinLockoutEvaluation(
                    state = restarted,
                    lockedRemainingMs = LOCKOUT_DURATION_MS,
                    attemptsLeft = 0,
                    stateChanged = true,
                )
            }

            val rawRemaining = current.lockedUntilElapsedMs - nowElapsedMs
            if (rawRemaining <= 0L) {
                val cleared = PinLockoutState(
                    failedAttempts = 0,
                    lockedUntilElapsedMs = 0L,
                    lockBootCount = -1,
                )
                return PinLockoutEvaluation(
                    state = cleared,
                    lockedRemainingMs = 0L,
                    attemptsLeft = MAX_FAILED_ATTEMPTS,
                    stateChanged = true,
                )
            }

            if (rawRemaining > LOCKOUT_DURATION_MS) {
                val clamped = PinLockoutState(
                    failedAttempts = 0,
                    lockedUntilElapsedMs = nowElapsedMs + LOCKOUT_DURATION_MS,
                    lockBootCount = currentBootCount,
                )
                return PinLockoutEvaluation(
                    state = clamped,
                    lockedRemainingMs = LOCKOUT_DURATION_MS,
                    attemptsLeft = 0,
                    stateChanged = true,
                )
            }

            val normalized = if (safeFailed != 0) {
                current.copy(failedAttempts = 0)
            } else {
                current
            }
            return PinLockoutEvaluation(
                state = normalized,
                lockedRemainingMs = rawRemaining,
                attemptsLeft = 0,
                stateChanged = normalized != current,
            )
        }

        val normalized = if (safeFailed != current.failedAttempts || current.lockBootCount != -1) {
            PinLockoutState(
                failedAttempts = safeFailed,
                lockedUntilElapsedMs = 0L,
                lockBootCount = -1,
            )
        } else {
            current
        }
        return PinLockoutEvaluation(
            state = normalized,
            lockedRemainingMs = 0L,
            attemptsLeft = (MAX_FAILED_ATTEMPTS - normalized.failedAttempts).coerceAtLeast(0),
            stateChanged = normalized != current,
        )
    }

    fun recordFailure(
        current: PinLockoutState,
        nowElapsedMs: Long,
        currentBootCount: Int,
    ): PinLockoutEvaluation {
        val evaluated = evaluate(current, nowElapsedMs, currentBootCount)
        if (evaluated.isLocked) {
            return evaluated
        }

        val nextFailed = evaluated.state.failedAttempts + 1
        return if (nextFailed >= MAX_FAILED_ATTEMPTS) {
            val locked = PinLockoutState(
                failedAttempts = 0,
                lockedUntilElapsedMs = nowElapsedMs + LOCKOUT_DURATION_MS,
                lockBootCount = currentBootCount,
            )
            PinLockoutEvaluation(
                state = locked,
                lockedRemainingMs = LOCKOUT_DURATION_MS,
                attemptsLeft = 0,
                stateChanged = true,
            )
        } else {
            val next = PinLockoutState(
                failedAttempts = nextFailed,
                lockedUntilElapsedMs = 0L,
                lockBootCount = -1,
            )
            PinLockoutEvaluation(
                state = next,
                lockedRemainingMs = 0L,
                attemptsLeft = MAX_FAILED_ATTEMPTS - nextFailed,
                stateChanged = true,
            )
        }
    }

    fun recordSuccess(): PinLockoutEvaluation {
        return PinLockoutEvaluation(
            state = PinLockoutState(
                failedAttempts = 0,
                lockedUntilElapsedMs = 0L,
                lockBootCount = -1,
            ),
            lockedRemainingMs = 0L,
            attemptsLeft = MAX_FAILED_ATTEMPTS,
            stateChanged = true,
        )
    }
}
