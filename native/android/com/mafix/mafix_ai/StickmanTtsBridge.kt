
package com.mafix.mafix_ai

import android.content.Context
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

class StickmanTtsBridge(
    context: Context,
    private val onComplete: (String?) -> Unit
) {
    private var tts: TextToSpeech? = null
    private var ready = false

    init {
        tts = TextToSpeech(context.applicationContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                val engine = tts
                val language = engine?.setLanguage(Locale.US)
                ready = language != null &&
                    language != TextToSpeech.LANG_MISSING_DATA &&
                    language != TextToSpeech.LANG_NOT_SUPPORTED

                engine?.setSpeechRate(1.0f)
                engine?.setPitch(1.0f)

                engine?.setOnUtteranceProgressListener(
                    object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {}

                        override fun onDone(utteranceId: String?) {
                            onComplete(null)
                        }

                        @Deprecated("Deprecated in Java")
                        override fun onError(utteranceId: String?) {
                            onComplete("Speech generation failed")
                        }

                        override fun onError(
                            utteranceId: String?,
                            errorCode: Int
                        ) {
                            onComplete("Speech error: $errorCode")
                        }
                    }
                )
            } else {
                ready = false
            }
        }
    }

    fun isAvailable(): Boolean = ready

    fun speak(text: String): Boolean {
        if (!ready || text.isBlank()) return false

        val result = tts?.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "stickman_${System.currentTimeMillis()}"
        )

        return result == TextToSpeech.SUCCESS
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
