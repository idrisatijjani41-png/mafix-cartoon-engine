
package com.mafix.mafix_ai

import android.content.Context
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.io.File
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class StickmanTtsBridge(
    context: Context
) : TextToSpeech.OnInitListener {

    private val initializationLatch = CountDownLatch(1)

    private var initialized = false
    private var ready = false

    private val textToSpeech = TextToSpeech(
        context.applicationContext,
        this
    )

    override fun onInit(status: Int) {
        initialized = true
        ready = status == TextToSpeech.SUCCESS
        initializationLatch.countDown()
    }

    fun isAvailable(): Boolean {
        return initialized && ready
    }

    private fun waitUntilReady(): Boolean {
        if (initialized) return ready

        return try {
            initializationLatch.await(15, TimeUnit.SECONDS) &&
                ready
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            false
        }
    }

    private fun configureVoice(
        language: String,
        speechRate: Float,
        pitch: Float
    ): Boolean {
        if (!waitUntilReady()) return false

        val locale = Locale.forLanguageTag(language)

        val languageResult = textToSpeech.setLanguage(locale)

        if (
            languageResult == TextToSpeech.LANG_MISSING_DATA ||
            languageResult == TextToSpeech.LANG_NOT_SUPPORTED
        ) {
            return false
        }

        textToSpeech.setSpeechRate(
            speechRate.coerceIn(0.5f, 2.0f)
        )

        textToSpeech.setPitch(
            pitch.coerceIn(0.5f, 2.0f)
        )

        return true
    }

    fun speak(
        text: String,
        language: String = "en-US",
        speechRate: Float = 0.9f,
        pitch: Float = 1.0f
    ): Boolean {
        if (text.isBlank()) return false

        if (!configureVoice(language, speechRate, pitch)) {
            return false
        }

        return textToSpeech.speak(
            text,
            TextToSpeech.QUEUE_FLUSH,
            null,
            "MAFIX_STICKMAN_${System.currentTimeMillis()}"
        ) == TextToSpeech.SUCCESS
    }

    /**
     * Converts dialogue into an audio file.
     * The returned file can later be combined with the MP4 video.
     */
    fun synthesizeToFile(
        text: String,
        outputFile: File,
        language: String = "en-US",
        speechRate: Float = 0.9f,
        pitch: Float = 1.0f
    ): String {
        require(text.isNotBlank()) {
            "Dialogue text is empty."
        }

        require(configureVoice(language, speechRate, pitch)) {
            "Android TextToSpeech is not ready or language is unavailable."
        }

        outputFile.parentFile?.mkdirs()

        if (outputFile.exists()) {
            outputFile.delete()
        }

        val completed = CountDownLatch(1)
        val succeeded = AtomicBoolean(false)

        val utteranceId =
            "MAFIX_AUDIO_${System.currentTimeMillis()}"

        textToSpeech.setOnUtteranceProgressListener(
            object : UtteranceProgressListener() {

                override fun onStart(id: String?) {
                    // Synthesis has started.
                }

                override fun onDone(id: String?) {
                    if (id == utteranceId) {
                        succeeded.set(true)
                        completed.countDown()
                    }
                }

                override fun onError(id: String?) {
                    if (id == utteranceId) {
                        succeeded.set(false)
                        completed.countDown()
                    }
                }

                override fun onError(
                    id: String?,
                    errorCode: Int
                ) {
                    if (id == utteranceId) {
                        succeeded.set(false)
                        completed.countDown()
                    }
                }
            }
        )

        val requestResult = textToSpeech.synthesizeToFile(
            text,
            Bundle(),
            outputFile,
            utteranceId
        )

        require(requestResult == TextToSpeech.SUCCESS) {
            "Android TTS could not start audio synthesis."
        }

        val finished = try {
            completed.await(120, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            false
        }

        require(finished && succeeded.get()) {
            "TTS audio synthesis failed or timed out."
        }

        require(
            outputFile.exists() && outputFile.length() > 0
        ) {
            "Generated audio file is missing or empty."
        }

        return outputFile.absolutePath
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
