package com.mafix.mafix_ai

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.RectF
import android.media.FaceDetector
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaMetadataRetriever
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
import kotlin.math.ceil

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

        require(originalAudioPath == null || File(originalAudioPath).exists()) {
            "Audio file does not exist"
        }

        var convertedAudio: File? = null
        var renderedOutput: File? = null
        var renderComplete = false

        val audioPath: String? = if (originalAudioPath == null) {
            null
        } else {
            val originalMime = getAudioMime(originalAudioPath)
            when (originalMime) {
                AAC_MIME -> originalAudioPath

                MP3_MIME,
                "audio/aac",
                "audio/aac-adts",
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
        }

        val sourceDuration = if (audioPath != null) {
            getAudioDuration(audioPath)
        } else {
            number(arguments["durationSeconds"])
                ?: throw IllegalArgumentException(
                    "A positive durationSeconds value is required when no audio is supplied."
                )
        }

        require(sourceDuration.isFinite() && sourceDuration > 0) {
            "Render duration must be finite and positive"
        }

        try {
            val characters = arguments["characters"] as? List<*>
                ?: emptyList<Any>()

            require(characters.isNotEmpty()) {
                "At least one character is required"
            }

            val output = File(
                context.cacheDir,
                "mafix_${System.currentTimeMillis()}.mp4"
            )
            renderedOutput = output

            val bitmaps = loadCharacters(characters)

            require(bitmaps.isNotEmpty()) {
                "No valid character images were found"
            }

            try {
                val preparedCharacters = prepareCharacters(characters, bitmaps)

                encodeVideo(
                    output = output,
                    audioPath = audioPath,
                    duration = sourceDuration,
                    characters = preparedCharacters,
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

            validateFinalMp4(output, sourceDuration, expectAudio = audioPath != null)

            renderComplete = true
            return output.absolutePath
        } finally {
            convertedAudio?.delete()
            if (!renderComplete) renderedOutput?.delete()

            backgroundCache.values.forEach {
                if (!it.isRecycled) it.recycle()
            }
            backgroundCache.clear()
        }
    }

    private fun getAudioMime(path: String): String {
        val extractor = MediaExtractor()

        try {
            extractor.setDataSource(path)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("audio/")) return mime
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

                var durationUs = if (
                    format.containsKey(MediaFormat.KEY_DURATION)
                ) format.getLong(MediaFormat.KEY_DURATION) else 0L

                if (durationUs <= 0) {
                    val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    val samplesPerPacket = if (mime.lowercase() == MP3_MIME) 1152 else 1024

                    extractor.selectTrack(i)
                    var lastSampleTimeUs = -1L

                    while (extractor.sampleTime >= 0) {
                        lastSampleTimeUs = extractor.sampleTime
                        if (!extractor.advance()) break
                    }

                    if (sampleRate > 0 && lastSampleTimeUs >= 0) {
                        durationUs = lastSampleTimeUs +
                            samplesPerPacket * 1_000_000L / sampleRate
                    }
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

    private fun transcodeMp3ToAac(inputPath: String, output: File) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        var completed = false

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
                "The selected file does not contain an audio track."
            }

            extractor.selectTrack(sourceTrack)

            val sampleRate = sourceFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val channels = sourceFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val decoderMime = sourceFormat.getString(MediaFormat.KEY_MIME) ?: MP3_MIME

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
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 256 * 1024)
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
            var pendingPcmIndex = -1
            var pendingPcmOffset = 0

            while (!encoderOutputEnded) {
                if (cancelled.get()) {
                    throw InterruptedException("Audio conversion cancelled")
                }

                if (!decoderInputEnded) {
                    val inputIndex = decoder.dequeueInputBuffer(10_000)

                    if (inputIndex >= 0) {
                        val inputBuffer = decoder.getInputBuffer(inputIndex)
                            ?: throw IllegalStateException("Could not access decoder input buffer")

                        inputBuffer.clear()
                        val sampleSize = extractor.readSampleData(inputBuffer, 0)

                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                inputIndex, 0, 0, 0,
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

                if (!decoderOutputEnded && pendingPcmIndex < 0) {
                    val outputIndex = decoder.dequeueOutputBuffer(decoderInfo, 10_000)

                    if (outputIndex >= 0) {
                        pendingPcmIndex = outputIndex
                        pendingPcmOffset = 0
                    } else if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val decodedFormat = decoder.outputFormat
                        require(
                            decodedFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE) == sampleRate &&
                                decodedFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT) == channels
                        ) {
                            "Decoded audio format differs from encoder format."
                        }
                    }
                }

                if (pendingPcmIndex >= 0) {
                    if (decoderInfo.size == 0) {
                        val decoderEos =
                            decoderInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                        decoder.releaseOutputBuffer(pendingPcmIndex, false)
                        pendingPcmIndex = -1
                        pendingPcmOffset = 0

                        if (decoderEos) decoderOutputEnded = true
                    } else {
                        val encoderInputIndex = encoder.dequeueInputBuffer(0)

                        if (encoderInputIndex >= 0) {
                            val pcmBuffer = decoder.getOutputBuffer(pendingPcmIndex)
                                ?: throw IllegalStateException("Could not access decoded audio")

                            val encoderInput = encoder.getInputBuffer(encoderInputIndex)
                                ?: throw IllegalStateException("Could not access AAC input buffer")

                            encoderInput.clear()

                            val bytesPerAudioFrame = channels * 2
                            val remainingBytes = decoderInfo.size - pendingPcmOffset
                            val bytesToQueue = min(
                                remainingBytes,
                                encoderInput.remaining()
                            ) / bytesPerAudioFrame * bytesPerAudioFrame

                            require(bytesToQueue > 0) {
                                "AAC encoder input buffer is too small."
                            }

                            pcmBuffer.position(decoderInfo.offset + pendingPcmOffset)
                            pcmBuffer.limit(
                                decoderInfo.offset + pendingPcmOffset + bytesToQueue
                            )

                            val sampleOffset = pendingPcmOffset / bytesPerAudioFrame
                            encoderInput.put(pcmBuffer)

                            encoder.queueInputBuffer(
                                encoderInputIndex,
                                0,
                                bytesToQueue,
                                decoderInfo.presentationTimeUs +
                                    sampleOffset * 1_000_000L / sampleRate,
                                0
                            )

                            pendingPcmOffset += bytesToQueue

                            if (pendingPcmOffset >= decoderInfo.size) {
                                val decoderEos =
                                    decoderInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                                decoder.releaseOutputBuffer(pendingPcmIndex, false)
                                pendingPcmIndex = -1
                                pendingPcmOffset = 0

                                if (decoderEos) decoderOutputEnded = true
                            }
                        }
                    }
                }

                if (decoderOutputEnded && !encoderInputEnded) {
                    val inputIndex = encoder.dequeueInputBuffer(10_000)

                    if (inputIndex >= 0) {
                        encoder.queueInputBuffer(
                            inputIndex, 0, 0, 0,
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM
                        )
                        encoderInputEnded = true
                    }
                }

                var draining = true

                while (draining) {
                    val outputIndex = encoder.dequeueOutputBuffer(encoderInfo, 10_000)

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
                            val encodedBuffer = encoder.getOutputBuffer(outputIndex)

                            if (
                                encodedBuffer != null &&
                                encoderInfo.size > 0 &&
                                muxerStarted &&
                                encoderInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                            ) {
                                encodedBuffer.position(encoderInfo.offset)
                                encodedBuffer.limit(encoderInfo.offset + encoderInfo.size)
                                muxer.writeSampleData(audioTrack, encodedBuffer, encoderInfo)
                            }

                            val encoderEos =
                                encoderInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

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

            completed = true
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { if (muxerStarted) muxer?.stop() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}

            if (!completed) output.delete()
        }
    }

    private fun encodeVideo(
        output: File,
        audioPath: String?,
        duration: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>,
        arguments: Map<String, Any?>,
        onProgress: (Double) -> Unit
    ) {
        val extractor = if (audioPath != null) MediaExtractor() else null
        var encoder: MediaCodec? = null
        var inputSurface: Surface? = null
        var frameBitmap: Bitmap? = null
        var eglRenderer: EglFrameRenderer? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            var audioFormat: MediaFormat? = null
            var sourceAudioTrack = -1

            if (audioPath != null) {
                extractor!!.setDataSource(audioPath)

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
                    "No audio track was found for final video."
                }

                extractor.selectTrack(sourceAudioTrack)
            }

            val videoFormat = MediaFormat.createVideoFormat(MIME, WIDTH, HEIGHT).apply {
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
            inputSurface = encoder.createInputSurface()
            encoder.start()

            // Draw frames into a reusable bitmap, then submit them through EGL
            // with exact presentation timestamps. This avoids real-time waiting.
            frameBitmap = Bitmap.createBitmap(
                WIDTH,
                HEIGHT,
                Bitmap.Config.ARGB_8888
            )
            val frameCanvas = Canvas(frameBitmap!!)
            eglRenderer = EglFrameRenderer(
                surface = inputSurface!!,
                width = WIDTH,
                height = HEIGHT
            )

            muxer = MediaMuxer(
                output.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )

            val audioTrack = audioFormat?.let { muxer.addTrack(it) } ?: -1
            val bufferInfo = MediaCodec.BufferInfo()
            val frameCount = RenderDurationPolicy.frameCount(duration, FPS)

            var videoTrack = -1
            var frameIndex = 0
            var inputEnded = false
            var encoderEnded = false

            while (!encoderEnded) {
                if (cancelled.get()) {
                    throw InterruptedException("Video rendering cancelled")
                }

                if (frameIndex < frameCount) {
                    drawFrame(
                        canvas = frameCanvas,
                        seconds = frameIndex.toDouble() / FPS,
                        characters = characters,
                        bitmaps = bitmaps,
                        arguments = arguments
                    )

                    eglRenderer!!.submit(
                        frameBitmap!!,
                        frameIndex.toLong() * 1_000_000_000L / FPS
                    )

                    frameIndex++
                    onProgress(
                        0.02 + 0.78 * frameIndex.toDouble() / frameCount
                    )
                } else if (!inputEnded) {
                    encoder.signalEndOfInputStream()
                    inputEnded = true
                }

                var draining = true

                while (draining) {
                    val outputIndex = encoder.dequeueOutputBuffer(bufferInfo, 10_000)

                    when {
                        outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            draining = false
                        }

                        outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(videoTrack == -1) {
                                "Video output format changed more than once."
                            }

                            videoTrack = muxer.addTrack(encoder.outputFormat)
                            muxer.start()
                            muxerStarted = true
                        }

                        outputIndex >= 0 -> {
                            val encodedBuffer = encoder.getOutputBuffer(outputIndex)

                            if (
                                encodedBuffer != null &&
                                bufferInfo.size > 0 &&
                                muxerStarted &&
                                bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                            ) {
                                encodedBuffer.position(bufferInfo.offset)
                                encodedBuffer.limit(bufferInfo.offset + bufferInfo.size)

                                muxer.writeSampleData(
                                    videoTrack,
                                    encodedBuffer,
                                    bufferInfo
                                )
                            }

                            val eos = bufferInfo.flags and
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                            encoder.releaseOutputBuffer(outputIndex, false)

                            if (eos) {
                                encoderEnded = true
                                draining = false
                            }
                        }
                    }
                }
            }

            check(muxerStarted) {
                "Video encoder did not produce an output format."
            }

            if (audioPath != null) {
                copyAudio(
                    extractor = extractor!!,
                    muxer = muxer,
                    audioTrack = audioTrack,
                    onProgress = onProgress
                )
            }

            muxer.stop()
            muxerStarted = false
            onProgress(0.98)
        } finally {
            try { eglRenderer?.release() } catch (_: Exception) {}
            try { if (frameBitmap != null && !frameBitmap!!.isRecycled) frameBitmap!!.recycle() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { inputSurface?.release() } catch (_: Exception) {}
            try { if (muxerStarted) muxer?.stop() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}
            try { extractor?.release() } catch (_: Exception) {}
        }
    }

    private fun copyAudio(
        extractor: MediaExtractor,
        muxer: MediaMuxer,
        audioTrack: Int,
        onProgress: (Double) -> Unit
    ) {
        val buffer = ByteBuffer.allocate(1024 * 1024)
        val info = MediaCodec.BufferInfo()
        var samplesCopied = 0

        while (true) {
            if (cancelled.get()) {
                throw InterruptedException("Audio muxing cancelled")
            }

            buffer.clear()
            val size = extractor.readSampleData(buffer, 0)
            if (size < 0) break

            info.set(
                0,
                size,
                extractor.sampleTime,
                extractor.sampleFlags
            )

            buffer.position(0)
            buffer.limit(size)
            muxer.writeSampleData(audioTrack, buffer, info)

            samplesCopied++
            if (!extractor.advance()) break

            if (samplesCopied % 20 == 0) {
                onProgress(0.90)
            }
        }
    }

    private fun validateFinalMp4(
        file: File,
        sourceDurationSeconds: Double,
        expectAudio: Boolean
    ) {
        require(file.exists() && file.length() > 0) {
            "Final MP4 was not created"
        }

        val extractor = MediaExtractor()
        var hasVideo = false
        var hasAudio = false
        var finalAudioDurationUs = 0L
        var finalVideoDurationUs = 0L

        try {
            extractor.setDataSource(file.absolutePath)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("video/")) {
                    hasVideo = true
                    if (format.containsKey(MediaFormat.KEY_DURATION)) {
                        finalVideoDurationUs = format.getLong(MediaFormat.KEY_DURATION)
                    }
                }

                if (mime.startsWith("audio/")) {
                    hasAudio = true
                    if (format.containsKey(MediaFormat.KEY_DURATION)) {
                        finalAudioDurationUs = format.getLong(MediaFormat.KEY_DURATION)
                    }
                }
            }
        } finally {
            extractor.release()
        }

        val retriever = MediaMetadataRetriever()
        val containerDurationUs: Long

        try {
            retriever.setDataSource(file.absolutePath)
            val durationMs = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION
            )?.toLongOrNull() ?: 0L

            containerDurationUs = durationMs * 1_000L
        } finally {
            retriever.release()
        }

        val durationError = RenderDurationPolicy.validate(
            hasAudio = hasAudio,
            hasVideo = hasVideo,
            sourceUs = sourceDurationSeconds * 1_000_000.0,
            audioUs = finalAudioDurationUs.toDouble(),
            videoUs = finalVideoDurationUs.toDouble(),
            containerUs = containerDurationUs.toDouble(),
            fps = FPS,
            expectAudio = expectAudio
        )

        require(durationError == null) {
            durationError ?: "Final MP4 duration validation failed."
        }
    }

    private fun loadCharacters(characters: List<*>): Map<String, Bitmap> {
        val result = mutableMapOf<String, Bitmap>()

        for (item in characters) {
            val data = item as? Map<*, *>
                ?: throw IllegalArgumentException("Invalid render character data.")

            val id = (
                data["characterId"] ?: data["character_id"] ?: data["id"]
            )?.toString()?.takeIf { it.isNotBlank() }
                ?: throw IllegalArgumentException("Render character ID is missing.")

            val path = (
                data["imagePath"] ?: data["image_path"]
            )?.toString()?.takeIf { it.isNotBlank() }
                ?: throw IllegalArgumentException("Image path is missing for character $id.")

            val file = File(path)
            require(file.exists() && file.length() > 0) {
                "Character image for $id is missing or empty."
            }

            require(!result.containsKey(id)) {
                "Duplicate render character ID: $id."
            }

            result[id] = BitmapFactory.decodeFile(path)
                ?: throw IllegalArgumentException("Character image for $id could not be decoded.")
        }

        return result
    }

    private fun prepareCharacters(
        characters: List<*>,
        bitmaps: Map<String, Bitmap>
    ): List<Map<String, Any?>> = characters.map { item ->
        val data = item as? Map<*, *>
            ?: throw IllegalArgumentException("Invalid render character data.")

        val id = (
            data["characterId"] ?: data["character_id"] ?: data["id"]
        )?.toString() ?: throw IllegalArgumentException("Render character ID is missing.")

        require(bitmaps.containsKey(id)) {
            "Character bitmap is missing for $id."
        }

        data.entries.associate { entry -> entry.key.toString() to entry.value }
    }

    private fun drawSceneBackground(
        canvas: Canvas,
        seconds: Double,
        arguments: Map<String, Any?>
    ) {
        val sceneItems = arguments["scenes"] as? List<*> ?: emptyList<Any>()

        for (item in sceneItems) {
            val scene = item as? Map<*, *> ?: continue
            val start = number(scene["start"] ?: scene["start_seconds"]) ?: 0.0
            val end = number(scene["end"] ?: scene["end_seconds"]) ?: Double.MAX_VALUE

            if (seconds < start || seconds >= end) continue

            val path = (
                scene["imagePath"] ?: scene["image_path"] ?: scene["path"]
            )?.toString()

            if (!path.isNullOrBlank()) {
                val bitmap = backgroundCache[path] ?: BitmapFactory.decodeFile(path)?.also {
                    backgroundCache[path] = it
                }

                if (bitmap != null && !bitmap.isRecycled) {
                    val scale = max(
                        WIDTH.toFloat() / bitmap.width,
                        HEIGHT.toFloat() / bitmap.height
                    )
                    val drawWidth = bitmap.width * scale
                    val drawHeight = bitmap.height * scale

                    canvas.drawBitmap(
                        bitmap,
                        null,
                        RectF(
                            (WIDTH - drawWidth) / 2f,
                            (HEIGHT - drawHeight) / 2f,
                            (WIDTH + drawWidth) / 2f,
                            (HEIGHT + drawHeight) / 2f
                        ),
                        Paint(Paint.ANTI_ALIAS_FLAG)
                    )
                    return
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
        val cast = arguments["cast"]?.toString() ?: "family"
        val duration = number(arguments["durationSeconds"]) ?: 0.0

        characters.forEachIndexed { index, item ->
            val data = item as? Map<*, *> ?: emptyMap<Any, Any>()
            val speaking = isSpeaking(data, seconds)
            val characterId = (
                data["characterId"] ?: data["character_id"] ?: data["id"]
            )?.toString()
            val characterBitmap = characterId?.let { bitmaps[it] }

            PuppetArtist.draw(
                canvas = canvas,
                bitmap = characterBitmap,
                role = data["speakerRole"]?.toString() ?: "",
                cast = cast,
                index = index,
                count = count,
                seconds = seconds,
                duration = duration,
                frameWidth = WIDTH,
                groundY = HEIGHT * 0.82f,
                speaking = speaking,
                mouth = MouthStateSelector.select(data, seconds, speaking)
            )
        }

        drawSubtitles(canvas, seconds, arguments)
    }

    private fun drawSubtitles(
        canvas: Canvas,
        seconds: Double,
        arguments: Map<String, Any?>
    ) {
        val segments = arguments["dialogueSegments"] as? List<*> ?: return

        val activeText = segments.mapNotNull { item ->
            val segment = item as? Map<*, *> ?: return@mapNotNull null

            val start = number(
                segment["start"] ?: segment["start_seconds"]
            ) ?: return@mapNotNull null

            val end = number(
                segment["end"] ?: segment["end_seconds"]
            ) ?: return@mapNotNull null

            val text = segment["text"]?.toString()?.trim().orEmpty()

            if (text.isNotEmpty() && seconds >= start && seconds < end) {
                text
            } else {
                null
            }
        }.distinct()

        if (activeText.isEmpty()) return

        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = 30f
            textAlign = Paint.Align.CENTER
            typeface = android.graphics.Typeface.create(
                "sans-serif-medium",
                android.graphics.Typeface.NORMAL
            )
        }

        val maxTextWidth = WIDTH * 0.84f
        val words = activeText.joinToString(" / ").split(Regex("\\s+"))
        val lines = mutableListOf<String>()
        var line = ""

        for (word in words) {
            val candidate = if (line.isEmpty()) word else "$line $word"

            if (
                line.isNotEmpty() &&
                textPaint.measureText(candidate) > maxTextWidth
            ) {
                lines.add(line)
                line = word
                if (lines.size == 2) break
            } else {
                line = candidate
            }
        }

        if (lines.size < 2 && line.isNotEmpty()) lines.add(line)

        if (
            lines.size == 2 &&
            words.size > lines.joinToString(" ").split(" ").size
        ) {
            lines[1] = lines[1].take(48).trimEnd() + "…"
        }

        val lineHeight = 38f
        val blockHeight = lines.size * lineHeight + 24f
        val top = HEIGHT - blockHeight - 28f

        val backgroundPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(190, 0, 0, 0)
            style = Paint.Style.FILL
        }

        canvas.drawRoundRect(
            RectF(38f, top, WIDTH - 38f, top + blockHeight),
            14f,
            14f,
            backgroundPaint
        )

        lines.forEachIndexed { index, caption ->
            canvas.drawText(
                caption,
                WIDTH / 2f,
                top + 18f + (index + 1) * lineHeight - 7f,
                textPaint
            )
        }
    }

    private fun number(value: Any?): Double? = when (value) {
        is Number -> value.toDouble().takeIf { it.isFinite() }
        is String -> value.toDoubleOrNull()?.takeIf { it.isFinite() }
        else -> null
    }

    private fun isSpeaking(
        character: Map<*, *>,
        seconds: Double
    ): Boolean {
        val ranges = character["speakingRanges"] as? List<*> ?: return false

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

    fun saveToDownloads(videoPath: String): String {
        val source = File(videoPath)

        require(source.exists()) {
            "MP4 file not found"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, source.name)
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    Environment.DIRECTORY_DOWNLOADS
                )
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val uri = context.contentResolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IllegalStateException("Could not create Downloads entry")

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

                context.contentResolver.update(uri, completedValues, null, null)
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

internal data class MouthCoordinates(
    val centerX: Float,
    val centerY: Float,
    val width: Float,
    val height: Float
) {
    fun toMap(): Map<String, Float> = mapOf(
        "center_x" to centerX,
        "center_y" to centerY,
        "width" to width,
        "height" to height
    )
}

internal object RenderDurationPolicy {

    fun frameCount(durationSeconds: Double, fps: Int = 24): Int {
        require(durationSeconds.isFinite() && durationSeconds > 0) {
            "Duration must be finite and positive."
        }
        require(fps > 0) { "Frame rate must be positive." }

        return max(1, ceil(durationSeconds * fps).toInt())
    }

    fun validate(
        hasAudio: Boolean,
        hasVideo: Boolean,
        sourceUs: Double,
        audioUs: Double,
        videoUs: Double,
        containerUs: Double,
        fps: Int = 24,
        audioToleranceUs: Double = 100_000.0,
        expectAudio: Boolean = true
    ): String? {
        if (!hasVideo) return "Final MP4 is missing a video track."
        if (expectAudio && !hasAudio) return "Final MP4 is missing an audio track."

        if (
            listOf(sourceUs, videoUs, containerUs)
                .any { !it.isFinite() || it <= 0 }
        ) {
            return "Final MP4 video/container duration is invalid."
        }

        if (expectAudio && (!audioUs.isFinite() || audioUs <= 0)) {
            return "Final MP4 audio duration is invalid."
        }

        if (fps <= 0 || !audioToleranceUs.isFinite() || audioToleranceUs < 0) {
            return "Final MP4 duration tolerance is invalid."
        }

        if (expectAudio && kotlin.math.abs(audioUs - sourceUs) > audioToleranceUs) {
            return "Final MP4 audio differs from the original duration by more than 100 ms."
        }

        val oneFrameUs = 1_000_000.0 / fps

        if (kotlin.math.abs(videoUs - sourceUs) > oneFrameUs) {
            return "Final MP4 video ends more than one 24 FPS frame away from the target duration."
        }

        if (kotlin.math.abs(containerUs - sourceUs) > oneFrameUs) {
            return "Final MP4 container duration differs from the target duration by more than one 24 FPS frame."
        }

        return null
    }
}

internal object MouthPositionResolver {

    fun fromMetadata(metadata: Map<*, *>?): MouthCoordinates? {
        if (metadata == null) return null

        val x = number(metadata["center_x"] ?: metadata["centerX"] ?: metadata["x"])
            ?: return null

        val y = number(metadata["center_y"] ?: metadata["centerY"] ?: metadata["y"])
            ?: return null

        val width = number(metadata["width"] ?: metadata["w"]) ?: return null
        val height = number(metadata["height"] ?: metadata["h"]) ?: return null

        return validated(x, y, width, height)
    }

    fun fromEyeLandmarks(
        eyeCenterX: Double,
        eyeCenterY: Double,
        eyeDistance: Double,
        imageWidth: Int,
        imageHeight: Int
    ): MouthCoordinates? {
        if (
            imageWidth <= 0 ||
            imageHeight <= 0 ||
            !eyeCenterX.isFinite() ||
            !eyeCenterY.isFinite() ||
            !eyeDistance.isFinite() ||
            eyeDistance <= 0
        ) {
            return null
        }

        return validated(
            eyeCenterX / imageWidth,
            (eyeCenterY + eyeDistance * 0.9) / imageHeight,
            eyeDistance * 0.9 / imageWidth,
            eyeDistance * 0.32 / imageHeight
        )
    }

    fun detect(bitmap: Bitmap): MouthCoordinates? {
        val factor = min(1f, 512f / max(bitmap.width, bitmap.height))
        val width = max(1, (bitmap.width * factor).toInt())
        val height = max(1, (bitmap.height * factor).toInt())

        val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
        val rgb565 = scaled.copy(Bitmap.Config.RGB_565, false)

        if (scaled !== bitmap) scaled.recycle()
        if (rgb565 == null) return null

        return try {
            val faces = arrayOfNulls<FaceDetector.Face>(1)

            val count = FaceDetector(
                rgb565.width,
                rgb565.height,
                1
            ).findFaces(rgb565, faces)

            val face = if (count > 0) faces[0] else null

            if (face == null) {
                null
            } else {
                val midpoint = PointF()
                face.getMidPoint(midpoint)

                fromEyeLandmarks(
                    eyeCenterX = midpoint.x.toDouble(),
                    eyeCenterY = midpoint.y.toDouble(),
                    eyeDistance = face.eyesDistance().toDouble(),
                    imageWidth = rgb565.width,
                    imageHeight = rgb565.height
                )
            }
        } finally {
            rgb565.recycle()
        }
    }

    private fun validated(
        centerX: Double,
        centerY: Double,
        width: Double,
        height: Double
    ): MouthCoordinates? {
        if (
            listOf(centerX, centerY, width, height).any { !it.isFinite() } ||
            centerX !in 0.0..1.0 ||
            centerY !in 0.0..1.0 ||
            width <= 0 ||
            width > 0.4 ||
            height <= 0 ||
            height > 0.2 ||
            centerX - width / 2 < 0 ||
            centerX + width / 2 > 1 ||
            centerY - height / 2 < 0 ||
            centerY + height / 2 > 1
        ) {
            return null
        }

        return MouthCoordinates(
            centerX.toFloat(),
            centerY.toFloat(),
            width.toFloat(),
            height.toFloat()
        )
    }

    private fun number(value: Any?): Double? = when (value) {
        is Number -> value.toDouble().takeIf { it.isFinite() }
        is String -> value.toDoubleOrNull()?.takeIf { it.isFinite() }
        else -> null
    }
}

internal enum class MouthShape {
    CLOSED,
    OPEN,
    WIDE,
    TALK
}

internal object MouthStateSelector {

    fun select(
        character: Map<*, *>,
        seconds: Double,
        isSpeaking: Boolean
    ): MouthShape {
        if (!isSpeaking || !seconds.isFinite()) return MouthShape.CLOSED

        val rawCurve = character["mouthCurve"]
            ?: character["mouth_curve"]
            ?: character["mouth"]

        val curve = when (rawCurve) {
            is List<*> -> rawCurve
            is Map<*, *> -> rawCurve["keyframes"] as? List<*>
                ?: rawCurve["points"] as? List<*>
                ?: rawCurve["frames"] as? List<*>
            else -> null
        }

        val points = curve.orEmpty().mapNotNull { item ->
            val point = item as? Map<*, *> ?: return@mapNotNull null

            val time = number(
                point["t"] ?: point["time"] ?: point["timestamp"]
            ) ?: return@mapNotNull null

            val state = (
                point["state"] ?: point["mouth"] ?: point["shape"]
            )?.toString()?.trim()?.lowercase() ?: return@mapNotNull null

            time to state
        }.sortedBy { it.first }

        val selected = points.lastOrNull { it.first <= seconds }

        if (points.isNotEmpty() && selected == null) {
            return MouthShape.CLOSED
        }

        if (selected != null) {
            return when (selected.second) {
                "wide" -> MouthShape.WIDE
                "open", "ah", "aa", "oh", "o", "e", "i",
                "mouth_open", "1" -> MouthShape.OPEN

                "talk", "talking", "speaking" -> MouthShape.TALK

                "closed", "close", "rest", "neutral", "silent",
                "silence", "mouth_closed", "0" -> MouthShape.CLOSED

                else -> fallback(seconds)
            }
        }

        return fallback(seconds)
    }

    private fun fallback(seconds: Double): MouthShape {
        return if ((seconds * 4.0).toInt() % 3 == 0) {
            MouthShape.CLOSED
        } else {
            MouthShape.TALK
        }
    }

    private fun number(value: Any?): Double? = when (value) {
        is Number -> value.toDouble().takeIf { it.isFinite() }
        is String -> value.toDoubleOrNull()?.takeIf { it.isFinite() }
        else -> null
    }
}
