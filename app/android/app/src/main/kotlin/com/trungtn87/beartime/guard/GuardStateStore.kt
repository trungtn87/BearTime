package com.trungtn87.beartime.guard

import android.content.Context

data class GuardState(
    val remainingSeconds: Int,
    val earnedTodaySeconds: Int,
    val usedTodaySeconds: Int,
    val isForceLocked: Boolean,
) {
    /** Tên khóa phải khớp với `GuardState.fromMap` bên Dart. */
    fun toMap(): Map<String, Any> = mapOf(
        "remainingSeconds" to remainingSeconds,
        "earnedTodaySeconds" to earnedTodaySeconds,
        "usedTodaySeconds" to usedTodaySeconds,
        "isForceLocked" to isForceLocked,
    )
}

/**
 * Nơi duy nhất giữ ví phút.
 *
 * TODO(Phase 2): ghi nguyên tử, monitoredPackages, lastResetDate và reset lúc 05:00.
 */
class GuardStateStore(context: Context) {
    private val prefs = context.getSharedPreferences("guard_state", Context.MODE_PRIVATE)

    fun load() = GuardState(
        remainingSeconds = prefs.getInt("remainingSeconds", 0),
        earnedTodaySeconds = prefs.getInt("earnedTodaySeconds", 0),
        usedTodaySeconds = prefs.getInt("usedTodaySeconds", 0),
        isForceLocked = prefs.getBoolean("isForceLocked", false),
    )
}
