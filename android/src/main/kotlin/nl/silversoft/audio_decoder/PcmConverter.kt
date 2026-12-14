package nl.silversoft.audio_decoder

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.floor

/**
 * Converts a stream of interleaved little-endian 16-bit PCM chunks to another
 * channel count, sample rate and bit depth.
 *
 * Everything works on primitive arrays that are reused between chunks, so a
 * whole track converts without a per-sample object or ByteBuffer call. On slow
 * Android phones the old per-sample path cost about as much time as decoding
 * itself.
 *
 * Feed every chunk to [process] and call [finish] once after the last one;
 * both return the converted bytes in a buffer that is overwritten by the next
 * call, together with the number of valid bytes.
 */
internal class PcmConverter(
    private val sourceSampleRate: Int,
    private val sourceChannels: Int,
    val outputSampleRate: Int,
    val outputChannels: Int,
    private val outputBitsPerSample: Int,
) {
    init {
        require(sourceSampleRate > 0 && outputSampleRate > 0) { "Sample rates must be positive" }
        require(sourceChannels > 0 && outputChannels > 0) { "Channel counts must be positive" }
        require(outputBitsPerSample in SUPPORTED_BIT_DEPTHS) {
            "Unsupported bit depth $outputBitsPerSample (supported: ${SUPPORTED_BIT_DEPTHS.joinToString()})"
        }
    }

    /** Converted bytes of the last [process] or [finish] call. */
    class Output(val bytes: ByteArray, val size: Int)

    private val resampler = if (sourceSampleRate != outputSampleRate) {
        LinearResampler(sourceSampleRate.toDouble() / outputSampleRate, outputChannels)
    } else {
        null
    }

    private var input = ShortArray(0)
    /** Samples of an incomplete frame at the start of [input]. */
    private var carried = 0
    private var mixed = ShortArray(0)
    private var bytes = ByteArray(0)
    private var pendingByte: Byte = 0
    private var hasPendingByte = false

    /** Converts one chunk of 16-bit PCM in the source format. */
    fun process(chunk: ByteArray, length: Int = chunk.size): Output {
        val sampleCount = readSamples(chunk, length)
        val frames = sampleCount / sourceChannels
        val channelSamples = convertChannels(frames)
        val samples = channelSamples.first
        val count = channelSamples.second
        val output = if (resampler != null) {
            val resampled = resampler.process(samples, count / outputChannels, isLast = false)
            encode(resampler.output, resampled * outputChannels)
        } else {
            encode(samples, count)
        }
        // Keep the samples of an incomplete frame for the next chunk.
        carried = sampleCount - frames * sourceChannels
        System.arraycopy(input, frames * sourceChannels, input, 0, carried)
        return output
    }

    /** Emits what the resampler still holds after the last chunk. */
    fun finish(): Output {
        if (resampler == null) return Output(bytes, 0)
        val resampled = resampler.process(ShortArray(0), 0, isLast = true)
        return encode(resampler.output, resampled * outputChannels)
    }

    /**
     * Reads little-endian 16-bit samples from [chunk] into [input] after the
     * carried samples and returns the total; a byte left over at the end is
     * kept for the next chunk.
     */
    private fun readSamples(chunk: ByteArray, length: Int): Int {
        var offset = 0
        var count = carried
        val total = carried + (length + if (hasPendingByte) 1 else 0) / 2
        if (input.size < total) input = input.copyOf(total)
        if (hasPendingByte && length > 0) {
            input[count++] = littleEndian(pendingByte, chunk[0])
            hasPendingByte = false
            offset = 1
        }
        val whole = (length - offset) / 2
        if (whole > 0) {
            ByteBuffer.wrap(chunk, offset, whole * 2).order(ByteOrder.LITTLE_ENDIAN)
                .asShortBuffer().get(input, count, whole)
            count += whole
            offset += whole * 2
        }
        if (offset < length) {
            pendingByte = chunk[offset]
            hasPendingByte = true
        }
        return count
    }

    /** Samples in the output channel layout, and how many of them are valid. */
    private fun convertChannels(frames: Int): Pair<ShortArray, Int> {
        if (sourceChannels == outputChannels) return input to frames * sourceChannels
        val count = frames * outputChannels
        if (mixed.size < count) mixed = ShortArray(count)
        var src = 0
        var dst = 0
        if (outputChannels < sourceChannels) {
            // Mix down: every output channel gets the average of all inputs.
            for (frame in 0 until frames) {
                var sum = 0L
                for (ch in 0 until sourceChannels) sum += input[src + ch]
                val value = (sum / sourceChannels).toInt().coerceIn(-32768, 32767).toShort()
                for (ch in 0 until outputChannels) mixed[dst + ch] = value
                src += sourceChannels
                dst += outputChannels
            }
        } else {
            // Up mix: keep the existing channels, repeat the first for the rest.
            for (frame in 0 until frames) {
                for (ch in 0 until outputChannels) {
                    mixed[dst + ch] = input[src + if (ch < sourceChannels) ch else 0]
                }
                src += sourceChannels
                dst += outputChannels
            }
        }
        return mixed to count
    }

    /** Writes [count] samples at the output bit depth into [bytes]. */
    private fun encode(samples: ShortArray, count: Int): Output {
        val size = count * (outputBitsPerSample / 8)
        if (bytes.size < size) bytes = ByteArray(size)
        when (outputBitsPerSample) {
            16 -> ByteBuffer.wrap(bytes, 0, size).order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().put(samples, 0, count)
            8 -> for (i in 0 until count) {
                bytes[i] = ((samples[i] / 256) + 128).coerceIn(0, 255).toByte()
            }
            24 -> for (i in 0 until count) {
                val s24 = samples[i].toInt() shl 8
                bytes[i * 3] = s24.toByte()
                bytes[i * 3 + 1] = (s24 shr 8).toByte()
                bytes[i * 3 + 2] = (s24 shr 16).toByte()
            }
            32 -> for (i in 0 until count) {
                val s32 = samples[i].toInt() shl 16
                bytes[i * 4] = s32.toByte()
                bytes[i * 4 + 1] = (s32 shr 8).toByte()
                bytes[i * 4 + 2] = (s32 shr 16).toByte()
                bytes[i * 4 + 3] = (s32 shr 24).toByte()
            }
        }
        return Output(bytes, size)
    }

    private fun littleEndian(low: Byte, high: Byte): Short =
        (((high.toInt() and 0xFF) shl 8) or (low.toInt() and 0xFF)).toShort()

    companion object {
        val SUPPORTED_BIT_DEPTHS = setOf(8, 16, 24, 32)
    }
}

