package com.trungtn87.beartime.telegram

import com.trungtn87.beartime.guard.DailyWalletTotals
import com.trungtn87.beartime.guard.GuardState
import com.trungtn87.beartime.guard.GuardStateStore
import com.trungtn87.beartime.guard.GuardStorageBackend
import com.trungtn87.beartime.guard.GuardWalletSnapshot
import java.time.LocalDateTime
import java.time.ZoneId
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private class InMemoryTelegramBackend : TelegramStorageBackend {
    var state: PersistedTelegramData = PersistedTelegramData()
    override fun read(): PersistedTelegramData = state
    override fun writeAtomic(data: PersistedTelegramData) {
        state = data
    }
}

private class InMemoryGuardWalletBackend(
    private var snapshot: GuardWalletSnapshot = GuardWalletSnapshot(
        state = GuardState(0, 0, 0, false, ""),
        remainderMillis = 0L,
    ),
) : GuardStorageBackend {
    override fun read(): GuardWalletSnapshot = snapshot
    override fun writeAtomic(snapshot: GuardWalletSnapshot) {
        this.snapshot = snapshot
    }
}

private class FakeTelegramApiClient(
    private val outcomes: ArrayDeque<TelegramSendOutcome>,
) : TelegramApiClient {
    val sentTexts = mutableListOf<String>()

    override fun sendMessage(botToken: String, chatId: String, text: String): TelegramSendOutcome {
        sentTexts.add(text)
        return if (outcomes.isEmpty()) TelegramSendOutcome.Success else outcomes.removeFirst()
    }

    override fun getUpdates(botToken: String): TelegramUpdatesOutcome =
        TelegramUpdatesOutcome.Success(emptyList())
}

class TelegramCoreTest {
    private val zone = ZoneId.of("Asia/Ho_Chi_Minh")

