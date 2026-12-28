package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.CameraControls
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsReportTest {
    @Test
    fun buildJsonMatchesProtocolV3ExactShapeAndKeyOrder() {
        val stream = ActiveStream(
            lens = "back-wide",
            width = 1920,
            height = 1080,
            fps = 60,
            mbps = 40,
            keyIntervalS = 1,
            depthEnabled = false,
            depthFps = 0,
        )
        val state = ControlState(
            zoom = 1.0,
            focusMode = "position",
            focusPosition = 0.62,
            shutterMode = "fixed",
            fixedS = 0.004,
            isoMode = "fixed",
            isoValue = 320L,
            whiteBalanceMode = "locked",
            torch = false,
        )
        val live = LiveFrameState(
            exposureNs = 4_000_000L,
            iso = 320,
            lensPosition = 0.62,
            zoom = 1.0,
            torchOn = false,
        )
        val refused = listOf(Refusal("fps", 120, "No 120 fps."))

        val json = SettingsReport.buildJson(stream, state, live, refused)
        val expected =
            "{\"type\":\"settings\",\"replyTo\":null,\"lens\":\"back-wide\",\"w\":1920,\"h\":1080," +
                "\"fps\":60,\"mbps\":40,\"keyInterval_s\":1,\"zoom\":1.0," +
                "\"focus\":{\"mode\":\"position\",\"position\":0.62}," +
                "\"shutter\":{\"mode\":\"fixed\",\"fixed_s\":0.004,\"now_s\":0.004}," +
                "\"iso\":{\"mode\":\"fixed\",\"iso\":320,\"now\":320}," +
                "\"whiteBalance\":{\"mode\":\"locked\"},\"stabilization\":\"off\"," +
                "\"torch\":false,\"depth\":false,\"depthFps\":0," +
                "\"refused\":[{\"field\":\"fps\",\"asked\":120,\"reason\":\"No 120 fps.\"}]}"
        assertEquals(expected, json)
    }

    @Test
    fun autoModeOmitsFixedFieldsAndReportsDepthFpsWhenActive() {
        val stream = ActiveStream("back-wide", 1280, 720, 30, 16, 1, depthEnabled = true, depthFps = 30)
        val json = SettingsReport.buildJson(stream, ControlState(), live = null, refused = emptyList())
        assertTrue(json.contains("\"focus\":{\"mode\":\"auto\"}"))
        assertTrue(json.contains("\"shutter\":{\"mode\":\"auto\"}"))
        assertTrue(json.contains("\"iso\":{\"mode\":\"auto\"}"))
        assertTrue(json.contains("\"depth\":true,\"depthFps\":30,\"refused\":[]"))
    }

    @Test
    fun recordingAutoLockPreservesManualLocksAndRestoresOnlyAutoAxes() {
        val caps = CameraControlCaps(hasAfContinuousVideo = true, hasAwbLock = true)
        val state = ControlState(focusMode = "position", focusPosition = 0.5, whiteBalanceMode = "auto")
        val autoLock = RecordingAutoLock()

        val engageTrigger = autoLock.engage(state, caps)
        assertEquals(AfTriggerAction.NONE, engageTrigger)
        assertEquals("position", state.focusMode)
        assertEquals("locked", state.whiteBalanceMode)

        val releaseTrigger = autoLock.release(state)
        assertEquals(AfTriggerAction.NONE, releaseTrigger)
        assertEquals("position", state.focusMode)
        assertEquals("auto", state.whiteBalanceMode)
    }

    @Test
    fun recordingAutoLockLocksAndUnlocksAutoFocus() {
        val caps = CameraControlCaps(hasAfContinuousVideo = true, hasAwbLock = true)
        val state = ControlState(focusMode = "auto", whiteBalanceMode = "auto")
        val autoLock = RecordingAutoLock()

        assertEquals(AfTriggerAction.LOCK_START, autoLock.engage(state, caps))
        assertEquals("locked", state.focusMode)
        assertEquals("locked", state.whiteBalanceMode)

        assertEquals(AfTriggerAction.UNLOCK_CANCEL, autoLock.release(state))
        assertEquals("auto", state.focusMode)
        assertEquals("auto", state.whiteBalanceMode)
    }

    @Test
    fun settingsWaiterRespectsMinAndMaxFramesAndSettlesWhenLiveMatches() {
        var doneCount = 0
        val waiter = SettingsWaiter(
            refused = emptyList(),
            asked = CameraControls(shutterMode = "fixed", shutterFixedS = 0.008, isoMode = "fixed", isoValue = 400L),
        ) { doneCount += 1 }
        val state = ControlState(shutterMode = "fixed", fixedS = 0.008, isoMode = "fixed", isoValue = 400L)

        val unsettled = LiveFrameState(exposureNs = 16_000_000L, iso = 100)
        val settled = LiveFrameState(exposureNs = 8_000_000L, iso = 400)

        assertFalse(waiter.onFrame(settled, state)) // frame 1 < minFrames(2)
        assertFalse(waiter.onFrame(unsettled, state)) // frame 2 unsettled
        assertTrue(waiter.onFrame(settled, state)) // frame 3 settled

        waiter.finish()
        waiter.finish()
        assertEquals(1, doneCount)
    }
}
