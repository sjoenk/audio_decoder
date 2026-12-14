package nl.silversoft.audio_decoder

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertFailsWith

internal class DecoderPcmTest {
    private fun pcm16(vararg samples: Int): ByteArray {
        val buf = ByteBuffer.allocate(samples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        samples.forEach { buf.putShort(it.toShort()) }
        return buf.array()
    }

    @Test
    fun passes16BitThrough() {
        val input = pcm16(0, 1, -1, 32767, -32768)
        assertContentEquals(input, toPcm16(ByteBuffer.wrap(input), PCM_ENCODING_16BIT))
    }

    @Test
    fun keepsTopBitsOf24BitPacked() {
        // 0x123456, -1 (0xFFFFFF), max (0x7FFFFF), min (0x800000), 0x0000FF
        val input = byteArrayOf(
            0x56, 0x34, 0x12,
            -1, -1, -1,
            -1, -1, 0x7F,
            0x00, 0x00, -0x80,
            -1, 0x00, 0x00,
        )
        assertContentEquals(
            pcm16(0x1234, -1, 32767, -32768, 0),
            toPcm16(ByteBuffer.wrap(input), PCM_ENCODING_24BIT_PACKED),
        )
    }

    @Test
    fun keepsTopBitsOf32Bit() {
        val buf = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
        intArrayOf(0x12345678, -1, Int.MAX_VALUE, Int.MIN_VALUE).forEach { buf.putInt(it) }
        buf.flip()
        assertContentEquals(pcm16(0x1234, -1, 32767, -32768), toPcm16(buf, PCM_ENCODING_32BIT))
    }

    @Test
    fun centersAndWidensUnsigned8Bit() {
        val input = byteArrayOf(0x80.toByte(), 0xFF.toByte(), 0x00, 0x81.toByte())
        assertContentEquals(pcm16(0, 127 shl 8, -32768, 256), toPcm16(ByteBuffer.wrap(input), PCM_ENCODING_8BIT))
    }

    @Test
    fun scalesAndClampsFloat() {
        val buf = ByteBuffer.allocate(20).order(ByteOrder.LITTLE_ENDIAN)
        floatArrayOf(0f, 1f, -1f, 2f, 0.5f).forEach { buf.putFloat(it) }
        buf.flip()
        assertContentEquals(pcm16(0, 32767, -32767, 32767, 16383), toPcm16(buf, PCM_ENCODING_FLOAT))
    }

    @Test
    fun readsOnlyFromPositionToLimit() {
        val input = pcm16(9, 1, 2, 9)
        val buf = ByteBuffer.wrap(input)
        buf.position(2)
        buf.limit(6)
        assertContentEquals(pcm16(1, 2), toPcm16(buf, PCM_ENCODING_16BIT))
    }

    @Test
    fun rejectsUnknownEncoding() {
        assertFailsWith<IllegalArgumentException> { toPcm16(ByteBuffer.allocate(4), 99) }
    }
}
