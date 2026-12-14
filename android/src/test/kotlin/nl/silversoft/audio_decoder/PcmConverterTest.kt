package nl.silversoft.audio_decoder

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.floor
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

internal class PcmConverterTest {
    @Test
    fun matchesPreviousImplementation_acrossFormatsAndChunkSizes() {
        val cases = listOf(
            // sourceRate, sourceChannels, outputRate, outputChannels, bits
            listOf(44_100, 2, 22_050, 2, 16),
            listOf(44_100, 2, 22_050, 1, 16),
            listOf(48_000, 2, 44_100, 2, 16),
            listOf(22_050, 1, 44_100, 2, 16),
            listOf(44_100, 2, 44_100, 2, 16),
            listOf(44_100, 1, 44_100, 2, 8),
            listOf(44_100, 2, 32_000, 2, 24),
            listOf(44_100, 2, 48_000, 1, 32),
        )
        val random = Random(42)
        for ((srcRate, srcCh, dstRate, dstCh, bits) in cases) {
            val chunks = List(40) {
                val frames = random.nextInt(1, 1200)
                ByteArray(frames * srcCh * 2).also { random.nextBytes(it) }
            }
            val expected = PreviousConversion.convert(chunks, srcRate, srcCh, dstRate, dstCh, bits)

            val converter = PcmConverter(srcRate, srcCh, dstRate, dstCh, bits)
            val actual = ByteArrayOutputStream()
            for (chunk in chunks) {
                val out = converter.process(chunk)
                actual.write(out.bytes, 0, out.size)
            }
            val rest = converter.finish()
            actual.write(rest.bytes, 0, rest.size)

            assertContentEquals(expected, actual.toByteArray(), "case $srcRate/$srcCh -> $dstRate/$dstCh/$bits")
        }
    }

    @Test
    fun sampleSplitAcrossChunks_isKept() {
        val samples = shortArrayOf(1, -2, 300, -32768, 32767, 12)
        val bytes = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        samples.forEach { bytes.putShort(it) }
        val all = bytes.array()

        val converter = PcmConverter(44_100, 2, 44_100, 2, 16)
        val out = ByteArrayOutputStream()
        for (part in listOf(all.copyOfRange(0, 3), all.copyOfRange(3, 8), all.copyOfRange(8, all.size))) {
            val converted = converter.process(part)
            out.write(converted.bytes, 0, converted.size)
        }
        assertContentEquals(all, out.toByteArray())
    }

    @Test
    fun halvingTheRate_halvesTheFrameCount() {
        val converter = PcmConverter(44_100, 2, 22_050, 2, 16)
        var bytes = 0
        repeat(10) { bytes += converter.process(ByteArray(4410 * 4)).size }
        bytes += converter.finish().size
        assertEquals(22_050 * 4, bytes)
    }

    @Test
    fun unsupportedBitDepth_isRejected() {
        assertFailsWith<IllegalArgumentException> { PcmConverter(44_100, 2, 44_100, 2, 12) }
    }

    /** The byte-based conversion of audio_decoder 0.8.x, kept as the reference. */
    private object PreviousConversion {
        fun convert(chunks: List<ByteArray>, srcRate: Int, srcCh: Int, dstRate: Int, dstCh: Int, bits: Int): ByteArray {
            val out = ByteArrayOutputStream()
            val state = if (srcRate != dstRate) ResamplerState(srcRate.toDouble() / dstRate, dstCh) else null
            chunks.forEachIndexed { index, raw ->
                val isLast = index == chunks.lastIndex
                val chunk = raw
                    .let { if (srcCh != dstCh) convertChannels(it, srcCh, dstCh) else it }
                    .let { if (state != null) resampleChunk(state, it, isLast) else it }
                    .let { if (bits != 16) convertBitDepth(it, 16, bits) else it }
                out.write(chunk)
            }
            return out.toByteArray()
        }

        class ResamplerState(val step: Double, val channels: Int) {
            var srcPos: Double = 0.0
            var lastFrame: ShortArray? = null
        }

