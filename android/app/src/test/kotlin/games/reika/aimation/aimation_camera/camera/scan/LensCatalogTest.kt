package games.reika.aimation.aimation_camera.camera.scan

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LensCatalogTest {
    private val fullModes = listOf(
        ModeSpec(640, 480, listOf(30)),
        ModeSpec(1280, 720, listOf(30, 60, 120)),
        ModeSpec(1920, 1080, listOf(30, 60, 120)),
        ModeSpec(3840, 2160, listOf(30, 60)),
        ModeSpec(4032, 3024, listOf(30)),
    )

    private fun descriptor(
        cameraId: String,
        physicalId: String? = null,
        facing: LensFacing = LensFacing.BACK,
        focalMm: Double,
        sensorW: Double = 8.0,
        sensorH: Double = 6.0,
        modes: List<ModeSpec> = fullModes,
        depthModes: List<RawDepthMode> = emptyList(),
    ): RawCameraDescriptor = RawCameraDescriptor(
        cameraId = cameraId,
        physicalId = physicalId,
        facing = facing,
        sensorOrientationDeg = if (facing == LensFacing.FRONT) 270 else 90,
        focalLengthMm = focalMm,
        sensorWidthMm = sensorW,
        sensorHeightMm = sensorH,
        supportedModes = modes,
        depthModes = depthModes,
    )

    @Test
    fun computes35mmEquivalentFocalLengthAndRejectsInvalidInputs() {
        // hypot(8, 6) = 10 -> focal35 = round(f * 4.32666153)
        assertEquals(26, LensCatalog.focal35Mm(6.0, 8.0, 6.0))
        assertEquals(13, LensCatalog.focal35Mm(3.0, 8.0, 6.0))
        assertEquals(78, LensCatalog.focal35Mm(18.0, 8.0, 6.0))
        assertNull(LensCatalog.focal35Mm(0.0, 8.0, 6.0))
        assertNull(LensCatalog.focal35Mm(6.0, 0.0, 6.0))
        assertNull(LensCatalog.focal35Mm(Double.NaN, 8.0, 6.0))
    }

    @Test
    fun filtersModesToProtocolResolutionsWithin4k30And1080p60Ceiling() {
        val filtered = LensCatalog.filterModes(fullModes)
        assertEquals(
            listOf(
                ModeSpec(1280, 720, listOf(30, 60)),
                ModeSpec(1920, 1080, listOf(30, 60)),
                ModeSpec(3840, 2160, listOf(30)),
            ),
            filtered,
        )
    }

    @Test
    fun resolvesCanonicalIdsLabelsOrderingAndBackWideDepthOnly() {
        val tofDepth = listOf(RawDepthMode(320, 240, 30), RawDepthMode(160, 120, 60))
        val inputs = listOf(
            // Deliberately scrambled input order: front first, then tele, uw, wide
            descriptor("1", facing = LensFacing.FRONT, focalMm = 5.3, depthModes = tofDepth),
            descriptor("1", physicalId = "10", facing = LensFacing.FRONT, focalMm = 3.5),
            descriptor("0", physicalId = "5", facing = LensFacing.BACK, focalMm = 28.0), // ~121mm tele-2
            descriptor("0", physicalId = "4", facing = LensFacing.BACK, focalMm = 16.0, depthModes = tofDepth), // ~69mm tele
            descriptor("0", physicalId = "2", facing = LensFacing.BACK, focalMm = 3.0), // ~13mm uw
            descriptor("0", physicalId = "3", facing = LensFacing.BACK, focalMm = 3.7), // ~16mm uw-2
            descriptor("0", physicalId = "1", facing = LensFacing.BACK, focalMm = 6.0, depthModes = tofDepth), // ~26mm wide
        )

        val resolved = LensCatalog.resolve(inputs)
        assertEquals(
            listOf(
                "back-wide",
                "back-ultrawide",
                "back-ultrawide-2",
                "back-tele",
                "back-tele-2",
                "front-wide",
                "front-ultrawide",
            ),
            resolved.map { it.id },
        )
        assertEquals("Wide 1x", resolved[0].label)
        assertEquals("Ultra Wide 0.5x", resolved[1].label)
        assertEquals("Telephoto", resolved[3].label)
        assertEquals("Front", resolved[5].label)

        // Only back-wide gets DepthSpec, capped to 720p@30 and 1080p@30 (never 4K, never 60fps)
        val depth = resolved[0].depth!!
        assertEquals("tof", depth.kind)
        assertEquals(
            listOf(
                DepthModeSpec(1280, 720, listOf(30), depthWidth = 320, depthHeight = 180, maxDepthFps = 30),
                DepthModeSpec(1920, 1080, listOf(30), depthWidth = 320, depthHeight = 180, maxDepthFps = 30),
            ),
            depth.modes,
        )
        for (i in 1 until resolved.size) {
            assertNull("Non-back-wide lens ${resolved[i].id} must not advertise depth", resolved[i].depth)
        }
    }

    @Test
    fun externalFacingFallsBackToBackOnlyWhenNoBackLensExists() {
        val extOnly = LensCatalog.resolve(
            listOf(
                descriptor("100", facing = LensFacing.EXTERNAL, focalMm = 6.0),
                descriptor("1", facing = LensFacing.FRONT, focalMm = 5.3),
            ),
        )
        assertEquals(listOf("back-wide", "front-wide"), extOnly.map { it.id })
        assertEquals("back", extOnly[0].position)
        assertEquals("100", extOnly[0].cameraId)

        val withRealBack = LensCatalog.resolve(
            listOf(
                descriptor("0", facing = LensFacing.BACK, focalMm = 6.0),
                descriptor("100", facing = LensFacing.EXTERNAL, focalMm = 6.0),
            ),
        )
        assertEquals(listOf("back-wide"), withRealBack.map { it.id })
        assertEquals("0", withRealBack[0].cameraId)

        // Unusable camera with no valid protocol modes is filtered out
        val empty = LensCatalog.resolve(
            listOf(descriptor("0", facing = LensFacing.BACK, focalMm = 6.0, modes = listOf(ModeSpec(640, 480, listOf(30))))),
        )
        assertTrue(empty.isEmpty())
    }

    @Test
    fun canonicalizesNonStandardSensorOrientationDegrees() {
        assertEquals(0, LensCatalog.canonicalOrientation(360, "back"))
        assertEquals(270, LensCatalog.canonicalOrientation(-90, "back"))
        assertEquals(90, LensCatalog.canonicalOrientation(-270, "front"))
        assertEquals(180, LensCatalog.canonicalOrientation(180, "back"))
        assertEquals(90, LensCatalog.canonicalOrientation(45, "back"))
        assertEquals(270, LensCatalog.canonicalOrientation(45, "front"))

        val resolved = LensCatalog.resolve(
            listOf(
                descriptor("100", facing = LensFacing.EXTERNAL, focalMm = 6.0).copy(sensorOrientationDeg = 360),
                descriptor("1", facing = LensFacing.FRONT, focalMm = 5.3).copy(sensorOrientationDeg = 45),
            ),
        )
        assertEquals(0, resolved[0].sensorOrientationDeg)
        assertEquals(270, resolved[1].sensorOrientationDeg)
    }
}
