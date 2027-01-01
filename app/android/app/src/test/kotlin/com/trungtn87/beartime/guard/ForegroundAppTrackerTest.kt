package com.trungtn87.beartime.guard

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ForegroundAppTrackerTest {
    @Test
    fun firstQueryLooksBack24HoursToCatchLongRunningAppsAfterRestart() {
        val now = 200_000_000L
        val window = ForegroundAppTracker.computeQueryWindow(
            nowWallMillis = now,
            lastQueryWallMillis = 0L,
        )

        assertEquals(now - ForegroundAppTracker.INITIAL_LOOKBACK_MS, window.beginTimeMillis)
        assertEquals(now, window.endTimeMillis)
        assertEquals(24L * 60L * 60L * 1_000L, window.endTimeMillis - window.beginTimeMillis)
    }

    @Test
    fun subsequentQueriesUseShortIncrementalWindowWithOverlap() {
        val lastQuery = 200_000_000L
        val now = lastQuery + 1_500L
        val window = ForegroundAppTracker.computeQueryWindow(
            nowWallMillis = now,
            lastQueryWallMillis = lastQuery,
        )

        assertEquals(lastQuery - ForegroundAppTracker.INCREMENTAL_OVERLAP_MS, window.beginTimeMillis)
        assertEquals(now, window.endTimeMillis)
    }

    @Test
    fun clockRollbackFallsBackToInitial24HourLookbackAndClampsAtZero() {
        val now = 100_000_000L
        val window = ForegroundAppTracker.computeQueryWindow(
            nowWallMillis = now,
            lastQueryWallMillis = now + 60_000L,
        )
        assertEquals(now - ForegroundAppTracker.INITIAL_LOOKBACK_MS, window.beginTimeMillis)
        assertEquals(now, window.endTimeMillis)

        val clamped = ForegroundAppTracker.computeQueryWindow(
            nowWallMillis = 5_000L,
            lastQueryWallMillis = 0L,
        )
        assertEquals(0L, clamped.beginTimeMillis)
        assertEquals(5_000L, clamped.endTimeMillis)
    }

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
