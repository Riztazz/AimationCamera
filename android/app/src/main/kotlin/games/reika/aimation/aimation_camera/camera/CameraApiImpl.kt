package games.reika.aimation.aimation_camera.camera

import android.content.Context
import android.os.SystemClock
import games.reika.aimation.aimation_camera.CalibrationGyroBatch
import games.reika.aimation.aimation_camera.CameraApi
import games.reika.aimation.aimation_camera.CameraConfig
import games.reika.aimation.aimation_camera.CameraControls
import games.reika.aimation.aimation_camera.ClapDetectorEvent
import games.reika.aimation.aimation_camera.DeviceStatus
import games.reika.aimation.aimation_camera.EncodedFrame
import games.reika.aimation.aimation_camera.LensInfo
import games.reika.aimation.aimation_camera.camera.audio.AudioPermissionGate
import games.reika.aimation.aimation_camera.camera.audio.ClapListener
import games.reika.aimation.aimation_camera.camera.sensors.DeviceTelemetry
import games.reika.aimation.aimation_camera.camera.sensors.MotionSensors
import games.reika.aimation.aimation_camera.camera.stream.FrameStream
import games.reika.aimation.aimation_camera.camera.stream.LogStream
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.withContext

/**
 * Android Pigeon [CameraApi] implementation connecting Flutter to Camera2,
 * MediaCodec H.264, MotionSensors, and DeviceTelemetry.
 */
class CameraApiImpl(
    private val context: Context,
    private val permissionGate: CameraPermissionGate,
    private val audioPermissionGate: AudioPermissionGate,
    private val aimTexture: AimTexture,
    private val setKeepScreenOn: (Boolean) -> Unit,
) : CameraApi {
    private val sensors = MotionSensors(context)
    private val frameStream = FrameStream()
    private val logStream = LogStream()
    private val clapListener = ClapListener(
        log = { level, message -> logStream.emit(level, message) },
    )
    private val capabilityScan = CapabilityScan(context)
    private val capture = CameraCaptureSession(
        context = context,
        aimTexture = aimTexture,
        sensors = sensors,
        frameStream = frameStream,
        log = { level, message -> logStream.emit(level, message) },
    )

    init {
        frameStream.onDrop = { capture.requestKeyFrame() }
    }

    override suspend fun scan(): String {
        permissionGate.ensureGranted()
        return withContext(Dispatchers.IO) {
            capabilityScan.scan(hasCameraPermission = permissionGate.isGranted())
        }
    }

    override suspend fun listLenses(): List<LensInfo> {
        permissionGate.ensureGranted()
        return withContext(Dispatchers.IO) {
            capabilityScan.listLenses(hasCameraPermission = permissionGate.isGranted())
        }
    }

    override suspend fun configure(config: CameraConfig): String {
        permissionGate.ensureGranted()
        val lens = withContext(Dispatchers.IO) {
            capabilityScan.findLens(config.lens, hasCameraPermission = permissionGate.isGranted())
        }
        return capture.configure(config, lens)
    }

    override suspend fun set(controls: CameraControls): String =
        capture.applyControls(controls)

    override suspend fun start() {
        permissionGate.ensureGranted()
        setKeepScreenOn(true)
        try {
            capture.start()
        } catch (e: Throwable) {
            setKeepScreenOn(false)
            throw e
        }
    }

    override suspend fun stop() {
        try {
            capture.stop()
        } finally {
            setKeepScreenOn(false)
        }
    }

    override suspend fun startRecording(autoLock: Boolean) {
        capture.startRecording(autoLock)
    }

    override suspend fun stopRecording() {
        capture.stopRecording()
    }

    override suspend fun setStreamingPaused(paused: Boolean) {
        capture.setStreamingPaused(paused)
    }

    override suspend fun setCalibrationGyro(enabled: Boolean) {
        sensors.setCalibrationGyro(enabled)
    }

    override suspend fun excludeFromBackup(path: String) {
        // Android stores takes under Context.noBackupFilesDir, which the OS already excludes from backup.
    }

    override fun requestKeyFrame() {
        capture.requestKeyFrame()
    }

    override fun hostTimeNs(): Long = SystemClock.elapsedRealtimeNanos()

    override fun aimTextureId(): Long? = aimTexture.textureId.takeIf { it >= 0L }

    override suspend fun deviceStatus(): DeviceStatus = withContext(Dispatchers.IO) {
        DeviceTelemetry.readDeviceStatus(context)
    }

    override fun expiresDays(): Long? = null

    override fun frames(): Flow<EncodedFrame> = frameStream.open()

    override fun calibrationGyro(): Flow<CalibrationGyroBatch> = sensors.openCalibrationStream()

    override fun logs(): Flow<String> = logStream.open()

    override suspend fun startClapListener() {
        audioPermissionGate.ensureGranted()
        withContext(Dispatchers.IO) {
            clapListener.start()
        }
    }

    override suspend fun stopClapListener() {
        withContext(Dispatchers.IO) {
            clapListener.stop()
        }
    }

    override fun clapEvents(): Flow<ClapDetectorEvent> = clapListener.open()

    /** Notifies the capture session of Activity resume for API 28 recovery. */
    fun onHostResume() {
        capture.onHostResume()
    }

    /** Releases native camera resources, calibration IMU thread, and screen-on lock on engine teardown. */
    fun dispose() {
        setKeepScreenOn(false)
        clapListener.stop()
        sensors.setCalibrationGyro(false)
        capture.release()
    }
}
