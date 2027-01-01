package com.trungtn87.beartime.parent

import java.security.SecureRandom
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class InMemoryPinBackend : ParentPinStorageBackend {
    var record: StoredPinRecord = StoredPinRecord()
    var writeCount: Int = 0

    override fun read(): StoredPinRecord = record

    override fun writeAtomic(record: StoredPinRecord) {
        this.record = record
        writeCount += 1
    }
}

class PinLockoutPolicyAndStoreTest {
    @Test
    fun pinFormatAcceptsOnlyFourToSixDigits() {
        assertFalse(PinLockoutPolicy.isValidPinFormat(null))
        assertFalse(PinLockoutPolicy.isValidPinFormat(""))
        assertFalse(PinLockoutPolicy.isValidPinFormat("123"))
        assertFalse(PinLockoutPolicy.isValidPinFormat("1234567"))
        assertFalse(PinLockoutPolicy.isValidPinFormat("12a4"))
        assertFalse(PinLockoutPolicy.isValidPinFormat(" 1234"))
        assertTrue(PinLockoutPolicy.isValidPinFormat("1234"))
        assertTrue(PinLockoutPolicy.isValidPinFormat("12345"))
        assertTrue(PinLockoutPolicy.isValidPinFormat("009988"))
    }

    @Test
    fun lockoutAfterFiveConsecutiveFailuresPersistsAcrossRestartAndIgnoresWallClock() {
        val backend = InMemoryPinBackend()
        var elapsedMs = 10_000L
        var bootCount = 3

        fun createStore() = ParentPinStore(
            backend = backend,
            elapsedRealtimeProvider = { elapsedMs },
            bootCountProvider = { bootCount },
            secureRandom = SecureRandom(),
        )

        val store1 = createStore()
        assertFalse(store1.getPinStatus().isSet)
        assertEquals(5, store1.getPinStatus().attemptsLeft)

        val setResult = store1.setPin("2468")
        assertTrue(setResult.ok)
        assertTrue(store1.getPinStatus().isSet)

        // setPin không được phép chạy lại khi đã có PIN.
        val setAgain = store1.setPin("1357")
        assertFalse(setAgain.ok)
        assertEquals("PIN_ALREADY_SET", setAgain.errorCode)

        // Đảm bảo không lưu PIN dạng rõ trong backend.
        assertNotNull(backend.record.saltBase64)
        assertNotNull(backend.record.hashBase64)
        assertFalse(backend.record.hashBase64!!.contains("2468"))
        assertFalse(backend.record.saltBase64!!.contains("2468"))

        // Sai 3 lần rồi đóng/mở lại app -> vẫn còn 2 lần thử.
        repeat(3) {
            val res = store1.verifyPin("0000")
            assertFalse(res.verified)
            assertEquals(0L, res.status.lockedRemainingMs)
        }
        val store2 = createStore()
        assertEquals(2, store2.getPinStatus().attemptsLeft)

        // Sai lần 4 -> còn 1 lần thử.
        val fail4 = store2.verifyPin("9999")
        assertFalse(fail4.verified)
        assertEquals(1, fail4.status.attemptsLeft)
        assertEquals(0L, fail4.status.lockedRemainingMs)

        // Sai lần 5 -> khóa 120 giây.
        val fail5 = store2.verifyPin("8888")
        assertFalse(fail5.verified)
        assertEquals(0, fail5.status.attemptsLeft)
        assertEquals(120_000L, fail5.status.lockedRemainingMs)

        // Mở lại app ngay sau đó, ngay cả nếu đồng hồ hệ thống bị chỉnh tới (elapsedMs chỉ tăng 30s) -> vẫn khóa 90s.
        elapsedMs += 30_000L
        val store3 = createStore()
        val duringLock = store3.getPinStatus()
        assertEquals(90_000L, duringLock.lockedRemainingMs)
        assertEquals(0, duringLock.attemptsLeft)

        // Nhập đúng PIN khi đang khóa cũng phải bị từ chối.
        val verifyWhileLocked = store3.verifyPin("2468")
        assertFalse(verifyWhileLocked.verified)
        assertEquals(90_000L, verifyWhileLocked.status.lockedRemainingMs)

        // Hết 120 giây -> mở khóa và đếm lại từ 0 (5 lần thử).
        elapsedMs += 90_000L
        val afterExpiry = store3.getPinStatus()
        assertEquals(0L, afterExpiry.lockedRemainingMs)
        assertEquals(5, afterExpiry.attemptsLeft)

        // Sai 2 lần rồi nhập đúng -> reset số lần sai về 0 (5 lần thử).
        assertFalse(store3.verifyPin("1111").verified)
        assertFalse(store3.verifyPin("2222").verified)
        assertEquals(3, store3.getPinStatus().attemptsLeft)

        val ok = store3.verifyPin("2468")
        assertTrue(ok.verified)
        assertEquals(5, ok.status.attemptsLeft)
        assertEquals(0L, ok.status.lockedRemainingMs)
    }