        fun resampleChunk(state: ResamplerState, chunk: ByteArray, isLastChunk: Boolean): ByteArray {
            val bytesPerFrame = state.channels * 2
            val chunkFrames = chunk.size / bytesPerFrame
            if (chunkFrames == 0 && state.lastFrame == null) return ByteArray(0)

            val srcBuf = if (chunkFrames > 0) ByteBuffer.wrap(chunk).order(ByteOrder.LITTLE_ENDIAN) else null
            val maxFrames = ((chunkFrames + 1).toDouble() / state.step).toInt() + 2
            val output = ByteArray(maxFrames * bytesPerFrame)
            val outBuf = ByteBuffer.wrap(output).order(ByteOrder.LITTLE_ENDIAN)
            var outFrames = 0

            while (true) {
                val idx0 = floor(state.srcPos).toInt()
                val idx1 = idx0 + 1

                if (idx0 >= chunkFrames) break
                if (idx1 >= chunkFrames && !isLastChunk) break

                val frac = state.srcPos - idx0
                for (ch in 0 until state.channels) {
                    val s0 = if (idx0 < 0) {
                        state.lastFrame?.get(ch)?.toInt() ?: 0
                    } else {
                        srcBuf!!.getShort(idx0 * bytesPerFrame + ch * 2).toInt()
                    }
                    val s1 = if (idx1 >= chunkFrames) {
                        s0
                    } else {
                        srcBuf!!.getShort(idx1 * bytesPerFrame + ch * 2).toInt()
                    }
                    val interpolated = (s0 + (s1 - s0) * frac).toInt().coerceIn(-32768, 32767).toShort()
                    outBuf.putShort(interpolated)
                }
                outFrames++

                state.srcPos += state.step
            }

            if (chunkFrames > 0) {
                // Save last frame for interpolation across chunk boundaries
                val lf = ShortArray(state.channels)
                for (ch in 0 until state.channels) {
                    lf[ch] = srcBuf!!.getShort((chunkFrames - 1) * bytesPerFrame + ch * 2)
                }
                state.lastFrame = lf

                // Adjust position relative to next chunk
                state.srcPos -= chunkFrames
            }

            val totalBytes = outFrames * bytesPerFrame
            return if (totalBytes == output.size) output else output.copyOf(totalBytes)
        }

        fun convertChannels(pcmData: ByteArray, srcChannels: Int, dstChannels: Int): ByteArray {
            val srcBytesPerFrame = srcChannels * 2 // 16-bit
            val dstBytesPerFrame = dstChannels * 2
            val numFrames = pcmData.size / srcBytesPerFrame
            val output = ByteArray(numFrames * dstBytesPerFrame)
            val srcBuf = ByteBuffer.wrap(pcmData).order(ByteOrder.LITTLE_ENDIAN)
            val dstBuf = ByteBuffer.wrap(output).order(ByteOrder.LITTLE_ENDIAN)

            for (i in 0 until numFrames) {
                val samples = ShortArray(srcChannels)
                for (ch in 0 until srcChannels) {
                    samples[ch] = srcBuf.getShort(i * srcBytesPerFrame + ch * 2)
                }
                if (dstChannels < srcChannels) {
                    // Mix down to fewer channels
                    var sum = 0L
                    for (s in samples) sum += s.toLong()
                    val mixed = (sum / srcChannels).toInt().coerceIn(-32768, 32767).toShort()
                    for (ch in 0 until dstChannels) {
                        dstBuf.putShort(i * dstBytesPerFrame + ch * 2, mixed)
                    }
                } else {
                    // Upmix: duplicate existing channels
                    for (ch in 0 until dstChannels) {
                        dstBuf.putShort(i * dstBytesPerFrame + ch * 2, samples[if (ch < srcChannels) ch else 0])
                    }
                }
            }
            return output
        }

        fun convertBitDepth(pcmData: ByteArray, srcBits: Int, dstBits: Int): ByteArray {
            val srcBytesPerSample = srcBits / 8
            val dstBytesPerSample = dstBits / 8
            val numSamples = pcmData.size / srcBytesPerSample
            val output = ByteArray(numSamples * dstBytesPerSample)
            val srcBuf = ByteBuffer.wrap(pcmData).order(ByteOrder.LITTLE_ENDIAN)
            val dstBuf = ByteBuffer.wrap(output).order(ByteOrder.LITTLE_ENDIAN)

            for (i in 0 until numSamples) {
                val sample16 = srcBuf.getShort(i * srcBytesPerSample).toInt()
                when (dstBits) {
                    8 -> output[i] = ((sample16 / 256) + 128).coerceIn(0, 255).toByte()
                    16 -> dstBuf.putShort(i * 2, sample16.toShort())
                    24 -> {
                        val s24 = sample16 shl 8
                        output[i * 3] = (s24 and 0xFF).toByte()
                        output[i * 3 + 1] = ((s24 shr 8) and 0xFF).toByte()
                        output[i * 3 + 2] = ((s24 shr 16) and 0xFF).toByte()
                    }
                    32 -> dstBuf.putInt(i * 4, sample16 shl 16)
                }
            }
            return output
        }

    }
}
