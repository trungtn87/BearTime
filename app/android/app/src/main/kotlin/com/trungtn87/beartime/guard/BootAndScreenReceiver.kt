package com.trungtn87.beartime.guard

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.UserManager
import com.trungtn87.beartime.telegram.TelegramStore
import com.trungtn87.beartime.telegram.TelegramWorkScheduler

/**
 * Tự bật lại `TimeGuardService` và đặt lại mốc đếm giờ sau khi khởi động lại máy hoặc cập nhật app.
 *
 * `SCREEN_ON`, `SCREEN_OFF` và `USER_PRESENT` được đăng ký động trong `TimeGuardService` vì
 * Android không gửi `SCREEN_ON`/`SCREEN_OFF` cho receiver khai báo trong manifest.
 */
class BootAndScreenReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_LOCKED_BOOT_COMPLETED &&
            action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }

        val userManager = context.getSystemService(Context.USER_SERVICE) as? UserManager
        if (userManager != null && !userManager.isUserUnlocked) {
            // Chờ BOOT_COMPLETED sau khi người dùng mở khóa để đọc được SharedPreferences.
            return
        }

        if (GuardPermissionsHelper.hasUsageStatsPermission(context) ||
            GuardPermissionsHelper.hasOverlayPermission(context)
        ) {
            TimeGuardService.start(context, resetBaseline = true)
        }

        // Đặt lại lịch tóm tắt cuối ngày 21:00 và tiếp tục hàng đợi Telegram nếu có tin chờ.
        try {
            TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(context)
            val tgStore = TelegramStore.getInstance(context)
            val cfg = tgStore.getConfig()
            if (cfg.isConfigured && cfg.pausedError == null && tgStore.getQueueSnapshot().isNotEmpty()) {
                TelegramWorkScheduler.enqueueQueueDrain(context)
            }
        } catch (_: RuntimeException) {
            // Không để lỗi lịch Telegram ảnh hưởng khởi động dịch vụ đếm giờ.
        }
    }
}
