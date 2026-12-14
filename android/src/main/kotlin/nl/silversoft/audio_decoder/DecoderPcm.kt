package nl.silversoft.audio_decoder

import java.nio.ByteBuffer
import java.nio.ByteOrder

// Values of android.media.AudioFormat.ENCODING_PCM_*, repeated here so the
// conversion below can be unit tested on the JVM.
internal const val PCM_ENCODING_16BIT = 2
internal const val PCM_ENCODING_8BIT = 3
internal const val PCM_ENCODING_FLOAT = 4
internal const val PCM_ENCODING_24BIT_PACKED = 21
internal const val PCM_ENCODING_32BIT = 22

/** Decoder output encodings that [toPcm16] converts. */
internal val SUPPORTED_DECODER_ENCODINGS = setOf(
    PCM_ENCODING_16BIT,
    PCM_ENCODING_8BIT,
    PCM_ENCODING_FLOAT,
    PCM_ENCODING_24BIT_PACKED,
    PCM_ENCODING_32BIT,
)

/**
 * Converts the remaining bytes of a decoder output buffer in [encoding] to
 * little-endian 16-bit PCM.
 *
 * Decoders for high-resolution input (24-bit WAV or FLAC on Android 12+) can
 * hand out 24 or 32-bit integer or float PCM. Everything downstream works on
 * 16-bit samples, so wider integers keep their top 16 bits (an arithmetic
 * shift, the same as dropping the low bytes) and floats are scaled by 32767
 * and clamped.
 */
internal fun toPcm16(buf: ByteBuffer, encoding: Int): ByteArray {
    val src = buf.slice().order(ByteOrder.LITTLE_ENDIAN)
    return when (encoding) {
        PCM_ENCODING_16BIT -> ByteArray(src.remaining()).also { src.get(it) }
        PCM_ENCODING_8BIT -> {
            val out = ByteArray(src.remaining() * 2)
            var i = 0
            while (src.hasRemaining()) {
                val sample = ((src.get().toInt() and 0xFF) - 128) shl 8
                out[i++] = sample.toByte()
                out[i++] = (sample shr 8).toByte()
            }
            out
        }
        PCM_ENCODING_24BIT_PACKED -> {
            val frames = src.remaining() / 3
            val out = ByteArray(frames * 2)
            for (f in 0 until frames) {
                // Bytes 1 and 2 of each little-endian 24-bit sample are its
                // top 16 bits.
                src.get()
                out[f * 2] = src.get()
                out[f * 2 + 1] = src.get()
            }
            out
        }
        PCM_ENCODING_32BIT -> {
            val ints = src.asIntBuffer()
            val out = ByteArray(ints.remaining() * 2)
            var i = 0
            while (ints.hasRemaining()) {
                val sample = ints.get() shr 16
                out[i++] = sample.toByte()
                out[i++] = (sample shr 8).toByte()
            }
            out
        }
        PCM_ENCODING_FLOAT -> {
            val floats = src.asFloatBuffer()
            val out = ByteArray(floats.remaining() * 2)
            var i = 0
            while (floats.hasRemaining()) {
                val sample = (floats.get() * 32767f).toInt().coerceIn(-32768, 32767)
                out[i++] = sample.toByte()
                out[i++] = (sample shr 8).toByte()
            }
            out
        }
        else -> throw IllegalArgumentException("Unsupported PCM encoding $encoding")
    }
}
