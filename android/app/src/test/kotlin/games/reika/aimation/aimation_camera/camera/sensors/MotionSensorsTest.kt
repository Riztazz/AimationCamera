package games.reika.aimation.aimation_camera.camera.sensors

import games.reika.aimation.aimation_camera.CalibrationGyroBatch
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class MotionSensorsTest {
    @Test
    fun normalizeAndroidGravityInvertsUprightAndFlatFaceUp() {
        val upright = normalizeAndroidGravity(0.0, 9.81, 0.0)
        assertEquals(Triple(0.0, -1.0, 0.0), upright)

        val faceUp = normalizeAndroidGravity(0.0, 0.0, 9.81)
        assertEquals(Triple(0.0, 0.0, -1.0), faceUp)

        val tilted = normalizeAndroidGravity(3.0, 4.0, 0.0)
        assertNotNull(tilted)
        assertEquals(-0.6, tilted!!.first, 1e-9)
        assertEquals(-0.8, tilted.second, 1e-9)
        assertEquals(0.0, tilted.third, 1e-9)
    }

    @Test
    fun normalizeAndroidGravityRejectsSmallAndNonFiniteVectors() {
        assertNull(normalizeAndroidGravity(0.0, 0.0, 0.0))
        assertNull(normalizeAndroidGravity(0.3, 0.4, 0.0)) // norm == 0.5 exactly
        assertNull(normalizeAndroidGravity(Double.NaN, 9.81, 0.0))
        assertNull(normalizeAndroidGravity(Double.POSITIVE_INFINITY, 0.0, 0.0))
        assertNull(normalizeAndroidGravity(Double.MAX_VALUE, 0.0, 0.0))
    }

    @Test
    fun gravityLowPassFilterAppliesFirstOrderAlphaAndInvertsSign() {
        val lpf = GravityLowPassFilter(alpha = 0.92)
        assertEquals(Triple(0.0, -1.0, 0.0), lpf.update(0.0, 9.81, 0.0))

        // Step 2: g = 0.92 * (0, 9.81, 0) + 0.08 * (10.0, 9.81, 0) = (0.8, 9.81, 0)
        val next = lpf.update(10.0, 9.81, 0.0)
        val expected = normalizeAndroidGravity(0.8, 9.81, 0.0)!!
        assertNotNull(next)
        assertEquals(expected.first, next!!.first, 1e-9)
        assertEquals(expected.second, next.second, 1e-9)
        assertEquals(expected.third, next.third, 1e-9)

        assertNull(lpf.update(Double.NaN, 0.0, 0.0))

        lpf.reset()
        assertEquals(Triple(0.0, 0.0, -1.0), lpf.update(0.0, 0.0, 9.81))
    }

    @Test
    fun timestampAlignerLatchesBootMonoOrFallbackOffsetOnce() {
        val bootAligner = SensorTimestampAligner()
        val boot0 = 100_000_000_000L
        val mono0 = 20_000_000_000L
        assertEquals(boot0 - 1_000_000L, bootAligner.align(boot0 - 1_000_000L, boot0, mono0))
        // Offset remains latched at 0 even if later bootNs diverges.
        assertEquals(boot0 + 9_000_000_000L, bootAligner.align(boot0 + 9_000_000_000L, boot0 + 20_000_000_000L, mono0))

        val monoAligner = SensorTimestampAligner()
        val rawMono = mono0 - 10_000_000L
        assertEquals(rawMono + (boot0 - mono0), monoAligner.align(rawMono, boot0, mono0))
        // Preserves exact dt without re-latching.
        assertEquals(rawMono + 10_000_000L + (boot0 - mono0), monoAligner.align(rawMono + 10_000_000L, boot0 + 50_000_000L, mono0))

        val arbitraryAligner = SensorTimestampAligner()
        val rawOther = 5_000_000_000L
        assertEquals(boot0, arbitraryAligner.align(rawOther, boot0, mono0))
        assertEquals(boot0 + 10_000_000L, arbitraryAligner.align(rawOther + 10_000_000L, boot0 + 99_000_000L, mono0))

        arbitraryAligner.reset()
        assertEquals(boot0 + 200L, arbitraryAligner.align(boot0 + 200L, boot0, mono0))
    }

    @Test
    fun ringStoresGravityInvertedGyroUnflippedAndRespectsCapacityAndWindow() {
        val sensors = MotionSensors(sensorManager = null)
        sensors.start()
        val base = 1_000_000_000_000L
        sensors.onGravitySample(base, 0.0, 9.81, 0.0, base, base)
        sensors.onGyroscopeSample(base + 10_000_000L, 0.25, -0.5, 1.25, base + 10_000_000L, base)

        val sample = sensors.nearest(base + 12_000_000L)
        assertNotNull(sample)
        assertEquals(0.0, sample!!.gx, 1e-9)
        assertEquals(-1.0, sample.gy, 1e-9)
        assertEquals(0.0, sample.gz, 1e-9)
        assertEquals(0.25, sample.rx, 1e-9)
        assertEquals(-0.5, sample.ry, 1e-9)
        assertEquals(1.25, sample.rz, 1e-9)

        // Exactly at 50 ms boundary succeeds; 1 ns past fails.
        assertNotNull(sensors.nearest(base + 60_000_000L))
        assertNull(sensors.nearest(base + 60_000_001L))

        // Feed RING_CAPACITY + 16 samples spaced 10 ms apart; earliest 16 are evicted.
        for (i in 1..(MotionSensors.RING_CAPACITY + 16)) {
            val t = base + i * 10_000_000L
            sensors.onGyroscopeSample(t, i.toDouble(), 0.0, 0.0, t, t)
        }
        assertNull(sensors.nearest(base + 10_000_000L))
        val newest = sensors.nearest(base + (MotionSensors.RING_CAPACITY + 16) * 10_000_000L)
        assertNotNull(newest)
        assertEquals((MotionSensors.RING_CAPACITY + 16).toDouble(), newest!!.rx, 1e-9)
    }

    @Test
    fun accelerometerFallbackPopulatesRingWhenGyroAbsent() {
        val sensors = MotionSensors(sensorManager = null)
        sensors.setGyroAvailable(false)
        sensors.start()
        val base = 500_000_000_000L
        sensors.onAccelerometerSample(base, 0.0, 0.0, 9.81, base, base)

        val sample = sensors.nearest(base)
        assertNotNull(sample)
        assertEquals(0.0, sample!!.gx, 1e-9)
        assertEquals(0.0, sample.gy, 1e-9)
        assertEquals(-1.0, sample.gz, 1e-9)
    }

    @Test
    fun calibrationBatchesEightSamplesFlushesOnDisableAndRefCountsCleanly() = runTest {
        val sensors = MotionSensors(sensorManager = null)
        val batches = mutableListOf<CalibrationGyroBatch>()
        val collectJob = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            sensors.openCalibrationStream().collect { batches.add(it) }
        }

        sensors.start()
        sensors.setCalibrationGyro(true)
        assertTrue(sensors.sensorsShouldRun)

        val base = 2_000_000_000_000L
        for (i in 0 until 11) {
            val t = base + i * 10_000_000L
            sensors.onGyroscopeSample(t, i.toDouble(), -i.toDouble(), 0.5, t, t)
        }
        // First 8 samples emitted as one batch; 3 remain buffered.
        assertEquals(1, batches.size)
        assertEquals(8, batches[0].samples.size)
        assertEquals(0.0, batches[0].samples[0].x, 1e-9)
        assertEquals(7.0, batches[0].samples[7].x, 1e-9)

        // Stopping capture keeps calibration running.
        sensors.stop()
        assertTrue(sensors.sensorsShouldRun)
        assertNull(sensors.nearest(base))

        // Disabling calibration flushes remaining 3 samples and releases sensor refcount.
        sensors.setCalibrationGyro(false)
        assertFalse(sensors.sensorsShouldRun)
        assertEquals(2, batches.size)
        assertEquals(3, batches[1].samples.size)
        assertEquals(8.0, batches[1].samples[0].x, 1e-9)
        assertEquals(10.0, batches[1].samples[2].x, 1e-9)

        collectJob.cancel()
    }

    @Test
    fun reopeningCalibrationStreamClosesPreviousCollector() = runTest {
        val sensors = MotionSensors(sensorManager = null)
        val first = async(UnconfinedTestDispatcher(testScheduler)) {
            sensors.openCalibrationStream().toList()
        }
        val secondFlow = sensors.openCalibrationStream()
        assertEquals(emptyList<CalibrationGyroBatch>(), first.await())

        val collected = mutableListOf<CalibrationGyroBatch>()
        val job = backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
            secondFlow.collect { collected.add(it) }
        }
        sensors.setCalibrationGyro(true)
        sensors.onGyroscopeSample(1000L, 1.0, 2.0, 3.0, 1000L, 1000L)
        sensors.setCalibrationGyro(false)
        assertEquals(1, collected.size)
        assertEquals(1, collected[0].samples.size)
        job.cancel()
    }

    @Test
    fun disablingCalibrationWhileCaptureActiveKeepsSensorsRunning() {
        val sensors = MotionSensors(sensorManager = null)
        sensors.setCalibrationGyro(true)
        sensors.start()
        assertTrue(sensors.sensorsShouldRun)

        sensors.setCalibrationGyro(false)
        assertTrue(sensors.sensorsShouldRun)

        sensors.stop()
        assertFalse(sensors.sensorsShouldRun)
    }

    @Test
    fun gyroBeforeFirstGravityDoesNotEmitZeroGravityAndPostStopCallbacksDoNotRelatch() {
        val sensors = MotionSensors(sensorManager = null)
        sensors.start()
        val base = 3_000_000_000_000L
        // Gyro arriving before gravity must not stamp invalid (0,0,0) gravity into ring.
        sensors.onGyroscopeSample(base, 0.1, 0.2, 0.3, base, base)
        assertNull(sensors.nearest(base))

        sensors.onGravitySample(base + 1_000_000L, 0.0, 9.81, 0.0, base + 1_000_000L, base)
        sensors.onGyroscopeSample(base + 2_000_000L, 0.1, 0.2, 0.3, base + 2_000_000L, base)
        assertNotNull(sensors.nearest(base + 2_000_000L))

        // Stop session, then inject stale post-stop callbacks from an old offset domain.
        sensors.stop()
        sensors.onAccelerometerSample(100L, 9.81, 0.0, 0.0, base + 50_000_000_000L, 100L)
        sensors.onGyroscopeSample(100L, 9.0, 9.0, 9.0, base + 50_000_000_000L, 100L)

        // Fresh start must latch onto the new session's boot clock, not the ignored post-stop offset.
        sensors.start()
        val boot2 = base + 100_000_000_000L
        sensors.onGravitySample(boot2, 0.0, 0.0, 9.81, boot2, base)
        sensors.onGyroscopeSample(boot2 + 1_000_000L, 0.5, 0.0, 0.0, boot2 + 1_000_000L, base)
        val fresh = sensors.nearest(boot2 + 1_000_000L)
        assertNotNull(fresh)
        assertEquals(boot2 + 1_000_000L, fresh!!.timeNs)
        assertEquals(-1.0, fresh.gz, 1e-9)
    }

    @Test
    fun overflowSafeTimestampDiffRejectsExtremeLongWraparound() {
        val aligner = SensorTimestampAligner()
        // bootNs - rawNs overflows Long.MIN_VALUE; must NOT falsely latch offset 0.
        assertEquals(Long.MAX_VALUE, aligner.align(Long.MIN_VALUE + 1L, Long.MAX_VALUE, 0L))

        val sensors = MotionSensors(sensorManager = null)
        sensors.start()
        sensors.onGravitySample(1_000L, 0.0, 9.81, 0.0, 1_000L, 1_000L)
        sensors.onGyroscopeSample(1_000L, 0.1, 0.0, 0.0, 1_000L, 1_000L)
        assertNull(sensors.nearest(Long.MIN_VALUE))
        assertNull(sensors.nearest(Long.MAX_VALUE))
    }
}
