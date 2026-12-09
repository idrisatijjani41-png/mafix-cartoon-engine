package com.mafix.mafix_ai

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min

/** Streaming MediaCodec decode + mono/16 kHz PCM16 WAV writer. No whole-file PCM buffer. */
class AudioWavConverter {
    private val cancelled = AtomicBoolean(false)

    fun cancel() { cancelled.set(true) }

    fun convert(inputPath: String, outputPath: String): String {
        cancelled.set(false)
        val input = File(inputPath)
        require(input.isFile && input.length() > 0) { "Audio is missing or empty" }
        val output = File(outputPath)
        output.parentFile?.mkdirs()
        if (output.exists()) output.delete()

        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var decoderStarted = false
        var audioOutput: BufferedOutputStream? = null
        var outputBytes = 0L
        try {
            extractor.setDataSource(input.absolutePath)
            var track = -1
            var format: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val candidate = extractor.getTrackFormat(i)
                if (candidate.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    track = i
                    format = candidate
                    break
                }
            }
            require(track >= 0 && format != null) { "No audio track found; file may be corrupted or unsupported" }
            extractor.selectTrack(track)
            val sourceRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val sourceChannels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            require(sourceRate > 0 && sourceChannels in 1..8) { "Unsupported audio sample rate or channel count" }
            val mime = format.getString(MediaFormat.KEY_MIME) ?: error("Audio codec is missing")
            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(format, null, null, 0)
            decoder.start()
            decoderStarted = true

            RandomAccessFile(output, "rw").use { wav ->
                wav.write(ByteArray(44)) // Header filled after streaming PCM is complete.
                audioOutput = BufferedOutputStream(FileOutputStream(output, true), 64 * 1024)
                val info = MediaCodec.BufferInfo()
                var inputEnded = false
                var outputEnded = false
                var decodedRate = sourceRate
                var decodedChannels = sourceChannels
                var pcmEncoding = if (Build.VERSION.SDK_INT >= 24) MediaFormat.ENCODING_PCM_16BIT else 2
                var previous = 0.0
                var havePrevious = false
                var frameIndex = -1L
                var nextOutputPosition = 0.0
                var pcmChunk = ByteArray(64 * 1024)
                var chunkUsed = 0

                fun emit(value: Double) {
                    val normalized = value.coerceIn(-1.0, 1.0)
                    val sample = (normalized * if (normalized < 0) 32768.0 else 32767.0).toInt()
                    if (chunkUsed + 2 > pcmChunk.size) {
                        audioOutput!!.write(pcmChunk, 0, chunkUsed)
                        outputBytes += chunkUsed
                        chunkUsed = 0
                    }
                    pcmChunk[chunkUsed++] = sample.toByte()
                    pcmChunk[chunkUsed++] = (sample shr 8).toByte()
                }

                while (!outputEnded) {
                    if (cancelled.get() || Thread.currentThread().isInterrupted) throw InterruptedException("Audio conversion cancelled")
                    if (!inputEnded) {
                        val idx = decoder.dequeueInputBuffer(10_000)
                        if (idx >= 0) {
                            val buffer = decoder.getInputBuffer(idx) ?: error("Decoder input buffer unavailable")
                            buffer.clear()
                            val size = extractor.readSampleData(buffer, 0)
                            if (size < 0) {
                                decoder.queueInputBuffer(idx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputEnded = true
                            } else {
                                decoder.queueInputBuffer(idx, 0, size, extractor.sampleTime.coerceAtLeast(0), 0)
                                extractor.advance()
                            }
                        }
                    }
                    val outIndex = decoder.dequeueOutputBuffer(info, 10_000)
                    when {
                        outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val outFormat = decoder.outputFormat
                            decodedRate = outFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            decodedChannels = outFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            if (Build.VERSION.SDK_INT >= 24 && outFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                pcmEncoding = outFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                            require(decodedRate > 0 && decodedChannels in 1..8) { "Decoder returned unsupported PCM format" }
                        }
                        outIndex >= 0 -> {
                            val buffer = decoder.getOutputBuffer(outIndex)
                            if (buffer != null && info.size > 0) {
                                buffer.position(info.offset)
                                buffer.limit(info.offset + info.size)
                                val bytesPerSample = if (pcmEncoding == 4) 4 else 2 // PCM_FLOAT or PCM_16BIT
                                val frameBytes = decodedChannels * bytesPerSample
                                require(frameBytes > 0) { "Invalid decoded PCM frame size" }
                                val frames = info.size / frameBytes
                                buffer.order(ByteOrder.LITTLE_ENDIAN)
                                for (f in 0 until frames) {
                                    var mono = 0.0
                                    repeat(decodedChannels) {
                                        mono += if (pcmEncoding == 4) buffer.float.toDouble() else buffer.short / 32768.0
                                    }
                                    mono /= decodedChannels
                                    frameIndex++
                                    if (!havePrevious) {
                                        previous = mono
                                        havePrevious = true
                                        nextOutputPosition = 0.0
                                        emit(mono)
                                        nextOutputPosition += decodedRate.toDouble() / 16000.0
                                    } else {
                                        val currentIndex = frameIndex.toDouble()
                                        while (nextOutputPosition <= currentIndex && nextOutputPosition > currentIndex - 1.0) {
                                            val fraction = nextOutputPosition - (currentIndex - 1.0)
                                            emit(previous + (mono - previous) * fraction)
                                            nextOutputPosition += decodedRate.toDouble() / 16000.0
                                        }
                                        previous = mono
                                    }
                                }
                            }
                            val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            decoder.releaseOutputBuffer(outIndex, false)
                            if (eos) outputEnded = true
                        }
                    }
                }
                if (chunkUsed > 0) {
                    audioOutput!!.write(pcmChunk, 0, chunkUsed)
                    outputBytes += chunkUsed
                }
                audioOutput!!.flush()
                audioOutput!!.close()
                audioOutput = null
                require(outputBytes > 0 && outputBytes <= 0xFFFFFFFFL - 36) { "Decoded audio is empty or too large for WAV" }
                val dataSize = outputBytes.toInt()
                wav.seek(0)
                wav.write("RIFF".toByteArray(Charsets.US_ASCII))
                writeLe32(wav, dataSize + 36)
                wav.write("WAVEfmt ".toByteArray(Charsets.US_ASCII))
                writeLe32(wav, 16)
                writeLe16(wav, 1) // PCM
                writeLe16(wav, 1) // mono
                writeLe32(wav, 16000)
                writeLe32(wav, 32000)
                writeLe16(wav, 2)
                writeLe16(wav, 16)
                wav.write("data".toByteArray(Charsets.US_ASCII))
                writeLe32(wav, dataSize)
            }
            check(output.isFile && output.length() == outputBytes + 44) { "WAV output verification failed" }
            return output.absolutePath
        } catch (e: Exception) {
            output.delete()
            if (e is InterruptedException) throw e
            throw IllegalArgumentException("Could not decode audio into 16 kHz PCM WAV: ${e.message ?: e.javaClass.simpleName}", e)
        } finally {
            try { audioOutput?.close() } catch (_: Exception) { }
            try { if (decoderStarted) decoder?.stop() } catch (_: Exception) { }
            try { decoder?.release() } catch (_: Exception) { }
            try { extractor.release() } catch (_: Exception) { }
        }
    }

    private fun writeLe16(file: RandomAccessFile, value: Int) {
        file.write(value and 0xff)
        file.write((value shr 8) and 0xff)
    }

    private fun writeLe32(file: RandomAccessFile, value: Int) {
        file.write(value and 0xff)
        file.write((value shr 8) and 0xff)
        file.write((value shr 16) and 0xff)
        file.write((value shr 24) and 0xff)
    }
}
