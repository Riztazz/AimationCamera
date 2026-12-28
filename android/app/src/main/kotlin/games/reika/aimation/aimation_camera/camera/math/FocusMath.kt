package games.reika.aimation.aimation_camera.camera.math

/**
 * Converts between the protocol focus lens position (iOS convention:
 * 0.0 = macro, 1.0 = infinity) and Android Camera2 LENS_FOCUS_DISTANCE
 * in diopters (0.0f = infinity, minFocusDistance = macro).
 */
object FocusMath {
    /**
     * Maps normalized protocol lens position [pos01] in [0.0, 1.0] to Android
     * focus distance in diopters in [0.0f, minFocusDistance].
     *
     * Returns 0.0f for fixed-focus cameras where [minFocusDistance] <= 0.
     */
    fun positionToDiopters(pos01: Double, minFocusDistance: Float): Float {
        if (!minFocusDistance.isFinite() || minFocusDistance <= 0f) return 0f
        if (pos01.isNaN()) return 0f
        val clamped = pos01.coerceIn(0.0, 1.0)
        return ((1.0 - clamped) * minFocusDistance.toDouble()).toFloat()
    }

    /**
     * Maps Android focus distance [diopters] to normalized protocol lens
     * position in [0.0, 1.0] (0.0 = macro, 1.0 = infinity).
     *
     * Returns 1.0 (infinity) for fixed-focus cameras where [minFocusDistance] <= 0.
     */
    fun dioptersToPosition(diopters: Float, minFocusDistance: Float): Double {
        if (!minFocusDistance.isFinite() || minFocusDistance <= 0f) return 1.0
        if (diopters.isNaN()) return 1.0
        return (1.0 - (diopters.toDouble() / minFocusDistance.toDouble())).coerceIn(0.0, 1.0)
    }
}
