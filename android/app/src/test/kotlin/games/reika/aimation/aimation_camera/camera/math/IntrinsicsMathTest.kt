package games.reika.aimation.aimation_camera.camera.math

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class IntrinsicsMathTest {
    @Test
    fun fourByThreeSensorCenterCropsTo1080pCorrectly() {
        val raw = RawIntrinsics(fx0 = 3024.0, fy0 = 3024.0, cx0 = 2016.0, cy0 = 1512.0)
        val k = IntrinsicsMath.compute(
            raw = raw,
            preArrayW = 4032,
            preArrayH = 3024,
            cropRect = CropRect(0, 0, 4032, 3024),
            outW = 1920,
            outH = 1080,
            zoomRatio = 1.0,
        )
        assertNotNull(k)
        val scale = 1920.0 / 4032.0
        assertEquals(3024.0 * scale, k!!.fx, 1e-6)
        assertEquals(3024.0 * scale, k.fy, 1e-6)
        assertEquals(960.0, k.cx, 1e-6)
        assertEquals(540.0, k.cy, 1e-6)
    }

    @Test
    fun zoomRatioDoublesFocalLengthAndKeepsCenteredPrincipalPoint() {
        val raw = RawIntrinsics(fx0 = 3000.0, fy0 = 3000.0, cx0 = 2000.0, cy0 = 1500.0)
        val k1 = IntrinsicsMath.compute(
            raw = raw,
            preArrayW = 4000,
            preArrayH = 3000,
            cropRect = CropRect(0, 0, 4000, 3000),
            outW = 1920,
            outH = 1080,
            zoomRatio = 1.0,
        )!!
        val k2 = IntrinsicsMath.compute(
            raw = raw,
            preArrayW = 4000,
            preArrayH = 3000,
            cropRect = CropRect(0, 0, 4000, 3000),
            outW = 1920,
            outH = 1080,
            zoomRatio = 2.0,
        )!!
        assertEquals(k1.fx * 2.0, k2.fx, 1e-6)
        assertEquals(k1.fy * 2.0, k2.fy, 1e-6)
        assertEquals(960.0, k2.cx, 1e-6)
        assertEquals(540.0, k2.cy, 1e-6)
    }

    @Test
    fun offCenterCropAndPrincipalPointShiftCorrectly() {
        val raw = RawIntrinsics(fx0 = 2000.0, fy0 = 2000.0, cx0 = 1100.0, cy0 = 600.0)
        // Exact 16:9 crop shifted to (200, 100)..(1800, 1000) -> 1600x900
        val k = IntrinsicsMath.compute(
            raw = raw,
            preArrayW = 2000,
            preArrayH = 1500,
            cropRect = CropRect(200, 100, 1800, 1000),
            outW = 1280,
            outH = 720,
            zoomRatio = 1.0,
        )!!
        val scale = 1280.0 / 1600.0 // 0.8
        assertEquals(2000.0 * scale, k.fx, 1e-6)
        assertEquals(2000.0 * scale, k.fy, 1e-6)
        assertEquals((1100.0 - 200.0) * scale, k.cx, 1e-6)
        assertEquals((600.0 - 100.0) * scale, k.cy, 1e-6)
    }

    @Test
    fun invalidZoomDefaultsToOneAndInvalidRawReturnsNull() {
        val validRaw = RawIntrinsics(fx0 = 1000.0, fy0 = 1000.0, cx0 = 640.0, cy0 = 360.0)
        val kDefault = IntrinsicsMath.compute(
            raw = validRaw,
            preArrayW = 1280,
            preArrayH = 720,
            cropRect = CropRect(0, 0, 1280, 720),
            outW = 1280,
            outH = 720,
            zoomRatio = Double.NaN,
        )
        assertNotNull(kDefault)
        assertEquals(1000.0, kDefault!!.fx, 1e-6)

        assertNull(
            IntrinsicsMath.compute(
                RawIntrinsics(50.0, 1000.0, 640.0, 360.0),
                1280, 720, CropRect(0, 0, 1280, 720), 1280, 720,
            ),
        )
        assertNull(
            IntrinsicsMath.compute(
                RawIntrinsics(1000.0, 49.9, 640.0, 360.0),
                1280, 720, CropRect(0, 0, 1280, 720), 1280, 720,
            ),
        )
        assertNull(
            IntrinsicsMath.compute(
                RawIntrinsics(1000.0, 1000.0, 0.0, 360.0),
                1280, 720, CropRect(0, 0, 1280, 720), 1280, 720,
            ),
        )
        assertNull(
            IntrinsicsMath.compute(
                RawIntrinsics(1000.0, 1000.0, 1280.0, 360.0),
                1280, 720, CropRect(0, 0, 1280, 720), 1280, 720,
            ),
        )
        assertNull(
            IntrinsicsMath.compute(
                RawIntrinsics(1000.0, 1000.0, 640.0, Double.POSITIVE_INFINITY),
                1280, 720, CropRect(0, 0, 1280, 720), 1280, 720,
            ),
        )
        assertNull(
            IntrinsicsMath.compute(
                validRaw,
                1280, 720, CropRect(500, 0, 500, 720), 1280, 720,
            ),
        )
    }

    @Test
    fun scaleToDepthGridMatchesGoldenHeaderDepthValues() {
        val rgb4k = ScaledIntrinsics(fx = 2871.3, fy = 2871.3, cx = 1921.4, cy = 1079.2)
        val depthK = IntrinsicsMath.scaleToDepthGrid(rgb4k, 3840, 2160, 320, 180)
        assertNotNull(depthK)
        assertEquals(239.275, depthK!!.fx, 1e-4)
        assertEquals(239.275, depthK.fy, 1e-4)
        assertEquals(160.1167, depthK.cx, 1e-3)
        assertEquals(89.9333, depthK.cy, 1e-3)
    }

    @Test
    fun scaleToDepthGridHandlesDifferentAspectRatioViaCenterCrop() {
        val rgb = ScaledIntrinsics(fx = 1200.0, fy = 1200.0, cx = 960.0, cy = 540.0)
        val depthK = IntrinsicsMath.scaleToDepthGrid(rgb, 1920, 1080, 320, 240)
        assertNotNull(depthK)
        val scale = 240.0 / 1080.0
        assertEquals(1200.0 * scale, depthK!!.fx, 1e-6)
        assertEquals(1200.0 * scale, depthK.fy, 1e-6)
        assertEquals(160.0, depthK.cx, 1e-6)
        assertEquals(120.0, depthK.cy, 1e-6)
        assertNull(IntrinsicsMath.scaleToDepthGrid(rgb, 0, 1080, 320, 180))
    }
}
