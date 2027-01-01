package com.trungtn87.beartime.uninstall

/** Quy tắc thuần Kotlin: khi nào phải hỏi mã PIN trước màn hình tắt bảo vệ hoặc gỡ app. */
object UninstallGuardPolicy {
    const val ALLOWANCE_MS = 120_000L
    const val ATTEMPT_ALERT_INTERVAL_MS = 60_000L

    data class Snapshot(
        /** Phụ huynh đã bật bảo vệ và chưa tự tắt bằng mã PIN. */
        val wanted: Boolean,
        /** Quyền quản trị thiết bị đang thực sự bật. */
        val adminActive: Boolean,
        /** Vừa có yêu cầu tắt quyền quản trị mà chưa nhập mã PIN. */
        val pending: Boolean,
        val allowedUntilElapsedMs: Long,
    )

    fun isAllowed(allowedUntilElapsedMs: Long, nowElapsedMs: Long): Boolean =
        allowedUntilElapsedMs - nowElapsedMs in 1L..ALLOWANCE_MS

    fun shouldGate(
        snapshot: Snapshot,
        foregroundPackage: String?,
        foregroundClass: String?,
        ownPackage: String,
        nowElapsedMs: Long,
    ): Boolean {
        if (!snapshot.wanted || isAllowed(snapshot.allowedUntilElapsedMs, nowElapsedMs)) return false
        if (foregroundPackage == ownPackage) return false
        if (snapshot.pending) return true
        val cls = foregroundClass ?: return false
        // Khi quyền quản trị còn bật, Android không cho gỡ app: chỉ cần chặn màn hình tắt quyền.
        // Nếu quyền đã bị tắt trộm thì chặn luôn hộp thoại gỡ cài đặt.
        return if (snapshot.adminActive) {
            cls.contains("DeviceAdminAdd", ignoreCase = true)
        } else {
            cls.contains("Uninstall", ignoreCase = true)
        }
    }

    /** Ở Cài đặt hoặc trình gỡ app thì kiểm tra dày hơn để chặn trước khi kịp bấm nút. */
    fun needsFastPolling(wanted: Boolean, foregroundPackage: String?, settingsFamily: Set<String>): Boolean =
        wanted && foregroundPackage in settingsFamily
}
