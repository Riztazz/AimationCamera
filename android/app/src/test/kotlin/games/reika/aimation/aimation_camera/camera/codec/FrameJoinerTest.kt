package games.reika.aimation.aimation_camera.camera.codec

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class FrameJoinerTest {
    private val fallbackFactory: (Long, Long, Long) -> String = { idx, fn, _ -> "fallback-$idx-$fn" }

    @Test
    fun emitsOrderedFramesEvenWhenMediaCodecBeatsCaptureCompleted() {
        val joiner = FrameJoiner<String, String>()
        val f0 = joiner.onCaptureStarted(frameNumber = 100L, rawSensorNs = 1_000_000_400L, alignedCaptureNs = 5_000_000_400L)
        val f1 = joiner.onCaptureStarted(frameNumber = 101L, rawSensorNs = 1_033_333_700L, alignedCaptureNs = 5_033_333_700L)
        val f2 = joiner.onCaptureStarted(frameNumber = 102L, rawSensorNs = 1_066_666_900L, alignedCaptureNs = 5_066_666_900L)
        assertEquals(0L, f0)
        assertEquals(1L, f1)
        assertEquals(2L, f2)

        // MediaCodec delivers frames 0, 1, 2 (truncated to us) BEFORE TotalCaptureResult
        assertTrue(joiner.onEncodedOutput(1_000_000L, "enc-0"))
        assertTrue(joiner.onEncodedOutput(1_033_333L, "enc-1"))
        assertTrue(joiner.onEncodedOutput(1_066_666L, "enc-2"))
        assertTrue(joiner.drain(fallbackFactory).isEmpty())

        // CaptureCompleted arrives out of order (frame 101 before 100)
        assertTrue(joiner.onCaptureCompleted(101L, "meta-1"))
        assertTrue(joiner.drain(fallbackFactory).isEmpty()) // still waiting on head 0

        assertTrue(joiner.onCaptureCompleted(100L, "meta-0"))
        val batch1 = joiner.drain(fallbackFactory)
        assertEquals(2, batch1.size)
        assertEquals(0L, batch1[0].frameIndex)
        assertEquals("meta-0", batch1[0].meta)
        assertEquals("enc-0", batch1[0].encoded)
        assertFalse(batch1[0].usedFallbackMeta)
        assertEquals(1L, batch1[1].frameIndex)
        assertEquals("meta-1", batch1[1].meta)

        assertTrue(joiner.onCaptureCompleted(102L, "meta-2"))
        val batch2 = joiner.drain(fallbackFactory)
        assertEquals(1, batch2.size)
        assertEquals(2L, batch2[0].frameIndex)
        assertEquals(2L, joiner.lastEmittedFrameIndex)
    }

    @Test
    fun dropsFailedHeadAndPreservesExactFrameIndexGap() {
        val joiner = FrameJoiner<String, String>()
        joiner.onCaptureStarted(1L, 10_000_000L, 10_000_000L)
        joiner.onCaptureStarted(2L, 40_000_000L, 40_000_000L)
        joiner.onCaptureStarted(3L, 70_000_000L, 70_000_000L)

        joiner.onCaptureCompleted(1L, "m0")
        joiner.onEncodedOutput(10_000L, "e0")
        joiner.onCaptureFailed(2L)
        joiner.onCaptureCompleted(3L, "m2")
        joiner.onEncodedOutput(70_000L, "e2")

        val emitted = joiner.drain(fallbackFactory)
        assertEquals(listOf(0L, 2L), emitted.map { it.frameIndex })
        assertEquals(1L, joiner.droppedCount)
    }

    @Test
    fun dropsHeadMissingEncodedOnceMaxLagNewerEncodedArrive() {
        val joiner = FrameJoiner<String, String>(capacity = 16, maxLagFrames = 6)
        // Frame 0 starts and gets meta, but encoder never outputs frame 0
        joiner.onCaptureStarted(0L, 1_000_000L, 1_000_000L)
        joiner.onCaptureCompleted(0L, "m0")

        // 5 newer encoded frames: still below maxLagFrames (6)
        for (i in 1..5) {
            val t = (i + 1) * 33_000_000L
            joiner.onCaptureStarted(i.toLong(), t, t)
            joiner.onCaptureCompleted(i.toLong(), "m$i")
            joiner.onEncodedOutput(t / 1_000L, "e$i")
        }
        assertTrue(joiner.drain(fallbackFactory).isEmpty())

        // 6th newer encoded frame trips maxLagFrames -> drops frame 0 and drains 1..6
        val t6 = 7 * 33_000_000L
        joiner.onCaptureStarted(6L, t6, t6)
        joiner.onCaptureCompleted(6L, "m6")
        joiner.onEncodedOutput(t6 / 1_000L, "e6")

        val emitted = joiner.drain(fallbackFactory)
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L, 6L), emitted.map { it.frameIndex })
        assertEquals(1L, joiner.droppedCount)
    }

    @Test
    fun synthesizesFallbackMetaPastMaxLagWhenHeadHasEncoded() {
        val joiner = FrameJoiner<String, String>(capacity = 16, maxLagFrames = 6)
        joiner.onCaptureStarted(10L, 1_000_000L, 9_000_000L)
        joiner.onEncodedOutput(1_000L, "e0")

        for (i in 1..5) {
            val t = (i + 1) * 33_000_000L
            joiner.onCaptureStarted(10L + i, t, t)
        }
        assertTrue(joiner.drain(fallbackFactory).isEmpty())

        joiner.onCaptureStarted(16L, 7 * 33_000_000L, 7 * 33_000_000L)
        val emitted = joiner.drain(fallbackFactory)
        assertEquals(1, emitted.size)
        assertEquals(0L, emitted[0].frameIndex)
        assertEquals("fallback-0-10", emitted[0].meta)
        assertTrue(emitted[0].usedFallbackMeta)
    }

    @Test
    fun enforcesMatchToleranceAndNearestRgbFrameIndex() {
        val joiner = FrameJoiner<String, String>(capacity = 16, maxLagFrames = 6, matchToleranceNs = 2_500L)
        joiner.onCaptureStarted(1L, 10_002_500L, 10_002_500L)
        joiner.onCaptureStarted(2L, 43_002_501L, 43_002_501L)

        // Exact 2500 ns delta matches; 2501 ns does not
        assertTrue(joiner.onEncodedOutput(10_000L, "e0"))
        assertFalse(joiner.onEncodedOutput(43_000L, "e1-miss"))

        // Depth timestamp nearest to slot 1 vs slot 0
        assertEquals(0L, joiner.nearestRgbFrameIndex(12_000_000L))
        assertEquals(1L, joiner.nearestRgbFrameIndex(41_000_000L))

        // Drain all and verify empty-ring fallback to lastEmittedFrameIndex
        joiner.onCaptureCompleted(1L, "m0")
        joiner.onCaptureCompleted(2L, "m1")
        assertTrue(joiner.onEncodedOutput(43_002L, "e1"))
        assertEquals(2, joiner.drain(fallbackFactory).size)
        assertEquals(0, joiner.size)
        assertEquals(1L, joiner.nearestRgbFrameIndex(999_000_000L))

        joiner.reset()
        assertEquals(0L, joiner.lastEmittedFrameIndex)
        assertEquals(0L, joiner.nearestRgbFrameIndex(999_000_000L))
    }

    @Test
    fun nearestRgbFrameIndexMatchesAlreadyDrainedFrameWhenNewerSlotIsInFlight() {
        val joiner = FrameJoiner<String, String>(capacity = 4, maxLagFrames = 2)
        // RGB frame 0 captures at t=10ms and drains quickly
        joiner.onCaptureStarted(1L, 10_000_000L, 10_000_000L)
        joiner.onCaptureCompleted(1L, "m0")
        joiner.onEncodedOutput(10_000L, "e0")
        assertEquals(listOf(0L), joiner.drain(fallbackFactory).map { it.frameIndex })

        // RGB frame 1 starts at t=43.3ms (in flight)
        joiner.onCaptureStarted(2L, 43_333_333L, 43_333_333L)

        // Delayed ToF DEPTH16 from t=11ms arrives after frame 0 drained -> must resolve to 0, not 1
        assertEquals(0L, joiner.nearestRgbFrameIndex(11_000_000L))
        // ToF from t=42ms resolves to in-flight frame 1
        assertEquals(1L, joiner.nearestRgbFrameIndex(42_000_000L))

        // After reset(), emitted history is cleared and falls back to 0
        joiner.reset()
        assertEquals(0L, joiner.nearestRgbFrameIndex(42_000_000L))
    }

    @Test
    fun realtimeCameraMatchesMonotonicSurfacePtsUsingBootToMonoShift() {
        val joiner = FrameJoiner<String, String>()
        val bootToMonoNs = 12_500_000_000L // 12.5 s deep-sleep offset between BOOTTIME and MONOTONIC
        val bootSensorNs = 100_000_000_400L
        val monoPtsUs = (bootSensorNs - bootToMonoNs + 40_000L) / 1_000L // 40 us bracket jitter

        joiner.onCaptureStarted(frameNumber = 7L, rawSensorNs = bootSensorNs, alignedCaptureNs = bootSensorNs)
        joiner.onCaptureCompleted(7L, "meta-7")

        // Without bootToMonoNs shift, 12.5 s difference rejects cleanly
        assertFalse(joiner.onEncodedOutput(monoPtsUs, "enc-miss"))

        // With bootToMonoNs shift, matches within 250 us shifted tolerance
        assertTrue(joiner.onEncodedOutput(monoPtsUs, "enc-7", bootToMonoNs = bootToMonoNs))
        val emitted = joiner.drain(fallbackFactory)
        assertEquals(1, emitted.size)
        assertEquals(0L, emitted[0].frameIndex)
        assertEquals("enc-7", emitted[0].encoded)

        // Rejects timestamps outside the 250 us shifted tolerance
        joiner.onCaptureStarted(frameNumber = 8L, rawSensorNs = bootSensorNs + 33_333_333L, alignedCaptureNs = bootSensorNs + 33_333_333L)
        val tooFarPtsUs = (bootSensorNs + 33_333_333L - bootToMonoNs + 300_000L) / 1_000L
        assertFalse(joiner.onEncodedOutput(tooFarPtsUs, "enc-too-far", bootToMonoNs = bootToMonoNs))
    }

    @Test
    fun defaultCapacityAbsorbsDeepEncoderQueueWithoutEvictingKeyframes() {
        val joiner = FrameJoiner<String, String>()
        // Simulate 24 Camera2 frames queued ahead of a slow MediaCodec encoder.
        for (i in 0 until 24) {
            val t = (i + 1) * 33_333_000L
            joiner.onCaptureStarted(i.toLong(), t, t)
            joiner.onCaptureCompleted(i.toLong(), "m$i")
        }
        assertEquals(0L, joiner.droppedCount)
        assertEquals(24, joiner.size)
        for (i in 0 until 24) {
            val ptsUs = (i + 1) * 33_333L
            assertTrue("Frame $i should still match in ring", joiner.onEncodedOutput(ptsUs, "e$i"))
        }
        val drained = joiner.drain(fallbackFactory)
        assertEquals(24, drained.size)
        assertEquals(0L, joiner.droppedCount)
    }
}
