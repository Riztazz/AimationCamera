package games.reika.aimation.aimation_camera.camera.codec

import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.Inflater
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DepthEncoderTest {
    private fun packDepth16(mm: Int, conf: Int): Short =
        (((conf and 0x7) shl 13) or (mm and 0x1FFF)).toShort()

    private fun inflate(bytes: ByteArray, offset: Int, expectedLen: Int): ByteArray {
        val inflater = Inflater(false)
        try {
            inflater.setInput(bytes, offset, bytes.size - offset)
            val out = ByteArray(expectedLen)
            val count = inflater.inflate(out)
            assertEquals(expectedLen, count)
            assertTrue(inflater.finished())
            return out
        } finally {
            inflater.end()
        }
    }

    @Test
    fun unpacksAllAndroidDepth16ConfidenceLevelsCorrectly() {
        // conf == 0 is 100% valid; conf == 1 is 0% INVALID; conf == 2..7 are valid (7 is 85.7%)
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 0)))
        assertEquals(0, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 1)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 2)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 3)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 4)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 5)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 6)))
        assertEquals(1500, DepthEncoder.unpackDepth16Mm(packDepth16(1500, conf = 7)))

        // mm == 0 is always invalid regardless of confidence
        for (c in 0..7) {
            assertEquals(0, DepthEncoder.unpackDepth16Mm(packDepth16(0, conf = c)))
        }
        // Max 13-bit range (8191 mm) with conf == 7 survives intact
        assertEquals(8191, DepthEncoder.unpackDepth16Mm(packDepth16(8191, conf = 7)))
    }

    @Test
    fun centerCrops4By3To16By9ForShortArrayAndPaddedByteBuffer() {
        val srcW = 320
        val srcH = 240
        val crop = DepthEncoder.computeCropWindow(srcW, srcH)!!
        assertEquals(DepthCropWindow(0, 30, 320, 180), crop)

        // Fill top 30 and bottom 30 rows with sentinel 999, middle 180 rows with 2000 (conf=7)
        val shorts = ShortArray(srcW * srcH) { idx ->
            val y = idx / srcW
            if (y in 30 until 210) packDepth16(2000, conf = 7) else packDepth16(999, conf = 0)
        }
        // Put one conf=1 invalid pixel at (x=5, y=30) -> cropped (5, 0)
        shorts[30 * srcW + 5] = packDepth16(2000, conf = 1)

        val encodedShort = DepthEncoder.encodeDepth16(shorts, srcW, srcH)!!
        assertEquals(320, encodedShort.width)
        assertEquals(180, encodedShort.height)
        assertEquals(DepthEncoder.SOURCE_KIND_TOF, encodedShort.payload[7].toInt() and 0xFF)
        assertEquals(DepthEncoder.FLAGS_ALIGNED_UNFILTERED, encodedShort.payload[6].toInt() and 0xFF)

        val unpacked = inflate(encodedShort.payload, DepthEncoder.HEADER_BYTES, 320 * 180 * 2)
        val bb = ByteBuffer.wrap(unpacked).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 0 until 320 * 180) {
            val v = bb.getShort(i * 2).toInt() and 0xFFFF
            if (i == 5) assertEquals(0, v) else assertEquals(2000, v)
        }

        // Now verify ByteBuffer overload with padded rowStride, pixelStride=2, and non-zero position
        val padPrefix = 8
        val rowStride = srcW * 2 + 16
        val buf = ByteBuffer.allocate(padPrefix + srcH * rowStride).order(ByteOrder.LITTLE_ENDIAN)
        buf.position(padPrefix)
        for (y in 0 until srcH) {
            for (x in 0 until srcW) {
                buf.putShort(padPrefix + y * rowStride + x * 2, shorts[y * srcW + x])
            }
        }
        val encodedBuf = DepthEncoder.encodeDepth16(buf, srcW, srcH, rowStride = rowStride, pixelStride = 2)!!
        assertEquals(padPrefix, buf.position()) // caller position untouched
        assertArrayEquals(encodedShort.payload, encodedBuf.payload)
    }

    @Test
    fun matchesGoldenDepthPayloadBinHeaderAndDecompressedPixels() {
        val goldenFile = listOf(
            File("../../shared/phone-link/depth-payload.bin"),
            File("../shared/phone-link/depth-payload.bin"),
            File("shared/phone-link/depth-payload.bin"),
        ).firstOrNull { it.isFile }
        assertNotNull("Expected shared/phone-link/depth-payload.bin to exist", goldenFile)
        val golden = goldenFile!!.readBytes()
        assertEquals(40, golden.size)

        // Golden pixels: [1500, 1520, 0, 1800, 2100, 2150, 2200, 2250] in a 4x2 grid
        val samples = shortArrayOf(
            packDepth16(1500, conf = 0),
            packDepth16(1520, conf = 7),
            packDepth16(1600, conf = 1), // conf=1 -> becomes 0 invalid!
            packDepth16(1800, conf = 2),
            packDepth16(2100, conf = 0),
            packDepth16(2150, conf = 6),
            packDepth16(2200, conf = 5),
            packDepth16(2250, conf = 7),
        )
        val encoded = DepthEncoder.encodeDepth16(
            samples = samples,
            srcW = 4,
            srcH = 2,
            targetAspect = null,
            sourceKind = DepthEncoder.SOURCE_KIND_LIDAR,
        )!!

        // Exact 16-byte AIMD header byte-for-byte match with golden depth-payload.bin
        assertArrayEquals(
            golden.copyOfRange(0, DepthEncoder.HEADER_BYTES),
            encoded.payload.copyOfRange(0, DepthEncoder.HEADER_BYTES),
        )

        // Both inflate to the exact same 16 uncompressed uint16_le bytes
        val goldenRaw = inflate(golden, DepthEncoder.HEADER_BYTES, 16)
        val ourRaw = inflate(encoded.payload, DepthEncoder.HEADER_BYTES, 16)
        assertArrayEquals(goldenRaw, ourRaw)
    }

    @Test
    fun handlesHorizontalCenterCropAndRejectsInvalidInputs() {
        assertEquals(DepthCropWindow(50, 0, 320, 180), DepthEncoder.computeCropWindow(420, 180))
        assertNull(DepthEncoder.computeCropWindow(0, 180))
        assertNull(DepthEncoder.encodeDepth16(ShortArray(4), 4, 2))
        assertNull(DepthEncoder.encodeRawMm(ByteArray(10), 4, 2))
    }

    @Test
    fun rejects32BitIntOverflowDimensionsInRawAndDepth16Encoders() {
        // 46341 * 46341 * 2 wraps 32-bit Int to 9266, which must never bypass bounds guards
        assertNull(DepthEncoder.encodeRawMm(ByteArray(9266), 46341, 46341))
        assertNull(
            DepthEncoder.encodeDepth16(
                buffer = ByteBuffer.allocate(9266),
                srcW = 46341,
                srcH = 46341,
                rowStride = 92682,
                pixelStride = 2,
                targetAspect = null,
            ),
        )
        assertNull(
            DepthEncoder.encodeDepth16(
                samples = ShortArray(4633),
                srcW = 46341,
                srcH = 46341,
                rowStrideShorts = 46341,
                targetAspect = null,
            ),
        )
    }
}