/**
 * Linear-interpolation resampler for interleaved 16-bit frames that arrive in
 * chunks. [step] is source frames per output frame. The last frame of each
 * chunk is kept so interpolation continues across chunk boundaries.
 */
internal class LinearResampler(private val step: Double, private val channels: Int) {
    /** Output of the last [process] call; valid up to the returned frame count. */
    var output = ShortArray(0)
        private set

    private var srcPos = 0.0
    private var lastFrame: ShortArray? = null

    /**
     * Resamples [frames] frames of [chunk] and returns the number of output
     * frames in [output]. With [isLast] the stream ends after this chunk and
     * the final frames are emitted instead of waiting for a next chunk.
     */
    fun process(chunk: ShortArray, frames: Int, isLast: Boolean): Int {
        if (frames == 0 && lastFrame == null) return 0
        val maxFrames = ((frames + 1).toDouble() / step).toInt() + 2
        if (output.size < maxFrames * channels) output = ShortArray(maxFrames * channels)

        var outFrames = 0
        val previous = lastFrame
        while (true) {
            val idx0 = floor(srcPos).toInt()
            val idx1 = idx0 + 1
            if (idx0 >= frames) break
            if (idx1 >= frames && !isLast) break

            val frac = srcPos - idx0
            val base = outFrames * channels
            for (ch in 0 until channels) {
                val s0 = if (idx0 < 0) (previous?.get(ch)?.toInt() ?: 0) else chunk[idx0 * channels + ch].toInt()
                val s1 = if (idx1 >= frames) s0 else chunk[idx1 * channels + ch].toInt()
                output[base + ch] = (s0 + (s1 - s0) * frac).toInt().coerceIn(-32768, 32767).toShort()
            }
            outFrames++
            srcPos += step
        }

        if (frames > 0) {
            val last = lastFrame ?: ShortArray(channels)
            System.arraycopy(chunk, (frames - 1) * channels, last, 0, channels)
            lastFrame = last
            srcPos -= frames
        }
        return outFrames
    }
}
