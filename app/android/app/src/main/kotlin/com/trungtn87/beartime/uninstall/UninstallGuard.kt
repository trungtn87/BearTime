package com.trungtn87.beartime.uninstall

import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import com.trungtn87.beartime.guard.ExemptPackagesPolicy
import com.trungtn87.beartime.telegram.SecurityAlerts
import com.trungtn87.beartime.telegram.SecurityEvent

/**
 * Khóa gỡ cài đặt: quyền quản trị thiết bị khiến Android từ chối gỡ app, còn
 * [UninstallGateActivity] hỏi mã PIN trước màn hình tắt quyền đó.
 *
 * Dùng Activity chứ không dùng cửa sổ phủ, vì hệ thống có thể ẩn cửa sổ phủ trên các màn hình Cài đặt nhạy cảm.
 */
object UninstallGuard {
    private const val PREFS_NAME = "uninstall_guard"
    private const val KEY_WANTED = "wanted"

    private val FAST_POLL_PACKAGES = ExemptPackagesPolicy.PERMISSION_CONTROLLER_PACKAGES +
        ExemptPackagesPolicy.SYSTEM_SETTINGS_FALLBACK

    @Volatile
    private var allowedUntilElapsedMs = 0L

    @Volatile
    private var pending = false

    @Volatile
    private var lastAttemptAlertElapsedMs: Long? = null

    /** `TimeGuardService` gắn vào để kiểm tra ngay thay vì chờ nhịp kế tiếp. */
    @Volatile
    var onGateRequested: (() -> Unit)? = null

    fun component(context: Context) = ComponentName(context, BearTimeAdminReceiver::class.java)

    private fun dpm(context: Context) =
        context.getSystemService(Context.DEVICE_POLICY_SERVICE) as? DevicePolicyManager

    fun isAdminActive(context: Context): Boolean =
        dpm(context)?.isAdminActive(component(context)) == true

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun isWanted(context: Context): Boolean = prefs(context).getBoolean(KEY_WANTED, false)

    private fun setWanted(context: Context, wanted: Boolean) {
        prefs(context).edit().putBoolean(KEY_WANTED, wanted).commit()
    }

    fun isAllowedNow(): Boolean =
        UninstallGuardPolicy.isAllowed(allowedUntilElapsedMs, SystemClock.elapsedRealtime())

    fun allowTemporarily() {
        pending = false
        allowedUntilElapsedMs = SystemClock.elapsedRealtime() + UninstallGuardPolicy.ALLOWANCE_MS
    }

    fun dismissGate() {
        pending = false
    }

    fun shouldGate(context: Context, foregroundPackage: String?, foregroundClass: String?): Boolean {
        if (!isWanted(context)) return false
        return UninstallGuardPolicy.shouldGate(
            snapshot = UninstallGuardPolicy.Snapshot(
                wanted = true,
                adminActive = isAdminActive(context),
                pending = pending,
                allowedUntilElapsedMs = allowedUntilElapsedMs,
            ),
            foregroundPackage = foregroundPackage,
            foregroundClass = foregroundClass,
            ownPackage = context.packageName,
            nowElapsedMs = SystemClock.elapsedRealtime(),
        )
    }

    fun needsFastPolling(context: Context, foregroundPackage: String?): Boolean =
        UninstallGuardPolicy.needsFastPolling(
            isWanted(context),
            foregroundPackage,
            FAST_POLL_PACKAGES,
        )

    fun showGate(context: Context) {
        reportAttempt(context)
        try {
            context.startActivity(
                Intent(context, UninstallGateActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (_: RuntimeException) {
            // Nhịp kiểm tra kế tiếp sẽ thử lại.
        }
    }

    fun enableIntent(context: Context): Intent =
        Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
            .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, component(context))
            .putExtra(
                DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "Bật để bé không tự gỡ được BearTime khi chưa có mã PIN của bạn.",
            )

    /** Chỉ gọi khi phụ huynh đã mở khóa bằng mã PIN. */
    fun disableByParent(context: Context) {
        allowTemporarily()
        setWanted(context, false)
        dpm(context)?.removeActiveAdmin(component(context))
    }

    internal fun onAdminEnabled(context: Context) {
        allowedUntilElapsedMs = 0L
        pending = false
        setWanted(context, true)
    }

    /** Có người bấm tắt quyền quản trị. Trả `true` nếu chưa được phép (chưa nhập mã PIN). */
    internal fun onDisableRequested(context: Context): Boolean {
        if (!isWanted(context) || isAllowedNow()) return false
        pending = true
        reportAttempt(context)
        try {
            // Cài đặt tạm chặn app khác mở màn hình đè lên lúc này, nên khóa màn hình trước;
            // màn hình nhập PIN sẽ hiện khi máy được mở lại.
            dpm(context)?.lockNow()
        } catch (_: SecurityException) {
            // Thiếu quyền khóa: vẫn còn màn hình nhập PIN.
        }
        onGateRequested?.invoke()
        return true
    }

    internal fun onAdminDisabled(context: Context) {
        if (!isWanted(context)) return
        if (isAllowedNow()) {
            setWanted(context, false)
            return
        }
        pending = true
        SecurityAlerts.report(context, SecurityEvent.UninstallGuardRemoved)
        onGateRequested?.invoke()
    }

    private fun reportAttempt(context: Context) {
        val now = SystemClock.elapsedRealtime()
        val last = lastAttemptAlertElapsedMs
        if (last != null && now - last < UninstallGuardPolicy.ATTEMPT_ALERT_INTERVAL_MS) return
        lastAttemptAlertElapsedMs = now
        SecurityAlerts.report(context, SecurityEvent.UninstallAttempt)
    }
}
