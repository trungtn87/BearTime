package com.trungtn87.beartime.guard

import android.app.Service
import android.content.Intent
import android.os.IBinder

/**
 * Dịch vụ nền trừ giờ khi bé dùng ứng dụng bị giám sát.
 *
 * TODO(Phase 2): startForeground kiểu specialUse, hỏi UsageStatsManager.queryEvents mỗi 1,5 giây
 * khi màn hình bật, trừ giờ theo SystemClock.elapsedRealtime. Chưa khai báo trong manifest.
 */
class TimeGuardService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null
}
