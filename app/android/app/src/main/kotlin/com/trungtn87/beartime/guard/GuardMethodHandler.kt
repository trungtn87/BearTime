package com.trungtn87.beartime.guard

import android.app.Activity
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Cầu nối Flutter và lõi khóa. Tên kênh phải khớp với `guard_bridge.dart`. */
class GuardMethodHandler(
    context: Context,
    private val store: GuardStateStore,
    private val activityProvider: () -> Activity? = { null },
    private val isDebugBuild: Boolean =
        (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())

    private var controlChannel: MethodChannel? = null
    private var stateChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var listening = false

    private val storeListener: (GuardState) -> Unit = { state ->
        emitStateOnMainThread(state)
    }

    fun register(messenger: BinaryMessenger) {
        controlChannel = MethodChannel(messenger, CHANNEL_CONTROL).also {
            it.setMethodCallHandler(this)
        }
        stateChannel = EventChannel(messenger, CHANNEL_STATE).also {
            it.setStreamHandler(this)
        }
    }

    fun detach() {
        if (listening) {
            store.removeListener(storeListener)
            listening = false
        }
        eventSink = null
        controlChannel?.setMethodCallHandler(null)
        stateChannel?.setStreamHandler(null)
        controlChannel = null
        stateChannel = null
    }

    fun dispatchNavigation(route: String) {
        if (route.isBlank()) return
        runOnMainThread {
            controlChannel?.invokeMethod("openRoute", mapOf("route" to route))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "addRewardSeconds" -> {
                when (val checked = GuardMethodValidator.validateAddRewardSeconds(
                    call.argument<Any?>("seconds"),
                )) {
                    is ValidationResult.Ok -> {
                        val updated = store.addRewardSeconds(checked.value)
                        result.success(updated.toMap())
                    }
                    is ValidationResult.Err -> result.error(checked.code, checked.message, null)
                }
            }
            "adjustRemainingSeconds" -> {
                when (val checked = GuardMethodValidator.validateAdjustRemainingSeconds(
                    call.argument<Any?>("delta"),
                )) {
                    is ValidationResult.Ok -> {
                        val adjusted = store.adjustRemainingSeconds(checked.value)
                        result.success(adjusted.toMap())
                    }
                    is ValidationResult.Err -> result.error(checked.code, checked.message, null)
                }
            }
            "setForceLocked" -> {
                when (val checked = GuardMethodValidator.validateSetForceLocked(
                    call.argument<Any?>("locked"),
                )) {
                    is ValidationResult.Ok -> {
                        val updated = store.setForceLocked(checked.value)
                        result.success(updated.toMap())
                    }
                    is ValidationResult.Err -> result.error(checked.code, checked.message, null)
                }
            }
            "setDebugRemainingSeconds" -> {
                when (val checked = GuardMethodValidator.validateSetDebugRemainingSeconds(
                    raw = call.argument<Any?>("seconds"),
                    isDebugBuild = isDebugBuild,
                )) {
                    is ValidationResult.Ok -> {
                        val updated = store.setDebugRemainingSeconds(checked.value)
                        result.success(updated.toMap())
                    }
                    is ValidationResult.Err -> result.error(checked.code, checked.message, null)
                }
            }
            "getPermissionsStatus" -> {
                result.success(GuardPermissionsHelper.getPermissionsStatusMap(appContext))
            }
            "openPermissionSettings" -> {
                when (val checked = GuardMethodValidator.validatePermissionName(
                    call.argument<Any?>("permission"),
                )) {
                    is ValidationResult.Ok -> {
                        val opened = GuardPermissionsHelper.openPermissionSettings(
                            context = appContext,
                            activity = activityProvider(),
                            permission = checked.value,
                        )
                        result.success(opened)
                    }
                    is ValidationResult.Err -> result.error(checked.code, checked.message, null)
                }
            }
            "startGuardService" -> {
                result.success(TimeGuardService.start(appContext))
            }
            "getState" -> {
                result.success(store.load().toMap())
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
        if (!listening) {
            store.addListener(storeListener)
            listening = true
        }
        emitStateOnMainThread(store.load())
    }

    override fun onCancel(arguments: Any?) {
        if (listening) {
            store.removeListener(storeListener)
            listening = false
        }
        eventSink = null
    }

    private fun emitStateOnMainThread(state: GuardState) {
        val payload = state.toMap()
        runOnMainThread {
            eventSink?.success(payload)
        }
    }

    private fun runOnMainThread(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    companion object {
        const val CHANNEL_CONTROL = "vn.kidguard/control"
        const val CHANNEL_STATE = "vn.kidguard/state"
    }
}
