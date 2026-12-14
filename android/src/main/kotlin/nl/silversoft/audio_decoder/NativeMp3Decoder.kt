package nl.silversoft.audio_decoder

import java.io.Closeable

/**
 * MP3 decoder that runs in this process (dr_mp3, through JNI).
 *
 * MediaCodec decodes MP3 in a separate codec process, one MP3 frame (1152
 * samples) per buffer round trip, which on low-end phones costs most of the
 * conversion time. This decoder hands out PCM in large chunks instead.
 *
 * Output is interleaved little-endian 16-bit PCM. Like Android's own MP3
 * extractor, the encoder delay and padding from a LAME/Xing header are
 * removed, so the output has the same length and alignment as MediaCodec's.
 */
internal class NativeMp3Decoder private constructor(private var handle: Long) : Closeable {
    val sampleRate: Int = nativeSampleRate(handle)
    val channelCount: Int = nativeChannels(handle)

    /** Moves to [frame] (exact); false when it lies past the end. */
    fun seekToFrame(frame: Long): Boolean {
        check(handle != 0L) { "Decoder is closed" }
        return nativeSeek(handle, frame)
    }

    /**
     * Decodes up to [maxFrames] frames into [buffer] and returns the number
     * of frames written, 0 at the end of the stream.
     */
    fun read(buffer: ByteArray, maxFrames: Int): Int {
        check(handle != 0L) { "Decoder is closed" }
        return nativeRead(handle, buffer, maxFrames)
    }

    override fun close() {
        if (handle != 0L) {
            nativeClose(handle)
            handle = 0L
        }
    }

    companion object {
        /** False when the native library could not be loaded (then MediaCodec is used). */
        val isAvailable: Boolean by lazy {
            try {
                System.loadLibrary("audio_decoder_native")
                true
            } catch (_: UnsatisfiedLinkError) {
                false
            }
        }

        /** Opens [path], or returns null when it is not an MP3 stream dr_mp3 can decode. */
        fun open(path: String): NativeMp3Decoder? {
            if (!isAvailable) return null
            val handle = nativeOpen(path)
            return if (handle == 0L) null else NativeMp3Decoder(handle)
        }

        @JvmStatic private external fun nativeOpen(path: String): Long
        @JvmStatic private external fun nativeSampleRate(handle: Long): Int
        @JvmStatic private external fun nativeChannels(handle: Long): Int
        @JvmStatic private external fun nativeSeek(handle: Long, frame: Long): Boolean
        @JvmStatic private external fun nativeRead(handle: Long, out: ByteArray, maxFrames: Int): Int
        @JvmStatic private external fun nativeClose(handle: Long)
    }
}
