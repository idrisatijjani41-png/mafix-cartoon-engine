package com.mafix.mafix_ai

import android.media.AudioFormat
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
import kotlin.math.max
import kotlin.math.min

/** Decodes supported Android audio formats and writes mono, 16 kHz PCM WAV. */
internal object AudioFormatConverter {
    private const val TARGET_SAMPLE_RATE = 16_000
    private const val MAX_WAV_BYTES = 512L * 1024L * 1024L

    fun convertToMono16kWav(sourcePath: String, cacheDirectory: File): String {
        val source = File(sourcePath)
        require(source.isFile && source.length() > 0) { "Audio file is missing or empty." }

        val output = File(cacheDirectory, "mafix_speaker_${System.currentTimeMillis()}.wav")
        try {
            decode(source, output)
            require(output.length() > 44) { "Audio conversion produced an empty WAV." }
            return output.absolutePath
        } catch (error: Exception) {
            output.delete()
            throw error
        }
    }

    private fun decode(source: File, output: File) {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        try {
            extractor.setDataSource(source.absolutePath)
            var sourceTrack = -1
            var sourceFormat: MediaFormat? = null
            for (index in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(index)
                if (format.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                    sourceTrack = index
                    sourceFormat = format
                    break
                }
            }
            require(sourceTrack >= 0 && sourceFormat != null) { "No audio track was found." }
            extractor.selectTrack(sourceTrack)

            val mime = sourceFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalArgumentException("Audio MIME type is missing.")
            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(sourceFormat, null, null, 0)
            decoder.start()

            RandomAccessFile(output, "rw").use { wav ->
                wav.setLength(0)
                wav.write(ByteArray(44))
                BufferedOutputStream(FileOutputStream(wav.fd)).use { pcmOutput ->
                    val info = MediaCodec.BufferInfo()
                    var inputEnded = false
                    var outputEnded = false
                    var inputSampleRate = 0
                    var previousSample = 0.0
                    var hasPrevious = false
                    var sourceSamples = 0L
                    var nextOutputPosition = 0.0
                    var outputBytes = 0L

                    while (!outputEnded) {
                        if (!inputEnded) {
                            val inputIndex = decoder.dequeueInputBuffer(10_000)
                            if (inputIndex >= 0) {
                                val input = decoder.getInputBuffer(inputIndex)
                                    ?: throw IllegalStateException("Could not access decoder input buffer.")
                                input.clear()
                                val size = extractor.readSampleData(input, 0)
                                if (size < 0) {
                                    decoder.queueInputBuffer(
                                        inputIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                    )
                                    inputEnded = true
                                } else {
                                    decoder.queueInputBuffer(
                                        inputIndex, 0, size, extractor.sampleTime, 0,
                                    )
                                    extractor.advance()
                                }
                            }
                        }

                        val outputIndex = decoder.dequeueOutputBuffer(info, 10_000)
                        when {
                            outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                                val format = decoder.outputFormat
                                inputSampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                require(inputSampleRate > 0) { "Decoded audio sample rate is invalid." }
                            }
                            outputIndex >= 0 -> {
                                if (info.size > 0) {
                                    val format = decoder.outputFormat
                                    val sampleRate = if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                                        format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                    } else {
                                        sourceFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                                    }
                                    if (inputSampleRate == 0) inputSampleRate = sampleRate
                                    require(sampleRate == inputSampleRate) {
                                        "Audio sample rate changed during decoding."
                                    }
                                    val channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                                    val encoding = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
                                        format.containsKey(MediaFormat.KEY_PCM_ENCODING)
                                    ) format.getInteger(MediaFormat.KEY_PCM_ENCODING) else 2
                                    val buffer = decoder.getOutputBuffer(outputIndex)
                                        ?: throw IllegalStateException("Could not access decoded audio.")
                                    buffer.position(info.offset)
                                    buffer.limit(info.offset + info.size)
                                    buffer.order(ByteOrder.LITTLE_ENDIAN)
                                    val samplesPerFrame = bytesPerSample(encoding) * channels
                                    require(channels > 0 && samplesPerFrame > 0 && info.size % samplesPerFrame == 0) {
                                        "Decoded audio has an unsupported PCM layout."
                                    }
                                    while (buffer.remaining() >= samplesPerFrame) {
                                        var mono = 0.0
                                        repeat(channels) { mono += readSample(buffer, encoding) }
                                        mono = (mono / channels).coerceIn(-1.0, 1.0)
                                        if (!hasPrevious) {
                                            writePcm16(pcmOutput, mono)
                                            outputBytes += 2
                                            nextOutputPosition += inputSampleRate.toDouble() / TARGET_SAMPLE_RATE
                                            hasPrevious = true
                                        } else {
                                            val currentPosition = sourceSamples.toDouble()
                                            val previousPosition = currentPosition - 1.0
                                            while (nextOutputPosition <= currentPosition) {
                                                val ratio = (nextOutputPosition - previousPosition).coerceIn(0.0, 1.0)
                                                val interpolated = previousSample + (mono - previousSample) * ratio
                                                writePcm16(pcmOutput, interpolated)
                                                outputBytes += 2
                                                nextOutputPosition += inputSampleRate.toDouble() / TARGET_SAMPLE_RATE
                                            }
                                        }
                                        previousSample = mono
                                        sourceSamples++
                                        require(outputBytes <= MAX_WAV_BYTES) {
                                            "Converted audio is too long for local speaker analysis."
                                        }
                                    }
                                }
                                val ended = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                                decoder.releaseOutputBuffer(outputIndex, false)
                                if (ended) outputEnded = true
                            }
                        }
                    }
                    pcmOutput.flush()
                    require(outputBytes > 0) { "No decoded audio samples were produced." }
                    wav.seek(0)
                    writeWavHeader(wav, outputBytes)
                }
            }
        } finally {
            try { decoder?.stop() } catch (_: Exception) { }
            try { decoder?.release() } catch (_: Exception) { }
            try { extractor.release() } catch (_: Exception) { }
        }
    }

    private fun bytesPerSample(encoding: Int): Int = when (encoding) {
        3 -> 1       // PCM 8-bit
        2 -> 2       // PCM 16-bit
        21 -> 3      // PCM 24-bit packed
        22, 4 -> 4   // PCM 32-bit or float
        else -> 0
    }

    private fun readSample(buffer: ByteBuffer, encoding: Int): Double = when (encoding) {
        3 -> ((buffer.get().toInt() and 0xff) - 128) / 128.0
        2 -> buffer.short / 32768.0
        21 -> {
            val b0 = buffer.get().toInt() and 0xff
            val b1 = buffer.get().toInt() and 0xff
            val b2 = buffer.get().toInt()
            (((b2 shl 16) or (b1 shl 8) or b0).toByteSignExtended()) / 8_388_608.0
        }
        22 -> buffer.int / 2_147_483_648.0
        4 -> buffer.float.toDouble()
        else -> throw IllegalArgumentException("Unsupported decoded PCM encoding: $encoding")
    }

    private fun Int.toByteSignExtended(): Int = (this shl 8) shr 8

    private fun writePcm16(output: BufferedOutputStream, sample: Double) {
        val value = (sample.coerceIn(-1.0, 1.0) * 32767.0).toInt()
        output.write(value and 0xff)
        output.write((value shr 8) and 0xff)
    }

    private fun writeWavHeader(file: RandomAccessFile, dataBytes: Long) {
        require(dataBytes <= 0xffffffffL - 36) { "Converted WAV exceeds the supported size." }
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt((36 + dataBytes).toInt())
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1)
        header.putShort(1)
        header.putInt(TARGET_SAMPLE_RATE)
        header.putInt(TARGET_SAMPLE_RATE * 2)
        header.putShort(2)
        header.putShort(16)
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataBytes.toInt())
        file.write(header.array())
    }
}
