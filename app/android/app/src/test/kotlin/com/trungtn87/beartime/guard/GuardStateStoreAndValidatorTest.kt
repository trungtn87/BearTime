package com.trungtn87.beartime.guard

import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

private class InMemoryGuardBackend(
    initial: GuardWalletSnapshot = GuardWalletSnapshot(
        state = GuardState(0, 0, 0, false, ""),
        remainderMillis = 0L,
    ),
) : GuardStorageBackend {
    private var snapshot = initial
    var writeCount = 0

    override fun read(): GuardWalletSnapshot = snapshot

    override fun writeAtomic(snapshot: GuardWalletSnapshot) {
        this.snapshot = snapshot
        writeCount += 1
    }
}

class GuardStateStoreAndValidatorTest {
    private val zone = ZoneId.of("Asia/Ho_Chi_Minh")

    private fun wallMillis(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        LocalDateTime.of(year, month, day, hour, minute)
            .atZone(zone)
            .toInstant()
            .toEpochMilli()

    @Test
    fun storeNotifiesListenersAndPersistsAtomically() {
        val backend = InMemoryGuardBackend()
        val store = GuardStateStore(backend) { zone }
        val observed = mutableListOf<GuardState>()
        store.addListener { observed.add(it) }

        val t0 = wallMillis(2026, 12, 31, 10, 0)
        store.addRewardSeconds(120, nowWallMillis = t0)
        store.deductElapsedMillis(1_500L, nowWallMillis = t0 + 1_500L)
        store.deductElapsedMillis(1_500L, nowWallMillis = t0 + 3_000L)
        store.setForceLocked(true, nowWallMillis = t0 + 4_000L)

        val current = store.load(nowWallMillis = t0 + 5_000L)
        assertEquals(117, current.remainingSeconds)
        assertEquals(120, current.earnedTodaySeconds)
        assertEquals(3, current.usedTodaySeconds)
        assertTrue(current.isForceLocked)
        assertEquals("2026-12-31", current.lastResetDate)
        assertEquals(4, observed.size)
        assertTrue(backend.writeCount >= 4)
    }

    @Test
    fun storeConcurrentUpdatesAreSynchronizedAndLossless() {
        val backend = InMemoryGuardBackend()
        val store = GuardStateStore(backend) { zone }
        val t0 = wallMillis(2026, 12, 31, 10, 0)
        store.setDebugRemainingSeconds(1_000, nowWallMillis = t0)

        val pool = Executors.newFixedThreadPool(4)
        val latch = CountDownLatch(100)
        repeat(100) {
            pool.execute {
                try {
                    store.deductElapsedMillis(1_000L, nowWallMillis = t0)
                } finally {
                    latch.countDown()
                }
            }
        }
        latch.await()
        pool.shutdown()

        val finalState = store.load(nowWallMillis = t0)
        assertEquals(900, finalState.remainingSeconds)
        assertEquals(100, finalState.usedTodaySeconds)
    }

    @Test
    fun validatorChecksInputsAndBlocksDebugCommandInRelease() {
        assertEquals(
            ValidationResult.Ok(120),
            GuardMethodValidator.validateAddRewardSeconds(120),
        )
        assertTrue(GuardMethodValidator.validateAddRewardSeconds(0) is ValidationResult.Err)
        assertTrue(GuardMethodValidator.validateAddRewardSeconds(-5) is ValidationResult.Err)
        assertTrue(GuardMethodValidator.validateAddRewardSeconds("120") is ValidationResult.Err)

        assertEquals(
            ValidationResult.Ok(true),
            GuardMethodValidator.validateSetForceLocked(true),
        )
        assertTrue(GuardMethodValidator.validateSetForceLocked(null) is ValidationResult.Err)

        val releaseCheck = GuardMethodValidator.validateSetDebugRemainingSeconds(
            raw = 120,
            isDebugBuild = false,
        )
        assertTrue(releaseCheck is ValidationResult.Err)
        assertEquals("FORBIDDEN", (releaseCheck as ValidationResult.Err).code)

        assertEquals(
            ValidationResult.Ok(120),
            GuardMethodValidator.validateSetDebugRemainingSeconds(
                raw = 120,
                isDebugBuild = true,
            ),
        )
        assertTrue(
            GuardMethodValidator.validateSetDebugRemainingSeconds(-1, isDebugBuild = true)
                is ValidationResult.Err,
        )

        assertEquals(
            ValidationResult.Ok("usageStats"),
            GuardMethodValidator.validatePermissionName("usageStats"),
        )
        assertTrue(
            GuardMethodValidator.validatePermissionName("unknownPermission")
                is ValidationResult.Err,
        )
    }
}
