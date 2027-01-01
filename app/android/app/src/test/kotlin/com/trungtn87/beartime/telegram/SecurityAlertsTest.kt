package com.trungtn87.beartime.telegram

import com.trungtn87.beartime.parent.ParentPinStorageBackend
import com.trungtn87.beartime.parent.ParentPinStore
import com.trungtn87.beartime.parent.StoredPinRecord
import java.security.SecureRandom
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SecurityAlertsTest {
    private val zone = ZoneId.of("Asia/Ho_Chi_Minh")
    private var nowMs = LocalDateTime.of(2027, 1, 1, 22, 5, 9).atZone(zone).toInstant().toEpochMilli()
    private var elapsedMs = 10_000L

    private val store = TelegramStore(
        object : TelegramStorageBackend {
            private var state = PersistedTelegramData()
            override fun read() = state
            override fun writeAtomic(data: PersistedTelegramData) {
                state = data
            }
        },
    )
    private val pins = ParentPinStore(
        backend = object : ParentPinStorageBackend {
            private var record = StoredPinRecord()
            override fun read() = record
            override fun writeAtomic(record: StoredPinRecord) {
                this.record = record
            }
        },
        elapsedRealtimeProvider = { elapsedMs },
        bootCountProvider = { 1 },
        secureRandom = SecureRandom(),
    ).also { it.setPin("2468") }

    private fun configure() {
        store.saveConfig(botToken = "123456:FAKE_TOKEN_ABCD", chatId = "999888")
    }

    /** Lặp lại đúng trình tự mà ParentMethodHandler thực hiện cho "verifyPin". */
    private fun enter(pin: String): Boolean {
        nowMs += 1_000L
        val before = pins.getPinStatus()
        val res = pins.verifyPin(pin)
        val event = SecurityAlertPolicy.eventForCheck(before, res.status, res.verified)
            ?: return false
        return store.recordSecurityEvent(event, nowMs, zone)
    }

    private fun texts() = store.getQueueSnapshot().map { it.text }

    @Test
    fun alertsOnThirdWrongPinAndOnLockoutOnly() {
        configure()
        assertEquals(
            listOf(false, false, true, false, true),
            List(5) { enter("0000") },
        )
        // Đang bị khóa nhập: bấm tiếp không sinh thêm tin.
        assertFalse(enter("0000"))

        val (third, locked) = texts()
        assertTrue(third.contains("3 lần liên tiếp"))
        assertTrue(third.contains("22:05:12 ngày 01/01/2027"))
        assertTrue(locked.contains("5 lần liên tiếp"))
        assertTrue(locked.contains("khóa 120 giây"))
        assertTrue(texts().none { it.contains("0000") || it.contains("2468") })

        // Hết khóa mà mò tiếp thì lại báo.
        elapsedMs += 120_000L
        repeat(3) { enter("0000") }
        assertEquals(3, texts().size)
    }

    @Test
    fun loginIsReportedEachTimeWithEarlierFailures() {
        configure()
        assertTrue(enter("2468"))
        enter("0000")
        enter("0000")
        assertTrue(enter("2468"))

        assertEquals(2, texts().size)
        assertFalse(texts()[0].contains("nhập sai"))
        assertTrue(texts()[1].contains("nhập sai 2 lần"))
    }

    @Test
    fun switchesAreIndependentAndNothingQueuedWithoutTelegram() {
        assertFalse(enter("2468"))
        assertTrue(texts().isEmpty())

        configure()
        store.saveConfig(notifyParentLogin = false)
        assertFalse(enter("2468"))
        assertFalse(store.recordSecurityEvent(SecurityEvent.PinChanged, nowMs, zone))
        assertTrue(store.recordSecurityEvent(SecurityEvent.WrongPin(5, true), nowMs, zone))

        store.saveConfig(alertWrongPin = false, notifyParentLogin = true)
        assertFalse(store.recordSecurityEvent(SecurityEvent.WrongPin(5, true), nowMs + 1, zone))
        assertTrue(store.recordSecurityEvent(SecurityEvent.PinChanged, nowMs, zone))
    }
}
