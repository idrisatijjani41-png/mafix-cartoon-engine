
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
import android.media.MediaMetadataRetriever
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.view.Surface
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.abs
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
            ?: throw IllegalArgumentException(
                "An MP3 or AAC audio file is required."
            )

        require(File(originalAudioPath).exists()) {
            "Audio file does not exist"
        }

        val sourceDuration = getAudioDuration(originalAudioPath)
        require(sourceDuration > 0) {
            "Audio duration could not be determined"
        }

        var convertedAudio: File? = null
        var renderedOutput: File? = null
        var renderComplete = false

        val originalMime = getAudioMime(originalAudioPath)
        val audioPath = when (originalMime) {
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
            renderedOutput = output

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

            renderComplete = true
            return output.absolutePath
        } finally {
            convertedAudio?.delete()
            if (!renderComplete) renderedOutput?.delete()
            backgroundCache.values.forEach { if (!it.isRecycled) it.recycle() }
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

                var durationUs = if (
                    format.containsKey(MediaFormat.KEY_DURATION)
                ) {
                    format.getLong(MediaFormat.KEY_DURATION)
                } else {
                    0L
                }

                if (durationUs <= 0) {
                    val sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    val mimeType = mime.lowercase()
                    val samplesPerPacket = if (mimeType == MP3_MIME) 1152 else 1024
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
                if (!decoderOutputEnded && pendingPcmIndex < 0) {
                    val outputIndex = decoder.dequeueOutputBuffer(
                        decoderInfo,
                        10_000
                    )

                    if (outputIndex >= 0) {
                        pendingPcmIndex = outputIndex
                        pendingPcmOffset = 0
                    } else if (outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val decodedFormat = decoder.outputFormat
                        require(
                            decodedFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE) ==
                                sampleRate &&
                                decodedFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT) ==
                                channels
                        ) {
                            "Decoded MP3 format differs from the AAC encoder format."
                        }
                    }
                }

                if (pendingPcmIndex >= 0) {
                    if (decoderInfo.size == 0) {
                        val decoderEos = decoderInfo.flags and
                            MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                        decoder.releaseOutputBuffer(pendingPcmIndex, false)
                        pendingPcmIndex = -1
                        pendingPcmOffset = 0
                        if (decoderEos) decoderOutputEnded = true
                    } else {
                        val encoderInputIndex = encoder.dequeueInputBuffer(0)
                        if (encoderInputIndex >= 0) {
                            val pcmBuffer = decoder.getOutputBuffer(pendingPcmIndex)
                                ?: throw IllegalStateException(
                                    "Could not access decoded MP3 audio"
                                )
                            val encoderInput =
                                encoder.getInputBuffer(encoderInputIndex)
                                    ?: throw IllegalStateException(
                                        "Could not access AAC encoder input buffer"
                                    )
                            encoderInput.clear()
                            val bytesPerAudioFrame = channels * 2
                            val remainingBytes = decoderInfo.size - pendingPcmOffset
                            val bytesToQueue = min(
                                remainingBytes,
                                encoderInput.remaining()
                            ) / bytesPerAudioFrame * bytesPerAudioFrame
                            require(bytesToQueue > 0) {
                                "AAC encoder input buffer is too small for decoded PCM."
                            }
                            pcmBuffer.position(decoderInfo.offset + pendingPcmOffset)
                            pcmBuffer.limit(decoderInfo.offset + pendingPcmOffset + bytesToQueue)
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
                                val decoderEos = decoderInfo.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                                decoder.releaseOutputBuffer(pendingPcmIndex, false)
                                pendingPcmIndex = -1
                                pendingPcmOffset = 0
                                if (decoderEos) decoderOutputEnded = true
                            }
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
            completed = true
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
            if (!completed) output.delete()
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
        var finalVideoDurationUs = 0L

        try {
            extractor.setDataSource(file.absolutePath)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (mime.startsWith("video/")) {
                    hasVideo = true
                    if (format.containsKey(MediaFormat.KEY_DURATION)) {
                        finalVideoDurationUs =
                            format.getLong(MediaFormat.KEY_DURATION)
                    }
                }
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
        require(finalVideoDurationUs > 0) {
            "Final MP4 video duration is invalid"
        }

        val sourceDurationUs = (sourceDurationSeconds * 1_000_000.0).toLong()
        val frameToleranceUs = 1_000_000L / FPS
        val audioDifferenceUs = abs(finalAudioDurationUs - sourceDurationUs)
        val videoDifferenceUs = abs(finalVideoDurationUs - sourceDurationUs)

        require(audioDifferenceUs <= 100_000L) {
            "Final MP4 audio is truncated or differs from the original audio duration by more than 100 ms."
        }
        require(videoDifferenceUs <= frameToleranceUs) {
            "Final MP4 video ends more than one 24 FPS frame away from the original audio duration."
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
        require(containerDurationUs > 0) {
            "Final MP4 container duration is invalid."
        }
        require(abs(containerDurationUs - sourceDurationUs) <= frameToleranceUs) {
            "Final MP4 container duration differs from the original audio by more than one 24 FPS frame."
        }
    }

    private fun loadCharacters(
        characters: List<*>
    ): Map<String, Bitmap> {
        val result = mutableMapOf<String, Bitmap>()

        for (item in characters) {
            val data = item as? Map<*, *>
                ?: throw IllegalArgumentException("Invalid render character data.")

            val id = (
                data["characterId"]
                    ?: data["character_id"]
                    ?: data["id"]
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

            require(!result.containsKey(id)) { "Duplicate render character ID: $id." }
            result[id] = BitmapFactory.decodeFile(path)
                ?: throw IllegalArgumentException("Character image for $id could not be decoded.")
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
            val frameCount = max(1, ceil(duration * FPS).toInt())
            val frameClockStartNs = SystemClock.elapsedRealtimeNanos()

            var videoTrack = -1
            var frameIndex = 0
            var inputEnded = false
            var encoderDone = false

            while (!encoderDone) {
                if (cancelled.get()) {
                    throw InterruptedException("Rendering cancelled")
                }

                if (frameIndex < frameCount) {
                    awaitFrameTime(
                        frameClockStartNs + frameIndex * 1_000_000_000L / FPS
                    )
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
            if (timeUs < 0) break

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

    private fun awaitFrameTime(targetNanos: Long) {
        while (!cancelled.get()) {
            val remaining = targetNanos - SystemClock.elapsedRealtimeNanos()
            if (remaining <= 0) return
            val millis = remaining / 1_000_000L
            val nanos = (remaining % 1_000_000L).toInt()
            Thread.sleep(millis, nanos)
        }
        throw InterruptedException("Rendering cancelled")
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
                val mouthState = MouthStateSelector.select(
                    character = data,
                    seconds = seconds,
                    isSpeaking = speaking
                )
                val scale = min(
                    maxCharacterWidth / bitmap.width,
                    650f / bitmap.height
                )

                val width = bitmap.width * scale
                val height = bitmap.height * scale
                val destination = RectF(
                    centerX - width / 2f,
                    baseY - height,
                    centerX + width / 2f,
                    baseY
                )
                canvas.drawBitmap(bitmap, null, destination, paint)
                drawMouth(
                    canvas = canvas,
                    bitmap = bitmap,
                    destination = destination,
                    character = data,
                    state = mouthState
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

    private fun drawMouth(
        canvas: Canvas,
        bitmap: Bitmap,
        destination: RectF,
        character: Map<*, *>,
        state: MouthShape
    ) {
        val metadata = (
            character["mouthPosition"] ?: character["mouth_position"]
        ) as? Map<*, *>
        val aspectRatio = bitmap.height.toFloat() / bitmap.width.toFloat()
        val fallbackY = when {
            aspectRatio >= 1.6f -> 0.20f
            aspectRatio >= 1.0f -> 0.32f
            else -> 0.48f
        }
        fun normalized(vararg keys: String, fallback: Float): Float {
            val value = keys.firstNotNullOfOrNull { key -> metadata?.get(key) }
            val parsed = when (value) {
                is Number -> value.toFloat()
                is String -> value.toFloatOrNull()
                else -> null
            } ?: fallback
            return parsed.coerceIn(0.02f, 0.98f)
        }
        val centerX = normalized("center_x", "centerX", "x", fallback = 0.5f)
        val centerY = normalized("center_y", "centerY", "y", fallback = fallbackY)
        val widthFraction = normalized("width", "w", fallback = 0.16f)
            .coerceIn(0.04f, 0.35f)
        val heightFraction = normalized("height", "h", fallback = 0.055f)
            .coerceIn(0.015f, 0.18f)
        val mouthWidth = destination.width() * widthFraction *
            if (state == MouthShape.WIDE) 1.3f else 1f
        val mouthHeight = destination.height() * heightFraction *
            if (state == MouthShape.WIDE) 1.15f else 1f
        val x = destination.left + destination.width() * centerX
        val y = destination.top + destination.height() * centerY
        val bounds = RectF(
            x - mouthWidth / 2f,
            y - mouthHeight / 2f,
            x + mouthWidth / 2f,
            y + mouthHeight / 2f
        )
        val sourceX = (centerX * (bitmap.width - 1)).toInt()
            .coerceIn(0, bitmap.width - 1)
        val sourceY = (centerY * (bitmap.height - 1)).toInt()
            .coerceIn(0, bitmap.height - 1)
        val sampleY = (sourceY - max(1, (mouthHeight / destination.height() * bitmap.height * 1.5f).toInt()))
            .coerceIn(0, bitmap.height - 1)
        val sampleRadius = max(1, (mouthWidth / destination.width() * bitmap.width * 0.65f).toInt())
        val leftColor = bitmap.getPixel((sourceX - sampleRadius).coerceAtLeast(0), sampleY)
        val rightColor = bitmap.getPixel((sourceX + sampleRadius).coerceAtMost(bitmap.width - 1), sampleY)
        val skinColor = Color.rgb(
            (Color.red(leftColor) + Color.red(rightColor)) / 2,
            (Color.green(leftColor) + Color.green(rightColor)) / 2,
            (Color.blue(leftColor) + Color.blue(rightColor)) / 2
        )
        val patchPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = skinColor
            style = Paint.Style.FILL
        }
        canvas.drawOval(
            RectF(
                bounds.left - mouthWidth * 0.08f,
                bounds.top - mouthHeight * 0.3f,
                bounds.right + mouthWidth * 0.08f,
                bounds.bottom + mouthHeight * 0.3f
            ),
            patchPaint
        )
        val mouthPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.rgb(67, 25, 34)
            style = Paint.Style.FILL
        }
        if (state != MouthShape.CLOSED) {
            canvas.drawOval(bounds, mouthPaint)
            mouthPaint.color = Color.rgb(190, 62, 79)
            canvas.drawOval(
                RectF(
                    bounds.left + mouthWidth * 0.18f,
                    bounds.centerY() + mouthHeight * 0.12f,
                    bounds.right - mouthWidth * 0.18f,
                    bounds.bottom - mouthHeight * 0.12f
                ),
                mouthPaint
            )
        } else {
            val path = android.graphics.Path().apply {
                moveTo(bounds.left, bounds.centerY())
                quadTo(
                    bounds.centerX(),
                    bounds.bottom,
                    bounds.right,
                    bounds.centerY()
                )
            }
            mouthPaint.color = Color.rgb(67, 25, 34)
            mouthPaint.style = Paint.Style.STROKE
            mouthPaint.strokeWidth = max(2f, mouthHeight * 0.18f)
            mouthPaint.strokeCap = Paint.Cap.ROUND
            canvas.drawPath(path, mouthPaint)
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
            val time = number(point["t"] ?: point["time"] ?: point["timestamp"])
                ?: return@mapNotNull null
            val state = (
                point["state"] ?: point["mouth"] ?: point["shape"]
            )?.toString()?.trim()?.lowercase() ?: return@mapNotNull null
            time to state
        }.sortedBy { it.first }
        val selected = points.lastOrNull { it.first <= seconds }
        if (points.isNotEmpty() && selected == null) return MouthShape.CLOSED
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
