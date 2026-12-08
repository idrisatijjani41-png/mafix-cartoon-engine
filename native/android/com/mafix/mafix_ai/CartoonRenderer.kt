
package com.mafix.mafix_ai

import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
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
import kotlin.math.sin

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
            ?: throw IllegalArgumentException("Audio path missing")

        val duration = (arguments["durationSeconds"] as? Number)
            ?.toDouble()
            ?: 30.0

        val characters = arguments["characters"] as? List<*>
            ?: emptyList<Any>()

        val outputFile = File(
            context.cacheDir,
            "mafix_${System.currentTimeMillis()}.mp4"
        )

        val bitmaps = loadCharacters(characters)

        try {
            encode(
                outputFile = outputFile,
                audioPath = audioPath,
                durationSeconds = duration,
                characters = characters,
                bitmaps = bitmaps,
                onProgress = onProgress
            )
        } finally {
            bitmaps.values.forEach {
                if (!it.isRecycled) it.recycle()
            }
        }

        if (!outputFile.exists() || outputFile.length() == 0L) {
            throw IllegalStateException("MP4 output was not created")
        }

        return outputFile.absolutePath
    }

    private fun loadCharacters(
        characters: List<*>
    ): Map<String, Bitmap> {
        val result = mutableMapOf<String, Bitmap>()

        for (item in characters) {
            val data = item as? Map<*, *> ?: continue
            val id = data["characterId"]?.toString()
                ?: data["id"]?.toString()
                ?: continue

            val path = data["imagePath"]?.toString()
                ?: data["image_path"]?.toString()
                ?: continue

            val file = File(path)
            if (!file.exists()) continue

            BitmapFactory.decodeFile(path)?.let {
                result[id] = it
            }
        }

        return result
    }

    private fun encode(
        outputFile: File,
        audioPath: String,
        durationSeconds: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>,
        onProgress: (Double) -> Unit
    ) {
        val frameCount = max(1, (durationSeconds * FPS).toInt())

        val format = MediaFormat.createVideoFormat(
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

        val encoder = MediaCodec.createEncoderByType(MIME)
        var inputSurface: Surface? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        var videoTrack = -1
        var audioTrack = -1

        try {
            encoder.configure(
                format,
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE
            )

            inputSurface = encoder.createInputSurface()
            encoder.start()

            muxer = MediaMuxer(
                outputFile.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )

            val info = MediaCodec.BufferInfo()
            var frameIndex = 0
            var encoderDone = false

            while (!encoderDone) {
                if (cancelled.get()) {
                    throw InterruptedException("Rendering cancelled")
                }

                if (frameIndex < frameCount) {
                    val canvas = inputSurface.lockCanvas(null)
                    try {
                        drawFrame(
                            canvas = canvas,
                            seconds = frameIndex.toDouble() / FPS,
                            characters = characters,
                            bitmaps = bitmaps
                        )
                    } finally {
                        inputSurface.unlockCanvasAndPost(canvas)
                    }
                    frameIndex++
                } else if (Build.VERSION.SDK_INT >= 18) {
                    encoder.signalEndOfInputStream()
                }

                var draining = true
                while (draining) {
                    val index = encoder.dequeueOutputBuffer(
                        info,
                        10_000
                    )

                    when {
                        index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            draining = false
                        }

                        index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            videoTrack = muxer.addTrack(
                                encoder.outputFormat
                            )
                            muxer.start()
                            muxerStarted = true
                        }

                        index >= 0 -> {
                            val buffer = encoder.getOutputBuffer(index)
                            if (buffer != null &&
                                info.size > 0 &&
                                muxerStarted
                            ) {
                                buffer.position(info.offset)
                                buffer.limit(info.offset + info.size)
                                muxer.writeSampleData(
                                    videoTrack,
                                    buffer,
                                    info
                                )
                            }

                            if (info.flags and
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
                        0.95,
                        frameIndex.toDouble() / frameCount
                    )
                )
            }

            if (muxerStarted) {
                muxer.stop()
                muxerStarted = false
            }
        } finally {
            try {
                encoder.stop()
            } catch (_: Exception) {
            }
            try {
                encoder.release()
            } catch (_: Exception) {
            }
            try {
                inputSurface?.release()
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
        }

        // Audio muxing is handled separately in the next renderer
        // integration step after the device's audio codec is checked.
        onProgress(1.0)
    }

    private fun drawFrame(
        canvas: Canvas,
        seconds: Double,
        characters: List<*>,
        bitmaps: Map<String, Bitmap>
    ) {
        canvas.drawColor(Color.rgb(190, 225, 250))

        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        // Ground and simple background.
        paint.color = Color.rgb(105, 175, 105)
        canvas.drawRect(
            0f,
            HEIGHT * 0.78f,
            WIDTH.toFloat(),
            HEIGHT.toFloat(),
            paint
        )

        paint.color = Color.rgb(255, 255, 255)
        canvas.drawCircle(1080f, 100f, 48f, paint)

        val count = max(1, characters.size)
        val spacing = WIDTH.toFloat() / (count + 1)

        characters.forEachIndexed { index, item ->
            val data = item as? Map<*, *> ?: emptyMap<Any, Any>()
            val id = data["characterId"]?.toString()
                ?: data["id"]?.toString()
                ?: ""

            val bitmap = bitmaps[id]
            val centerX = spacing * (index + 1)
            val baseY = HEIGHT * 0.77f

            if (bitmap != null) {
                val boxWidth = 330f
                val boxHeight = 470f
                val scale = min(
                    boxWidth / bitmap.width,
                    boxHeight / bitmap.height
                )

                val width = bitmap.width * scale
                val height = bitmap.height * scale

                val left = centerX - width / 2f
                val top = baseY - height

                canvas.drawBitmap(
                    bitmap,
                    null,
                    android.graphics.RectF(
                        left,
                        top,
                        left + width,
                        top + height
                    ),
                    paint
                )
            } else {
                // Placeholder character if no still was returned.
                paint.color = Color.rgb(245, 190, 145)
                canvas.drawCircle(
                    centerX,
                    baseY - 300f,
                    90f,
                    paint
                )

                paint.color = Color.rgb(45, 55, 75)
                canvas.drawRect(
                    centerX - 80f,
                    baseY - 210f,
                    centerX + 80f,
                    baseY,
                    paint
                )
            }

            // Basic talking indicator.
            val mouthOpen = sin(seconds * 9.0) > 0.0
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

    fun saveToDownloads(videoPath: String): String {
        val source = File(videoPath)
        require(source.exists()) { "MP4 file not found" }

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
            }

            val uri = context.contentResolver.insert(
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                values
            ) ?: throw IllegalStateException(
                "Could not create Downloads entry"
            )

            context.contentResolver.openOutputStream(uri).use { output ->
                requireNotNull(output) { "Could not open Downloads file" }
                FileInputStream(source).use { input ->
                    input.copyTo(output)
                }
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