    @Test
    fun rebootDuringLockoutRestartsFull120SecondsUsingBootCount() {
        val backend = InMemoryPinBackend()
        var elapsedMs = 500_000L
        var bootCount = 7

        fun createStore() = ParentPinStore(
            backend = backend,
            elapsedRealtimeProvider = { elapsedMs },
            bootCountProvider = { bootCount },
        )

        val store = createStore()
        assertTrue(store.setPin("123456").ok)

        // Sai 5 lần -> khóa tới elapsed = 620_000.
        repeat(5) { store.verifyPin("000000") }
        assertEquals(120_000L, store.getPinStatus().lockedRemainingMs)

        // Khởi động lại máy: BOOT_COUNT tăng 7 -> 8, elapsedRealtime về nhỏ (hoặc thậm chí lớn hơn cũ).
        bootCount = 8
        elapsedMs = 5_000L
        val afterRebootStore = createStore()
        val statusAfterReboot = afterRebootStore.getPinStatus()
        assertEquals(120_000L, statusAfterReboot.lockedRemainingMs)
        assertEquals(0, statusAfterReboot.attemptsLeft)

        // Trôi 60 giây trong lần khởi động mới -> còn 60 giây.
        elapsedMs += 60_000L
        assertEquals(60_000L, afterRebootStore.getPinStatus().lockedRemainingMs)

        // Khởi động lại thêm lần nữa khi vẫn đang khóa, kể cả elapsed lớn -> tính lại đủ 120 giây.
        bootCount = 9
        elapsedMs = 900_000L
        assertEquals(120_000L, createStore().getPinStatus().lockedRemainingMs)

        // Trôi đủ 120 giây -> hết khóa và có lại 5 lần thử.
        elapsedMs += 120_000L
        val unlocked = createStore().getPinStatus()
        assertEquals(0L, unlocked.lockedRemainingMs)
        assertEquals(5, unlocked.attemptsLeft)
    }

    @Test
    fun changePinValidatesOldPinCountsFailuresAndRotatesSalt() {
        val backend = InMemoryPinBackend()
        var elapsedMs = 1_000L
        val store = ParentPinStore(
            backend = backend,
            elapsedRealtimeProvider = { elapsedMs },
            bootCountProvider = { 1 },
        )

        assertTrue(store.setPin("1111").ok)
        val initialSalt = backend.record.saltBase64
        val initialHash = backend.record.hashBase64

        // Sai PIN cũ 5 lần trong changePin cũng khóa 120 giây.
        repeat(4) {
            val res = store.changePin("9999", "2222")
            assertFalse(res.changed)
            assertEquals(4 - it, res.status.attemptsLeft)
        }
        val lockedRes = store.changePin("9999", "2222")
        assertFalse(lockedRes.changed)
        assertEquals(120_000L, lockedRes.status.lockedRemainingMs)
        assertEquals(0, lockedRes.status.attemptsLeft)

        // Hết khóa -> đổi PIN thành công với salt mới và hash mới.
        elapsedMs += 120_000L
        val changed = store.changePin("1111", "222233")
        assertTrue(changed.changed)
        assertEquals(5, changed.status.attemptsLeft)
        assertNotEquals(initialSalt, backend.record.saltBase64)
        assertNotEquals(initialHash, backend.record.hashBase64)

        assertFalse(store.verifyPin("1111").verified)
        assertTrue(store.verifyPin("222233").verified)
    }
}
