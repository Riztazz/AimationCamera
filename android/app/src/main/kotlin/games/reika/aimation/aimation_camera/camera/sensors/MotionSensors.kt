package games.reika.aimation.aimation_camera.camera.sensors

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import games.reika.aimation.aimation_camera.CalibrationGyroBatch
import games.reika.aimation.aimation_camera.CalibrationGyroSample
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow

/**
 * Samples Android gravity (or LPF accelerometer fallback) and gyroscope at 100 Hz on a
 * dedicated HandlerThread, serves nearest samples for camera frames, and emits calibration batches.
 */
class MotionSensors(private val sensorManager: SensorManager? = null) {
    constructor(context: Context) : this(context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager)

    private val controlLock = Any()
    private val dataLock = Any()
    private val ring = ArrayDeque<ImuSample>(RING_CAPACITY)
    private val aligner = SensorTimestampAligner()
    private val accelLpf = GravityLowPassFilter()
    private val calibrationBatch = ArrayList<CalibrationGyroSample>(CALIBRATION_BATCH_SIZE)
    private var captureActive = false
    private var calibrationActive = false
    private var gyroAvailable = true
    private var listening = false
    private var lastGravity: Triple<Double, Double, Double>? = null
    private var lastGyro = Triple(0.0, 0.0, 0.0)
    private var calibrationChannel: Channel<CalibrationGyroBatch>? = null
    private var calibrationGen = 0
    private var handlerThread: HandlerThread? = null

    internal val sensorsShouldRun: Boolean
        get() = synchronized(dataLock) { captureActive || calibrationActive }

    private val listener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            val v = event.values
            if (v.size < 3) return
            val bootNs = SystemClock.elapsedRealtimeNanos()
            val monoNs = System.nanoTime()
            val x = v[0].toDouble()
            val y = v[1].toDouble()
            val z = v[2].toDouble()
            when (event.sensor.type) {
                Sensor.TYPE_GRAVITY -> onGravitySample(event.timestamp, x, y, z, bootNs, monoNs)
                Sensor.TYPE_ACCELEROMETER -> onAccelerometerSample(event.timestamp, x, y, z, bootNs, monoNs)
                Sensor.TYPE_GYROSCOPE -> onGyroscopeSample(event.timestamp, x, y, z, bootNs, monoNs)
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
    }

    fun start() = synchronized(controlLock) {
        synchronized(dataLock) { captureActive = true }
        if (!listening) startListenersLocked()
    }

    fun stop() = synchronized(controlLock) {
        val keepRunning = synchronized(dataLock) {
            captureActive = false
            ring.clear()
            if (!calibrationActive) resetSessionLocked()
            calibrationActive
        }
        if (!keepRunning && listening) stopListenersLocked()
    }

    fun setCalibrationGyro(enabled: Boolean) = synchronized(controlLock) {
        var flush: List<CalibrationGyroSample> = emptyList()
        var ch: Channel<CalibrationGyroBatch>? = null
        val shouldRun = synchronized(dataLock) {
            calibrationActive = enabled
            if (enabled) {
                calibrationBatch.clear()
            } else if (calibrationBatch.isNotEmpty()) {
                flush = calibrationBatch.toList()
                calibrationBatch.clear()
                ch = calibrationChannel
            }
            val active = captureActive || calibrationActive
            if (!active) resetSessionLocked()
            active
        }
        if (flush.isNotEmpty()) ch?.trySend(CalibrationGyroBatch(flush))
        if (shouldRun && !listening) startListenersLocked()
        else if (!shouldRun && listening) stopListenersLocked()
    }

    fun openCalibrationStream(): Flow<CalibrationGyroBatch> {
        val next = Channel<CalibrationGyroBatch>(CALIBRATION_CHANNEL_CAPACITY, BufferOverflow.DROP_OLDEST)
        val prev: Channel<CalibrationGyroBatch>?
        val gen: Int
        synchronized(dataLock) {
            prev = calibrationChannel
            calibrationGen += 1
            gen = calibrationGen
            calibrationChannel = next
        }
        prev?.close()
        return flow {
            try {
                for (batch in next) emit(batch)
            } finally {
                forgetCalibration(gen, next)
            }
        }
    }

    fun nearest(targetNs: Long): ImuSample? {
        val snapshot = synchronized(dataLock) { ring.toList() }
        var best: ImuSample? = null
        var bestDiff = MAX_NEAREST_DIFF_NS + 1L
        for (sample in snapshot) {
            val diff = if (sample.timeNs >= targetNs) sample.timeNs - targetNs else targetNs - sample.timeNs
            if (diff in 0L until bestDiff) {
                bestDiff = diff
                best = sample
            }
        }
        return best
    }

