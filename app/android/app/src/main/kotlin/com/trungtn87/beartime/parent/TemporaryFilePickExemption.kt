package com.trungtn87.beartime.parent

/**
 * Miễn trừ tạm thời trong bộ nhớ cho đúng gói xử lý `ACTION_OPEN_DOCUMENT` khi phụ huynh
 * đang chọn file `.zip` lúc ví bằng 0.
 *
 * - Chỉ giữ trong bộ nhớ (không lưu ra SharedPreferences).
 * - Tự hết hạn sau 3 phút theo `elapsedRealtime`.
 */
class TemporaryFilePickExemption {
    private val lock = Any()
    private var exemptPackage: String? = null
    private var expiresAtElapsedMs: Long = 0L

    fun begin(packageName: String?, nowElapsedMs: Long): Long = synchronized(lock) {
        val sanitized = packageName?.takeIf { it.isNotBlank() && it != "android" }
        exemptPackage = sanitized
        expiresAtElapsedMs = nowElapsedMs + TTL_MS
        expiresAtElapsedMs
    }

    /**
     * Kết thúc miễn trừ tạm và trả về `true` nếu miễn trừ đã quá hạn 3 phút trước lúc gọi.
     */
    fun end(nowElapsedMs: Long): Boolean = synchronized(lock) {
        val expired = expiresAtElapsedMs > 0L && nowElapsedMs >= expiresAtElapsedMs
        exemptPackage = null
        expiresAtElapsedMs = 0L
        expired
    }

    fun clear() = synchronized(lock) {
        exemptPackage = null
        expiresAtElapsedMs = 0L
    }

    fun activePackage(nowElapsedMs: Long): String? = synchronized(lock) {
        if (expiresAtElapsedMs <= 0L) return@synchronized null
        if (nowElapsedMs >= expiresAtElapsedMs) {
            return@synchronized null
        }
        exemptPackage
    }

    fun isActive(nowElapsedMs: Long): Boolean = synchronized(lock) {
        expiresAtElapsedMs > 0L && nowElapsedMs < expiresAtElapsedMs
    }

    fun hasExpired(nowElapsedMs: Long): Boolean = synchronized(lock) {
        expiresAtElapsedMs > 0L && nowElapsedMs >= expiresAtElapsedMs
    }

    fun remainingMs(nowElapsedMs: Long): Long = synchronized(lock) {
        if (expiresAtElapsedMs <= 0L) return@synchronized 0L
        (expiresAtElapsedMs - nowElapsedMs).coerceAtLeast(0L)
    }

    companion object {
        const val TTL_MS = 180_000L
        val shared = TemporaryFilePickExemption()
    }
}
