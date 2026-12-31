package com.trungtn87.beartime.guard

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.trungtn87.beartime.MainActivity

/**
 * Màn hình phủ `TYPE_APPLICATION_OVERLAY` khi hết phút hoặc khi phụ huynh khóa máy.
 *
 * - Hai nút: "Học ngay để mở thêm phút" (mở thẳng `/quiz`, kể cả khi BearTime đang chạy sẵn)
 *   và "Về màn hình chính".
 * - Không dùng `FLAG_SHOW_WHEN_LOCKED` để không che màn hình khóa hay cuộc gọi khẩn cấp.
 * - Mất quyền overlay sẽ bỏ qua an toàn, không crash.
 */
class OverlayLockManager(private val context: Context) {
    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val windowManager =
        appContext.getSystemService(Context.WINDOW_SERVICE) as? WindowManager

    private var overlayView: View? = null
    private var titleView: TextView? = null
    private var subtitleView: TextView? = null

    val isShowing: Boolean
        get() = overlayView != null

    fun show(isForceLocked: Boolean = false) {
        runOnMainThread {
            if (!Settings.canDrawOverlays(appContext)) {
                removeOverlaySafely()
                return@runOnMainThread
            }

            if (overlayView != null) {
                updateCopy(isForceLocked)
                return@runOnMainThread
            }

            val wm = windowManager ?: return@runOnMainThread
            val view = buildOverlayView(isForceLocked)
            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT,
            ).apply {
                gravity = Gravity.CENTER
            }

            try {
                wm.addView(view, params)
                overlayView = view
            } catch (_: SecurityException) {
                clearViewReferences()
            } catch (_: WindowManager.BadTokenException) {
                clearViewReferences()
            } catch (_: IllegalArgumentException) {
                clearViewReferences()
            } catch (_: IllegalStateException) {
                clearViewReferences()
            }
        }
    }

    fun hide() {
        runOnMainThread {
            removeOverlaySafely()
        }
    }

    private fun removeOverlaySafely() {
        val view = overlayView ?: return
        try {
            windowManager?.removeViewImmediate(view)
        } catch (_: IllegalArgumentException) {
            // View đã bị gỡ khỏi WindowManager trước đó.
        } catch (_: RuntimeException) {
            try {
                windowManager?.removeView(view)
            } catch (_: RuntimeException) {
                // Bỏ qua an toàn để không crash.
            }
        } finally {
            clearViewReferences()
        }
    }

    private fun clearViewReferences() {
        overlayView = null
        titleView = null
        subtitleView = null
    }

    private fun updateCopy(isForceLocked: Boolean) {
        if (isForceLocked) {
            titleView?.text = "Phụ huynh đang khóa máy"
            subtitleView?.text =
                "Thiết bị tạm khóa bởi phụ huynh. Bé có thể về màn hình chính hoặc vào BearTime để học bài."
        } else {
            titleView?.text = "Đã hết phút dùng máy!"
            subtitleView?.text =
                "Học một bài tiếng Anh trong BearTime để mở thêm phút sử dụng nhé."
        }
    }

    private fun buildOverlayView(isForceLocked: Boolean): View {
        val root = object : FrameLayout(appContext) {
            override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                    if (event.action == KeyEvent.ACTION_UP) {
                        goHome()
                    }
                    return true
                }
                return super.dispatchKeyEvent(event)
            }
        }.apply {
            setBackgroundColor(Color.parseColor("#F524180E"))
            isClickable = true
            isFocusable = true
            isFocusableInTouchMode = true
            val pad = dp(24)
            setPadding(pad, pad, pad, pad)
        }

        val card = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            val pad = dp(24)
            setPadding(pad, dp(28), pad, dp(24))
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#FFF8F1"))
                cornerRadius = dp(24).toFloat()
            }
            elevation = dp(8).toFloat()
        }

        val badge = TextView(appContext).apply {
            text = "BearTime"
            setTextColor(Color.parseColor("#8D5A2B"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.DEFAULT_BOLD
        }

        val title = TextView(appContext).apply {
            setTextColor(Color.parseColor("#2B1D12"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 24f)
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(8)
            }
        }
        titleView = title

        val subtitle = TextView(appContext).apply {
            setTextColor(Color.parseColor("#5C4634"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(12)
                bottomMargin = dp(24)
            }
        }
        subtitleView = subtitle
        updateCopy(isForceLocked)

        val learnButton = Button(appContext).apply {
            text = "Học ngay để mở thêm phút"
            isAllCaps = false
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 16f)
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#8D5A2B"))
                cornerRadius = dp(14).toFloat()
            }
            setPadding(dp(16), dp(14), dp(16), dp(14))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
            setOnClickListener { openQuiz() }
        }

        val homeButton = Button(appContext).apply {
            text = "Về màn hình chính"
            isAllCaps = false
            setTextColor(Color.parseColor("#8D5A2B"))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply {
                setColor(Color.TRANSPARENT)
                setStroke(dp(2), Color.parseColor("#8D5A2B"))
                cornerRadius = dp(14).toFloat()
            }
            setPadding(dp(16), dp(12), dp(16), dp(12))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                topMargin = dp(12)
            }
            setOnClickListener { goHome() }
        }

        card.addView(badge)
        card.addView(title)
        card.addView(subtitle)
        card.addView(learnButton)
        card.addView(homeButton)

        val cardParams = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.WRAP_CONTENT,
            Gravity.CENTER,
        )
        root.addView(card, cardParams)
        return root
    }

    private fun openQuiz() {
        hide()
        val intent = MainActivity.createOpenRouteIntent(appContext, MainActivity.ROUTE_QUIZ)
        try {
            appContext.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            // Bỏ qua an toàn nếu không tìm thấy Activity.
        } catch (_: SecurityException) {
            // Bỏ qua an toàn nếu hệ thống từ chối khởi chạy.
        }
    }

    private fun goHome() {
        hide()
        val homeIntent = Intent(Intent.ACTION_MAIN).apply {
            addCategory(Intent.CATEGORY_HOME)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            appContext.startActivity(homeIntent)
        } catch (_: ActivityNotFoundException) {
            // Bỏ qua an toàn.
        } catch (_: SecurityException) {
            // Bỏ qua an toàn.
        }
    }

    private fun runOnMainThread(block: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            block()
        } else {
            mainHandler.post(block)
        }
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        appContext.resources.displayMetrics,
    ).toInt()
}
