package com.trungtn87.beartime.guard

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Bật lại TimeGuardService sau khi khởi động máy hoặc mở khóa màn hình.
 *
 * Chưa khai báo trong manifest, nên hiện không nhận sự kiện nào.
 */
class BootAndScreenReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // TODO(Phase 2)
    }
}
