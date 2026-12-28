package games.reika.aimation.aimation_camera.camera.codec

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AnnexBTest {
    private val sps = byteArrayOf(0x67, 0x64, 0x00, 0x28, 0xAC.toByte())
    private val pps = byteArrayOf(0x68, 0xEE.toByte(), 0x3C, 0x80.toByte())
    private val sei = byteArrayOf(0x06, 0x05, 0x01, 0xAA.toByte())
    private val idr = byteArrayOf(0x65, 0x88.toByte(), 0x84.toByte(), 0x21)
    private val slice = byteArrayOf(0x41, 0x9A.toByte(), 0x24, 0x6C)

    private fun sc3(nal: ByteArray): ByteArray = byteArrayOf(0x00, 0x00, 0x01) + nal
    private fun sc4(nal: ByteArray): ByteArray = byteArrayOf(0x00, 0x00, 0x00, 0x01) + nal

    @Test
    fun splitsMixed3ByteAnd4ByteStartCodes() {
        val stream = sc3(sps) + sc4(pps) + sc3(idr)
        val nals = AnnexB.splitNals(stream)
        assertEquals(3, nals.size)
        assertArrayEquals(sps, nals[0])
        assertArrayEquals(pps, nals[1])
        assertArrayEquals(idr, nals[2])
        assertEquals(AnnexB.NAL_SPS, AnnexB.nalType(nals[0]))
        assertEquals(AnnexB.NAL_PPS, AnnexB.nalType(nals[1]))
        assertEquals(AnnexB.NAL_IDR_SLICE, AnnexB.nalType(nals[2]))
    }

    @Test
    fun parameterCacheRequiresBothSpsAndPps() {
        val cache = AnnexBParameterCache()
        assertFalse(cache.hasParameterSets)
        assertNull(cache.parameterSets())

        cache.updateFromCsd(sc3(sps), null)
        assertFalse(cache.hasParameterSets)
        assertNull(cache.parameterSets())

        cache.updateFromCsd(null, sc3(pps))
        assertTrue(cache.hasParameterSets)
        assertArrayEquals(sc4(sps) + sc4(pps), cache.parameterSets())

        cache.reset()
        assertFalse(cache.hasParameterSets)
        assertNull(cache.parameterSets())
    }

    @Test
    fun configOnlyAndNonVclBuffersReturnNullAndUpdateCache() {
        val cache = AnnexBParameterCache()
        // Codec-config buffer updates cache and returns null
        assertNull(cache.processFrameBuffer(sc3(sps) + sc3(pps), isCodecConfig = true, isKeyFlag = false))
        assertTrue(cache.hasParameterSets)

        // Config-only without codecConfig flag also returns null (no VCL slice)
        assertNull(cache.processFrameBuffer(sc4(sps) + sc4(pps), isCodecConfig = false, isKeyFlag = true))

        // SEI-only buffer returns null
        assertNull(cache.processFrameBuffer(sc4(sei), isCodecConfig = false, isKeyFlag = false))
    }

    @Test
    fun inlineSpsPpsKeyFrameStripsParamsDetectsIdrAndNormalizesStartCodes() {
        val cache = AnnexBParameterCache()
        val raw = sc3(sps) + sc3(pps) + sc3(sei) + sc3(idr)
        val parsed = cache.processFrameBuffer(raw, isCodecConfig = false, isKeyFlag = false)

        assertNotNull(parsed)
        assertTrue(parsed!!.isKey)
        assertArrayEquals(sc4(sps) + sc4(pps), parsed.parameterSetsIfKey)
        assertArrayEquals(sc4(sei) + sc4(idr), parsed.payloadBytes)
    }

    @Test
    fun deltaFrameReturnsNullParamSetsAndKeyFlagOverridesSliceType() {
        val cache = AnnexBParameterCache()
        cache.updateFromCsd(sc4(sps), sc4(pps))

        val delta = cache.processFrameBuffer(sc3(slice), isCodecConfig = false, isKeyFlag = false)
        assertNotNull(delta)
        assertFalse(delta!!.isKey)
        assertNull(delta.parameterSetsIfKey)
        assertArrayEquals(sc4(slice), delta.payloadBytes)

        val flaggedKey = cache.processFrameBuffer(sc3(slice), isCodecConfig = false, isKeyFlag = true)
        assertNotNull(flaggedKey)
        assertTrue(flaggedKey!!.isKey)
        assertArrayEquals(sc4(sps) + sc4(pps), flaggedKey.parameterSetsIfKey)
        assertArrayEquals(sc4(slice), flaggedKey.payloadBytes)
    }
}
