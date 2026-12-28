package games.reika.aimation.aimation_camera.camera

import android.hardware.camera2.CameraCaptureSession as AndroidCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureFailure
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.media.ImageReader
import android.os.Handler
import android.os.SystemClock
import android.view.Surface
import games.reika.aimation.aimation_camera.CameraControls
import games.reika.aimation.aimation_camera.camera.codec.DepthEncoder
import games.reika.aimation.aimation_camera.camera.codec.FrameJoiner
import games.reika.aimation.aimation_camera.camera.codec.ParsedFrame
import games.reika.aimation.aimation_camera.camera.math.ClockAligner
import games.reika.aimation.aimation_camera.camera.math.ScaledIntrinsics
import games.reika.aimation.aimation_camera.camera.sensors.MotionSensors
import games.reika.aimation.aimation_camera.camera.stream.EncodedPacket
import games.reika.aimation.aimation_camera.camera.stream.FrameMetaData
import games.reika.aimation.aimation_camera.camera.stream.FrameStream

/**
 * Per-frame capture pipeline running on `aimation-camera`: joins Camera2
 * CaptureCallback metadata with MediaCodec outputs, encodes DEPTH16 frames,
 * manages SettingsWaiter, and submits repeating RGB/depth requests.
 */
internal class SessionPipeline(
    private val handler: Handler,
    private val sensors: MotionSensors,
    private val frameStream: FrameStream,
    private val log: (level: String, message: String) -> Unit,
) {
    private val frameJoiner = FrameJoiner<FrameMetaData, ParsedFrame>()
    private val clockAligner = ClockAligner()

    var subPhysicalId: String? = null
    var caps: CameraControlCaps = CameraControlCaps()
    var geometry: SensorGeometry? = null
    var isRealtimeClock: Boolean = false
    var stream: ActiveStream = ActiveStream()
    val controls: ControlState = ControlState()
    val autoLock: RecordingAutoLock = RecordingAutoLock()
    var lastLive: LiveFrameState? = null
    var streamingActive: Boolean = false
    var streamingPaused: Boolean = false
    var isRecording: Boolean = false

    private var lastBootToMonoNs: Long? = null
    private var lastRgbK: ScaledIntrinsics? = null
    private var lastLockFlags: Long = 0L
    private var pendingSettings: SettingsWaiter? = null

    fun resetPerSession() {
        frameJoiner.reset()
        clockAligner.reset()
        lastBootToMonoNs = null
        lastRgbK = null
    }

    fun buildSettingsJson(refused: List<Refusal>): String =
        SettingsReport.buildJson(stream, controls, lastLive, refused)

    fun deliverSettings(refused: List<Refusal>, asked: CameraControls?, onDone: (String) -> Unit) {
        val waiter = SettingsWaiter(refused = refused, asked = asked) { kept -> onDone(buildSettingsJson(kept)) }
        val timeout = Runnable {
            if (pendingSettings === waiter) { pendingSettings = null; waiter.finish() }
        }
        waiter.cancelTimeout = { handler.removeCallbacks(timeout) }
        pendingSettings = waiter
        handler.postDelayed(timeout, SettingsWaiter.TIMEOUT_MS)
    }

    fun finishPendingSettings() {
        val cur = pendingSettings ?: return
        pendingSettings = null
        cur.finish()
    }

    fun applyRepeating(
        device: CameraDevice?,
        session: AndroidCaptureSession?,
        encoderSurface: Surface?,
        configuredPreviewSurface: Surface?,
        depthSurface: Surface?,
        afTrigger: AfTriggerAction,
    ) {
        val cam = device ?: return
        val sess = session ?: return
        val encSurf = encoderSurface ?: return

        fun buildReq(includeDepth: Boolean, trigger: Int): CaptureRequest {
            val b = cam.createCaptureRequest(CameraDevice.TEMPLATE_RECORD)
            b.addTarget(encSurf)
            if (configuredPreviewSurface != null && configuredPreviewSurface.isValid) {
                b.addTarget(configuredPreviewSurface)
            }
            if (includeDepth && depthSurface != null && depthSurface.isValid) b.addTarget(depthSurface)
            SessionRequests.applyToRequest(b, controls, caps, stream.fps, trigger)
            return b.build()
        }

        try {
            if (afTrigger == AfTriggerAction.LOCK_START) {
                sess.capture(buildReq(false, CaptureRequest.CONTROL_AF_TRIGGER_START), captureCallback, handler)
            } else if (afTrigger == AfTriggerAction.UNLOCK_CANCEL) {
                sess.capture(buildReq(false, CaptureRequest.CONTROL_AF_TRIGGER_CANCEL), captureCallback, handler)
            }
            val rgbOnly = buildReq(false, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
            if (stream.depthEnabled && depthSurface != null && depthSurface.isValid) {
                val withDepth = buildReq(true, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
                val stride = depthBurstStride(stream.fps, stream.depthFps, isRecording)
                if (stride <= 1) {
                    sess.setRepeatingRequest(withDepth, captureCallback, handler)
                } else {
                    val burst = ArrayList<CaptureRequest>(stride).apply {
                        add(withDepth)
                        repeat(stride - 1) { add(rgbOnly) }
                    }
                    sess.setRepeatingBurst(burst, captureCallback, handler)
                }
            } else {
                sess.setRepeatingRequest(rgbOnly, captureCallback, handler)
            }
        } catch (e: Exception) {
            log("warn", "camera: repeating request failed: ${e.message}")
        }
    }

    fun onEncodedOutput(ptsUs: Long, frame: ParsedFrame) {
        if (!streamingActive || streamingPaused) return
        val bootToMono = if (isRealtimeClock) lastBootToMonoNs else null
        frameJoiner.onEncodedOutput(ptsUs, frame, bootToMonoNs = bootToMono)
        drainJoinedFrames()
    }

    fun onDepthImageAvailable(reader: ImageReader) {
        val image = try { reader.acquireLatestImage() } catch (_: Exception) { null } ?: return
        image.use { img ->
            if (!streamingActive || streamingPaused) return
            val plane = img.planes.firstOrNull() ?: return
            val encoded = DepthEncoder.encodeDepth16(
                buffer = plane.buffer, srcW = img.width, srcH = img.height,
                rowStride = plane.rowStride, pixelStride = plane.pixelStride,
            ) ?: return
            val rawTs = img.timestamp
            val alignedNs = clockAligner.alignIfLatched(rawTs) ?: SystemClock.elapsedRealtimeNanos()
            val rgbIdx = frameJoiner.nearestRgbFrameIndex(rawTs)
            val meta = FrameMetaExtractor.buildDepthMeta(
                nearestRgbFrameIndex = rgbIdx, alignedCaptureNs = alignedNs,
                depthW = encoded.width, depthH = encoded.height,
                rgbW = stream.width, rgbH = stream.height,
                lastRgbK = lastRgbK, lastLockFlags = lastLockFlags,
                zoom = lastLive?.zoom ?: controls.zoom, sensors = sensors, isRecording = isRecording,
            )
            frameStream.sendDepth(EncodedPacket(4L, meta, encoded.payload))
        }
    }

    private val captureCallback = object : AndroidCaptureSession.CaptureCallback() {
        override fun onCaptureStarted(
            session: AndroidCaptureSession,
            request: CaptureRequest,
            timestamp: Long,
            frameNumber: Long,
        ) {
            if (!streamingActive || streamingPaused) return
            val bootBefore = SystemClock.elapsedRealtimeNanos()
            val mono = System.nanoTime()
            val bootAfter = SystemClock.elapsedRealtimeNanos()
            lastBootToMonoNs = (bootBefore + ((bootAfter - bootBefore) / 2L)) - mono
            val alignedNs = clockAligner.align(timestamp, isRealtimeClock, bootBefore, mono, bootAfter)
            frameJoiner.onCaptureStarted(frameNumber, timestamp, alignedNs)
        }

        override fun onCaptureCompleted(
            session: AndroidCaptureSession,
            request: CaptureRequest,
            result: TotalCaptureResult,
        ) {
            val geom = geometry ?: return
            val rawTs = result.get(CaptureResult.SENSOR_TIMESTAMP) ?: 0L
            val alignedNs = clockAligner.alignIfLatched(rawTs) ?: SystemClock.elapsedRealtimeNanos()
            val (meta, scaledK, live) = FrameMetaExtractor.extractRgb(
                result = result, subPhysicalId = subPhysicalId,
                geometry = geom, caps = caps, state = controls, sensors = sensors,
                outW = stream.width, outH = stream.height, alignedCaptureNs = alignedNs,
                isRecording = isRecording,
            )
            lastLive = live
            lastLockFlags = meta.flags and 0x0EL
            if (scaledK != null) lastRgbK = scaledK
            val waiter = pendingSettings
            if (waiter != null && waiter.onFrame(live, controls)) {
                pendingSettings = null
                waiter.finish()
            }
            if (streamingActive && !streamingPaused) {
                frameJoiner.onCaptureCompleted(result.frameNumber, meta)
                drainJoinedFrames()
            }
        }

        override fun onCaptureFailed(
            session: AndroidCaptureSession,
            request: CaptureRequest,
            failure: CaptureFailure,
        ) {
            if (!streamingActive || streamingPaused) return
            frameJoiner.onCaptureFailed(failure.frameNumber)
            drainJoinedFrames()
        }
    }

    private fun drainJoinedFrames() {
        val ready = frameJoiner.drain { frameIndex, _, alignedNs ->
            FrameMetaData(
                frameIndex = frameIndex, captureTimeNs = alignedNs,
                zoom = controls.zoom, width = stream.width.toLong(), height = stream.height.toLong(),
                flags = (if (isRecording) 0x01L else 0L) or lastLockFlags,
            )
        }
        for (joined in ready) {
            val meta = joined.meta.copy(frameIndex = joined.frameIndex, captureTimeNs = joined.alignedCaptureNs)
            if (joined.encoded.isKey) {
                val sps = joined.encoded.parameterSetsIfKey?.let { EncodedPacket(0L, meta, it) }
                frameStream.sendKeyPair(sps, EncodedPacket(1L, meta, joined.encoded.payloadBytes))
            } else {
                frameStream.send(EncodedPacket(2L, meta, joined.encoded.payloadBytes))
            }
        }
    }

    companion object {
        /** Computes the repeating burst stride so lower-rate DEPTH16 never throttles RGB fps. */
        internal fun depthBurstStride(rgbFps: Int, depthFps: Int, isRecording: Boolean): Int {
            val safeRgb = rgbFps.coerceAtLeast(1)
            val safeDepth = depthFps.coerceAtLeast(1)
            val targetDepthFps = if (isRecording) safeDepth else minOf(15, safeDepth)
            val stride = ((safeRgb + targetDepthFps - 1) / targetDepthFps).coerceAtLeast(1)
            return if (isRecording) stride else maxOf(2, stride)
        }
    }
}
