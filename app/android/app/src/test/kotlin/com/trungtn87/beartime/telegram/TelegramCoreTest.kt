package com.trungtn87.beartime.telegram

import com.trungtn87.beartime.guard.DailyWalletTotals
import com.trungtn87.beartime.guard.GuardState
import com.trungtn87.beartime.guard.GuardStateStore
import com.trungtn87.beartime.guard.GuardStorageBackend
import com.trungtn87.beartime.guard.GuardWalletSnapshot
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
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

    override fun sendDocument(
        botToken: String,
        chatId: String,
        fileName: String,
        bytes: ByteArray,
        caption: String,
        silent: Boolean,
    ): TelegramSendOutcome = error("không dùng trong test này")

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
        val tRateLimit = 500_000L
        val rateDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.RateLimited(47L)))),
            nowWallMillis = tRateLimit,
        )
        assertEquals(QueueProcessDecision.RetryAfterDelay(47L), rateDecision)
        assertEquals(2, store.getQueueSnapshot().size)

        // 4. Hết 47 giây -> gặp lỗi 401 -> dừng, giữ tin, lưu lỗi an toàn; lần chạy tiếp vẫn Paused cho tới khi sửa cấu hình.
        val clientErrDecision = TelegramQueueProcessor.processQueue(
            store,
            FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.PermanentClientError(401)))),
            nowWallMillis = tRateLimit + 47_000L,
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
                    rewardReason = "perCorrectAnswer",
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
                    rewardReason = "perCorrectAnswer",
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
                firstTryCorrect = 0,
                fastGuessCount = 3,
                wrongWords = hugeWrongWords,
                passed = false,
                creditedSeconds = 0,
                rewardReason = "noCorrectAnswer",
                remainingSeconds = 0,
            ),
        )
        assertTrue(longMsg.length <= 4096)

        val noneCorrect = TelegramMessageFormatter.formatSessionReport(
            RecordedSessionInput(
                sessionId = "s_none",
                lessonTitle = "Unit 1",
                guardDay = "2027-01-01",
                totalQuestions = 6,
                firstTryCorrect = 0,
                fastGuessCount = 0,
                wrongWords = emptyList(),
                passed = false,
                creditedSeconds = 0,
                rewardReason = "noCorrectAnswer",
                remainingSeconds = 0,
            ),
        )
        assertTrue(noneCorrect.contains("chưa có câu nào đúng ngay lần đầu"))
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

    @Test
    fun dailySchedulePlanRunsImmediatelyWhenOverdueAndDoesNotCatchUpOnFirstEnable() {
        val day1Morning = wallMillis(2027, 1, 1, 10, 0)
        val day1At2100 = wallMillis(2027, 1, 1, 21, 0)
        val day1Late = wallMillis(2027, 1, 1, 22, 30)
        val day2Morning = wallMillis(2027, 1, 2, 7, 15)
        val day2At2100 = wallMillis(2027, 1, 2, 21, 0)

        // 1. Lần đầu bật (chưa có mốc đã hẹn) lúc 22:30 -> KHÔNG gửi bù hôm nay, hẹn 21:00 hôm sau.
        val firstEnableLate = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = day1Late,
            zoneId = zone,
            scheduledAtMs = 0L,
            scheduledGuardDay = "",
            hasSummaryForScheduledDay = false,
        )
        assertFalse(firstEnableLate.isOverdueNow)
        assertNull(firstEnableLate.overdueGuardDay)
        assertEquals("2027-01-02", firstEnableLate.nextGuardDay)
        assertEquals(day2At2100, firstEnableLate.nextTriggerAtMs)

        // 2. Đã hẹn 2027-01-01 21:00, nhưng máy tắt tới 2027-01-01 22:30 mới bật (hoặc đổi giờ / lưu config) -> quá hạn & chưa có tin -> chạy ngay!
        val overdueSameNight = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = day1Late,
            zoneId = zone,
            scheduledAtMs = day1At2100,
            scheduledGuardDay = "2027-01-01",
            hasSummaryForScheduledDay = false,
        )
        assertTrue(overdueSameNight.isOverdueNow)
        assertEquals("2027-01-01", overdueSameNight.overdueGuardDay)
        assertEquals("2027-01-02", overdueSameNight.nextGuardDay)

        // 3. Máy tắt qua đêm tới 07:15 sáng hôm sau (sau 05:00) -> quá hạn -> chạy ngay cho 2027-01-01, hẹn tiếp 2027-01-02 21:00.
        val overdueNextMorning = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = day2Morning,
            zoneId = zone,
            scheduledAtMs = day1At2100,
            scheduledGuardDay = "2027-01-01",
            hasSummaryForScheduledDay = false,
        )
        assertTrue(overdueNextMorning.isOverdueNow)
        assertEquals("2027-01-01", overdueNextMorning.overdueGuardDay)
        assertEquals("2027-01-02", overdueNextMorning.nextGuardDay)
        assertEquals(day2At2100, overdueNextMorning.nextTriggerAtMs)

        // 4. Đã có daily_2027-01-01 rồi -> không gửi bù lần hai.
        val alreadySent = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = day1Late,
            zoneId = zone,
            scheduledAtMs = day1At2100,
            scheduledGuardDay = "2027-01-01",
            hasSummaryForScheduledDay = true,
        )
        assertFalse(alreadySent.isOverdueNow)

        // 5. Còn trước 21:00 -> chưa quá hạn, giữ mốc 21:00 hôm nay.
        val beforeDeadline = DailySummarySchedulePolicy.planSchedule(
            nowWallMillis = day1Morning,
            zoneId = zone,
            scheduledAtMs = day1At2100,
            scheduledGuardDay = "2027-01-01",
            hasSummaryForScheduledDay = false,
        )
        assertFalse(beforeDeadline.isOverdueNow)
        assertEquals(day1At2100, beforeDeadline.nextTriggerAtMs)
    }

    @Test
    fun queueProcessorSerializesConcurrentWorkersAndEnforcesPersisted429Cooldown() {
        val store = TelegramStore(InMemoryTelegramBackend())
        store.saveConfig("111:FAKE_TOKEN_1234", "555", sendAfterSession = true, sendDailySummary = false)
        store.enqueueMessage("session_a", "Msg A", 1L)

        val firstEntered = CountDownLatch(1)
        val allowFirstFinish = CountDownLatch(1)
        val sent = java.util.Collections.synchronizedList(mutableListOf<String>())

        val slowClient = object : TelegramApiClient {
            override fun sendMessage(botToken: String, chatId: String, text: String): TelegramSendOutcome {
                sent.add(text)
                if (text == "Msg A") {
                    firstEntered.countDown()
                    allowFirstFinish.await(3, TimeUnit.SECONDS)
                }
                return TelegramSendOutcome.Success
            }

            override fun sendDocument(
                botToken: String,
                chatId: String,
                fileName: String,
                bytes: ByteArray,
                caption: String,
                silent: Boolean,
            ): TelegramSendOutcome = error("không dùng trong test này")

            override fun getUpdates(botToken: String): TelegramUpdatesOutcome =
                TelegramUpdatesOutcome.Success(emptyList())
        }

        val pool = Executors.newFixedThreadPool(2)
        val f1 = pool.submit<QueueProcessDecision> {
            TelegramQueueProcessor.processQueue(store, slowClient, nowWallMillis = 10_000L)
        }
        assertTrue(firstEntered.await(3, TimeUnit.SECONDS))

        // Trong khi luồng 1 đang gửi Msg A: thêm Msg B và luồng 2 cùng gọi processQueue.
        store.enqueueMessage("session_b", "Msg B", 2L)
        val f2 = pool.submit<QueueProcessDecision> {
            TelegramQueueProcessor.processQueue(store, slowClient, nowWallMillis = 10_100L)
        }

        allowFirstFinish.countDown()
        assertEquals(QueueProcessDecision.Done, f1.get(3, TimeUnit.SECONDS))
        assertEquals(QueueProcessDecision.Done, f2.get(3, TimeUnit.SECONDS))
        pool.shutdown()

        // Mỗi tin chỉ gửi đúng 1 lần, không gửi trùng và không sót Msg B!
        assertEquals(listOf("Msg A", "Msg B"), sent)
        assertTrue(store.getQueueSnapshot().isEmpty())

        // Kiểm tra lưu mốc chờ 429: không gửi lại khi chưa hết retry_after.
        store.enqueueMessage("session_c", "Msg C", 3L)
        val rateClient = FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.RateLimited(60L))))
        val d1 = TelegramQueueProcessor.processQueue(store, rateClient, nowWallMillis = 100_000L)
        assertEquals(QueueProcessDecision.RetryAfterDelay(60L), d1)
        assertEquals(1, rateClient.sentTexts.size)

        // Sau 15 giây -> vẫn còn 45 giây chờ -> KHÔNG gọi mạng!
        val earlyClient = FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.Success)))
        val d2 = TelegramQueueProcessor.processQueue(store, earlyClient, nowWallMillis = 115_000L)
        assertEquals(QueueProcessDecision.RetryAfterDelay(45L), d2)
        assertTrue(earlyClient.sentTexts.isEmpty())

        // Đủ 60 giây -> gửi thành công!
        val afterCooldownClient = FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.Success)))
        val d3 = TelegramQueueProcessor.processQueue(store, afterCooldownClient, nowWallMillis = 160_000L)
        assertEquals(QueueProcessDecision.Done, d3)
        assertEquals(listOf("Msg C"), afterCooldownClient.sentTexts)
    }

    @Test
    fun saveConfigWithoutCredentialChangeClearsPausedErrorAndSecondTestKeepsUserSwitches() {
        val store = TelegramStore(InMemoryTelegramBackend())

        // Lần gửi thử đầu tiên -> mặc định bật cả 2 công tắc.
        val afterFirstTest = store.markTestSucceeded("111:FAKE_TOKEN_1234", "555")
        assertTrue(afterFirstTest.sendAfterSession)
        assertTrue(afterFirstTest.sendDailySummary)

        // Phụ huynh tắt sendAfterSession.
        store.saveConfig(sendAfterSession = false, resumePaused = false)
        assertFalse(store.getConfig().sendAfterSession)
        assertTrue(store.getConfig().sendDailySummary)

        // Gửi thử lại lần 2 -> giữ nguyên công tắc phụ huynh đã tắt!
        val afterSecondTest = store.markTestSucceeded("111:FAKE_TOKEN_1234", "555")
        assertFalse(afterSecondTest.sendAfterSession)
        assertTrue(afterSecondTest.sendDailySummary)

        // Giả lập lỗi 403 tạm dừng hàng đợi -> bấm Lưu (không đổi token/chatId) phải gỡ tạm dừng.
        store.enqueueMessage("session_retry_403", "Hello", 1L)
        store.setPausedError(403, TelegramSanitizer.safeHttpErrorMessage(403))
        assertNotNull(store.getConfig().pausedError)

        store.saveConfig(chatId = "555", resumePaused = true)
        assertNull(store.getConfig().pausedError)
        val okClient = FakeTelegramApiClient(ArrayDeque(listOf(TelegramSendOutcome.Success)))
        assertEquals(QueueProcessDecision.Done, TelegramQueueProcessor.processQueue(store, okClient))
        assertEquals(listOf("Hello"), okClient.sentTexts)

        // Sau clearConfig -> lần gửi thử tiếp theo là lần đầu -> bật lại cả 2 công tắc.
        store.clearConfig()
        val afterResetTest = store.markTestSucceeded("222:FAKE_TOKEN_5678", "666")
        assertTrue(afterResetTest.sendAfterSession)
        assertTrue(afterResetTest.sendDailySummary)
    }
}
