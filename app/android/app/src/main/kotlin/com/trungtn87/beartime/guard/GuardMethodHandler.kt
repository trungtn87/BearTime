package com.trungtn87.beartime.guard

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Cầu nối Flutter và lõi khóa. Tên kênh phải khớp với `guard_bridge.dart`. */
class GuardMethodHandler(private val store: GuardStateStore) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "vn.kidguard/control").setMethodCallHandler(this)
        EventChannel(messenger, "vn.kidguard/state").setStreamHandler(this)
    }

    // TODO(Phase 2): addRewardSeconds, setForceLocked, syncConfig, getInstalledApps, quyền.
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) =
        result.notImplemented()

    // TODO(Phase 2): phát lại mỗi khi TimeGuardService trừ giờ.
    override fun onListen(arguments: Any?, events: EventChannel.EventSink) =
        events.success(store.load().toMap())

    override fun onCancel(arguments: Any?) = Unit
}
