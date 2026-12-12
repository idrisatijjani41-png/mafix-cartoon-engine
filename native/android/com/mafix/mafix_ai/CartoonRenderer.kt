
package com.mafix.mafix_ai

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.view.Surface
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.abs

class CartoonRenderer(private val context: Context) {

    companion object {
        const val CHANNEL = "mafix/cartoon_renderer"
        private const val WIDTH = 720
        private const val HEIGHT = 1280
        private const val FPS = 24
        private const val MIME = "video/avc"
        private const val AAC_MIME = "audio/mp4a-latm"
        private const val MP3_MIME = "audio/mpeg"
    }

    private val cancelled = AtomicBoolean(false)
    private val backgroundCache = mutableMapOf<String, Bitmap>()

    fun cancel() {
        cancelled.set(true)
    }

    fun render(
        arguments: Map<String, Any?>,
        onProgress: (Double) -> Unit
    ): String {
        cancelled.set(false)

        val originalAudioPath = arguments["audioPath"]?.toString()
            ?.takeIf { it.isNotBlank() }
            ?: throw IllegalArgumentException(
                "An MP3 or AAC audio file is required."
            )

        require(File(originalAudioPath).exists()) {
            "Audio file does not exist"
        }

        val sourceDuration = getAudioDuration(originalAudioPath)
        require(sourceDuration >= 1.0) {
            "Audio duration is too short"
        }

        var convertedAudio: File? = null

        val originalMime = getAudioMime(originalAudioPath)
        val audioPath = when (originalMime) {
            AAC_MIME -> originalAudioPath

            MP3_MIME,
            "audio/mp4",
            "audio/opus",
            "audio/amr-wb",
            "audio/amr_nb",
            "audio/3gpp" -> {
                val converted = File(
                    context.cacheDir,
                    "mafix_audio_${System.currentTimeMillis()}.m4a"
                )
                onProgress(0.02)
                transcodeMp3ToAac(originalAudioPath, converted)
                convertedAudio = converted
                converted.absolutePath
            }

            else -> throw IllegalArgumentException(
                "Unsupported or incompatible audio codec. Detected: $originalMime"
            )
        }

        try {
            val duration = sourceDuration

            val characters = arguments["characters"] as? List<*>
                ?: emptyList<Any>()

            require(characters.isNotEmpty()) {
                "At least one character is required"
            }

            val output = File(
                context.cacheDir,
                "mafix_${System.currentTimeMillis()}.mp4"
            )

            val bitmaps = loadCharacters(characters)

            require(bitmaps.isNotEmpty()) {
                "No valid character images were found"
            }

            try {
                encodeVideo(
                    output = output,
                    audioPath = audioPath,
                    duration = duration,
                    characters = characters,
                    bitmaps = bitmaps,
                    arguments = arguments,
                    onProgress = onProgress
                )
            } finally {
                bitmaps.values.forEach {
                    if (!it.isRecycled) it.recycle()
                }
            }

            check(output.exists() && output.length() > 0) {
                "MP4 file was not created"
            }

            validateFinalMp4(output, sourceDuration)

            return output.absolutePath
        } finally {
            convertedAudio?.delete()
        }
    }

    private fun getAudioMime(path: String): String {
        val extractor = MediaExtractor()

        try {
            extractor.setDataSource(path)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("audio/")) {
                    return mime
                }
            }

