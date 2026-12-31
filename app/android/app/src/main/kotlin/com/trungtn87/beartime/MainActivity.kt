package com.trungtn87.beartime

import com.trungtn87.beartime.guard.GuardMethodHandler
import com.trungtn87.beartime.guard.GuardStateStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        GuardMethodHandler(GuardStateStore(applicationContext))
            .register(flutterEngine.dartExecutor.binaryMessenger)
    }
}
