package com.trungtn87.beartime.audio

import android.content.Context
import android.speech.tts.TextToSpeech
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Dự phòng phát âm tiếng Anh offline bằng `android.speech.tts.TextToSpeech` khi file mp3 thiếu
 * hoặc `just_audio` không phát được.
 *
 * Viết trực tiếp bằng Kotlin 2.4 tương thích AGP 9.3, không cần plugin `flutter_tts` ngoài
 * và không thêm quyền mạng.
 */
class OfflineTtsHandler(
    context: Context,
) : MethodChannel.MethodCallHandler {

    private val appContext = context.applicationContext
    private var channel: MethodChannel? = null
    private var tts: TextToSpeech? = null
    private var initialized = false
    private var initializing = false
    private var pendingSpeak: PendingSpeak? = null

    private data class PendingSpeak(
        val text: String,
        val locale: Locale,
        val speechRate: Float,
    )

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_TTS).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pendingSpeak = null
        initialized = false
        initializing = false
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: RuntimeException) {
            // Bỏ qua an toàn khi giải phóng engine TTS.
        } finally {
            tts = null
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "speak" -> {
                val text = (call.argument<String>("text") ?: "").trim()
                if (text.isEmpty()) {
                    result.success(false)
                    return
                }
                val languageTag = call.argument<String>("language") ?: "en-US"
                val speechRate =
                    (call.argument<Number>("speechRate")?.toFloat() ?: 0.85f).coerceIn(0.4f, 1.5f)
                val locale = Locale.forLanguageTag(languageTag)
                speak(text, locale, speechRate)
                result.success(true)
            }
            "stop" -> {
                pendingSpeak = null
                try {
                    tts?.stop()
                } catch (_: RuntimeException) {
                    // Bỏ qua an toàn nếu TTS chưa khởi tạo xong.
                }
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun speak(text: String, locale: Locale, speechRate: Float) {
        val currentTts = tts
        if (initialized && currentTts != null) {
            speakNow(currentTts, text, locale, speechRate)
            return
        }
        pendingSpeak = PendingSpeak(text = text, locale = locale, speechRate = speechRate)
        if (initializing) return
        initializing = true
        try {
            tts = TextToSpeech(appContext) { status ->
                initializing = false
                if (status == TextToSpeech.SUCCESS) {
                    initialized = true
                    val queued = pendingSpeak
                    pendingSpeak = null
                    val readyTts = tts
                    if (queued != null && readyTts != null) {
                        speakNow(readyTts, queued.text, queued.locale, queued.speechRate)
                    }
                } else {
                    initialized = false
                    pendingSpeak = null
                }
            }
        } catch (_: RuntimeException) {
            initializing = false
            initialized = false
            pendingSpeak = null
        }
    }

    private fun speakNow(
        engine: TextToSpeech,
        text: String,
        locale: Locale,
        speechRate: Float,
    ) {
        try {
            val langResult = engine.isLanguageAvailable(locale)
            if (langResult >= TextToSpeech.LANG_AVAILABLE) {
                engine.language = locale
            } else {
                engine.language = Locale.US
            }
            engine.setSpeechRate(speechRate)
            engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "beartime_tts")
        } catch (_: RuntimeException) {
            // Bỏ qua an toàn nếu thiết bị không có giọng đọc offline.
        }
    }

    companion object {
        const val CHANNEL_TTS = "vn.kidguard/tts"
    }
}
