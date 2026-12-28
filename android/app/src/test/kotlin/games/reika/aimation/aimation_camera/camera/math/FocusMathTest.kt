package games.reika.aimation.aimation_camera.camera.math

import org.junit.Assert.assertEquals
import org.junit.Test

class FocusMathTest {
    @Test
    fun mapsEndpointsAndMidpointBetweenProtocolPositionAndDiopters() {
        val minFocus = 10.0f
        assertEquals(10.0f, FocusMath.positionToDiopters(0.0, minFocus), 1e-5f)
        assertEquals(0.0f, FocusMath.positionToDiopters(1.0, minFocus), 1e-5f)
        assertEquals(3.8f, FocusMath.positionToDiopters(0.62, minFocus), 1e-5f)

        assertEquals(0.0, FocusMath.dioptersToPosition(10.0f, minFocus), 1e-6)
        assertEquals(1.0, FocusMath.dioptersToPosition(0.0f, minFocus), 1e-6)
        assertEquals(0.62, FocusMath.dioptersToPosition(3.8f, minFocus), 1e-6)
    }

    @Test
    fun clampsOutOfRangeAndHandlesFixedFocusAndNonFinite() {
        val minFocus = 8.0f
        assertEquals(8.0f, FocusMath.positionToDiopters(-0.5, minFocus), 1e-5f)
        assertEquals(0.0f, FocusMath.positionToDiopters(1.7, minFocus), 1e-5f)
        assertEquals(1.0, FocusMath.dioptersToPosition(-1.0f, minFocus), 1e-6)
        assertEquals(0.0, FocusMath.dioptersToPosition(12.0f, minFocus), 1e-6)

        // Fixed-focus camera (minFocusDistance == 0f)
        assertEquals(0.0f, FocusMath.positionToDiopters(0.0, 0f), 1e-6f)
        assertEquals(1.0, FocusMath.dioptersToPosition(5.0f, 0f), 1e-6)
        assertEquals(1.0, FocusMath.dioptersToPosition(0.0f, -1f), 1e-6)

        // Non-finite inputs never propagate NaN
        assertEquals(0.0f, FocusMath.positionToDiopters(Double.NaN, minFocus), 1e-6f)
        assertEquals(1.0, FocusMath.dioptersToPosition(Float.NaN, minFocus), 1e-6)
    }
}
