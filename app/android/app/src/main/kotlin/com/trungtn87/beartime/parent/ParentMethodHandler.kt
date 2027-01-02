package com.trungtn87.beartime.parent

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import com.trungtn87.beartime.guard.ExemptPackagesResolver
import com.trungtn87.beartime.guard.GuardClockPolicy
import com.trungtn87.beartime.telegram.PendingBackupStore
import com.trungtn87.beartime.telegram.ProgressBackupDelivery
import com.trungtn87.beartime.telegram.RecordedSessionInput
import com.trungtn87.beartime.telegram.SecurityAlertPolicy
import com.trungtn87.beartime.telegram.SecurityAlerts
import com.trungtn87.beartime.telegram.SecurityEvent
import com.trungtn87.beartime.telegram.TelegramHttpApiClient
import com.trungtn87.beartime.telegram.TelegramMessageFormatter
import com.trungtn87.beartime.telegram.TelegramSanitizer
import com.trungtn87.beartime.telegram.TelegramSendOutcome
import com.trungtn87.beartime.telegram.TelegramStore
import com.trungtn87.beartime.telegram.TelegramUpdatesOutcome
import com.trungtn87.beartime.telegram.TelegramWorkScheduler
import com.trungtn87.beartime.uninstall.UninstallGuard
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Kênh `vn.kidguard/parent` xử lý xác thực PIN, miễn trừ tạm trình chọn file, chọn file `.zip`
 * và cấu hình/ghi nhận báo cáo Telegram.
 */
