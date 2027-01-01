package com.trungtn87.beartime.parent

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Kênh `vn.kidguard/parent` xử lý xác thực PIN và các chức năng khu vực phụ huynh.
 */
class ParentMethodHandler(
    context: Context,
    private val pinStore: ParentPinStore = ParentPinStore.getInstance(context),
) : MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null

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
        channel?.setMethodCallHandler(null)
        channel = null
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
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL_PARENT = "vn.kidguard/parent"
    }
}