    internal fun setGyroAvailable(available: Boolean) = synchronized(dataLock) { gyroAvailable = available }

    internal fun onGravitySample(rawNs: Long, ax: Double, ay: Double, az: Double, bootNs: Long, monoNs: Long) {
        val g = normalizeAndroidGravity(ax, ay, az) ?: return
        synchronized(dataLock) {
            if (!captureActive && !calibrationActive) return
            recordGravityLocked(rawNs, g, bootNs, monoNs)
        }
    }

    internal fun onAccelerometerSample(rawNs: Long, ax: Double, ay: Double, az: Double, bootNs: Long, monoNs: Long) {
        synchronized(dataLock) {
            if (!captureActive && !calibrationActive) return
            val g = accelLpf.update(ax, ay, az) ?: return
            recordGravityLocked(rawNs, g, bootNs, monoNs)
        }
    }

    internal fun onGyroscopeSample(rawNs: Long, rx: Double, ry: Double, rz: Double, bootNs: Long, monoNs: Long) {
        if (!rx.isFinite() || !ry.isFinite() || !rz.isFinite()) return
        var batch: List<CalibrationGyroSample>? = null
        var ch: Channel<CalibrationGyroBatch>? = null
        synchronized(dataLock) {
            if (!captureActive && !calibrationActive) return
            val timeNs = aligner.align(rawNs, bootNs, monoNs)
            lastGyro = Triple(rx, ry, rz)
            val g = lastGravity
            if (captureActive && g != null) {
                appendRingLocked(ImuSample(timeNs, g.first, g.second, g.third, rx, ry, rz))
            }
            if (calibrationActive) {
                calibrationBatch.add(CalibrationGyroSample(timeNs, rx, ry, rz))
                if (calibrationBatch.size >= CALIBRATION_BATCH_SIZE) {
                    batch = calibrationBatch.toList()
                    calibrationBatch.clear()
                    ch = calibrationChannel
                }
            }
        }
        batch?.let { ch?.trySend(CalibrationGyroBatch(it)) }
    }

    private fun recordGravityLocked(rawNs: Long, g: Triple<Double, Double, Double>, bootNs: Long, monoNs: Long) {
        val timeNs = aligner.align(rawNs, bootNs, monoNs)
        lastGravity = g
        if (captureActive && !gyroAvailable) {
            appendRingLocked(ImuSample(timeNs, g.first, g.second, g.third, lastGyro.first, lastGyro.second, lastGyro.third))
        }
    }

    private fun appendRingLocked(sample: ImuSample) {
        if (ring.size >= RING_CAPACITY) ring.removeFirst()
        ring.addLast(sample)
    }

    private fun resetSessionLocked() {
        aligner.reset()
        accelLpf.reset()
        lastGravity = null
        lastGyro = Triple(0.0, 0.0, 0.0)
    }

    private fun forgetCalibration(ended: Int, closing: Channel<CalibrationGyroBatch>) {
        synchronized(dataLock) { if (ended == calibrationGen) calibrationChannel = null }
        closing.close()
    }

    private fun startListenersLocked() {
        val sm = sensorManager ?: return
        val thread = HandlerThread(IMU_THREAD_NAME).apply { start() }
        val handler = Handler(thread.looper)
        val gyro = sm.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
        val gyroOk = gyro != null && sm.registerListener(listener, gyro, SAMPLING_PERIOD_US, handler)
        setGyroAvailable(gyroOk)
        val primary = sm.getDefaultSensor(Sensor.TYPE_GRAVITY) ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        val primaryOk = primary != null && sm.registerListener(listener, primary, SAMPLING_PERIOD_US, handler)
        if (primaryOk || gyroOk) {
            handlerThread = thread
            listening = true
        } else {
            thread.quitSafely()
        }
    }

    private fun stopListenersLocked() {
        sensorManager?.unregisterListener(listener)
        handlerThread?.quitSafely()
        handlerThread = null
        listening = false
    }

    companion object {
        const val SAMPLING_PERIOD_US = 10_000
        const val IMU_THREAD_NAME = "aimation-imu"
        const val RING_CAPACITY = 256
        const val CALIBRATION_BATCH_SIZE = 8
        const val CALIBRATION_CHANNEL_CAPACITY = 64
        const val MAX_NEAREST_DIFF_NS = 50_000_000L
    }
}