class ParentMethodHandler(
    context: Context,
    private val pinStore: ParentPinStore = ParentPinStore.getInstance(context),
    private val telegramStore: TelegramStore = TelegramStore.getInstance(context),
    private val telegramApiClient: TelegramHttpApiClient = TelegramHttpApiClient(),
    private val activityProvider: () -> Activity? = { null },
    private val elapsedRealtimeProvider: () -> Long = { SystemClock.elapsedRealtime() },
) : MethodChannel.MethodCallHandler {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val exemptResolver = ExemptPackagesResolver(appContext)

    private var channel: MethodChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingSave: PendingSave? = null

    private class PendingSave(val bytes: ByteArray, val result: MethodChannel.Result)

    @Volatile
    private var parentSessionUnlocked: Boolean = false

    fun isParentSessionUnlocked(): Boolean = parentSessionUnlocked

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_PARENT).also {
            it.setMethodCallHandler(this)
        }
        ioExecutor.execute {
            cleanupStalePickedZipFiles(appContext.cacheDir)
        }
    }

    fun detach() {
        parentSessionUnlocked = false
        TemporaryFilePickExemption.shared.clear()
        pendingPickResult?.success(null)
        pendingPickResult = null
        pendingSave?.result?.success(false)
        pendingSave = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_CODE_SAVE_BACKUP) {
            val save = pendingSave ?: return true
            pendingSave = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                save.result.success(false)
            } else {
                writeBackupTo(uri, save)
            }
            return true
        }
        if (requestCode != REQUEST_CODE_PICK_ZIP) return false
        val pending = pendingPickResult ?: return true
        pendingPickResult = null

        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending.success(null)
            return true
        }

        val uri = data.data!!
        copyUriToTempZip(uri, pending)
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPinStatus" -> {
                result.success(pinStore.getPinStatus().toMap())
            }
            "setPin" -> {
                val pin = call.argument<String>("pin")
                if (pin == null) {
                    result.error("INVALID_PIN", "Thiếu mã PIN.", null)
                    return
                }
                val res = pinStore.setPin(pin)
                if (res.ok) {
                    parentSessionUnlocked = true
                    result.success(res.status.toMap())
                } else {
                    result.error(
                        res.errorCode ?: "INVALID_PIN",
                        res.errorMessage ?: "Không thể đặt mã PIN.",
                        null,
                    )
                }
            }
            "verifyPin" -> {
                val pin = call.argument<String>("pin")
                if (pin == null) {
                    result.error("INVALID_PIN", "Thiếu mã PIN.", null)
                    return
                }
                val before = pinStore.getPinStatus()
                val res = pinStore.verifyPin(pin)
                if (res.errorCode != null) {
                    result.error(res.errorCode, res.errorMessage ?: "Mã PIN không hợp lệ.", null)
                } else {
                    if (res.verified) {
                        parentSessionUnlocked = true
                    }
                    SecurityAlerts.report(
                        appContext,
                        SecurityAlertPolicy.eventForCheck(before, res.status, res.verified),
                    )
                    result.success(res.toMap())
                }
            }
            "changePin" -> {
                val oldPin = call.argument<String>("oldPin")
                val newPin = call.argument<String>("newPin")
                if (oldPin == null || newPin == null) {
                    result.error("INVALID_PIN", "Thiếu mã PIN cũ hoặc mã PIN mới.", null)
                    return
                }
                val before = pinStore.getPinStatus()
                val res = pinStore.changePin(oldPin, newPin)
                if (res.errorCode != null) {
                    result.error(res.errorCode, res.errorMessage ?: "Không thể đổi mã PIN.", null)
                } else {
                    SecurityAlerts.report(
                        appContext,
                        if (res.changed) {
                            SecurityEvent.PinChanged
                        } else {
                            SecurityAlertPolicy.eventForCheck(before, res.status, matched = false)
                        },
                    )
                    result.success(res.toMap())
                }
            }
            "lockParentSession" -> {
                parentSessionUnlocked = false
                TemporaryFilePickExemption.shared.clear()
                result.success(true)
            }
            "beginFilePick" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val pickerPackage = exemptResolver.resolveDocumentPickerPackage()
                TemporaryFilePickExemption.shared.begin(pickerPackage, elapsedRealtimeProvider())
                result.success(
                    mapOf(
                        "allowed" to true,
                        "packageName" to (pickerPackage ?: ""),
                        "ttlMs" to TemporaryFilePickExemption.TTL_MS,
                    ),
                )
            }
            "endFilePick" -> {
                val expired = TemporaryFilePickExemption.shared.end(elapsedRealtimeProvider())
                if (expired) {
                    parentSessionUnlocked = false
                }
                result.success(mapOf("expired" to expired))
            }
            "isFilePickActive" -> {
                val now = elapsedRealtimeProvider()
                val expired = TemporaryFilePickExemption.shared.hasExpired(now)
                if (expired) {
                    parentSessionUnlocked = false
                    TemporaryFilePickExemption.shared.clear()
                }
                result.success(
                    mapOf(
                        "active" to TemporaryFilePickExemption.shared.isActive(now),
                        "expired" to expired,
                        "remainingMs" to TemporaryFilePickExemption.shared.remainingMs(now),
                    ),
                )
            }
            "pickZipFile" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val activity = activityProvider()
                if (activity == null) {
                    result.error("NO_ACTIVITY", "Không mở được trình chọn file lúc này.", null)
                    return
                }
                if (pendingPickResult != null || pendingSave != null) {
                    result.error("ALREADY_PICKING", "Trình chọn file đang mở.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf(
                            "application/zip",
                            "application/x-zip-compressed",
                            "application/octet-stream",
                        ),
                    )
                }
                pendingPickResult = result
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST_CODE_PICK_ZIP)
                } catch (_: ActivityNotFoundException) {
                    pendingPickResult = null
                    result.error("NO_FILE_PICKER", "Máy không có ứng dụng chọn file.", null)
                } catch (_: SecurityException) {
                    pendingPickResult = null
                    result.error("PICK_FAILED", "Không mở được trình chọn file.", null)
                }
            }
            "saveBackupFile" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val fileName = call.argument<String>("fileName")
                val bytes = call.argument<ByteArray>("bytes")
                val activity = activityProvider()
                if (fileName.isNullOrBlank() || bytes == null || activity == null) {
                    result.error("NO_ACTIVITY", "Không mở được trình lưu file lúc này.", null)
                    return
                }
                if (pendingPickResult != null || pendingSave != null) {
                    result.error("ALREADY_PICKING", "Trình chọn file đang mở.", null)
                    return
                }
                val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/zip"
                    putExtra(Intent.EXTRA_TITLE, fileName)
                }
                pendingSave = PendingSave(bytes, result)
                try {
                    @Suppress("DEPRECATION")
                    activity.startActivityForResult(intent, REQUEST_CODE_SAVE_BACKUP)
                } catch (_: ActivityNotFoundException) {
                    pendingSave = null
                    result.error("NO_FILE_PICKER", "Máy không có ứng dụng lưu file.", null)
                } catch (_: SecurityException) {
                    pendingSave = null
                    result.error("SAVE_FAILED", "Không mở được trình lưu file.", null)
                }
            }
            "sendBackupToTelegram" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val fileName = call.argument<String>("fileName")
                val bytes = call.argument<ByteArray>("bytes")
                val cfg = telegramStore.getConfig()
                if (fileName.isNullOrBlank() || bytes == null || !cfg.isConfigured) {
                    result.error(
                        "MISSING_CONFIG",
                        "Chưa cài đặt Telegram. Hãy điền mục Báo cáo Telegram bên dưới trước.",
                        null,
                    )
                    return
                }
                ioExecutor.execute {
                    val outcome = telegramApiClient.sendDocument(
                        botToken = cfg.botToken,
                        chatId = cfg.chatId,
                        fileName = fileName,
                        bytes = bytes,
                        caption = ProgressBackupDelivery.CAPTION,
                        silent = false,
                    )
                    val error = when (outcome) {
                        is TelegramSendOutcome.Success -> null
                        is TelegramSendOutcome.NetworkError -> TelegramSanitizer.safeNetworkErrorMessage()
                        is TelegramSendOutcome.RateLimited ->
                            "Telegram đang giới hạn tốc độ gửi. Hãy thử lại sau ít phút."
                        is TelegramSendOutcome.ServerError ->
                            "Máy chủ Telegram đang gặp lỗi (HTTP ${outcome.httpCode}). Hãy thử lại sau."
                        is TelegramSendOutcome.PermanentClientError ->
                            TelegramSanitizer.safeHttpErrorMessage(outcome.httpCode)
                    }
                    mainHandler.post {
                        if (error == null) {
                            result.success(null)
                        } else {
                            result.error("TELEGRAM_ERROR", error, null)
                        }
                    }
                }
            }
            "queueDailyBackup" -> {
                // Gọi sau mỗi buổi học của bé nên không đòi PIN; chỉ gửi tới chat phụ huynh đã cài.
                val fileName = call.argument<String>("fileName")
                val bytes = call.argument<ByteArray>("bytes")
                val cfg = telegramStore.getConfig()
                if (fileName.isNullOrBlank() || bytes == null || !cfg.isConfigured || !cfg.sendBackup) {
                    result.success(false)
                    return
                }
                ioExecutor.execute {
                    val queued = try {
                        PendingBackupStore.of(appContext).put(fileName, bytes)
                        TelegramWorkScheduler.scheduleBackup(appContext)
                        true
                    } catch (_: Exception) {
                        false
                    }
                    mainHandler.post { result.success(queued) }
                }
            }
            "getUninstallGuardStatus" -> {
                result.success(uninstallGuardStatus())
            }
            "enableUninstallGuard" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val activity = activityProvider()
                if (activity == null) {
                    result.error("NO_ACTIVITY", "Không mở được Cài đặt lúc này.", null)
                    return
                }
                UninstallGuard.allowTemporarily()
                try {
                    activity.startActivity(UninstallGuard.enableIntent(appContext))
                    result.success(null)
                } catch (_: RuntimeException) {
                    result.error("ADMIN_UNAVAILABLE", "Máy này không mở được trang bật bảo vệ.", null)
                }
            }
            "disableUninstallGuard" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                UninstallGuard.disableByParent(appContext)
                result.success(null)
            }
            "getTelegramConfig" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                result.success(telegramStore.toSafeMapForDart())
            }
            "saveTelegramConfig" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val tokenArg = call.argument<String>("botToken")?.takeIf { it.isNotBlank() }
                val chatIdArg = call.argument<String>("chatId")
                val afterSessionArg = call.argument<Boolean>("sendAfterSession")
                val dailySummaryArg = call.argument<Boolean>("sendDailySummary")
                val alertWrongPinArg = call.argument<Boolean>("alertWrongPin")
                val notifyParentLoginArg = call.argument<Boolean>("notifyParentLogin")
                val sendBackupArg = call.argument<Boolean>("sendBackup")
                val resumePausedArg = call.argument<Boolean>("resumePaused") ?: true
                val updated = telegramStore.saveConfig(
                    botToken = tokenArg,
                    chatId = chatIdArg,
                    sendAfterSession = afterSessionArg,
                    sendDailySummary = dailySummaryArg,
                    alertWrongPin = alertWrongPinArg,
                    notifyParentLogin = notifyParentLoginArg,
                    sendBackup = sendBackupArg,
                    resumePaused = resumePausedArg,
                )
                TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(appContext)
                if (updated.isConfigured &&
                    updated.pausedError == null &&
                    telegramStore.getQueueSnapshot().isNotEmpty()
                ) {
                    TelegramWorkScheduler.enqueueQueueDrain(appContext)
                }
                result.success(telegramStore.toSafeMapForDart())
            }
            "clearTelegramConfig" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                telegramStore.clearConfig()
                TelegramWorkScheduler.cancelAll(appContext)
                PendingBackupStore.of(appContext).clear()
                result.success(telegramStore.toSafeMapForDart())
            }
            "findTelegramChatIds" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val overrideToken = call.argument<String>("botToken")?.trim().orEmpty()
                val token = overrideToken.ifEmpty { telegramStore.getConfig().botToken }
                if (token.isBlank()) {
                    result.error("MISSING_TOKEN", "Vui lòng nhập Bot Token trước.", null)
                    return
                }
                ioExecutor.execute {
                    when (val outcome = telegramApiClient.getUpdates(token)) {
                        is TelegramUpdatesOutcome.Success -> {
                            val list = outcome.candidates.map { it.toMap() }
                            mainHandler.post { result.success(list) }
                        }
                        is TelegramUpdatesOutcome.Failure -> {
                            mainHandler.post {
                                result.error(
                                    "TELEGRAM_ERROR",
                                    outcome.safeErrorMessage,
                                    null,
                                )
                            }
                        }
                    }
                }
            }
            "sendTelegramTest" -> {
                if (!parentSessionUnlocked) {
                    result.error("FORBIDDEN", "Khu vực phụ huynh chưa được mở khóa.", null)
                    return
                }
                val overrideToken = call.argument<String>("botToken")?.trim().orEmpty()
                val overrideChatId = call.argument<String>("chatId")?.trim().orEmpty()
                val cfg = telegramStore.getConfig()
                val token = overrideToken.ifEmpty { cfg.botToken }
                val chatId = overrideChatId.ifEmpty { cfg.chatId }
                if (token.isBlank() || chatId.isBlank()) {
                    result.error("MISSING_CONFIG", "Vui lòng nhập đủ Bot Token và Chat ID.", null)
                    return
                }
                ioExecutor.execute {
                    val outcome = telegramApiClient.sendMessage(
                        botToken = token,
                        chatId = chatId,
                        text = TelegramMessageFormatter.formatTestMessage(),
                    )
                    when (outcome) {
                        is TelegramSendOutcome.Success -> {
                            telegramStore.markTestSucceeded(token, chatId)
                            TelegramWorkScheduler.rescheduleDailySummaryIfEnabled(appContext)
                            if (telegramStore.getQueueSnapshot().isNotEmpty()) {
                                TelegramWorkScheduler.enqueueQueueDrain(appContext)
                            }
                            val safeMap = telegramStore.toSafeMapForDart()
                            mainHandler.post { result.success(safeMap) }
                        }
                        is TelegramSendOutcome.NetworkError -> {
                            mainHandler.post {
                                result.error(
                                    "TELEGRAM_ERROR",
                                    TelegramSanitizer.safeNetworkErrorMessage(),
                                    null,
                                )
                            }
                        }
                        is TelegramSendOutcome.RateLimited -> {
                            mainHandler.post {
                                result.error(
                                    "TELEGRAM_ERROR",
                                    TelegramSanitizer.safeHttpErrorMessage(429),
                                    null,
                                )
                            }
                        }
                        is TelegramSendOutcome.ServerError -> {
                            mainHandler.post {
                                result.error(
                                    "TELEGRAM_ERROR",
                                    TelegramSanitizer.safeHttpErrorMessage(outcome.httpCode),
                                    null,
                                )
                            }
                        }
                        is TelegramSendOutcome.PermanentClientError -> {
                            mainHandler.post {
                                result.error(
                                    "TELEGRAM_ERROR",
                                    TelegramSanitizer.safeHttpErrorMessage(outcome.httpCode),
                                    null,
                                )
                            }
                        }
                    }
                }
            }
            "recordSession" -> {
                val sessionId = call.argument<String>("sessionId")?.trim().orEmpty()
                if (sessionId.isEmpty()) {
                    result.success(false)
                    return
                }
                val now = System.currentTimeMillis()
                val fallbackDay = GuardClockPolicy.guardDayFor(now)
                val wrongRaw = call.argument<List<*>>("wrongWords") ?: emptyList<Any?>()
                val wrongWords = wrongRaw.mapNotNull { it as? String }
                val input = RecordedSessionInput(
                    sessionId = sessionId,
                    lessonTitle = call.argument<String>("lessonTitle") ?: "",
                    guardDay = call.argument<String>("guardDay") ?: "",
                    totalQuestions = (call.argument<Number>("totalQuestions")?.toInt() ?: 0).coerceAtLeast(0),
                    firstTryCorrect = (call.argument<Number>("firstTryCorrect")?.toInt() ?: 0).coerceAtLeast(0),
                    fastGuessCount = (call.argument<Number>("fastGuessCount")?.toInt() ?: 0).coerceAtLeast(0),
                    wrongWords = wrongWords,
                    passed = call.argument<Boolean>("passed") ?: false,
                    creditedSeconds = (call.argument<Number>("creditedSeconds")?.toInt() ?: 0).coerceAtLeast(0),
                    rewardReason = call.argument<String>("rewardReason") ?: "",
                    remainingSeconds = (call.argument<Number>("remainingSeconds")?.toInt() ?: 0).coerceAtLeast(0),
                )
                val recorded = telegramStore.recordSession(input, fallbackDay, now)
                val cfg = telegramStore.getConfig()
                if (recorded &&
                    cfg.isConfigured &&
                    cfg.sendAfterSession &&
                    cfg.pausedError == null &&
                    telegramStore.getQueueSnapshot().isNotEmpty()
                ) {
                    TelegramWorkScheduler.enqueueQueueDrain(appContext)
                }
                result.success(recorded)
            }
            else -> result.notImplemented()
        }
    }

    private fun uninstallGuardStatus(): Map<String, Any> = mapOf(
        // removeActiveAdmin chạy bất đồng bộ, nên vừa tắt xong quyền có thể vẫn còn hiện là bật.
        "active" to (UninstallGuard.isWanted(appContext) && UninstallGuard.isAdminActive(appContext)),
        "wanted" to UninstallGuard.isWanted(appContext),
    )

    private fun writeBackupTo(uri: Uri, save: PendingSave) {
        ioExecutor.execute {
            val resolver = appContext.contentResolver
            val written = try {
                // "wt" để ghi đè trọn vẹn khi phụ huynh chọn lại đúng file cũ dài hơn.
                resolver.openOutputStream(uri, "wt")?.use { it.write(save.bytes) } != null
            } catch (_: Exception) {
                false
            }
            mainHandler.post {
                if (written) {
                    save.result.success(true)
                } else {
                    save.result.error(
                        "SAVE_FAILED",
                        "Không ghi được file sao lưu. Hãy chọn nơi lưu khác.",
                        null,
                    )
                }
            }
        }
    }

    private fun copyUriToTempZip(uri: Uri, result: MethodChannel.Result) {
        ioExecutor.execute {
            val outFile = File(
                appContext.cacheDir,
                "${PICK_FILE_PREFIX}${System.currentTimeMillis()}.zip",
            )
            cleanupStalePickedZipFiles(appContext.cacheDir, keepFileName = outFile.name)
            try {
                val input = appContext.contentResolver.openInputStream(uri)
                if (input == null) {
                    mainHandler.post {
                        result.error("READ_FAILED", "Không đọc được file đã chọn.", null)
                    }
                    return@execute
                }
                var totalBytes = 0L
                input.use { stream ->
                    FileOutputStream(outFile).use { output ->
                        val buffer = ByteArray(32 * 1024)
                        while (true) {
                            val read = stream.read(buffer)
                            if (read <= 0) break
                            totalBytes += read
                            if (totalBytes > MAX_ZIP_BYTES) {
                                outFile.delete()
                                mainHandler.post {
                                    result.error(
                                        "FILE_TOO_LARGE",
                                        "File zip vượt quá giới hạn 100 MB.",
                                        null,
                                    )
                                }
                                return@execute
                            }
                            output.write(buffer, 0, read)
                        }
                    }
                }
                mainHandler.post { result.success(outFile.absolutePath) }
            } catch (_: Exception) {
                outFile.delete()
                mainHandler.post {
                    result.error("READ_FAILED", "Không đọc được file đã chọn.", null)
                }
            }
        }
    }

    companion object {
        const val CHANNEL_PARENT = "vn.kidguard/parent"
        private const val REQUEST_CODE_PICK_ZIP = 4104
        private const val REQUEST_CODE_SAVE_BACKUP = 4105
        private const val MAX_ZIP_BYTES = 100L * 1024L * 1024L
        private const val PICK_FILE_PREFIX = "beartime_pick_"

        fun cleanupStalePickedZipFiles(cacheDir: File, keepFileName: String? = null) {
            try {
                val files = cacheDir.listFiles() ?: return
                for (file in files) {
                    if (file.isFile &&
                        file.name.startsWith(PICK_FILE_PREFIX) &&
                        file.name.endsWith(".zip") &&
                        file.name != keepFileName
                    ) {
                        file.delete()
                    }
                }
            } catch (_: RuntimeException) {
                // Bỏ qua lỗi dọn cache phụ.
            }
        }
    }
}
