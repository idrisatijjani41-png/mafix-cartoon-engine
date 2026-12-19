
package com.mafix.mafix_ai

import java.io.File
import java.io.RandomAccessFile
import kotlin.math.max
import kotlin.math.min

data class StickmanAudioSegment(
    val path: String,
    val startMilliseconds: Long
)

object StickmanAudioMixer {

    private data class WavInfo(
        val sampleRate: Int,
        val channels: Int,
        val dataOffset: Long,
        val dataSize: Long
    )

    private const val HEADER_SIZE = 44
    private const val CHUNK_FRAMES = 4096

    fun mixToWav(
        segments: List<StickmanAudioSegment>,
        durationSeconds: Int,
        outputFile: File
    ): String {
        require(durationSeconds in 1..300) {
            "Duration dole ya kasance tsakanin 1 zuwa 300 seconds."
        }

        require(segments.isNotEmpty()) {
            "Ba a samu audio segments ba."
        }

        val files = segments.map { segment ->
            require(segment.startMilliseconds >= 0) {
                "Audio start time ba zai zama kasa da sifili ba."
            }

            val file = File(segment.path)

            require(file.isFile && file.length() > HEADER_SIZE) {
                "Audio file bai samu ba: ${segment.path}"
            }

            file
        }

        val infos = files.map { readWavInfo(it) }
        val reference = infos.first()

        infos.forEach { info ->
            require(
                info.sampleRate == reference.sampleRate &&
                info.channels == reference.channels
            ) {
                "Dole duk WAV su kasance da sample rate da channels iri daya."
            }
        }

        val sampleRate = reference.sampleRate
        val channels = reference.channels
        val bytesPerFrame = channels * 2
        val totalFrames = durationSeconds.toLong() * sampleRate
        val totalDataSize = totalFrames * bytesPerFrame

        require(totalDataSize <= 0xFFFFFFFFL - 36L) {
            "Audio ya yi girma fiye da WAV limit."
        }

        outputFile.parentFile?.mkdirs()

        RandomAccessFile(outputFile, "rw").use { output ->
            output.setLength(0)
            writeWavHeader(
                output,
                sampleRate,
                channels,
                totalDataSize
            )

            val inputs = files.map { file ->
                RandomAccessFile(file, "r")
            }

            try {
                var chunkStart = 0L

                while (chunkStart < totalFrames) {
                    val frameCount = min(
                        CHUNK_FRAMES.toLong(),
                        totalFrames - chunkStart
                    ).toInt()

                    val mixed = IntArray(frameCount * channels)

                    segments.forEachIndexed { index, segment ->
                        val info = infos[index]
                        val input = inputs[index]

                        val segmentStart =
                            segment.startMilliseconds * sampleRate / 1000L

                        val segmentFrames =
                            info.dataSize / bytesPerFrame

                        val segmentEnd = segmentStart + segmentFrames

                        val overlapStart = max(chunkStart, segmentStart)
                        val overlapEnd = min(
                            chunkStart + frameCount,
                            segmentEnd
                        )

                        if (overlapEnd <= overlapStart) {
                            return@forEachIndexed
                        }

                        val overlapFrames =
                            (overlapEnd - overlapStart).toInt()

                        val overlapSamples = overlapFrames * channels
                        val byteCount = overlapSamples * 2

                        val sourceOffset =
                            info.dataOffset +
                            (overlapStart - segmentStart) * bytesPerFrame

                        input.seek(sourceOffset)

                        val bytes = ByteArray(byteCount)
                        input.readFully(bytes)

                        val targetSampleOffset =
                            ((overlapStart - chunkStart) * channels).toInt()

                        for (sampleIndex in 0 until overlapSamples) {
                            val low = bytes[sampleIndex * 2].toInt() and 0xFF
                            val high = bytes[sampleIndex * 2 + 1].toInt()

                            val sample = (high shl 8) or low

                            mixed[targetSampleOffset + sampleIndex] +=
                                sample.toShort().toInt()
                        }
                    }

                    val outputBytes = ByteArray(mixed.size * 2)

                    for (i in mixed.indices) {
                        val sample = mixed[i].coerceIn(-32768, 32767)

                        outputBytes[i * 2] =
                            (sample and 0xFF).toByte()

                        outputBytes[i * 2 + 1] =
                            ((sample shr 8) and 0xFF).toByte()
                    }

                    output.write(outputBytes)
                    chunkStart += frameCount
                }
            } finally {
                inputs.forEach {
                    try {
                        it.close()
                    } catch (_: Exception) {
                    }
                }
            }
        }

        require(outputFile.exists() && outputFile.length() > HEADER_SIZE) {
            "Ba a iya samar da mixed WAV ba."
        }

        return outputFile.absolutePath
    }

    private fun readWavInfo(file: File): WavInfo {
        RandomAccessFile(file, "r").use { input ->
            require(input.length() >= HEADER_SIZE) {
                "WAV file bai cika ba."
            }

            val header = ByteArray(12)
            input.readFully(header)

            require(
                String(header, 0, 4, Charsets.US_ASCII) == "RIFF" &&
                String(header, 8, 4, Charsets.US_ASCII) == "WAVE"
            ) {
                "Audio ba WAV format ba ne."
            }

            var encoding = 0
            var channels = 0
            var sampleRate = 0
            var bits = 0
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
                        require(chunkSize >= 16) {
                            "WAV fmt chunk bai cika ba."
                        }

                        encoding = readUInt16(input)
                        channels = readUInt16(input)
                        sampleRate = readUInt32(input).toInt()
                        input.skipBytes(6)
                        bits = readUInt16(input)
                    }

                    "data" -> {
                        dataOffset = chunkStart
                        dataSize = min(
                            chunkSize,
                            input.length() - chunkStart
                        )
                        break
                    }
                }

                input.seek(
                    chunkStart + chunkSize + (chunkSize % 2)
                )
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

            return WavInfo(
                sampleRate,
                channels,
                dataOffset,
                dataSize
            )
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

    private fun writeUInt16(
        output: RandomAccessFile,
        value: Int
    ) {
        output.write(value and 0xFF)
        output.write((value shr 8) and 0xFF)
    }

    private fun writeUInt32(
        output: RandomAccessFile,
        value: Long
    ) {
        writeUInt16(output, (value and 0xFFFF).toInt())
        writeUInt16(output, ((value shr 16) and 0xFFFF).toInt())
    }

    private fun writeWavHeader(
        output: RandomAccessFile,
        sampleRate: Int,
        channels: Int,
        dataSize: Long
    ) {
        val byteRate = sampleRate * channels * 2
        val blockAlign = channels * 2

        output.write("RIFF".toByteArray(Charsets.US_ASCII))
        writeUInt32(output, dataSize + 36)

        output.write("WAVE".toByteArray(Charsets.US_ASCII))
        output.write("fmt ".toByteArray(Charsets.US_ASCII))

        writeUInt32(output, 16)
        writeUInt16(output, 1)
        writeUInt16(output, channels)
        writeUInt32(output, sampleRate.toLong())
        writeUInt32(output, byteRate.toLong())
        writeUInt16(output, blockAlign)
        writeUInt16(output, 16)

        output.write("data".toByteArray(Charsets.US_ASCII))
        writeUInt32(output, dataSize)
    }
}
