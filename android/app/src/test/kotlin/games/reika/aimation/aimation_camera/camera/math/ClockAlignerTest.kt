package games.reika.aimation.aimation_camera.camera.math

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ClockAlignerTest {
    @Test
    fun realtimeSourceWithin5SecondsLatchesZeroOffset() {
        val aligner = ClockAligner()
        assertFalse(aligner.isLatched)
        assertNull(aligner.latchedOffsetNs)

        val bootBefore = 100_000_000_000L
        val mono = 50_000_000_000L
        val bootAfter = 100_000_020_000L
        val rawSensor = 96_000_000_000L // 4s behind bootBefore (<= 5s)

        val aligned = aligner.align(rawSensor, true, bootBefore, mono, bootAfter)
        assertTrue(aligner.isLatched)
        assertEquals(0L, aligner.latchedOffsetNs)
        assertEquals(rawSensor, aligned)
    }

    @Test
    fun realtimeSourceBeyond5SecondsFallsBackToMonotonicOrDelta() {
        val aligner = ClockAligner()
        val bootBefore = 100_000_000_000L
        val mono = 50_000_000_000L
        val bootAfter = 100_000_020_000L
        val rawSensor = 94_999_999_999L // 5s + 1ns behind bootBefore, far from mono

        val bootMid = bootBefore + ((bootAfter - bootBefore) / 2L)
        val aligned = aligner.align(rawSensor, true, bootBefore, mono, bootAfter)
        assertEquals(bootMid - rawSensor, aligner.latchedOffsetNs)
        assertEquals(bootMid, aligned)
    }

    @Test
    fun monotonicSensorWithin500MsLatchesBootMinusMono() {
        val aligner = ClockAligner()
        val bootBefore = 200_000_000_000L
        val mono = 120_000_000_000L
        val bootAfter = 200_000_040_000L
        val rawSensor = 119_500_000_000L // exact 500ms tolerance boundary

        val bootMid = 200_000_020_000L
        val expectedOffset = bootMid - mono
        val aligned = aligner.align(rawSensor, false, bootBefore, mono, bootAfter)
        assertEquals(expectedOffset, aligner.latchedOffsetNs)
        assertEquals(rawSensor + expectedOffset, aligned)
    }

    @Test
    fun unknownEpochSensorLatchesBootMidMinusRawSensor() {
        val aligner = ClockAligner()
        val bootBefore = 500_000_000_000L
        val mono = 300_000_000_000L
        val bootAfter = 500_000_010_000L
        val rawSensor = 1_000_000L // sensor started near 0

        val bootMid = 500_000_005_000L
        val aligned = aligner.align(rawSensor, false, bootBefore, mono, bootAfter)
        assertEquals(bootMid - rawSensor, aligner.latchedOffsetNs)
        assertEquals(bootMid, aligned)
    }

    @Test
    fun subsequentCallsPreserveCrystalDtWithoutRelatching() {
        val aligner = ClockAligner()
        val frameDt = 16_666_667L
        val t0 = aligner.align(
            rawSensorNs = 10_000_000_000L,
            isRealtimeSource = false,
            bootBeforeNs = 80_000_000_000L,
            monoNs = 10_010_000_000L,
            bootAfterNs = 80_000_010_000L,
        )
        // Wildly different clock samples on frames 2 and 3 must not change offset
        val t1 = aligner.align(
            rawSensorNs = 10_000_000_000L + frameDt,
            isRealtimeSource = true,
            bootBeforeNs = 999_000_000_000L,
            monoNs = 1L,
            bootAfterNs = 999_999_999_999L,
        )
        val t2 = aligner.alignIfLatched(10_000_000_000L + 2L * frameDt)
        assertEquals(frameDt, t1 - t0)
        assertEquals(2L * frameDt, t2!! - t0)
    }

    @Test
    fun resetAllowsRelatchingAndMidpointIsOverflowSafe() {
        val aligner = ClockAligner()
        val nearMaxBefore = Long.MAX_VALUE - 10_000L
        val nearMaxAfter = Long.MAX_VALUE - 2_000L
        val expectedMid = nearMaxBefore + 4_000L

        val aligned = aligner.align(
            rawSensorNs = 1_000L,
            isRealtimeSource = false,
            bootBeforeNs = nearMaxBefore,
            monoNs = 5_000_000_000L,
            bootAfterNs = nearMaxAfter,
        )
        assertEquals(expectedMid, aligned)

        aligner.reset()
        assertFalse(aligner.isLatched)
        assertNull(aligner.alignIfLatched(1_000L))

        val relatched = aligner.align(
            rawSensorNs = 50_000_000_000L,
            isRealtimeSource = true,
            bootBeforeNs = 50_000_000_000L,
            monoNs = 10_000_000_000L,
            bootAfterNs = 50_000_002_000L,
        )
        assertEquals(0L, aligner.latchedOffsetNs)
        assertEquals(50_000_000_000L, relatched)
    }
}
