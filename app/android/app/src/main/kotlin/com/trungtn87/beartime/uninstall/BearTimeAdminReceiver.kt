package com.trungtn87.beartime.uninstall

import android.app.admin.DeviceAdminReceiver
import android.content.Context
import android.content.Intent

class BearTimeAdminReceiver : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) {
        UninstallGuard.onAdminEnabled(context)
    }

    override fun onDisableRequested(context: Context, intent: Intent): CharSequence? =
        if (UninstallGuard.onDisableRequested(context)) {
            "Cần mã PIN của phụ huynh để tắt bảo vệ BearTime. Phụ huynh đã được báo."
        } else {
            null
        }

    override fun onDisabled(context: Context, intent: Intent) {
        UninstallGuard.onAdminDisabled(context)
    }
}
