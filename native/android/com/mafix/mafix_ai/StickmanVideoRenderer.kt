
package com.mafix.mafix_ai

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.view.Surface
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Full HD vertical Stickman MP4 renderer.
 * Supports optional PCM WAV dialogue audio.
 */
class StickmanVideoRenderer(
    private val context: Context
) {
    companion object {
        private const val WIDTH = 1080
        private const val HEIGHT = 1920
        private const val FPS = 30
        private const val VIDEO_MIME = "video/avc"
        private const val AUDIO_MIME = "audio/mp4a-latm"
        private const val VIDEO_BITRATE = 8_000_000
        private const val AUDIO_BITRATE = 128_000
    }

    fun renderFrames(
        framePaths: List<String>,
        durationSeconds: Int,
        audioPath: String? = null,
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

        if (!audioPath.isNullOrBlank()) {
            require(File(audioPath).isFile && File(audioPath).length() > 44) {
                "Audio file bai samu ba ko babu cikakken sauti."
            }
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

        if (audioPath.isNullOrBlank()) {
            onProgress?.invoke(1.0)
            return videoFile.absolutePath
        }

        val audioFile = File(
            context.cacheDir,
            "mafix_stickman_audio_${System.currentTimeMillis()}.m4a"
        )

        val finalFile = File(
            context.cacheDir,
            "mafix_stickman_final_${System.currentTimeMillis()}.mp4"
        )

        try {
            encodeWavToAac(File(audioPath), audioFile)
            combineTracks(videoFile, audioFile, finalFile)
            onProgress?.invoke(1.0)

            check(finalFile.exists() && finalFile.length() > 0) {
                "MP4 mai sauti bai samu ba."
            }

            return finalFile.absolutePath
        } finally {
            videoFile.delete()
            audioFile.delete()
        }
    }

    /**
     * Adds the dialogue audio to a finished silent MP4 and returns the final
     * file. With no audio the silent MP4 is returned unchanged.
     */
    fun attachAudio(
        videoFile: File,
        audioPath: String?,
        onProgress: ((Double) -> Unit)? = null
    ): String {
        check(videoFile.exists() && videoFile.length() > 0) {
            "MP4 video bai samu ba."
        }

        if (audioPath.isNullOrBlank()) {
            onProgress?.invoke(1.0)
            return videoFile.absolutePath
        }

        require(File(audioPath).isFile && File(audioPath).length() > 44) {
            "Audio file bai samu ba ko babu cikakken sauti."
        }

        val audioFile = File(
            context.cacheDir,
            "mafix_stickman_audio_${System.currentTimeMillis()}.m4a"
        )

        val finalFile = File(
            context.cacheDir,
            "mafix_stickman_final_${System.currentTimeMillis()}.mp4"
        )

        try {
            encodeWavToAac(File(audioPath), audioFile)
            onProgress?.invoke(0.6)
            combineTracks(videoFile, audioFile, finalFile)

            check(finalFile.exists() && finalFile.length() > 0) {
                "MP4 mai sauti bai samu ba."
            }

            onProgress?.invoke(1.0)
            return finalFile.absolutePath
        } finally {
            videoFile.delete()
            audioFile.delete()
        }
    }

    private data class WavInfo(
        val sampleRate: Int,
        val channels: Int,
        val dataOffset: Long,
        val dataSize: Long
    )

    private fun readWavInfo(file: File): WavInfo {
        RandomAccessFile(file, "r").use { input ->
            require(input.length() >= 44) { "WAV file bai cika ba." }

            val header = ByteArray(12)
            input.readFully(header)

            require(
                String(header, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                String(header, 8, 4, Charsets.US_ASCII) == "WAVE"
            ) { "Audio ba WAV format ba ne." }

            var sampleRate = 0
            var channels = 0
            var bits = 0
            var encoding = 0
            var dataOffset = -1L
            var dataSize = 0L

            while (input.filePointer + 8 <= input.length()) {
                val chunkId = ByteArray(4)
                input.readFully(chunkId)
                val chunkSize = readUInt32(input)
                val chunkStart = input.filePointer
                val id = String(chunkId, Charsets.US_ASCII)

                when (id) {
                    "fmt " -> {
                        require(chunkSize >= 16) { "WAV fmt chunk bai cika ba." }
                        encoding = readUInt16(input)
                        channels = readUInt16(input)
                        sampleRate = readUInt32(input).toInt()
                        input.skipBytes(6)
                        bits = readUInt16(input)
                    }

                    "data" -> {
                        dataOffset = chunkStart
                        dataSize = chunkSize
                        break
                    }
                }

                input.seek(chunkStart + chunkSize + (chunkSize % 2))
            }

            require(encoding == 1 && bits == 16) {
                "WAV dole ya kasance PCM 16-bit."
            }
            require(channels in 1..2 && sampleRate > 0) {
                "WAV audio settings ba su dace ba."
            }
            require(dataOffset >= 0 && dataSize > 0) {
                "Ba a samu WAV audio data ba."
            }

            return WavInfo(sampleRate, channels, dataOffset, dataSize)
        }
    }

    private fun readUInt16(input: RandomAccessFile): Int {
        val a = input.read()
        val b = input.read()
        require(a >= 0 && b >= 0)
        return a or (b shl 8)
    }

    private fun readUInt32(input: RandomAccessFile): Long {
        val a = readUInt16(input).toLong()
        val b = readUInt16(input).toLong()
        return a or (b shl 16)
    }

    private fun encodeWavToAac(source: File, output: File) {
        val wav = readWavInfo(source)
        val codecFormat = MediaFormat.createAudioFormat(
            AUDIO_MIME,
            wav.sampleRate,
            wav.channels
        ).apply {
            setInteger(
                MediaFormat.KEY_AAC_PROFILE,
                MediaCodecInfo.CodecProfileLevel.AACObjectLC
            )
            setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BITRATE)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)
        }

        val codec = MediaCodec.createEncoderByType(AUDIO_MIME)
        val muxer = MediaMuxer(
            output.absolutePath,
            MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
        )

        var muxerStarted = false
        var audioTrack = -1
        var inputEnded = false
        var outputEnded = false
        var bytesRead = 0L
        var ptsUs = 0L
        val info = MediaCodec.BufferInfo()
        val bytesPerFrame = wav.channels * 2

        try {
            codec.configure(
                codecFormat,
                null,
                null,
                MediaCodec.CONFIGURE_FLAG_ENCODE
            )
            codec.start()

            RandomAccessFile(source, "r").use { input ->
                input.seek(wav.dataOffset)

                while (!outputEnded) {
                    if (!inputEnded) {
                        val inputIndex = codec.dequeueInputBuffer(10_000)

                        if (inputIndex >= 0) {
                            val buffer = codec.getInputBuffer(inputIndex)
                                ?: throw IllegalStateException("AAC input buffer babu.")

                            buffer.clear()

                            val remaining = wav.dataSize - bytesRead
                            val requested = minOf(
                                buffer.remaining().toLong(),
                                remaining
                            ).toInt()

                            val chunk = ByteArray(requested)
                            val count = if (requested > 0) {
                                input.read(chunk)
                            } else {
                                -1
                            }

                            if (count <= 0) {
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    0,
                                    ptsUs,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputEnded = true
                            } else {
                                val alignedCount = count - count % bytesPerFrame
                                buffer.put(chunk, 0, alignedCount)

                                val frameCount = alignedCount / bytesPerFrame
                                codec.queueInputBuffer(
                                    inputIndex,
                                    0,
                                    alignedCount,
                                    ptsUs,
                                    0
                                )

                                bytesRead += alignedCount
                                ptsUs += frameCount.toLong() *
                                    1_000_000L / wav.sampleRate
                            }
                        }
                    }

                    val outputIndex = codec.dequeueOutputBuffer(info, 10_000)

                    when {
                        outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            check(!muxerStarted) {
                                "AAC output format ya canza sau biyu."
                            }
                            audioTrack = muxer.addTrack(codec.outputFormat)
                            muxer.start()
                            muxerStarted = true
                        }

                        outputIndex >= 0 -> {
                            val encoded = codec.getOutputBuffer(outputIndex)

                            if (encoded != null && info.size > 0) {
                                check(muxerStarted) {
                                    "AAC muxer bai fara ba."
                                }

                                encoded.position(info.offset)
                                encoded.limit(info.offset + info.size)

                                if (
                                    info.flags and
                                    MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0
                                ) {
                                    muxer.writeSampleData(
                                        audioTrack,
                                        encoded,
                                        info
                                    )
                                }
                            }

                            outputEnded =
                                info.flags and
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0

                            codec.releaseOutputBuffer(outputIndex, false)
                        }
                    }
                }
            }

            check(muxerStarted) { "Ba a samar da AAC track ba." }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            try { codec.release() } catch (_: Exception) {}
            try { if (muxerStarted) muxer.stop() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
        }
    }

    private fun combineTracks(
        videoFile: File,
        audioFile: File,
        outputFile: File
    ) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        val muxer = MediaMuxer(
            outputFile.absolutePath,
            MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
        )

        var started = false

        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)

            var videoSourceTrack = -1
            var audioSourceTrack = -1

            for (i in 0 until videoExtractor.trackCount) {
                val format = videoExtractor.getTrackFormat(i)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true) {
                    videoSourceTrack = i
                    break
                }
            }

            for (i in 0 until audioExtractor.trackCount) {
                val format = audioExtractor.getTrackFormat(i)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    audioSourceTrack = i
                    break
                }
            }

            require(videoSourceTrack >= 0 && audioSourceTrack >= 0) {
                "Ba a samu video ko audio track ba."
            }

            videoExtractor.selectTrack(videoSourceTrack)
            audioExtractor.selectTrack(audioSourceTrack)

            val videoTrack = muxer.addTrack(
                videoExtractor.getTrackFormat(videoSourceTrack)
            )
            val audioTrack = muxer.addTrack(
                audioExtractor.getTrackFormat(audioSourceTrack)
            )

            muxer.start()
            started = true

            val buffer = ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()

            var videoDone = false
            var audioDone = false

            while (!videoDone || !audioDone) {
                val videoTime = if (videoDone) Long.MAX_VALUE
                    else videoExtractor.sampleTime
                val audioTime = if (audioDone) Long.MAX_VALUE
                    else audioExtractor.sampleTime

                val useVideo = videoTime <= audioTime

                val extractor = if (useVideo) videoExtractor else audioExtractor
                val track = if (useVideo) videoTrack else audioTrack

                if (extractor.sampleTime < 0) {
                    if (useVideo) videoDone = true else audioDone = true
                    continue
                }

                buffer.clear()
                val size = extractor.readSampleData(buffer, 0)

                if (size < 0) {
                    if (useVideo) videoDone = true else audioDone = true
                    continue
                }

                info.set(
                    0,
                    size,
                    extractor.sampleTime,
                    extractor.sampleFlags
                )

                buffer.position(0)
                buffer.limit(size)
                muxer.writeSampleData(track, buffer, info)
                extractor.advance()
            }
        } finally {
            try { if (started) muxer.stop() } catch (_: Exception) {}
            try { muxer.release() } catch (_: Exception) {}
            try { videoExtractor.release() } catch (_: Exception) {}
            try { audioExtractor.release() } catch (_: Exception) {}
        }
    }
}
