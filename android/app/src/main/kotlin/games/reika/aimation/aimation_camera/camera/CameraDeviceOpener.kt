package games.reika.aimation.aimation_camera.camera

import android.annotation.SuppressLint
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.params.OutputConfiguration
import android.hardware.camera2.params.SessionConfiguration
import android.os.Build
import android.os.Handler
import android.os.SystemClock
import android.view.Surface
import games.reika.aimation.aimation_camera.FlutterError
import java.util.concurrent.Executor

/**
 * Opens Camera2 devices with a bounded CameraX-to-Camera2 handoff retry on
 * ERROR_CAMERA_IN_USE (up to 500 ms via AvailabilityCallback) and builds API 28+
 * SessionConfigurations with optional physical camera pinning and API 33+ sensor
 * timestamp base preservation.
 */
class CameraDeviceOpener(
    private val cameraManager: CameraManager,
    private val handler: Handler,
    private val log: (level: String, message: String) -> Unit,
) {
    private val executor = Executor { r -> handler.post(r) }
    private var openGen: Int = 0
    private var activeAvailability: CameraManager.AvailabilityCallback? = null
    private var activeTimeout: Runnable? = null
    private var pendingOnError: ((FlutterError) -> Unit)? = null

    /** True while an asynchronous openCamera or availability handoff is in flight. */
    val hasPendingOpen: Boolean
        get() = pendingOnError != null

    /** Cancels any in-flight camera open or availability wait and fails its waiter. */
    fun cancelPendingOpen(reason: String = "Camera open cancelled.") {
        openGen += 1
        clearRetryHooks()
        val pending = pendingOnError
        pendingOnError = null
        pending?.invoke(cameraError("camera.cancelled", reason))
    }

    /**
     * Opens [cameraId] on [handler], retrying on CAMERA_IN_USE up to [retryBudgetMs]
     * using [CameraManager.AvailabilityCallback].
     */
    fun openDevice(
        cameraId: String,
        onOpened: (CameraDevice) -> Unit,
        onDisconnected: (CameraDevice) -> Unit,
        onError: (FlutterError) -> Unit,
        retryBudgetMs: Long = HANDOFF_RETRY_MS,
    ) {
        cancelPendingOpen("Superseded by a newer camera open.")
        val gen = openGen
        pendingOnError = onError
        val deadlineMs = SystemClock.elapsedRealtime() + retryBudgetMs
        attemptOpen(gen, cameraId, deadlineMs, onOpened, onDisconnected, onError)
    }

    /**
     * Creates an API 28+ [CameraCaptureSession] for [surfaces], pinning every
     * [OutputConfiguration] to [subPhysicalId] when opening a hidden physical sensor
     * and preserving sensor timestamps on API 33+.
     */
    fun createSession(
        device: CameraDevice,
        surfaces: List<Surface>,
        subPhysicalId: String?,
        isStillValid: () -> Boolean,
        onConfigured: (CameraCaptureSession) -> Unit,
        onFailed: (FlutterError) -> Unit,
    ) {
        if (surfaces.isEmpty()) {
            onFailed(cameraError("camera.configure", "No valid output surfaces are available."))
            return
        }
        val outputs = surfaces.map { surface ->
            OutputConfiguration(surface).also { cfg ->
                if (subPhysicalId != null) {
                    cfg.setPhysicalCameraId(subPhysicalId)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    cfg.setTimestampBase(OutputConfiguration.TIMESTAMP_BASE_SENSOR)
                }
            }
        }
        val callback = object : CameraCaptureSession.StateCallback() {
            override fun onConfigured(session: CameraCaptureSession) {
                if (!isStillValid()) {
                    try { session.close() } catch (_: Exception) {}
                    onFailed(cameraError("camera.cancelled", "Capture session superseded before ready."))
                    return
                }
                onConfigured(session)
            }

            override fun onConfigureFailed(session: CameraCaptureSession) {
                onFailed(cameraError("camera.configure", "Camera2 rejected the capture session configuration."))
            }
        }
        try {
            val sessionConfig = SessionConfiguration(
                SessionConfiguration.SESSION_REGULAR,
                outputs,
                executor,
                callback,
            )
            device.createCaptureSession(sessionConfig)
        } catch (e: Exception) {
            onFailed(cameraError("camera.configure", "Failed to create capture session: ${e.message}"))
        }
    }

    @SuppressLint("MissingPermission")
    private fun attemptOpen(
        gen: Int,
        cameraId: String,
        deadlineMs: Long,
        onOpened: (CameraDevice) -> Unit,
        onDisconnected: (CameraDevice) -> Unit,
        onError: (FlutterError) -> Unit,
    ) {
        if (gen != openGen) return
        var settled = false
        val stateCb = object : CameraDevice.StateCallback() {
            override fun onOpened(camera: CameraDevice) {
                if (gen != openGen) {
                    try { camera.close() } catch (_: Exception) {}
                    return
                }
                settled = true
                clearRetryHooks()
                pendingOnError = null
                onOpened(camera)
            }

            override fun onDisconnected(camera: CameraDevice) {
                try { camera.close() } catch (_: Exception) {}
                if (gen != openGen) return
                if (!settled) {
                    settled = true
                    failPending(gen, cameraError("camera.start", "Camera $cameraId disconnected during open."))
                } else {
                    onDisconnected(camera)
                }
            }

            override fun onError(camera: CameraDevice, error: Int) {
                try { camera.close() } catch (_: Exception) {}
                if (gen != openGen) return
                if (!settled) {
                    settled = true
                    if (error == ERROR_CAMERA_IN_USE && SystemClock.elapsedRealtime() < deadlineMs) {
                        scheduleRetry(gen, cameraId, deadlineMs, onOpened, onDisconnected, onError)
                    } else {
                        failPending(gen, cameraError("camera.start", "Camera $cameraId open failed with error $error."))
                    }
                } else {
                    log("warn", "camera: device $cameraId runtime error $error")
                    onDisconnected(camera)
                }
            }
        }
        try {
            cameraManager.openCamera(cameraId, stateCb, handler)
        } catch (e: CameraAccessException) {
            if (e.reason == CameraAccessException.CAMERA_IN_USE && SystemClock.elapsedRealtime() < deadlineMs) {
                scheduleRetry(gen, cameraId, deadlineMs, onOpened, onDisconnected, onError)
            } else {
                failPending(gen, cameraError("camera.start", "Camera $cameraId access error: ${e.message}"))
            }
        } catch (e: SecurityException) {
            failPending(gen, FlutterError("camera.permission", "Camera permission denied: ${e.message}", "Grant camera permission and retry."))
        } catch (e: Exception) {
            failPending(gen, cameraError("camera.start", "Camera $cameraId open failed: ${e.message}"))
        }
    }

    private fun scheduleRetry(
        gen: Int,
        cameraId: String,
        deadlineMs: Long,
        onOpened: (CameraDevice) -> Unit,
        onDisconnected: (CameraDevice) -> Unit,
        onError: (FlutterError) -> Unit,
    ) {
        if (gen != openGen) return
        clearRetryHooks()
        log("info", "camera: $cameraId in use (CameraX handoff); waiting for availability")
        var retried = false
        val availCb = object : CameraManager.AvailabilityCallback() {
            override fun onCameraAvailable(id: String) {
                if (id != cameraId || retried || gen != openGen) return
                retried = true
                clearRetryHooks()
                attemptOpen(gen, cameraId, deadlineMs, onOpened, onDisconnected, onError)
            }
        }
        activeAvailability = availCb
        cameraManager.registerAvailabilityCallback(availCb, handler)

        val remainingMs = (deadlineMs - SystemClock.elapsedRealtime()).coerceAtLeast(1L)
        val timeout = Runnable {
            if (retried || gen != openGen) return@Runnable
            retried = true
            clearRetryHooks()
            if (SystemClock.elapsedRealtime() < deadlineMs) {
                attemptOpen(gen, cameraId, deadlineMs, onOpened, onDisconnected, onError)
            } else {
                failPending(gen, cameraError("camera.start", "Camera $cameraId remained in use past ${HANDOFF_RETRY_MS}ms."))
            }
        }
        activeTimeout = timeout
        handler.postDelayed(timeout, minOf(remainingMs, POLL_RETRY_MS))
    }

    private fun failPending(gen: Int, error: FlutterError) {
        if (gen != openGen) return
        clearRetryHooks()
        val cb = pendingOnError
        pendingOnError = null
        cb?.invoke(error)
    }

    private fun clearRetryHooks() {
        activeTimeout?.let { handler.removeCallbacks(it) }
        activeTimeout = null
        activeAvailability?.let { cb ->
            try { cameraManager.unregisterAvailabilityCallback(cb) } catch (_: Exception) {}
        }
        activeAvailability = null
    }

    companion object {
        const val HANDOFF_RETRY_MS: Long = 500L
        private const val POLL_RETRY_MS: Long = 120L

        private fun cameraError(code: String, message: String): FlutterError = FlutterError(
            code = code,
            message = message,
            details = "Ensure no other app holds the camera and retry.",
        )
    }
}
