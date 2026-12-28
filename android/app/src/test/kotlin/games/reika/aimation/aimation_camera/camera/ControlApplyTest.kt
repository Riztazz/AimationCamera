package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.CameraControls
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test
    fun syncOnRefusalResetsUnsupportedControlsAcrossLensSwitch() {
        val frontCaps = CameraControlCaps(
            minZoomRatio = 1.0,
            maxZoomRatio = 1.5,
            hasAfContinuousVideo = false,
            hasAfAuto = false,
            hasManualFocus = false,
            hasManualExposure = false,
            hasAwbLock = false,
            hasFlash = false,
        )
        val state = ControlState(
            zoom = 3.0,
            focusMode = "position",
            focusPosition = 0.4,
            shutterMode = "fixed",
            fixedS = 0.008,
            isoMode = "fixed",
            isoValue = 400L,
            whiteBalanceMode = "locked",
            torch = true,
        )
        val res = ControlApply.apply(state.asControls(), frontCaps, state, syncOnRefusal = true)
        assertEquals(5, res.refused.size)
        assertEquals(1.0, state.zoom, 1e-9)
        assertEquals("auto", state.focusMode)
        assertNull(state.focusPosition)
        assertEquals("auto", state.shutterMode)
        assertNull(state.fixedS)
        assertEquals("auto", state.isoMode)
        assertNull(state.isoValue)
        assertEquals("auto", state.whiteBalanceMode)
        assertFalse(state.torch)
    }

    @Test
    fun physicalCameraZoomReadbackCombinesCropAndZoomRatioWithoutDoubleCountingK() {
        // Hidden subPhysicalId on API 30+: CONTROL_ZOOM_RATIO == 1.0, 2x zoom encoded in physical crop
        val (subZoom, subZoomForK) = FrameMetaExtractor.resolveZoomAndIntrinsicsRatio(
            physZoomRatio = 1.0,
            physActiveW = 4000,
            physCropW = 2000,
            isSubPhysical = true,
            apiLevel = 33,
            fallback = 1.0,
        )
        assertEquals(2.0, subZoom, 1e-9)
        assertEquals(1.0, subZoomForK, 1e-9)

        // Standalone API 33: 2.5x zoom in CONTROL_ZOOM_RATIO with full active array crop
        val (stdZoom, stdZoomForK) = FrameMetaExtractor.resolveZoomAndIntrinsicsRatio(
            physZoomRatio = 2.5,
            physActiveW = 4000,
            physCropW = 4000,
            isSubPhysical = false,
            apiLevel = 33,
            fallback = 1.0,
        )
        assertEquals(2.5, stdZoom, 1e-9)
        assertEquals(2.5, stdZoomForK, 1e-9)
    }

    @Test
    fun depthBurstStridePrevents15HzTofFromThrottling30FpsRgb() {
        assertEquals(2, SessionPipeline.depthBurstStride(rgbFps = 30, depthFps = 15, isRecording = true))
        assertEquals(2, SessionPipeline.depthBurstStride(rgbFps = 30, depthFps = 20, isRecording = true))
        assertEquals(1, SessionPipeline.depthBurstStride(rgbFps = 30, depthFps = 30, isRecording = true))
        assertEquals(2, SessionPipeline.depthBurstStride(rgbFps = 30, depthFps = 30, isRecording = false))
    }

    @Test
    fun handlesCropAndRotationFallbackMatchesApi28AndHuaweiApi29() {
        assertTrue(AimTexture.shouldAssumeHandlesCropAndRotation(28, "Google"))
        assertTrue(AimTexture.shouldAssumeHandlesCropAndRotation(29, "HUAWEI"))
        assertTrue(AimTexture.shouldAssumeHandlesCropAndRotation(29, "huawei"))
        assertFalse(AimTexture.shouldAssumeHandlesCropAndRotation(29, "Google"))
        assertFalse(AimTexture.shouldAssumeHandlesCropAndRotation(34, "HUAWEI"))
    }
}
