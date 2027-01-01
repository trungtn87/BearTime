package com.trungtn87.beartime.uninstall

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.text.InputFilter
import android.text.InputType
import android.view.Gravity
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import com.trungtn87.beartime.parent.ParentPinStore
import com.trungtn87.beartime.parent.PinLockoutPolicy
import com.trungtn87.beartime.telegram.SecurityAlertPolicy
import com.trungtn87.beartime.telegram.SecurityAlerts
import com.trungtn87.beartime.telegram.SecurityEvent

/** Màn hình hỏi mã PIN, mở đè lên màn hình tắt quyền quản trị hoặc hộp thoại gỡ app. */
class UninstallGateActivity : Activity() {
    private lateinit var pinInput: EditText
    private lateinit var message: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)

        val pad = dp(24)
        val column = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(pad, pad, pad, pad)
        }
        column.addView(text("Cần mã PIN phụ huynh", 24f, bold = true))
        column.addView(
            text(
                "BearTime đang được bảo vệ. Nhập mã PIN để tắt bảo vệ hoặc gỡ ứng dụng.",
                16f,
            ),
        )
        pinInput = EditText(this).apply {
            inputType = InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_VARIATION_PASSWORD
            filters = arrayOf(InputFilter.LengthFilter(PinLockoutPolicy.MAX_PIN_LENGTH))
            hint = "Mã PIN"
            textSize = 22f
            gravity = Gravity.CENTER
            imeOptions = EditorInfo.IME_ACTION_DONE
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_DONE) submit()
                actionId == EditorInfo.IME_ACTION_DONE
            }
        }
        column.addView(pinInput, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))
        message = text("", 15f).apply { setTextColor(Color.parseColor("#B3261E")) }
        column.addView(message)
        column.addView(button("Xác nhận") { submit() })
        column.addView(button("Quay lại") { leave() })

        setContentView(
            ScrollView(this).apply {
                setBackgroundColor(Color.parseColor("#FFF8F1"))
                isFillViewport = true
                fitsSystemWindows = true
                addView(column)
            },
        )
        pinInput.requestFocus()
    }

    private fun submit() {
        val store = ParentPinStore.getInstance(this)
        val before = store.getPinStatus()
        val res = store.verifyPin(pinInput.text.toString())
        pinInput.text.clear()
        if (res.errorCode != null) {
            message.text = res.errorMessage
            return
        }
        if (res.verified) {
            UninstallGuard.allowTemporarily()
            SecurityAlerts.report(this, SecurityEvent.UninstallUnlocked)
            Toast.makeText(
                this,
                "Đã mở khóa 2 phút. Bạn có thể tắt bảo vệ hoặc gỡ BearTime.",
                Toast.LENGTH_LONG,
            ).show()
            finishAndRemoveTask()
            return
        }
        SecurityAlerts.report(
            this,
            SecurityAlertPolicy.eventForCheck(before, res.status, matched = false),
        )
        message.text = if (res.status.lockedRemainingMs > 0L) {
            "Sai quá 5 lần. Thử lại sau ${(res.status.lockedRemainingMs + 999L) / 1_000L} giây."
        } else {
            "Mã PIN chưa đúng. Còn ${res.status.attemptsLeft} lần thử."
        }
    }

    private fun leave() {
        UninstallGuard.dismissGate()
        startActivity(
            Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_HOME)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        finishAndRemoveTask()
    }

    @Deprecated("Nút quay lại phải về màn hình chính, không về màn hình tắt bảo vệ")
    override fun onBackPressed() = leave()

    private fun text(value: String, size: Float, bold: Boolean = false) = TextView(this).apply {
        text = value
        textSize = size
        gravity = Gravity.CENTER
        setTextColor(Color.parseColor("#2B1D12"))
        if (bold) setTypeface(typeface, android.graphics.Typeface.BOLD)
        setPadding(0, dp(8), 0, dp(8))
    }

    private fun button(label: String, onClick: () -> Unit) = Button(this).apply {
        text = label
        isAllCaps = false
        setOnClickListener { onClick() }
        layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()
}
