package games.reika.aimation.aimation_camera.camera.math

/**
 * Aligns Camera2 sensor timestamps onto the canonical CLOCK_BOOTTIME domain
 * (Android SystemClock.elapsedRealtimeNanos).
 *
 * The offset latches once on the first sample (or after [reset]) and is held
 * constant on every subsequent sample so inter-frame sensor crystal dt is
 * preserved without re-latch jitter.
 */
class ClockAligner {
    private var latched: Boolean = false
    private var offsetNs: Long = 0L

    /** Whether an alignment offset has been latched. */
    val isLatched: Boolean
        @Synchronized get() = latched

    /** The latched offset added to raw sensor timestamps, or null before latch. */
    val latchedOffsetNs: Long?
        @Synchronized get() = if (latched) offsetNs else null

    /**
     * Converts [rawSensorNs] into CLOCK_BOOTTIME nanoseconds.
     *
     * On the first call (or after [reset]), latches one of three offsets using
     * the bracketed clock sample ([bootBeforeNs], [monoNs], [bootAfterNs]):
     * - 0 when [isRealtimeSource] is true and [rawSensorNs] is within 5 s of [bootBeforeNs]
     * - (bootMid - monoNs) when [rawSensorNs] is within 500 ms of [monoNs]
     * - (bootMid - rawSensorNs) otherwise
     */
    @Synchronized
    fun align(
        rawSensorNs: Long,
        isRealtimeSource: Boolean,
        bootBeforeNs: Long,
        monoNs: Long,
        bootAfterNs: Long,
    ): Long {
        if (!latched) {
            val bootMid = bootBeforeNs + ((bootAfterNs - bootBeforeNs) / 2L)
            val bootMinusMono = bootMid - monoNs
            offsetNs = when {
                isRealtimeSource && withinTolerance(bootBeforeNs, rawSensorNs, REALTIME_TOLERANCE_NS) -> 0L
                withinTolerance(monoNs, rawSensorNs, MONOTONIC_TOLERANCE_NS) -> bootMinusMono
                else -> bootMid - rawSensorNs
            }
            latched = true
        }
        return rawSensorNs + offsetNs
    }

    /** Applies an already-latched offset without sampling system clocks, or null if unlatched. */
    @Synchronized
    fun alignIfLatched(rawSensorNs: Long): Long? {
        return if (latched) rawSensorNs + offsetNs else null
    }

    /** Clears the latched offset so the next [align] call re-latches. */
    @Synchronized
    fun reset() {
        latched = false
        offsetNs = 0L
    }

    companion object {
        const val REALTIME_TOLERANCE_NS: Long = 5_000_000_000L
        const val MONOTONIC_TOLERANCE_NS: Long = 500_000_000L

        private fun withinTolerance(a: Long, b: Long, toleranceNs: Long): Boolean {
            val diff = if (a >= b) a - b else b - a
            return diff >= 0L && diff <= toleranceNs
        }
    }
}
