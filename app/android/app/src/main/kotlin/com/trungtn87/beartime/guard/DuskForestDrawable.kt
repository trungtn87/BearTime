package com.trungtn87.beartime.guard

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Shader
import android.graphics.drawable.Drawable
import java.util.Random
import kotlin.math.PI
import kotlin.math.sin

/** Nền rừng lúc chạng vạng cho màn hình khóa, khớp với `ForestScene` bên Flutter. */
internal class DuskForestDrawable(private val density: Float) : Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun draw(canvas: Canvas) {
        val w = bounds.width().toFloat()
        val h = bounds.height().toFloat()
        if (w <= 0f || h <= 0f) return

        paint.shader = LinearGradient(
            0f, 0f, 0f, h,
            Color.parseColor("#1E2A5A"), Color.parseColor("#55578F"),
            Shader.TileMode.CLAMP,
        )
        canvas.drawRect(0f, 0f, w, h, paint)
        paint.shader = null

        val random = Random(7)
        repeat(36) {
            paint.color = Color.argb(90 + random.nextInt(130), 255, 255, 255)
            canvas.drawCircle(
                random.nextFloat() * w,
                random.nextFloat() * h * 0.6f,
                (0.8f + random.nextFloat() * 1.3f) * density,
                paint,
            )
        }
        paint.color = Color.parseColor("#FFE9AE")
        canvas.drawCircle(w * 0.84f, h * 0.13f, 20 * density, paint)

        drawHill(canvas, w, h, 0.66f, 14f, 0.4f, "#3F5B86")
        drawHill(canvas, w, h, 0.77f, 10f, 2.4f, "#2B4A6B")
        drawHill(canvas, w, h, 0.88f, 7f, 4.2f, "#1B3A52")
    }

    private fun drawHill(
        canvas: Canvas,
        w: Float,
        h: Float,
        level: Float,
        amplitude: Float,
        phase: Float,
        color: String,
    ) {
        val path = Path().apply { moveTo(0f, h) }
        for (i in 0..48) {
            val t = i / 48f
            val wave = sin(t * PI.toFloat() * 2 + phase) * amplitude * density
            path.lineTo(t * w, h * level + wave)
        }
        path.lineTo(w, h)
        path.close()
        paint.color = Color.parseColor(color)
        canvas.drawPath(path, paint)
    }

    override fun setAlpha(alpha: Int) = Unit

    override fun setColorFilter(colorFilter: ColorFilter?) = Unit

    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = PixelFormat.OPAQUE
}
