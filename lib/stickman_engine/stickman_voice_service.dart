
package com.mafix.mafix_ai

import android.content.Context
import android.speech.tts.TextToSpeech
import java.util.Locale

class StickmanTtsBridge(context: Context) {

    private var ready = false
    private var tts: TextToSpeech? = null

    init {
        tts = TextToSpeech(context.applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val language = tts?.setLanguage(Locale.US)
                ready = language != null &&
                    language != TextToSpeech.LANG_MISSING_DATA &&
                    language != TextToSpeech.LANG_NOT_SUPPORTED
            }
        }
    }

    fun isAvailable(): Boolean = ready

    fun speak(
        text: String,
        language: String = "en-US",
        speechRate: Float = 0.9f,
        pitch: Float = 1.0f
    ): Boolean {
        val engine = tts ?: return false
        if (!ready || text.isBlank()) return false

        val locale = when (language.lowercase()) {
            "en-gb" -> Locale.UK
            "en-us" -> Locale.US
            else -> Locale.US
        }

        val languageResult = engine.setLanguage(locale)
        if (languageResult == TextToSpeech.LANG_MISSING_DATA ||
            languageResult == TextToSpeech.LANG_NOT_SUPPORTED) {
            return false
        }

        engine.setSpeechRate(speechRate.coerceIn(0.5f, 2.0f))
        engine.setPitch(pitch.coerceIn(0.5f, 2.0f))

        return engine.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "stickman_${System.currentTimeMillis()}"
        ) == TextToSpeech.SUCCESS
    }

    fun stop() {
        tts?.stop()
    }

    fun release() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        ready = false
    }
}
