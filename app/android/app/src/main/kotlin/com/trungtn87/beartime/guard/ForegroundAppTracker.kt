package com.trungtn87.beartime.guard

data class UsageEventRecord(
    val packageName: String,
    val className: String?,
    val eventType: Int,
    val timestampMillis: Long,
)

data class ForegroundApp(
    val packageName: String,
    val className: String?,
)

/**
 * Xác định ứng dụng đang mở từ danh sách sự kiện `UsageEvents`.
 * Khi không có sự kiện mới (ví dụ bé xem video dài), giữ nguyên ứng dụng đã biết trước đó.
 */
object ForegroundAppTracker {
    /** Trùng giá trị `UsageEvents.Event.ACTIVITY_RESUMED` (1). */
    const val EVENT_ACTIVITY_RESUMED = 1

    fun resolveForegroundApp(
        events: List<UsageEventRecord>,
        previous: ForegroundApp?,
    ): ForegroundApp? {
        var best: UsageEventRecord? = null
        for (event in events) {
            if (event.eventType != EVENT_ACTIVITY_RESUMED) continue
            if (event.packageName.isBlank()) continue
            val currentBest = best
            if (currentBest == null || event.timestampMillis >= currentBest.timestampMillis) {
                best = event
            }
        }
        return if (best != null) {
            ForegroundApp(packageName = best.packageName, className = best.className)
        } else {
            previous
        }
    }
}
