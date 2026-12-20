package com.mafix.mafix_ai

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.view.Surface
import java.io.File
import java.nio.ByteBuffer

/**
 * Streams raw RGBA frames straight into the hardware H.264 encoder.
 *
 * No PNG is written or decoded: Flutter sends one frame at a time, the frame
 * is copied into one reused Bitmap, drawn onto the encoder surface and the
 * encoder is drained immediately. Frames must arrive in order; a missing or
 * repeated frame is an error, so the frame count is always duration x 30.
 *
 * All calls must come from the same thread (MainActivity's single executor).
 */
internal class StickmanFrameStream(
    context: Context,
    private val durationSeconds: Int
) {
    companion object {
        const val WIDTH = 1080
        const val HEIGHT = 1920
        const val FPS = 30
        private const val VIDEO_MIME = "video/avc"
        private const val VIDEO_BITRATE = 10_000_000
    }

    val totalFrames: Int = durationSeconds * FPS

    val videoFile: File = File(
        context.cacheDir,
        "mafix_stickman_stream_${System.currentTimeMillis()}.mp4"
    )

    private var codec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var egl: EglFrameRenderer? = null
    private var muxer: MediaMuxer? = null
    private var muxerStarted = false
    private var videoTrack = -1
    private var eosReceived = false
    private var nextIndex = 0
    private var closed = false

    private val bufferInfo = MediaCodec.BufferInfo()
    private val bitmap: Bitmap =
        Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)

    fun start() {
        require(durationSeconds in 1..300) {
            "Duration dole ya kasance tsakanin 1 zuwa 300 seconds."
        }

        try {
            val format = MediaFormat.createVideoFormat(VIDEO_MIME, WIDTH, HEIGHT).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface
                )
                setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE)
                setInteger(MediaFormat.KEY_FRAME_RATE, FPS)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            }

            val encoder = MediaCodec.createEncoderByType(VIDEO_MIME)
            codec = encoder
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)

            val surface = encoder.createInputSurface()
            inputSurface = surface

            muxer = MediaMuxer(
                videoFile.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            )

            encoder.start()
            egl = EglFrameRenderer(surface, WIDTH, HEIGHT)
        } catch (error: Throwable) {
            cancel()
            throw error
        }
    }

    /** Encodes one frame. [rgba] is WIDTH x HEIGHT x 4 bytes, R G B A order. */
    fun push(index: Int, rgba: ByteArray) {
        check(!closed) { "Frame stream is closed." }
        check(index == nextIndex) {
            "Frame out of order: expected $nextIndex but received $index."
        }
        check(index < totalFrames) {
            "Too many frames: $totalFrames expected."
        }
        require(rgba.size == WIDTH * HEIGHT * 4) {
            "Frame size is wrong: ${rgba.size} bytes."
        }

        bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))

        val renderer = egl ?: error("Frame stream was not started.")
        renderer.submit(bitmap, index.toLong() * 1_000_000_000L / FPS)

        drain(false)
        nextIndex++
    }

    /** Ends the video and returns the silent MP4 file. */
    fun finish(): File {
        check(!closed) { "Frame stream is closed." }
        check(nextIndex == totalFrames) {
            "Frame count mismatch: received $nextIndex of $totalFrames."
        }

        val encoder = codec ?: error("Frame stream was not started.")

        try {
            egl?.release()
            egl = null

            encoder.signalEndOfInputStream()
            drain(true)

            check(muxerStarted) { "Ba a fara MP4 muxer ba." }
        } catch (error: Throwable) {
            cancel()
            throw error
        }

        releaseCodecAndMuxer(deleteFile = false)
        check(videoFile.isFile && videoFile.length() > 0) {
            "MP4 video bai samu ba."
        }
        return videoFile
    }

    fun cancel() {
        if (closed) return
        releaseCodecAndMuxer(deleteFile = true)
    }

    private fun releaseCodecAndMuxer(deleteFile: Boolean) {
        closed = true

        try { egl?.release() } catch (_: Exception) {}
        egl = null
        try { inputSurface?.release() } catch (_: Exception) {}
        inputSurface = null
        try { codec?.stop() } catch (_: Exception) {}
        try { codec?.release() } catch (_: Exception) {}
        codec = null
        try { if (muxerStarted) muxer?.stop() } catch (_: Exception) {}
        try { muxer?.release() } catch (_: Exception) {}
        muxer = null
        if (!bitmap.isRecycled) bitmap.recycle()
        if (deleteFile) videoFile.delete()
    }

    private fun drain(endOfStream: Boolean) {
        val encoder = codec ?: return
        val videoMuxer = muxer ?: return
        var idleCount = 0

        while (!eosReceived) {
            val index = encoder.dequeueOutputBuffer(bufferInfo, 10_000)

            when {
                index == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!endOfStream) return
                    idleCount++
                    check(idleCount < 1200) { "Video encoder bai kammala ba." }
                }

                index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    check(!muxerStarted) {
                        "Video output format ya canza fiye da sau daya."
                    }
                    videoTrack = videoMuxer.addTrack(encoder.outputFormat)
                    videoMuxer.start()
                    muxerStarted = true
                }

                index >= 0 -> {
                    val encoded = encoder.getOutputBuffer(index)

                    if (encoded != null && bufferInfo.size > 0) {
                        check(muxerStarted && videoTrack >= 0) {
                            "MP4 muxer bai fara ba."
                        }

                        encoded.position(bufferInfo.offset)
                        encoded.limit(bufferInfo.offset + bufferInfo.size)

                        if (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                            videoMuxer.writeSampleData(videoTrack, encoded, bufferInfo)
                        }
                    }

                    val ended =
                        bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                    encoder.releaseOutputBuffer(index, false)
                    if (ended) eosReceived = true
                }
            }
        }
    }
}
