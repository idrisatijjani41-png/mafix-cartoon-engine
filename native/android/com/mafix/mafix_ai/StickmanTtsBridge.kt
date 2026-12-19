package com.mafix.mafix_ai

import android.content.Context
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

class StickmanTtsBridge(
    context: Context
) : TextToSpeech.OnInitListener {

    private var initialized = false
    private var ready = false

    private val textToSpeech = TextToSpeech(
        context.applicationContext,
        this
    )

    override fun onInit(status: Int) {
        initialized = true
        ready = status == TextToSpeech.SUCCESS
    }

    fun isAvailable(): Boolean {
        return initialized && ready
    }

    fun speak(
        text: String,
        language: String = "en-US",
        speechRate: Float = 0.9f,
        pitch: Float = 1.0f
    ): Boolean {
        if (!isAvailable() || text.isBlank()) {
            return false
        }

        val locale = Locale.forLanguageTag(language)
        val languageResult = textToSpeech.setLanguage(locale)

        if (
            languageResult == TextToSpeech.LANG_MISSING_DATA ||
            languageResult == TextToSpeech.LANG_NOT_SUPPORTED
        ) {
            return false
        }

        textToSpeech.setSpeechRate(speechRate.coerceIn(0.5f, 2.0f))
        textToSpeech.setPitch(pitch.coerceIn(0.5f, 2.0f))

        return textToSpeech.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "MAFIX_STICKMAN_${System.currentTimeMillis()}"
        ) == TextToSpeech.SUCCESS
    }

    fun stop() {
        if (initialized) {
            textToSpeech.stop()
        }
    }

    fun release() {
        if (initialized) {
            textToSpeech.stop()
        }
        textToSpeech.shutdown()
        initialized = false
        ready = false
    }
}
