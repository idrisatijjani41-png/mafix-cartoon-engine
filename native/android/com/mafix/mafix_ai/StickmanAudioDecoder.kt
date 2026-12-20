package com.mafix.mafix_ai

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.AudioFormat
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Decodes Worker-generated MP3 dialogue into PCM16 WAV for the mixer. */
object StickmanAudioDecoder {
    fun decodeToWav(source: File, output: File): String {
        require(source.isFile && source.length() > 128L) {
            "MP3 audio file bai samu ba ko bai cika ba."
        }
        output.parentFile?.mkdirs()
        val raw = File(output.parentFile, output.nameWithoutExtension + ".pcm")
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var sampleRate = 0
        var channels = 0
        var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
        var inputEnded = false
        var outputEnded = false
        var totalBytes = 0L

        try {
            extractor.setDataSource(source.absolutePath)
            var audioTrack = -1
            var inputFormat: MediaFormat? = null
            for (index in 0 until extractor.trackCount) {
                val candidate = extractor.getTrackFormat(index)
                val mime = candidate.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrack = index
                    inputFormat = candidate
                    break
                }
            }
            require(audioTrack >= 0 && inputFormat != null) {
                "Ba a gano MP3 audio track ba."
            }
            val selectedFormat = inputFormat
                ?: throw IllegalStateException("Audio format bai samu ba.")
            extractor.selectTrack(audioTrack)
            val mime = selectedFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("Audio MIME bai samu ba.")
            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(selectedFormat, null, null, 0)
            decoder.start()
            val info = MediaCodec.BufferInfo()

            FileOutputStream(raw).use { stream ->
                while (!outputEnded) {
                    if (!inputEnded) {
                        val inputIndex = decoder.dequeueInputBuffer(10_000)
                        if (inputIndex >= 0) {
                            val inputBuffer = decoder.getInputBuffer(inputIndex)
                                ?: throw IllegalStateException("MP3 decoder input buffer babu.")
                            inputBuffer.clear()
                            val size = extractor.readSampleData(inputBuffer, 0)
                            if (size < 0) {
                                decoder.queueInputBuffer(
                                    inputIndex, 0, 0, 0,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM
                                )
                                inputEnded = true
                            } else {
                                decoder.queueInputBuffer(
                                    inputIndex, 0, size,
                                    extractor.sampleTime.coerceAtLeast(0), 0
                                )
                                extractor.advance()
                            }
                        }
                    }

                    val outputIndex = decoder.dequeueOutputBuffer(info, 10_000)
                    when {
                        outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                            val format = decoder.outputFormat
                            sampleRate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                            channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                                pcmEncoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                            }
                        }
                        outputIndex >= 0 -> {
                            val buffer = decoder.getOutputBuffer(outputIndex)
                            if (buffer != null && info.size > 0) {
                                buffer.position(info.offset)
                                buffer.limit(info.offset + info.size)
                                val bytes = ByteArray(info.size)
                                buffer.get(bytes)
                                val pcm16 = convertToPcm16(bytes, pcmEncoding)
                                stream.write(pcm16)
                                totalBytes += pcm16.size
                            }
                            outputEnded =
                                info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                            decoder.releaseOutputBuffer(outputIndex, false)
                        }
                    }
                }
            }

            require(sampleRate > 0 && channels in 1..2 && totalBytes > 0) {
                "MP3 decode bai samar da PCM audio mai inganci ba."
            }
            require(totalBytes <= 0xFFFFFFFFL - 36L) {
                "Audio ya wuce girman WAV da ake iya sarrafawa."
            }
            writeWav(raw, output, sampleRate, channels, totalBytes)
            require(output.isFile && output.length() > 44L) {
                "Ba a samar da WAV daga MP3 ba."
            }
            return output.absolutePath
        } finally {
            try { decoder?.stop() } catch (_: Exception) {}
            try { decoder?.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
            raw.delete()
        }
    }

    private fun convertToPcm16(bytes: ByteArray, encoding: Int): ByteArray {
        if (encoding == AudioFormat.ENCODING_PCM_16BIT) return bytes
        return when (encoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val input = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
                val output = ByteBuffer.allocate((bytes.size / 4) * 2)
                    .order(ByteOrder.LITTLE_ENDIAN)
                while (input.remaining() >= 4) {
                    val sample = input.float.coerceIn(-1f, 1f)
                    output.putShort((sample * 32767f).toInt().toShort())
                }
                output.array()
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                val output = ByteArray(bytes.size * 2)
                for (i in bytes.indices) {
                    val sample = ((bytes[i].toInt() and 0xff) - 128) shl 8
                    output[i * 2] = (sample and 0xff).toByte()
                    output[i * 2 + 1] = ((sample shr 8) and 0xff).toByte()
                }
                output
            }
            else -> throw IllegalStateException("Android ya dawo da PCM format mara tallafi: $encoding")
        }
    }

    private fun writeWav(raw: File, output: File, rate: Int, channels: Int, dataSize: Long) {
        val byteRate = rate * channels * 2
        RandomAccessFile(output, "rw").use { wav ->
            wav.setLength(0)
            wav.writeBytes("RIFF")
            writeIntLE(wav, (36L + dataSize).toInt())
            wav.writeBytes("WAVE")
            wav.writeBytes("fmt ")
            writeIntLE(wav, 16)
            writeShortLE(wav, 1)
            writeShortLE(wav, channels)
            writeIntLE(wav, rate)
            writeIntLE(wav, byteRate)
            writeShortLE(wav, channels * 2)
            writeShortLE(wav, 16)
            wav.writeBytes("data")
            writeIntLE(wav, dataSize.toInt())
            raw.inputStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    wav.write(buffer, 0, count)
                }
            }
        }
    }

    private fun writeIntLE(file: RandomAccessFile, value: Int) {
        file.write(value and 0xff)
        file.write((value shr 8) and 0xff)
        file.write((value shr 16) and 0xff)
        file.write((value shr 24) and 0xff)
    }

    private fun writeShortLE(file: RandomAccessFile, value: Int) {
        file.write(value and 0xff)
        file.write((value shr 8) and 0xff)
    }
}