            throw IllegalArgumentException("No audio track was found")
        } finally {
            extractor.release()
        }
    }

    fun getAudioDuration(path: String): Double {
        val extractor = MediaExtractor()

        try {
            extractor.setDataSource(path)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (!mime.startsWith("audio/")) continue

                val durationUs = if (
                    format.containsKey(MediaFormat.KEY_DURATION)
                ) {
                    format.getLong(MediaFormat.KEY_DURATION)
                } else {
                    0L
                }

                require(durationUs > 0) {
                    "Could not determine audio duration"
                }

                return durationUs / 1_000_000.0
            }

            throw IllegalArgumentException("No audio track was found")
        } finally {
            extractor.release()
        }
    }

    /**
     * Converts MP3 audio to AAC in an MP4 container.
     * This is needed because MP4 output uses AAC audio.
     */
    private fun transcodeMp3ToAac(
        inputPath: String,
        output: File
    ) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(inputPath)

            var sourceTrack = -1
            var sourceFormat: MediaFormat? = null

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("audio/")) {
                    sourceTrack = i
                    sourceFormat = format
                    break
                }
            }

            require(sourceTrack >= 0 && sourceFormat != null) {
                "The selected file does not contain an MP3 audio track."
            }

            extractor.selectTrack(sourceTrack)

            val sampleRate = sourceFormat.getInteger(
                MediaFormat.KEY_SAMPLE_RATE
            )
            val channels = sourceFormat.getInteger(
                MediaFormat.KEY_CHANNEL_COUNT
            )

            val decoderMime =
                sourceFormat.getString(MediaFormat.KEY_MIME)
                    ?: MP3_MIME

            decoder = MediaCodec.createDecoderByType(decoderMime)
            decoder.configure(sourceFormat, null, null, 0)
            decoder.start()

            val aacFormat = MediaFormat.createAudioFormat(
                AAC_MIME,
                sampleRate,
                channels
            ).apply {
                setInteger(
                    MediaFormat.KEY_AAC_PROFILE,
                    MediaCodecInfo.CodecProfileLevel.AACObjectLC
                )
                setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16 * 1024)
            }

            encoder = MediaCodec.createEncoderByType(AAC_MIME)
            encoder.configure(
                aacFormat,
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE
            )
            encoder.start()

            muxer = MediaMuxer(
                output.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )

            val decoderInfo = MediaCodec.BufferInfo()
            val encoderInfo = MediaCodec.BufferInfo()

            var decoderInputEnded = false
            var decoderOutputEnded = false
            var encoderInputEnded = false
            var encoderOutputEnded = false
            var audioTrack = -1

            while (!encoderOutputEnded) {
                if (cancelled.get()) {
                    throw InterruptedException("Audio conversion cancelled")
                }

                // Feed MP3 packets into the decoder.
                if (!decoderInputEnded) {
                    val inputIndex = decoder.dequeueInputBuffer(10_000)

                    if (inputIndex >= 0) {
                        val inputBuffer = decoder.getInputBuffer(inputIndex)
                            ?: throw IllegalStateException(
                                "Could not access MP3 decoder input buffer"
                            )

                        inputBuffer.clear()

                        val sampleSize = extractor.readSampleData(
                            inputBuffer,
                            0
                        )

                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                inputIndex,
                                0,
                                0,
                                0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            decoderInputEnded = true
                        } else {
                            decoder.queueInputBuffer(
                                inputIndex,
                                0,
                                sampleSize,
                                extractor.sampleTime,
                                0
                            )
                            extractor.advance()
                        }
                    }
                }

                // Read decoded PCM and feed it into the AAC encoder.
                if (!decoderOutputEnded) {
                    val outputIndex = decoder.dequeueOutputBuffer(
                        decoderInfo,
                        10_000
                    )

                    if (outputIndex >= 0) {
                        val pcmBuffer = decoder.getOutputBuffer(outputIndex)

                        if (decoderInfo.size > 0 && pcmBuffer != null) {
                            val encoderInputIndex =
                                encoder.dequeueInputBuffer(10_000)

                            if (encoderInputIndex < 0) {
                                decoder.releaseOutputBuffer(
                                    outputIndex,
                                    false
                                )
                                continue
                            }

                            val encoderInput =
                                encoder.getInputBuffer(encoderInputIndex)
                                    ?: throw IllegalStateException(
                                        "Could not access AAC encoder input buffer"
                                    )

                            encoderInput.clear()

                            pcmBuffer.position(decoderInfo.offset)
                            pcmBuffer.limit(
                                decoderInfo.offset + decoderInfo.size
                            )

                            require(
                                decoderInfo.size <= encoderInput.remaining()
                            ) {
                                "Decoded audio chunk is too large for AAC encoder"
                            }

                            encoderInput.put(pcmBuffer)

                            encoder.queueInputBuffer(
                                encoderInputIndex,
                                0,
                                decoderInfo.size,
                                decoderInfo.presentationTimeUs,
                                0
                            )
                        }

                        val decoderEos =
                            decoderInfo.flags and
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                        decoder.releaseOutputBuffer(outputIndex, false)

                        if (decoderEos) {
                            decoderOutputEnded = true
                        }
                    }
                }

                // Send the end-of-stream signal to the AAC encoder.
                if (decoderOutputEnded && !encoderInputEnded) {
                    val inputIndex = encoder.dequeueInputBuffer(10_000)

                    if (inputIndex >= 0) {
                        encoder.queueInputBuffer(
                            inputIndex,
                            0,
                            0,
                            0,
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM
                        )
                        encoderInputEnded = true
                    }
                }

                // Drain encoded AAC packets into the temporary MP4 file.
                var draining = true

                while (draining) {
                    val outputIndex = encoder.dequeueOutputBuffer(
                        encoderInfo,
                        10_000
                    )

                    when {
                        outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            draining = false
                        }

                        outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(audioTrack == -1) {
                                "AAC output format changed more than once"
                            }

                            audioTrack = muxer.addTrack(encoder.outputFormat)
                            muxer.start()
                            muxerStarted = true
                        }

                        outputIndex >= 0 -> {
                            val encodedBuffer =
                                encoder.getOutputBuffer(outputIndex)

                            if (
                                encodedBuffer != null &&
                                encoderInfo.size > 0 &&
                                muxerStarted &&
                                encoderInfo.flags and
                                    MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                            ) {
                                encodedBuffer.position(encoderInfo.offset)
                                encodedBuffer.limit(
                                    encoderInfo.offset + encoderInfo.size
                                )

                                muxer.writeSampleData(
                                    audioTrack,
                                    encodedBuffer,
                                    encoderInfo
                                )
                            }

                            val encoderEos =
                                encoderInfo.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                            encoder.releaseOutputBuffer(outputIndex, false)

                            if (encoderEos) {
                                encoderOutputEnded = true
                                draining = false
                            }
                        }
                    }
                }
            }

            check(muxerStarted) {
                "AAC conversion did not produce an audio track"
            }
        } finally {
            try {
                decoder?.stop()
            } catch (_: Exception) {
            }

            try {
                decoder?.release()
            } catch (_: Exception) {
            }

            try {
                encoder?.stop()
            } catch (_: Exception) {
            }

            try {
                encoder?.release()
            } catch (_: Exception) {
            }

            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {
            }

            try {
                muxer?.release()
            } catch (_: Exception) {
            }

            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun validateFinalMp4(
        file: File,
        sourceDurationSeconds: Double
    ) {
        require(file.exists() && file.length() > 0) {
            "Final MP4 was not created"
        }

        val extractor = MediaExtractor()
        var hasVideo = false
        var hasAudio = false
        var finalAudioDurationUs = 0L

        try {
            extractor.setDataSource(file.absolutePath)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("video/")) hasVideo = true
                if (mime.startsWith("audio/")) {
                    hasAudio = true
                    if (format.containsKey(MediaFormat.KEY_DURATION)) {
                        finalAudioDurationUs =
                            format.getLong(MediaFormat.KEY_DURATION)
                    }
                }
            }
        } finally {
            extractor.release()
        }

        require(hasVideo) { "Final MP4 is missing a video track" }
        require(hasAudio) { "Final MP4 is missing an audio track" }
        require(finalAudioDurationUs > 0) {
            "Final MP4 audio duration is invalid"
        }

        val differenceUs =
            abs(finalAudioDurationUs -
                (sourceDurationSeconds * 1_000_000.0).toLong())

        require(differenceUs <= 350_000) {
            "Final MP4 audio duration differs from original by more than 350 ms"
        }
    }

    private fun loadCharacters(
        characters: List<*>
    ): Map<String, Bitmap> {
        val result = mutableMapOf<String, Bitmap>()

        for (item in characters) {
            val data = item as? Map<*, *> ?: continue

            val id = (
                data["characterId"]
                    ?: data["character_id"]
                    ?: data["id"]
                )?.toString() ?: continue

            val path = (
                data["imagePath"] ?: data["image_path"]
                )?.toString() ?: continue

            val file = File(path)
            if (!file.exists()) continue

            BitmapFactory.decodeFile(path)?.let {
                result[id] = it
            }
        }

        return result
    }

    private fun encodeVideo(
        output: File,
        audioPath: String,
        duration: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>,
        arguments: Map<String, Any?>,
        onProgress: (Double) -> Unit
    ) {
        val extractor = MediaExtractor()
        var encoder: MediaCodec? = null
        var surface: Surface? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(audioPath)

            var audioFormat: MediaFormat? = null
            var sourceAudioTrack = -1

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("audio/")) {
                    sourceAudioTrack = i
                    audioFormat = format
                    break
                }
            }

            require(sourceAudioTrack >= 0 && audioFormat != null) {
                "No audio track was found"
            }

            val audioMime =
                audioFormat.getString(MediaFormat.KEY_MIME) ?: ""

            require(audioMime == AAC_MIME) {
                "Internal audio conversion failed. Expected AAC, got: $audioMime"
            }

            extractor.selectTrack(sourceAudioTrack)

            val videoFormat = MediaFormat.createVideoFormat(
                MIME,
                WIDTH,
                HEIGHT
            ).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                )
                setInteger(MediaFormat.KEY_BIT_RATE, 4_000_000)
                setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            }

            encoder = MediaCodec.createEncoderByType(MIME)
            encoder.configure(
                videoFormat,
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE
            )

            surface = encoder.createInputSurface()
            encoder.start()

            muxer = MediaMuxer(
                output.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )

            val audioTrack = muxer.addTrack(audioFormat)

            val bufferInfo = MediaCodec.BufferInfo()
            val frameCount = max(1, (duration * FPS).toInt())

            var videoTrack = -1
            var frameIndex = 0
            var inputEnded = false
            var encoderDone = false

            while (!encoderDone) {
                if (cancelled.get()) {
                    throw InterruptedException("Rendering cancelled")
                }

                if (frameIndex < frameCount) {
                    val canvas = surface.lockCanvas(null)

                    try {
                        drawFrame(
                            canvas = canvas,
                            seconds = frameIndex.toDouble() / FPS,
                            characters = characters,
                            bitmaps = bitmaps,
                            arguments = arguments
                        )
                    } finally {
                        surface.unlockCanvasAndPost(canvas)
                    }

                    frameIndex++
                } else if (!inputEnded) {
                    encoder.signalEndOfInputStream()
                    inputEnded = true
                }

                var draining = true

                while (draining) {
                    val index = encoder.dequeueOutputBuffer(
                        bufferInfo,
                        10_000
                    )

                    when {
                        index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            draining = false
                        }

                        index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(videoTrack == -1) {
                                "Video output format changed more than once"
                            }

                            videoTrack = muxer.addTrack(
                                encoder.outputFormat
                            )

                            muxer.start()
                            muxerStarted = true
                        }

                        index >= 0 -> {
                            val buffer = encoder.getOutputBuffer(index)

                            if (
                                buffer != null &&
                                bufferInfo.size > 0 &&
                                muxerStarted &&
                                bufferInfo.flags and
                                    MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                            ) {
                                buffer.position(bufferInfo.offset)
                                buffer.limit(
                                    bufferInfo.offset + bufferInfo.size
                                )

                                muxer.writeSampleData(
                                    videoTrack,
                                    buffer,
                                    bufferInfo
                                )
                            }

                            if (
                                bufferInfo.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            ) {
                                encoderDone = true
                            }

                            encoder.releaseOutputBuffer(index, false)
                        }
                    }
                }

                onProgress(
                    min(
                        0.85,
                        frameIndex.toDouble() / frameCount * 0.85
                    )
                )
            }

            check(muxerStarted) {
                "Video encoder did not produce an output format"
            }

            copyAudio(
                extractor = extractor,
                muxer = muxer,
                audioTrack = audioTrack,
                durationUs = (duration * 1_000_000).toLong(),
                onProgress = onProgress
            )

            muxer.stop()
            muxerStarted = false

            onProgress(1.0)
        } finally {
            try {
                encoder?.stop()
            } catch (_: Exception) {
            }

            try {
                encoder?.release()
            } catch (_: Exception) {
            }

            try {
                surface?.release()
            } catch (_: Exception) {
            }

            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {
            }

            try {
                muxer?.release()
            } catch (_: Exception) {
            }

            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun copyAudio(
        extractor: MediaExtractor,
        muxer: MediaMuxer,
        audioTrack: Int,
        durationUs: Long,
        onProgress: (Double) -> Unit
    ) {
        val buffer = ByteBuffer.allocate(1024 * 1024)
        val info = MediaCodec.BufferInfo()

        while (true) {
            if (cancelled.get()) {
                throw InterruptedException("Audio rendering cancelled")
            }

            buffer.clear()

            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) break

            val timeUs = extractor.sampleTime
            if (timeUs < 0 || timeUs > durationUs) break

            info.set(
                0,
                size,
                timeUs,
                extractor.sampleFlags
            )

            buffer.position(0)
            buffer.limit(size)

            muxer.writeSampleData(
                audioTrack,
                buffer,
                info
            )

            if (!extractor.advance()) break

            onProgress(0.90)
        }
    }

    private fun drawSceneBackground(
        canvas: Canvas,
        seconds: Double,
        arguments: Map<String, Any?>
    ) {
        val sceneItems = (
            arguments["scenes"] as? List<*>
                ?: arguments["backgrounds"] as? List<*>
                ?: emptyList<Any>()
        )

        for (item in sceneItems) {
            val scene = item as? Map<*, *> ?: continue
            val start = (
                scene["start"] ?: scene["startSeconds"] ?: scene["start_seconds"]
            ) as? Number
            val end = (
                scene["end"] ?: scene["endSeconds"] ?: scene["end_seconds"]
            ) as? Number
            if (start != null &&
                seconds >= start.toDouble() &&
                (end == null || seconds < end.toDouble())
            ) {
                val path = (
                    scene["path"] ?: scene["imagePath"] ?: scene["image_path"]
                        ?: scene["background"] ?: scene["url"]
                )?.toString()
                if (!path.isNullOrBlank()) {
                    val bitmap = backgroundCache[path]
                        ?: BitmapFactory.decodeFile(path)?.also {
                            backgroundCache[path] = it
                        }
                    if (bitmap != null) {
                        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
                        val scale = max(
                            WIDTH.toFloat() / bitmap.width,
                            HEIGHT.toFloat() / bitmap.height
                        )
                        val width = bitmap.width * scale
                        val height = bitmap.height * scale
                        canvas.drawBitmap(
                            bitmap,
                            null,
                            RectF(
                                (WIDTH - width) / 2f,
                                (HEIGHT - height) / 2f,
                                (WIDTH + width) / 2f,
                                (HEIGHT + height) / 2f
                            ),
                            paint
                        )
                        return
                    }
                }
            }
        }

        canvas.drawColor(Color.rgb(190, 225, 250))
    }

    private fun drawFrame(
        canvas: Canvas,
        seconds: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>,
        arguments: Map<String, Any?>
    ) {
        drawSceneBackground(canvas, seconds, arguments)

        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        paint.color = Color.WHITE
        canvas.drawCircle(WIDTH * 0.82f, HEIGHT * 0.08f, 48f, paint)

        paint.color = Color.rgb(105, 175, 105)
        canvas.drawRect(
            0f,
            HEIGHT * 0.78f,
            WIDTH.toFloat(),
            HEIGHT.toFloat(),
            paint
        )

        val count = max(1, characters.size)
        val spacing = WIDTH.toFloat() / (count + 1)
        val maxCharacterWidth = WIDTH.toFloat() * 0.72f / count

        characters.forEachIndexed { index, item ->
            val data = item as? Map<*, *> ?: emptyMap<Any, Any>()

            val id = (
                data["characterId"]
                    ?: data["character_id"]
                    ?: data["id"]
                )?.toString() ?: ""

            val bitmap = bitmaps[id]
            val centerX = spacing * (index + 1)
            val baseY = HEIGHT * 0.82f

            if (bitmap != null) {
                val speaking = isSpeaking(data, seconds)
                val mouthOpen = isMouthOpen(data, seconds)
                val idleScale = if (speaking && mouthOpen == true) 0.985f else 1f
                val idleOffset =
                    kotlin.math.sin(seconds * 2.2 + index * 0.8).toFloat() *
                    if (speaking) 2f else 4f
                val scale = min(
                    maxCharacterWidth / bitmap.width,
                    650f / bitmap.height
                ) * idleScale

                val width = bitmap.width * scale
                val height = bitmap.height * scale

                canvas.drawBitmap(
                    bitmap,
                    null,
                    RectF(
                        centerX - width / 2f,
                        baseY - height + idleOffset,
                        centerX + width / 2f,
                        baseY + idleOffset
                    ),
                    paint
                )
            }

        }
    }

    private fun isSpeaking(
        character: Map<*, *>,
        seconds: Double
    ): Boolean {
        val ranges = character["speakingRanges"] as? List<*>
            ?: return false

        return ranges.any { item ->
            val range = item as? Map<*, *> ?: return@any false
            val start = (
                range["start"] ?: range["startSeconds"] ?: range["start_seconds"]
            ) as? Number
            val end = (
                range["end"] ?: range["endSeconds"] ?: range["end_seconds"]
            ) as? Number
            start != null && end != null &&
                seconds >= start.toDouble() &&
                seconds <= end.toDouble()
        }
    }

    private fun isMouthOpen(
        character: Map<*, *>,
        seconds: Double
    ): Boolean? {
        val curve = (
            character["mouthCurve"]
                ?: character["mouth_curve"]
                ?: character["mouth"]
            ) as? List<*> ?: return null

        val points = curve.mapNotNull { item ->
            val point = item as? Map<*, *> ?: return@mapNotNull null

            val timeValue = (
                point["t"]
                    ?: point["time"]
                    ?: point["timestamp"]
                )

            val time = when (timeValue) {
                is Number -> timeValue.toDouble()
                is String -> timeValue.toDoubleOrNull()
                else -> null
            } ?: return@mapNotNull null

            val state = (
                point["state"]
                    ?: point["mouth"]
                    ?: point["shape"]
                )?.toString() ?: return@mapNotNull null

            Pair(time, state.lowercase().trim())
        }.sortedBy { it.first }

        val current = points.lastOrNull {
            it.first <= seconds
        } ?: points.firstOrNull() ?: return null

        return when (current.second) {
            "open", "wide", "talk", "talking",
            "speaking", "ah", "aa", "oh", "o",
            "e", "i", "mouth_open", "1" -> true

            "closed", "close", "rest", "neutral",
            "silent", "silence", "mouth_closed", "0" -> false

            else -> null
        }
    }

    fun saveToDownloads(videoPath: String): String {
        val source = File(videoPath)

        require(source.exists()) {
            "MP4 file not found"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(
                    MediaStore.MediaColumns.DISPLAY_NAME,
                    source.name
                )
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    Environment.DIRECTORY_DOWNLOADS
                )
                put(
                    MediaStore.MediaColumns.IS_PENDING,
                    1
                )
            }

            val uri = context.contentResolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IllegalStateException(
                "Could not create Downloads entry"
            )

            try {
                context.contentResolver.openOutputStream(uri).use { output ->
                    requireNotNull(output) {
                        "Could not open Downloads file"
                    }

                    FileInputStream(source).use { input ->
                        input.copyTo(output)
                    }
                }

                val completedValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }

                context.contentResolver.update(
                    uri,
                    completedValues,
                    null,
                    null
                )
            } catch (error: Exception) {
                context.contentResolver.delete(uri, null, null)
                throw error
            }

            return uri.toString()
        }

        val directory = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_DOWNLOADS
        )

        if (!directory.exists()) directory.mkdirs()

        val destination = File(directory, source.name)
        source.copyTo(destination, overwrite = true)

        return destination.absolutePath
    }
}
