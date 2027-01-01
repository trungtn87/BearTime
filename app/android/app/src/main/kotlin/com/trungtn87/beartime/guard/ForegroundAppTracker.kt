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

data class UsageQueryWindow(
    val beginTimeMillis: Long,
    val endTimeMillis: Long,
)

/**
 * Xác định ứng dụng đang mở và tính khoảng thời gian truy vấn `UsageEvents`.
 *
 * - Lần hỏi đầu tiên (hoặc sau khi service khởi động lại / đồng hồ lùi) nhìn lại 24 giờ để vẫn
 *   tìm thấy ứng dụng đang mở dù bé đã xem video dài trước đó.
 * - Các lần hỏi tiếp theo chỉ hỏi khoảng ngắn (kèm phần gối 2 giây).
 * - Khi không có sự kiện mới, giữ nguyên ứng dụng đã biết trước đó.
 */
object ForegroundAppTracker {
    /** Trùng giá trị `UsageEvents.Event.ACTIVITY_RESUMED` (1). */
    const val EVENT_ACTIVITY_RESUMED = 1

    const val INITIAL_LOOKBACK_MS = 24L * 60L * 60L * 1_000L
    const val INCREMENTAL_OVERLAP_MS = 2_000L

    fun computeQueryWindow(
        nowWallMillis: Long,
        lastQueryWallMillis: Long,
        initialLookbackMillis: Long = INITIAL_LOOKBACK_MS,
        incrementalOverlapMillis: Long = INCREMENTAL_OVERLAP_MS,
    ): UsageQueryWindow {
        val safeNow = nowWallMillis.coerceAtLeast(0L)
        val begin = if (lastQueryWallMillis <= 0L || lastQueryWallMillis > safeNow) {
            (safeNow - initialLookbackMillis).coerceAtLeast(0L)
        } else {
            (lastQueryWallMillis - incrementalOverlapMillis).coerceAtLeast(0L)
        }
        return UsageQueryWindow(beginTimeMillis = begin, endTimeMillis = safeNow)
    }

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
