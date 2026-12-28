package games.reika.aimation.aimation_camera.camera

import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession as AndroidCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.ImageReader
import android.os.Handler
import android.view.Surface
import games.reika.aimation.aimation_camera.FlutterError
import games.reika.aimation.aimation_camera.camera.scan.ResolvedLens

/**
 * Owns Camera2 device/session/ImageReader handles and generation-guarded
 * async open/create lifecycle on the `aimation-camera` HandlerThread.
 */
internal class SessionResources(
    cameraManager: CameraManager,
    private val handler: Handler,
    private val aimTexture: AimTexture,
    private val pipeline: SessionPipeline,
    private val encoder: VideoEncoder,
    log: (level: String, message: String) -> Unit,
) {
    private val opener = CameraDeviceOpener(cameraManager, handler, log)

    var device: CameraDevice? = null
        private set
    var openCameraId: String? = null
        private set
    var session: AndroidCaptureSession? = null
        private set
    var configuredPreviewSurface: Surface? = null
        private set
    var depthReader: ImageReader? = null
        private set
    var activeLens: ResolvedLens? = null
    var previewSize: Pair<Int, Int>? = null
    var depthSrcSize: Pair<Int, Int>? = null

    private var sessionGen: Int = 0
    private var pendingCreateFail: ((FlutterError) -> Unit)? = null

    val hasPendingOpen: Boolean
        get() = opener.hasPendingOpen

    val hasPendingCreate: Boolean
        get() = pendingCreateFail != null

    /** Cancels in-flight open/create calls and fails any waiting deferred cleanly. */
    fun cancelInFlight(reason: String) {
        sessionGen += 1
        opener.cancelPendingOpen(reason)
        val pending = pendingCreateFail
        pendingCreateFail = null
        pending?.invoke(FlutterError("camera.cancelled", reason, null))
    }

    /** Ensures CameraDevice and CaptureSession match [activeLens] and current preview surface. */
    fun ensureSessionReady(
        onReady: () -> Unit,
        onError: (FlutterError) -> Unit,
        onLatePreviewSurface: () -> Unit,
    ) {
        val lens = activeLens ?: return onError(FlutterError("camera.configure", "No lens configured.", null))
        val gen = sessionGen
        val curDevice = device
        if (curDevice != null && openCameraId == lens.cameraId) {
            val depthReady = !pipeline.stream.depthEnabled || depthReader != null
            if (session != null && configuredPreviewSurface === aimTexture.surface && depthReady) {
                onReady()
            } else {
                buildCaptureSession(curDevice, lens, gen, onReady, onError, onLatePreviewSurface)
            }
            return
        }
        closeSessionAndDepth()
        closeDevice()
        opener.openDevice(
            cameraId = lens.cameraId,
            onOpened = { opened ->
                if (gen != sessionGen) {
                    try { opened.close() } catch (_: Exception) {}
                    return@openDevice
                }
                device = opened
                openCameraId = lens.cameraId
                buildCaptureSession(opened, lens, gen, onReady, onError, onLatePreviewSurface)
            },
            onDisconnected = {
                closeSessionAndDepth()
                closeDevice()
            },
            onError = onError,
        )
    }

    /** Closes the active CaptureSession and optional DEPTH16 ImageReader. */
    fun closeSessionAndDepth() {
        configuredPreviewSurface = null
        session?.let { s ->
            session = null
            try { s.stopRepeating() } catch (_: Exception) {}
            try { s.close() } catch (_: Exception) {}
        }
        depthReader?.let { r ->
            depthReader = null
            try { r.close() } catch (_: Exception) {}
        }
    }

    /** Closes the open CameraDevice and cancels any pending handoff wait. */
    fun closeDevice() {
        opener.cancelPendingOpen("Camera device closed.")
        device?.let { d ->
            device = null
            openCameraId = null
            try { d.close() } catch (_: Exception) {}
        }
    }

    private fun buildCaptureSession(
        cam: CameraDevice,
        lens: ResolvedLens,
        gen: Int,
        onReady: () -> Unit,
        onError: (FlutterError) -> Unit,
        onLatePreviewSurface: () -> Unit,
    ) {
        closeSessionAndDepth()
        val encSurf = encoder.inputSurface ?: encoder.reopenIfClosed(handler)
            ?: return onError(FlutterError("camera.encoder.create", "Encoder input surface unavailable.", null))
        previewSize?.let { (pw, ph) -> aimTexture.setSize(pw, ph) }
        val prevSurf = aimTexture.surface
        val surfaces = ArrayList<Surface>(3).apply {
            add(encSurf)
            prevSurf?.let(::add)
        }
        if (pipeline.stream.depthEnabled) {
            depthSrcSize?.let { (dw, dh) ->
                depthReader = ImageReader.newInstance(dw, dh, ImageFormat.DEPTH16, 4).also { r ->
                    r.setOnImageAvailableListener(pipeline::onDepthImageAvailable, handler)
                    surfaces.add(r.surface)
                }
            }
        }
        pendingCreateFail = onError
        opener.createSession(
            device = cam,
            surfaces = surfaces,
            subPhysicalId = lens.physicalId,
            isStillValid = { gen == sessionGen },
            onConfigured = { created ->
                if (gen != sessionGen) {
                    try { created.close() } catch (_: Exception) {}
                    return@createSession
                }
                pendingCreateFail = null
                session = created
                configuredPreviewSurface = prevSurf
                onReady()
                if (aimTexture.surface !== prevSurf) {
                    handler.post(onLatePreviewSurface)
                }
            },
            onFailed = { err ->
                if (gen != sessionGen) return@createSession
                pendingCreateFail = null
                onError(err)
            },
        )
    }
}