    private fun wallMillis(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        LocalDateTime.of(year, month, day, hour, minute)
            .atZone(zone)
            .toInstant()
            .toEpochMilli()

    @Test
    fun queueHandlesSuccessNetwork5xx429And4xxPauseResume() {
        val backend = InMemoryTelegramBackend()
        val store = TelegramStore(backend)
        store.saveConfig(
            botToken = "123456:FAKE_TOKEN_ABCD",
            chatId = "999888",
            sendAfterSession = true,
            sendDailySummary = true,
        )

        // Hàng đợi 2 tin theo thứ tự FIFO.
        assertTrue(store.enqueueMessage("session_1", "Tin 1", 1_000L))
        assertTrue(store.enqueueMessage("session_2", "Tin 2", 2_000L))
        // Chống trùng theo khóa dedupe.
        assertFalse(store.enqueueMessage("session_1", "Tin 1 lap", 3_000L))
        assertEquals(2, store.getQueueSnapshot().size)

        // 1. Mất mạng -> RetryBackoff, giữ nguyên tin 1.
        val netDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.NetworkError))),
        )
        assertEquals(QueueProcessDecision.RetryBackoff, netDecision)
        assertEquals(2, store.getQueueSnapshot().size)

        // 2. Lỗi 502 -> RetryBackoff, giữ nguyên tin 1.
        val s5xxDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.ServerError(502)))),
        )
        assertEquals(QueueProcessDecision.RetryBackoff, s5xxDecision)
        assertEquals(2, store.getQueueSnapshot().size)

        // 3. Lỗi 429 -> chờ đúng retry_after (47 giây), giữ nguyên tin 1.
        val rateDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.RateLimited(47L)))),
        )
        assertEquals(QueueProcessDecision.RetryAfterDelay(47L), rateDecision)
        assertEquals(2, store.getQueueSnapshot().size)

        // 4. Lỗi 401 -> dừng, giữ tin, lưu lỗi an toàn; lần chạy tiếp vẫn Paused cho tới khi sửa cấu hình.
        val clientErrDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.PermanentClientError(401)))),
        )
        assertEquals(QueueProcessDecision.Paused, clientErrDecision)
        assertEquals(2, store.getQueueSnapshot().size)
        assertNotNull(store.getConfig().pausedError)

        val stillPausedClient = FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.Success)))
        assertEquals(QueueProcessDecision.Paused, TelegramQueueProcessor.processQueue(store, stillPausedClient))
        assertTrue(stillPausedClient.sentTexts.isEmpty())

        // 5. Sửa cấu hình -> xóa tạm dừng và gửi lần lượt Tin 1 rồi Tin 2.
        store.saveConfig(
            botToken = "123456:FIXED_TOKEN_WXYZ",
            chatId = "999888",
            sendAfterSession = true,
            sendDailySummary = true,
        )
        assertNull(store.getConfig().pausedError)

        val okClient = FakeTelegramApiClient(
            ArrayDeque(listOf(TelegramSendOutcome.Success, TelegramSendOutcome.Success)),
        )
        assertEquals(QueueProcessDecision.Done, TelegramQueueProcessor.processQueue(store, okClient))
        assertEquals(listOf("Tin 1", "Tin 2"), okClient.sentTexts)
        assertTrue(store.getQueueSnapshot().isEmpty())
    }

    @Test
    fun queueEnforcesMax50MessagesDroppingOldest() {
        val store = TelegramStore(InMemoryTelegramBackend())
        for (i in 1..55) {
            store.enqueueMessage("session_$i", "Message $i", i.toLong())
        }
        val queue = store.getQueueSnapshot()
        assertEquals(50, queue.size)
        assertEquals("session_6", queue.first().dedupeKey)
        assertEquals("session_55", queue.last().dedupeKey)
    }

    @Test
    fun lateDailySummaryAfter0500PreservesPreviousDayWalletTotalsAndTop10WrongWords() {
        val guardBackend = InMemoryGuardWalletBackend()
        val guardStore = GuardStateStore(guardBackend) { zone }
        val day1Afternoon = wallMillis(2027, 1, 1, 15, 0)
        guardStore.addRewardSeconds(1_800, nowWallMillis = day1Afternoon)
        guardStore.deductElapsedMillis(1_200_000L, nowWallMillis = day1Afternoon + 1_200_000L)

        // Sau 05:00 hôm sau (06:15 ngày 2027-01-02): ví của ngày mới reset về 0,
        // nhưng getDailyTotals("2027-01-01") vẫn giữ đúng 1800s kiếm / 1200s dùng của ngày 2027-01-01!
        val day2Morning = wallMillis(2027, 1, 2, 6, 15)
        val currentState = guardStore.load(nowWallMillis = day2Morning)
        assertEquals(0, currentState.earnedTodaySeconds)
        assertEquals(0, currentState.usedTodaySeconds)
        assertEquals("2027-01-02", currentState.lastResetDate)

        val targetDay = DailySummarySchedulePolicy.targetGuardDayForSummary(day2Morning, zone)
        assertEquals("2027-01-01", targetDay)

        val previousTotals = guardStore.getDailyTotals(targetDay, nowWallMillis = day2Morning)
        assertEquals(DailyWalletTotals("2027-01-01", 1_800, 1_200), previousTotals)

        // Cộng dồn phiên học cho 2027-01-01 (có 12 từ sai khác nhau, bản tóm tắt chỉ lấy tối đa 10).
        val store = TelegramStore(InMemoryTelegramBackend())
        store.saveConfig("123456:FAKE_TOKEN_9999", "777", sendAfterSession = false, sendDailySummary = true)
        val wrong12 = (1..12).map { "word_$it" } + listOf("word_1", "word_1", "word_2")
        assertTrue(
            store.recordSession(
                RecordedSessionInput(
                    sessionId = "s_1",
                    lessonTitle = "Unit 1",
                    guardDay = "2027-01-01",
                    totalQuestions = 8,
                    firstTryCorrect = 7,
                    fastGuessCount = 0,
                    wrongWords = wrong12,
                    passed = true,
                    creditedSeconds = 900,
                    rewardReason = "fullReward",
                    remainingSeconds = 900,
                ),
                fallbackGuardDay = "2027-01-01",
                nowMs = day1Afternoon,
            ),
        )
        // Bỏ qua sessionId trùng.
        assertFalse(
            store.recordSession(
                RecordedSessionInput(
                    sessionId = "s_1",
                    lessonTitle = "Unit 1",
                    guardDay = "2027-01-01",
                    totalQuestions = 8,
                    firstTryCorrect = 7,
                    fastGuessCount = 0,
                    wrongWords = listOf("word_1"),
                    passed = true,
                    creditedSeconds = 900,
                    rewardReason = "fullReward",
                    remainingSeconds = 900,
                ),
                fallbackGuardDay = "2027-01-01",
                nowMs = day1Afternoon + 1_000L,
            ),
        )

        assertTrue(store.enqueueDailySummaryIfNeeded(targetDay, previousTotals, day2Morning))
        // Mỗi ngày đúng 1 tin tóm tắt.
        assertFalse(store.enqueueDailySummaryIfNeeded(targetDay, previousTotals, day2Morning + 60_000L))

        val msg = store.getQueueSnapshot().single()
        assertEquals("daily_2027-01-01", msg.dedupeKey)
        assertTrue(msg.text.contains("2027-01-01"))
        assertTrue(msg.text.contains("30 phút"))
        assertTrue(msg.text.contains("20 phút"))
        assertTrue(msg.text.contains("word_1"))
        // Tối đa 10 từ sai.
        val bulletLines = msg.text.lines().filter { it.startsWith("- ") }
        assertEquals(10, bulletLines.size)
        assertTrue(msg.text.length <= TelegramMessageFormatter.MAX_MESSAGE_LENGTH)
    }

    @Test
    fun tokenUrlAndRawExceptionNeverLeakIntoSafeMapOrErrors() {
        val secretToken = "99887766:SECRET_FAKE_TOKEN_XYZ9"
        val store = TelegramStore(InMemoryTelegramBackend())
        store.saveConfig(secretToken, "12345", sendAfterSession = true, sendDailySummary = true)

        val safeMap = store.toSafeMapForDart()
        val serializedSafe = safeMap.toString()
        assertFalse(serializedSafe.contains(secretToken))
        assertFalse(serializedSafe.contains("SECRET_FAKE_TOKEN"))
        assertEquals("••••XYZ9", safeMap["maskedToken"])

        for (code in listOf(400, 401, 403, 404, 429, 500, 503)) {
            val err = TelegramSanitizer.safeHttpErrorMessage(code)
            assertFalse(err.contains("api.telegram.org"))
            assertFalse(err.contains("https://"))
            assertFalse(err.contains(secretToken))
            assertFalse(err.contains("Exception"))
        }

        // Kiểm tra cắt tin > 4096 ký tự.
        val hugeWrongWords = List(300) { "super_long_vocabulary_word_number_$it" }
        val longMsg = TelegramMessageFormatter.formatSessionReport(
            RecordedSessionInput(
                sessionId = "s_long",
                lessonTitle = "Unit rất dài " + "A".repeat(1000),
                guardDay = "2027-01-01",
                totalQuestions = 8,
                firstTryCorrect = 2,
                fastGuessCount = 3,
                wrongWords = hugeWrongWords,
                passed = false,
                creditedSeconds = 0,
                rewardReason = "notEnoughCorrect",
                remainingSeconds = 0,
            ),
        )
        assertTrue(longMsg.length <= 4096)
    }

    @Test
    fun dailySummaryScheduleCalculatesExactNext2100AndEmptyDayStillSends() {
        val before21 = wallMillis(2027, 1, 1, 20, 30)
        assertEquals(30 * 60_000L, DailySummarySchedulePolicy.computeNextTriggerDelayMs(before21, zone))

        val after21 = wallMillis(2027, 1, 1, 21, 15)
        assertEquals(
            (23 * 60 + 45) * 60_000L,
            DailySummarySchedulePolicy.computeNextTriggerDelayMs(after21, zone),
        )

        val store = TelegramStore(InMemoryTelegramBackend())
        store.saveConfig("111:FAKE_TOKEN_1234", "555", sendAfterSession = false, sendDailySummary = true)
        assertTrue(
            store.enqueueDailySummaryIfNeeded(
                "2027-01-03",
                DailyWalletTotals("2027-01-03", 0, 0),
                wallMillis(2027, 1, 3, 21, 0),
            ),
        )
        val msg = store.getQueueSnapshot().single()
        assertTrue(msg.text.contains("Số phiên học: 0"))
    }
}
