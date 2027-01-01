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
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Kênh `vn.kidguard/parent` xử lý xác thực PIN, miễn trừ tạm trình chọn file và chọn file `.zip`.
 */
class ParentMethodHandler(
    context: Context,
    private val pinStore: ParentPinStore = ParentPinStore.getInstance(context),
    private val activityProvider: () -> Activity? = { null },
    private val elapsedRealtimeProvider: () -> Long = { SystemClock.elapsedRealtime() },
) : MethodChannel.MethodCallHandler {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val exemptResolver = ExemptPackagesResolver(appContext)

    private var channel: MethodChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null

    @Volatile
    private var parentSessionUnlocked: Boolean = false

    fun isParentSessionUnlocked(): Boolean = parentSessionUnlocked

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_PARENT).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        parentSessionUnlocked = false
        TemporaryFilePickExemption.shared.clear()
        pendingPickResult?.success(null)
        pendingPickResult = null
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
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
                val res = pinStore.verifyPin(pin)
                if (res.errorCode != null) {
                    result.error(res.errorCode, res.errorMessage ?: "Mã PIN không hợp lệ.", null)
                } else {
                    if (res.verified) {
                        parentSessionUnlocked = true
                    }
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
                val res = pinStore.changePin(oldPin, newPin)
                if (res.errorCode != null) {
                    result.error(res.errorCode, res.errorMessage ?: "Không thể đổi mã PIN.", null)
                } else {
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
                if (pendingPickResult != null) {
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
            else -> result.notImplemented()
        }
    }

    private fun copyUriToTempZip(uri: Uri, result: MethodChannel.Result) {
        ioExecutor.execute {
            val outFile = File(
                appContext.cacheDir,
                "beartime_pick_${System.currentTimeMillis()}.zip",
            )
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
        private const val MAX_ZIP_BYTES = 100L * 1024L * 1024L
    }
}
