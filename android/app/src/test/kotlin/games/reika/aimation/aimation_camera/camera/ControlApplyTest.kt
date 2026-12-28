package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.CameraControls
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ControlApplyTest {
    private val fullCaps = CameraControlCaps(
        minZoomRatio = 1.0,
        maxZoomRatio = 8.0,
        hasAfContinuousVideo = true,
        hasAfAuto = true,
        hasManualFocus = true,
        minFocusDistance = 10.0f,
        hasManualExposure = true,
        shutterRangeNs = 100_000L..100_000_000L,
        isoRange = 50..3200,
        hasAwbLock = true,
        hasFlash = true,
        hasOisOff = true,
        hasVideoStabOff = true,
        activeArrayWidth = 4000,
        activeArrayHeight = 3000,
    )

    @Test
    fun zoomWithinRangeAppliesAndOutOfRangeRefuses() {
        val state = ControlState()
        val ok = ControlApply.apply(CameraControls(zoom = 2.5), fullCaps, state)
        assertTrue(ok.refused.isEmpty())
        assertEquals(2.5, state.zoom, 1e-9)

        val bad = ControlApply.apply(CameraControls(zoom = 12.0), fullCaps, state)
        assertEquals(1, bad.refused.size)
        assertEquals("zoom", bad.refused[0].field)
        assertEquals(2.5, state.zoom, 1e-9)
    }

    @Test
    fun focusModesEmitExpectedAfTriggersAndValidatePosition() {
        val state = ControlState()

        val lockRes = ControlApply.apply(CameraControls(focusMode = "locked"), fullCaps, state)
        assertTrue(lockRes.refused.isEmpty())
        assertEquals("locked", state.focusMode)
        assertEquals(AfTriggerAction.LOCK_START, lockRes.afTrigger)

        val unlockRes = ControlApply.apply(CameraControls(focusMode = "auto"), fullCaps, state)
        assertTrue(unlockRes.refused.isEmpty())
        assertEquals("auto", state.focusMode)
        assertEquals(AfTriggerAction.UNLOCK_CANCEL, unlockRes.afTrigger)

        val posRes = ControlApply.apply(CameraControls(focusMode = "position", focusPosition = 0.62), fullCaps, state)
        assertTrue(posRes.refused.isEmpty())
        assertEquals("position", state.focusMode)
        assertEquals(0.62, state.focusPosition!!, 1e-9)
        assertEquals(AfTriggerAction.NONE, posRes.afTrigger)

        val badPos = ControlApply.apply(CameraControls(focusMode = "position", focusPosition = 1.5), fullCaps, state)
        assertEquals(1, badPos.refused.size)
        assertEquals("focus", badPos.refused[0].field)
    }

    @Test
    fun shutterCapIsCleanlyRefusedWhileKeepingAutoExposure() {
        val state = ControlState(shutterMode = "fixed", fixedS = 0.01, isoMode = "fixed", isoValue = 400L)
        val res = ControlApply.apply(
            CameraControls(shutterMode = "cap", shutterCapS = 0.004),
            fullCaps,
            state,
        )
        assertEquals(1, res.refused.size)
        assertEquals("shutter", res.refused[0].field)
        assertEquals("auto", state.shutterMode)
        assertNull(state.fixedS)
        assertEquals("auto", state.isoMode)
        assertNull(state.isoValue)
    }

    @Test
    fun fixedShutterAndIsoValidateRangesIndependently() {
        val state = ControlState()
        val ok = ControlApply.apply(
            CameraControls(shutterMode = "fixed", shutterFixedS = 0.008, isoMode = "fixed", isoValue = 640L),
            fullCaps,
            state,
        )
        assertTrue(ok.refused.isEmpty())
        assertEquals("fixed", state.shutterMode)
        assertEquals(0.008, state.fixedS!!, 1e-9)
        assertEquals("fixed", state.isoMode)
        assertEquals(640L, state.isoValue)

        val badIso = ControlApply.apply(
            CameraControls(shutterMode = "fixed", shutterFixedS = 0.004, isoMode = "fixed", isoValue = 99999L),
            fullCaps,
            state,
            currentIso = 200,
        )
        assertEquals(1, badIso.refused.size)
        assertEquals("iso", badIso.refused[0].field)
        assertEquals(0.004, state.fixedS!!, 1e-9)
        assertEquals(200L, state.isoValue)
    }

    @Test
    fun whiteBalanceAndTorchRespectHardwareCapabilities() {
        val noExtras = fullCaps.copy(hasAwbLock = false, hasFlash = false)
        val state = ControlState()
        val res = ControlApply.apply(
            CameraControls(whiteBalanceMode = "locked", torch = true),
            noExtras,
            state,
        )
        assertEquals(2, res.refused.size)
        assertEquals(setOf("whiteBalance", "torch"), res.refused.map { it.field }.toSet())
        assertEquals("auto", state.whiteBalanceMode)
        assertEquals(false, state.torch)
    }

    @Test
    fun computeCropRegionCenterCropsActiveArrayForApi28And29() {
        val full = ControlApply.computeCropRegion(4000, 3000, 1.0)
        assertEquals(listOf(0, 0, 4000, 3000), full.toList())

        val zoomed = ControlApply.computeCropRegion(4000, 3000, 2.0)
        assertEquals(listOf(1000, 750, 3000, 2250), zoomed.toList())
    }
}
