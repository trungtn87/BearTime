package com.trungtn87.beartime.telegram

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ProgressBackupDeliveryTest {
    @get:Rule
    val folder = TemporaryFolder()

    private class MemoryBackend : TelegramStorageBackend {
        private var data = PersistedTelegramData()
        override fun read() = data
        override fun writeAtomic(data: PersistedTelegramData) {
            this.data = data
        }
    }

    private class DocumentClient(
        private val outcome: TelegramSendOutcome = TelegramSendOutcome.Success,
        private val whileSending: () -> Unit = {},
    ) : TelegramApiClient {
        val sent = mutableListOf<ByteArray>()

        override fun sendMessage(botToken: String, chatId: String, text: String) =
            error("không gửi tin chữ")

        override fun getUpdates(botToken: String) = error("không dùng")

        override fun sendDocument(
            botToken: String,
            chatId: String,
            fileName: String,
            bytes: ByteArray,
            caption: String,
            silent: Boolean,
        ): TelegramSendOutcome {
            assertTrue(silent)
            sent.add(bytes)
            whileSending()
            return outcome
        }
    }

    private fun configuredStore() = TelegramStore(MemoryBackend()).apply {
        saveConfig(botToken = "123:abc", chatId = "42")
    }

    private val pending by lazy { PendingBackupStore(folder.root) }

    @Test
    fun latestBackupReplacesOlderAndIsSentOnce() {
        pending.put("cũ.zip", byteArrayOf(1))
        pending.put("mới.zip", byteArrayOf(2, 3))
        assertEquals("mới.zip", pending.peek()!!.fileName)

        val client = DocumentClient()
        val store = configuredStore()
        assertEquals(
            BackupSendDecision.DONE,
            ProgressBackupDelivery.sendPending(pending, store, client),
        )
        ProgressBackupDelivery.sendPending(pending, store, client)
        assertArrayEquals(byteArrayOf(2, 3), client.sent.single())
        assertNull(pending.peek())
    }

    @Test
    fun networkErrorKeepsBackupForRetry() {
        pending.put("a.zip", byteArrayOf(1))
        assertEquals(
            BackupSendDecision.RETRY,
            ProgressBackupDelivery.sendPending(
                pending,
                configuredStore(),
                DocumentClient(TelegramSendOutcome.NetworkError),
            ),
        )
        assertNotNull(pending.peek())
    }

    @Test
    fun backupQueuedWhileSendingIsNotLost() {
        pending.put("a.zip", byteArrayOf(1))
        val client = DocumentClient(whileSending = { pending.put("b.zip", byteArrayOf(9)) })
        assertEquals(
            BackupSendDecision.SEND_NEWER,
            ProgressBackupDelivery.sendPending(pending, configuredStore(), client),
        )
        assertEquals("b.zip", pending.peek()!!.fileName)
    }

    @Test
    fun switchedOffSendsNothingAndDropsPendingFile() {
        pending.put("a.zip", byteArrayOf(1))
        val client = DocumentClient()
        val store = configuredStore().apply { saveConfig(sendBackup = false) }
        ProgressBackupDelivery.sendPending(pending, store, client)
        assertTrue(client.sent.isEmpty())
        assertNull(pending.peek())
    }

    @Test
    fun multipartBodyCarriesExactFileBytes() {
        val file = byteArrayOf(0, 13, 10, 45, 45, -1)
        val body = MultipartBody.encode("B", mapOf("chat_id" to "42"), "document", "x\"y.zip", file)
        val expected = "--B\r\nContent-Disposition: form-data; name=\"chat_id\"\r\n\r\n42\r\n" +
            "--B\r\nContent-Disposition: form-data; name=\"document\"; filename=\"x_y.zip\"\r\n" +
            "Content-Type: application/zip\r\n\r\n"
        assertArrayEquals(
            expected.toByteArray() + file + "\r\n--B--\r\n".toByteArray(),
            body,
        )
    }
}
