
package com.mafix.mafix_ai

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.view.Surface
import java.io.File

/**
 * Standalone Stickman MP4 renderer.
 * Encodes image frames into Full HD vertical MP4.
 */
class StickmanVideoRenderer(
    private val context: Context
) {
    companion object {
        private const val WIDTH = 1080
        private const val HEIGHT = 1920
        private const val FPS = 24
        private const val MIME = "video/avc"
        private const val BITRATE = 8_000_000
    }

    fun renderFrames(
        framePaths: List<String>,
        durationSeconds: Int,
        onProgress: ((Double) -> Unit)? = null
    ): String {
        require(framePaths.isNotEmpty()) {
            "A kalla a samar da frame guda daya."
        }

        require(durationSeconds in 1..300) {
            "Duration dole ya kasance tsakanin 1 zuwa 300 seconds."
        }

        framePaths.forEach { path ->
            require(File(path).exists()) {
                "Ba a samu frame ba: $path"
            }
        }

        val output = File(
            context.cacheDir,
            "mafix_stickman_${System.currentTimeMillis()}.mp4"
        )

        var encoder: MediaCodec? = null
        var inputSurface: Surface? = null
        var eglRenderer: EglFrameRenderer? = null
        var muxer: MediaMuxer? = null

        var muxerStarted = false
        var videoTrack = -1
        var completed = false

        val bufferInfo = MediaCodec.BufferInfo()

        try {
            val format = MediaFormat.createVideoFormat(
                MIME,
                WIDTH,
                HEIGHT
            ).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                )
                setInteger(MediaFormat.KEY_BIT_RATE, BITRATE)
                setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            }

            val codec = MediaCodec.createEncoderByType(MIME)
            encoder = codec

            codec.configure(
                format,
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE
            )

            val surface = codec.createInputSurface()
            inputSurface = surface

            val videoMuxer = MediaMuxer(
                output.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )
            muxer = videoMuxer

            codec.start()

            val renderer = EglFrameRenderer(
                surface,
                WIDTH,
                HEIGHT
            )
            eglRenderer = renderer

            val totalFrames = durationSeconds * FPS

            fun drainEncoder(endOfStream: Boolean): Boolean {
                while (true) {
                    val index = codec.dequeueOutputBuffer(
                        bufferInfo,
                        10_000
                    )

                    when {
                        index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            if (!endOfStream) return false
                        }

                        index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted) {
                                "Encoder output format changed twice."
                            }

                            videoTrack = videoMuxer.addTrack(
                                codec.outputFormat
                            )

                            videoMuxer.start()
                            muxerStarted = true
                        }

                        index >= 0 -> {
                            val encodedBuffer =
                                codec.getOutputBuffer(index)

                            if (
                                encodedBuffer != null &&
                                bufferInfo.size > 0
                            ) {
                                check(muxerStarted) {
                                    "MP4 muxer bai fara aiki ba."
                                }

                                encodedBuffer.position(
                                    bufferInfo.offset
                                )
                                encodedBuffer.limit(
                                    bufferInfo.offset + bufferInfo.size
                                )

                                if (
                                    (bufferInfo.flags and
                                        MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0
                                ) {
                                    videoMuxer.writeSampleData(
                                        videoTrack,
                                        encodedBuffer,
                                        bufferInfo
                                    )
                                }
                            }

                            val eos =
                                (bufferInfo.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0

                            codec.releaseOutputBuffer(index, false)

                            if (eos) return true
                        }
                    }
                }
            }

            for (frameIndex in 0 until totalFrames) {
                val path = framePaths[
                    frameIndex % framePaths.size
                ]

                val decoded = BitmapFactory.decodeFile(path)
                    ?: throw IllegalStateException(
                        "An kasa bude frame: $path"
                    )

                val frame = try {
                    Bitmap.createScaledBitmap(
                        decoded,
                        WIDTH,
                        HEIGHT,
                        true
                    )
                } finally {
                    if (!decoded.isRecycled) {
                        decoded.recycle()
                    }
                }

                try {
                    val presentationTimeNs =
                        frameIndex.toLong() *
                            1_000_000_000L / FPS

                    renderer.submit(
                        frame,
                        presentationTimeNs
                    )
                } finally {
                    if (!frame.isRecycled) {
                        frame.recycle()
                    }
                }

                drainEncoder(false)

                if (frameIndex % FPS == 0) {
                    onProgress?.invoke(
                        frameIndex.toDouble() / totalFrames
                    )
                }
            }

            renderer.release()
            eglRenderer = null

            codec.signalEndOfInputStream()
            drainEncoder(true)

            check(muxerStarted) {
                "Ba a fara MP4 muxer ba."
            }

            completed = true
            onProgress?.invoke(1.0)

            check(output.exists() && output.length() > 0) {
                "MP4 file bai samu ba."
            }

            return output.absolutePath
        } finally {
            try {
                eglRenderer?.release()
            } catch (_: Exception) {}

            try {
                inputSurface?.release()
            } catch (_: Exception) {}

            try {
                encoder?.stop()
            } catch (_: Exception) {}

            try {
                encoder?.release()
            } catch (_: Exception) {}

            try {
                if (muxerStarted) muxer?.stop()
            } catch (_: Exception) {}

            try {
                muxer?.release()
            } catch (_: Exception) {}

            if (!completed && output.exists()) {
                output.delete()
            }
        }
    }
}
