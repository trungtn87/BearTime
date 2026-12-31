package com.trungtn87.beartime.guard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ForegroundAppTrackerTest {
    @Test
    fun keepsPreviousForegroundAppWhenNoNewEventsArrive() {
        val previous = ForegroundApp("com.google.android.youtube", "PlayerActivity")

        val resolved = ForegroundAppTracker.resolveForegroundApp(
            events = emptyList(),
            previous = previous,
        )

        assertEquals(previous, resolved)
    }

    @Test
    fun picksLatestActivityResumedEventAndIgnoresOtherEventTypes() {
        val events = listOf(
            UsageEventRecord(
                packageName = "com.vendor.launcher",
                className = "Launcher",
                eventType = ForegroundAppTracker.EVENT_ACTIVITY_RESUMED,
                timestampMillis = 1_000L,
            ),
            UsageEventRecord(
                packageName = "com.google.android.youtube",
                className = "WatchActivity",
                eventType = ForegroundAppTracker.EVENT_ACTIVITY_RESUMED,
                timestampMillis = 2_000L,
            ),
            UsageEventRecord(
                packageName = "com.google.android.youtube",
                className = "WatchActivity",
                eventType = 2, // ACTIVITY_PAUSED
                timestampMillis = 3_000L,
            ),
        )

        val resolved = ForegroundAppTracker.resolveForegroundApp(events, previous = null)
        assertEquals(
            ForegroundApp("com.google.android.youtube", "WatchActivity"),
            resolved,
        )
    }

    @Test
    fun returnsNullWhenPreviousIsNullAndNoResumedEventExists() {
        val resolved = ForegroundAppTracker.resolveForegroundApp(emptyList(), previous = null)
        assertNull(resolved)
    }
}
