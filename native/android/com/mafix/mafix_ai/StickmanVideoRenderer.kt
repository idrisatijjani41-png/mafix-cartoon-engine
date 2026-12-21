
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
 * Full HD vertical Stickman MP4 renderer.
 * Exports silent MP4 video only; audio is handled outside MAFIX.
 */
class StickmanVideoRenderer(
    private val context: Context
) {
    companion object {
        private const val WIDTH = 1080
        private const val HEIGHT = 1920
        private const val FPS = 30
        private const val VIDEO_MIME = "video/avc"
        private const val VIDEO_BITRATE = 8_000_000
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

        framePaths.forEach {
            require(File(it).isFile) { "Ba a samu frame ba: $it" }
        }

        val videoFile = File(
            context.cacheDir,
            "mafix_stickman_video_${System.currentTimeMillis()}.mp4"
        )

        var encoder: MediaCodec? = null
        var inputSurface: Surface? = null
        var eglRenderer: EglFrameRenderer? = null
        var muxer: MediaMuxer? = null
        var muxerStarted = false
        var completed = false

        try {
            val format = MediaFormat.createVideoFormat(
                VIDEO_MIME,
                WIDTH,
                HEIGHT
            ).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                )
                setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE)
                setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            }

            val codec = MediaCodec.createEncoderByType(VIDEO_MIME)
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
                videoFile.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )
            muxer = videoMuxer

            codec.start()

            val renderer = EglFrameRenderer(surface, WIDTH, HEIGHT)
            eglRenderer = renderer

            var videoTrack = -1
            val bufferInfo = MediaCodec.BufferInfo()
            var eosReceived = false

            fun drainEncoder(endOfStream: Boolean) {
                var idleCount = 0

                while (!eosReceived) {
                    val index = codec.dequeueOutputBuffer(bufferInfo, 10_000)

                    when {
                        index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                            if (!endOfStream) return
                            idleCount++
                            check(idleCount < 1200) {
                                "Video encoder bai kammala ba."
                            }
                        }

                        index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted) {
                                "Video output format ya canza fiye da sau daya."
                            }
                            videoTrack = videoMuxer.addTrack(codec.outputFormat)
                            videoMuxer.start()
                            muxerStarted = true
                        }

                        index >= 0 -> {
                            val encoded = codec.getOutputBuffer(index)

                            if (encoded != null && bufferInfo.size > 0) {
                                check(muxerStarted && videoTrack >= 0) {
                                    "MP4 muxer bai fara ba."
                                }

                                encoded.position(bufferInfo.offset)
                                encoded.limit(bufferInfo.offset + bufferInfo.size)

                                if (
                                    bufferInfo.flags and
                                    MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                                ) {
                                    videoMuxer.writeSampleData(
                                        videoTrack,
                                        encoded,
                                        bufferInfo
                                    )
                                }
                            }

                            val ended =
                                bufferInfo.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                            codec.releaseOutputBuffer(index, false)
                            if (ended) eosReceived = true
                        }
                    }
                }
            }

            val totalFrames = durationSeconds * FPS

            for (frameIndex in 0 until totalFrames) {
                val path = framePaths[frameIndex % framePaths.size]
                val decoded = BitmapFactory.decodeFile(path)
                    ?: throw IllegalStateException("An kasa bude frame: $path")

                // createScaledBitmap may return the original Bitmap when its
                // dimensions already match. Never recycle that same instance
                // before submit(), and release each bitmap exactly once.
                val frame = Bitmap.createScaledBitmap(
                    decoded,
                    WIDTH,
                    HEIGHT,
                    true
                )

                try {
                    renderer.submit(
                        frame,
                        frameIndex.toLong() * 1_000_000_000L / FPS
                    )
                } finally {
                    if (frame !== decoded && !frame.isRecycled) {
                        frame.recycle()
                    }
                    if (!decoded.isRecycled) {
                        decoded.recycle()
                    }
                }

                drainEncoder(false)

                if (frameIndex % FPS == 0) {
                    onProgress?.invoke(
                        frameIndex.toDouble() / totalFrames * 0.75
                    )
                }
            }

            renderer.release()
            eglRenderer = null

            codec.signalEndOfInputStream()
            drainEncoder(true)

            check(muxerStarted) { "Ba a fara MP4 muxer ba." }

            completed = true
            onProgress?.invoke(0.75)

        } finally {
            try { eglRenderer?.release() } catch (_: Exception) {}
            try { inputSurface?.release() } catch (_: Exception) {}
            try { encoder?.stop() } catch (_: Exception) {}
            try { encoder?.release() } catch (_: Exception) {}
            try { if (muxerStarted) muxer?.stop() } catch (_: Exception) {}
            try { muxer?.release() } catch (_: Exception) {}

            if (!completed) videoFile.delete()
        }

        check(videoFile.exists() && videoFile.length() > 0) {
            "MP4 video bai samu ba."
        }

        onProgress?.invoke(1.0)
        return videoFile.absolutePath
    }
}
