package com.trungtn87.beartime.guard

import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardClockPolicyTest {
    private val zone = ZoneId.of("Asia/Ho_Chi_Minh")

    private fun wallMillis(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        LocalDateTime.of(year, month, day, hour, minute)
            .atZone(zone)
            .toInstant()
            .toEpochMilli()

    @Test
    fun guardDaySwitchesExactlyAt0500() {
        val beforeFive = wallMillis(2026, 12, 31, 4, 59)
        val atFive = wallMillis(2026, 12, 31, 5, 0)

        assertEquals("2026-12-30", GuardClockPolicy.guardDayFor(beforeFive, zone))
        assertEquals("2026-12-31", GuardClockPolicy.guardDayFor(atFive, zone))
    }

    @Test
    fun resetAt0500ZeroesWalletAndDailyCountersButKeepsForceLock() {
        val initial = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 900,
                earnedTodaySeconds = 1800,
                usedTodaySeconds = 900,
                isForceLocked = true,
                lastResetDate = "2026-12-30",
            ),
            remainderMillis = 750L,
        )

        val (afterReset, changed) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = initial,
            wallTimeMillis = wallMillis(2026, 12, 31, 5, 0),
            zoneId = zone,
        )

        assertTrue(changed)
        assertEquals(0, afterReset.state.remainingSeconds)
        assertEquals(0, afterReset.state.earnedTodaySeconds)
        assertEquals(0, afterReset.state.usedTodaySeconds)
        assertTrue(afterReset.state.isForceLocked)
        assertEquals("2026-12-31", afterReset.state.lastResetDate)
        assertEquals(0L, afterReset.remainderMillis)
    }

    @Test
    fun sameGuardDayDoesNotResetBeforeNext0500() {
        val initial = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 300,
                earnedTodaySeconds = 600,
                usedTodaySeconds = 300,
                isForceLocked = false,
                lastResetDate = "2026-12-31",
            ),
            remainderMillis = 400L,
        )

        val (result, changed) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = initial,
            wallTimeMillis = wallMillis(2027, 1, 1, 4, 59),
            zoneId = zone,
        )

        assertFalse(changed)
        assertEquals(initial, result)
    }

    @Test
    fun turningClockBackwardNeverResetsOrIncreasesWallet() {
        val initial = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 45,
                earnedTodaySeconds = 1800,
                usedTodaySeconds = 1755,
                isForceLocked = false,
                lastResetDate = "2026-12-31",
            ),
            remainderMillis = 300L,
        )

        val (result, changed) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = initial,
            wallTimeMillis = wallMillis(2026, 12, 29, 10, 0),
            zoneId = zone,
        )

        assertFalse(changed)
        assertEquals(45, result.state.remainingSeconds)
        assertEquals(1800, result.state.earnedTodaySeconds)
        assertEquals("2026-12-31", result.state.lastResetDate)
    }

    @Test
    fun turningClockForwardNeverIncreasesWalletAndBackAfterwardDoesNotReset() {
        val initial = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 120,
                earnedTodaySeconds = 600,
                usedTodaySeconds = 480,
                isForceLocked = false,
                lastResetDate = "2026-12-31",
            ),
            remainderMillis = 200L,
        )

        val (afterForward, changedForward) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = initial,
            wallTimeMillis = wallMillis(2027, 1, 2, 8, 0),
            zoneId = zone,
        )
        assertTrue(changedForward)
        assertEquals(0, afterForward.state.remainingSeconds)
        assertEquals("2027-01-02", afterForward.state.lastResetDate)

        val (afterBack, changedBack) = GuardClockPolicy.applyDailyResetIfNeeded(
            snapshot = afterForward,
            wallTimeMillis = wallMillis(2026, 12, 31, 12, 0),
            zoneId = zone,
        )
        assertFalse(changedBack)
        assertEquals(0, afterBack.state.remainingSeconds)
        assertEquals("2027-01-02", afterBack.state.lastResetDate)
    }

    @Test
    fun deductionKeepsMillisecondRemainderAcross1500MsTicks() {
        var snapshot = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 10,
                earnedTodaySeconds = 10,
                usedTodaySeconds = 0,
                isForceLocked = false,
                lastResetDate = "2026-12-31",
            ),
            remainderMillis = 0L,
        )

        val (afterTick1, deducted1) = GuardClockPolicy.applyUsageDeduction(snapshot, 1_500L)
        assertEquals(1, deducted1)
        assertEquals(9, afterTick1.state.remainingSeconds)
        assertEquals(1, afterTick1.state.usedTodaySeconds)
        assertEquals(500L, afterTick1.remainderMillis)

        snapshot = afterTick1
        val (afterTick2, deducted2) = GuardClockPolicy.applyUsageDeduction(snapshot, 1_500L)
        assertEquals(2, deducted2)
        assertEquals(7, afterTick2.state.remainingSeconds)
        assertEquals(3, afterTick2.state.usedTodaySeconds)
        assertEquals(0L, afterTick2.remainderMillis)
    }

    @Test
    fun deductionClampsAtZeroAndIgnoresNonPositiveDeltaOrReboot() {
        assertEquals(0L, GuardClockPolicy.computeElapsedDelta(null, 50_000L))
        assertEquals(0L, GuardClockPolicy.computeElapsedDelta(50_000L, 1_200L))
        assertEquals(1_500L, GuardClockPolicy.computeElapsedDelta(10_000L, 11_500L))

        val initial = GuardWalletSnapshot(
            state = GuardState(
                remainingSeconds = 1,
                earnedTodaySeconds = 10,
                usedTodaySeconds = 9,
                isForceLocked = false,
                lastResetDate = "2026-12-31",
            ),
            remainderMillis = 600L,
        )

        val (negativeResult, negativeDeducted) =
            GuardClockPolicy.applyUsageDeduction(initial, -5_000L)
        assertEquals(0, negativeDeducted)
        assertEquals(1, negativeResult.state.remainingSeconds)

        val (clamped, deducted) = GuardClockPolicy.applyUsageDeduction(initial, 5_000L)
        assertEquals(1, deducted)
        assertEquals(0, clamped.state.remainingSeconds)
        assertEquals(10, clamped.state.usedTodaySeconds)
        assertEquals(0L, clamped.remainderMillis)
    }
}
