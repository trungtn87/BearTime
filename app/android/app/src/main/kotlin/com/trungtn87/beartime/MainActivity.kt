package com.trungtn87.beartime

import android.content.Context
import android.content.Intent
import com.trungtn87.beartime.audio.OfflineTtsHandler
import com.trungtn87.beartime.guard.GuardMethodHandler
import com.trungtn87.beartime.guard.GuardStateStore
import com.trungtn87.beartime.parent.ParentMethodHandler
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var guardHandler: GuardMethodHandler? = null
    private var ttsHandler: OfflineTtsHandler? = null
    private var parentHandler: ParentMethodHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        guardHandler?.detach()
        guardHandler = GuardMethodHandler(
            context = applicationContext,
            store = GuardStateStore.getInstance(applicationContext),
            activityProvider = { this },
        ).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }
        ttsHandler?.detach()
        ttsHandler = OfflineTtsHandler(applicationContext).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }
        parentHandler?.detach()
        parentHandler = ParentMethodHandler(
            context = applicationContext,
            activityProvider = { this },
        ).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }
    }

    @Deprecated("Overrides FlutterActivity.onActivityResult for SAF document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (parentHandler?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun getInitialRoute(): String {
        val target = intent?.getStringExtra(EXTRA_TARGET_ROUTE)
        if (!target.isNullOrBlank()) {
            return target
        }
        return super.getInitialRoute() ?: "/"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val target = intent.getStringExtra(EXTRA_TARGET_ROUTE)
        if (!target.isNullOrBlank()) {
            intent.removeExtra(EXTRA_TARGET_ROUTE)
            guardHandler?.dispatchNavigation(target)
        }
    }

    override fun onDestroy() {
        guardHandler?.detach()
        guardHandler = null
        ttsHandler?.detach()
        ttsHandler = null
        parentHandler?.detach()
        parentHandler = null
        super.onDestroy()
    }

    companion object {
        const val EXTRA_TARGET_ROUTE = "beartime_target_route"
        const val ROUTE_QUIZ = "/quiz"

        fun createOpenRouteIntent(context: Context, route: String): Intent {
            return Intent(context, MainActivity::class.java).apply {
                putExtra(EXTRA_TARGET_ROUTE, route)
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP,
                )
            }
        }
    }
}
