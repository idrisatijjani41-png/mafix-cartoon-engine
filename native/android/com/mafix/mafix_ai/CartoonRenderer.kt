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

class CartoonRenderer(private val context: Context) {

    companion object {
        const val CHANNEL = "mafix/cartoon_renderer"
        private const val WIDTH = 1280
        private const val HEIGHT = 720
        private const val FPS = 24
        private const val MIME = "video/avc"
    }

    private val cancelled = AtomicBoolean(false)

    fun cancel() {
        cancelled.set(true)
    }

    fun render(
        arguments: Map<String, Any?>,
        onProgress: (Double) -> Unit
    ): String {
        cancelled.set(false)

        val audioPath = arguments["audioPath"]?.toString()
            ?.takeIf { it.isNotBlank() }
            ?: throw IllegalArgumentException(
                "Original AAC audio is required. AI voice is not available yet."
            )

        val requestedDuration =
            (arguments["durationSeconds"] as? Number)?.toDouble() ?: 60.0

        require(requestedDuration in 1.0..120.0) {
            "Video duration must be between 1 and 120 seconds"
        }

        val audioDuration = getAudioDuration(audioPath)
        val duration = min(requestedDuration, audioDuration)

        require(duration >= 1.0) {
            "Audio duration is too short"
        }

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

        return output.absolutePath
    }

    private fun getAudioDuration(path: String): Double {
        val file = File(path)

        require(file.exists()) {
            "Audio file does not exist"
        }

        val extractor = MediaExtractor()

        try {
            extractor.setDataSource(file.absolutePath)

            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue

                if (!mime.startsWith("audio/")) continue

                require(mime == "audio/mp4a-latm") {
                    "AAC audio is required. Detected: $mime"
                }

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

            require(audioMime == "audio/mp4a-latm") {
                "AAC audio is required. Detected: $audioMime"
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
                            bitmaps = bitmaps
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

    private fun drawFrame(
        canvas: Canvas,
        seconds: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>
    ) {
        canvas.drawColor(Color.rgb(190, 225, 250))

        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        paint.color = Color.WHITE
        canvas.drawCircle(1080f, 100f, 48f, paint)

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

        characters.forEachIndexed { index, item ->
            val data = item as? Map<*, *> ?: emptyMap<Any, Any>()

            val id = (
                data["characterId"]
                    ?: data["character_id"]
                    ?: data["id"]
                )?.toString() ?: ""

            val bitmap = bitmaps[id]
            val centerX = spacing * (index + 1)
            val baseY = HEIGHT * 0.77f

            if (bitmap != null) {
                val scale = min(
                    330f / bitmap.width,
                    470f / bitmap.height
                )

                val width = bitmap.width * scale
                val height = bitmap.height * scale

                canvas.drawBitmap(
                    bitmap,
                    null,
                    RectF(
                        centerX - width / 2f,
                        baseY - height,
                        centerX + width / 2f,
                        baseY
                    ),
                    paint
                )
            }

            val mouthOpen = isMouthOpen(data, seconds)

            if (mouthOpen != null) {
                paint.color = Color.BLACK

                if (mouthOpen) {
                    canvas.drawOval(
                        centerX - 13f,
                        baseY - 320f,
                        centerX + 13f,
                        baseY - 295f,
                        paint
                    )
                } else {
                    paint.strokeWidth = 5f
                    canvas.drawLine(
                        centerX - 12f,
                        baseY - 305f,
                        centerX + 12f,
                        baseY - 305f,
                        paint
                    )
                }
            }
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
