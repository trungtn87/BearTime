package com.trungtn87.beartime.guard

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.StateListDrawable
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
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.trungtn87.beartime.MainActivity
import com.trungtn87.beartime.R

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
            titleView?.text = "Hết phút rồi!"
            subtitleView?.text =
                "Hũ mật cạn nên gấu ngủ gật. Học một bài nhé, mỗi câu đúng là có thêm phút."
        }
    }

    private fun buildOverlayView(isForceLocked: Boolean): View {
        val title = TextView(appContext).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 38f)
            typeface = displayTypeface(800)
            gravity = Gravity.CENTER
        }
        titleView = title

        val subtitle = TextView(appContext).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 17f)
            typeface = assetTypeface("BeVietnamPro-SemiBold.ttf") ?: Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding(0, dp(6), 0, 0)
        }
        subtitleView = subtitle
        updateCopy(isForceLocked)

        val copy = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(28), dp(28), dp(28), dp(8))
            addView(title)
            addView(subtitle)
        }

        val bear = ImageView(appContext).apply {
            setImageResource(R.drawable.lock_bear)
            scaleType = ImageView.ScaleType.FIT_END
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }

        val scenePart = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            addView(copy, LinearLayout.LayoutParams(MATCH, 0, 1f))
            addView(bear, LinearLayout.LayoutParams(WRAP, dp(200)))
        }

        val sheet = LinearLayout(appContext).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            addView(
                chunkyButton("Học ngay để mở thêm phút", 20f, HONEY, HONEY_EDGE) { openQuiz() },
                LinearLayout.LayoutParams(MATCH, WRAP),
            )
            addView(
                chunkyButton("Về màn hình chính", 17f, Color.WHITE, PLAIN_EDGE) { goHome() },
                LinearLayout.LayoutParams(MATCH, WRAP).apply { topMargin = dp(12) },
            )
        }

        val content = LinearLayout(appContext).apply {
            addView(scenePart)
            addView(sheet)
        }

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

            // Game và video thường xoay ngang, nên xếp lại khi kích thước đổi.
            override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
                super.onSizeChanged(w, h, oldw, oldh)
                post { arrange(content, scenePart, bear, sheet, w, h) }
            }
        }.apply {
            background = DuskForestDrawable(resources.displayMetrics.density)
            isClickable = true
            isFocusable = true
            isFocusableInTouchMode = true
        }

        val metrics = appContext.resources.displayMetrics
        arrange(content, scenePart, bear, sheet, metrics.widthPixels, metrics.heightPixels)
        root.addView(content, FrameLayout.LayoutParams(MATCH, MATCH))
        return root
    }

    /** Dọc: gấu ngồi trên tấm thẻ nút bấm. Ngang: gấu bên trái, nút bên phải. */
    private fun arrange(
        content: LinearLayout,
        scenePart: LinearLayout,
        bear: ImageView,
        sheet: LinearLayout,
        width: Int,
        height: Int,
    ) {
        val landscape = width > height
        val pad = dp(20)
        val navBar = navigationBarHeight()
        content.orientation = if (landscape) LinearLayout.HORIZONTAL else LinearLayout.VERTICAL
        scenePart.layoutParams = if (landscape) {
            LinearLayout.LayoutParams(0, MATCH, 1f)
        } else {
            LinearLayout.LayoutParams(MATCH, 0, 1f)
        }
        sheet.layoutParams = if (landscape) {
            LinearLayout.LayoutParams(0, MATCH, 1f)
        } else {
            LinearLayout.LayoutParams(MATCH, WRAP)
        }
        // Cửa sổ phủ vẽ cả dưới thanh điều hướng, nên chừa chỗ để nút không bị che.
        sheet.setPadding(
            pad,
            pad,
            if (landscape) pad + navBar else pad,
            if (landscape) pad else pad + navBar,
        )
        val r = dp(28).toFloat()
        sheet.background = GradientDrawable().apply {
            setColor(Color.WHITE)
            cornerRadii = if (landscape) {
                floatArrayOf(r, r, 0f, 0f, 0f, 0f, r, r)
            } else {
                floatArrayOf(r, r, r, r, 0f, 0f, 0f, 0f)
            }
        }
        bear.layoutParams = LinearLayout.LayoutParams(
            WRAP,
            (height * if (landscape) 0.42f else 0.27f).toInt(),
        )
        bear.adjustViewBounds = true
    }

    private fun chunkyButton(
        label: String,
        textSp: Float,
        face: Int,
        edge: Int,
        onClick: () -> Unit,
    ): Button {
        val depth = dp(5)
        fun layer(pressed: Boolean): LayerDrawable {
            fun shape(color: Int) = GradientDrawable().apply {
                setColor(color)
                cornerRadius = dp(18).toFloat()
            }
            val faceShape = shape(face).apply { setStroke(dp(2), edge) }
            return LayerDrawable(arrayOf(shape(edge), faceShape)).apply {
                val drop = if (pressed) depth - dp(1) else 0
                setLayerInset(0, 0, drop, 0, 0)
                setLayerInset(1, 0, drop, 0, depth - drop)
            }
        }
        return Button(appContext).apply {
            text = label
            isAllCaps = false
            setTextColor(INK)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, textSp)
            typeface = displayTypeface(700)
            stateListAnimator = null
            background = StateListDrawable().apply {
                addState(intArrayOf(android.R.attr.state_pressed), layer(true))
                addState(intArrayOf(), layer(false))
            }
            setPadding(dp(14), dp(12), dp(14), dp(12) + depth)
            setOnClickListener { onClick() }
        }
    }

    private fun navigationBarHeight(): Int {
        val res = appContext.resources
        val id = res.getIdentifier("navigation_bar_height", "dimen", "android")
        return if (id > 0) res.getDimensionPixelSize(id) else dp(48)
    }

    /** Phông chữ dùng chung file với giao diện Flutter; thiếu file thì dùng phông hệ thống. */
    private fun assetTypeface(fileName: String, weight: Int? = null): Typeface? = try {
        Typeface.Builder(appContext.assets, "flutter_assets/assets/fonts/$fileName")
            .apply { if (weight != null) setFontVariationSettings("'wght' $weight") }
            .build()
    } catch (_: RuntimeException) {
        null
    }

    private fun displayTypeface(weight: Int): Typeface =
        assetTypeface("Baloo2.ttf", weight) ?: Typeface.DEFAULT_BOLD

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

    private companion object {
        const val MATCH = LinearLayout.LayoutParams.MATCH_PARENT
        const val WRAP = LinearLayout.LayoutParams.WRAP_CONTENT
        val INK = Color.parseColor("#16324A")
        val HONEY = Color.parseColor("#FFC02E")
        val HONEY_EDGE = Color.parseColor("#E09600")
        val PLAIN_EDGE = Color.parseColor("#BFDDE3")
    }
}
