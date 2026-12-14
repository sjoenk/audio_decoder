package nl.silversoft.audio_decoder

import java.io.Closeable

/**
 * [PcmConverter]'s conversion in C (pcm_converter.c), with byte-for-byte the
 * same output. Use [create], which returns null when the native library is
 * not available.
 */
internal class NativePcmConverter private constructor(
    private var handle: Long,
    private val sourceChannels: Int,
    private val bytesPerOutputFrame: Int,
    private val step: Double,
) : Closeable {
    private var out = ByteArray(0)

    /** Converts [length] bytes of [chunk]; the result is valid until the next call. */
    fun process(chunk: ByteArray, length: Int): PcmConverter.Output {
        check(handle != 0L) { "Converter is closed" }
        // Up to one incomplete frame and an odd byte are carried over from
        // the previous chunk; the resampler can add a few frames.
        val inputFrames = (length / 2 + sourceChannels + 1) / sourceChannels
        val outputFrames = (inputFrames / step).toLong() + 4
        ensureCapacity(outputFrames * bytesPerOutputFrame)
        val size = nativeProcess(handle, chunk, length, out)
        if (size < 0) throw IllegalStateException("Native PCM conversion failed")
        return PcmConverter.Output(out, size)
    }

    /** Emits what the resampler still holds after the last chunk. */
    fun finish(): PcmConverter.Output {
        check(handle != 0L) { "Converter is closed" }
        ensureCapacity((4.0 / step).toLong() * bytesPerOutputFrame + 4L * bytesPerOutputFrame)
        val size = nativeFinish(handle, out)
        if (size < 0) throw IllegalStateException("Native PCM conversion failed")
        return PcmConverter.Output(out, size)
    }

    private fun ensureCapacity(bytes: Long) {
        require(bytes <= Int.MAX_VALUE) { "Chunk too large" }
        if (out.size < bytes) out = ByteArray(bytes.toInt())
    }

    override fun close() {
        if (handle != 0L) {
            nativeDestroy(handle)
            handle = 0L
        }
    }

    companion object {
        fun create(
            sourceSampleRate: Int,
            sourceChannels: Int,
            outputSampleRate: Int,
            outputChannels: Int,
            outputBitsPerSample: Int,
        ): NativePcmConverter? {
            if (!NativeMp3Decoder.isAvailable) return null
            val handle = nativeCreate(sourceSampleRate, sourceChannels, outputSampleRate, outputChannels, outputBitsPerSample)
            if (handle == 0L) return null
            return NativePcmConverter(
                handle,
                sourceChannels,
                outputChannels * outputBitsPerSample / 8,
                sourceSampleRate.toDouble() / outputSampleRate,
            )
        }

        @JvmStatic private external fun nativeCreate(
            sourceRate: Int, sourceChannels: Int, outputRate: Int, outputChannels: Int, outputBits: Int,
        ): Long
        @JvmStatic private external fun nativeProcess(handle: Long, input: ByteArray, length: Int, out: ByteArray): Int
        @JvmStatic private external fun nativeFinish(handle: Long, out: ByteArray): Int
        @JvmStatic private external fun nativeDestroy(handle: Long)
    }
}
