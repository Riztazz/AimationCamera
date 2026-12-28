package games.reika.aimation.aimation_camera.camera

import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession as AndroidCaptureSession
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import games.reika.aimation.aimation_camera.CameraConfig
import games.reika.aimation.aimation_camera.CameraControls
import games.reika.aimation.aimation_camera.FlutterError
import games.reika.aimation.aimation_camera.camera.scan.ResolvedLens
import games.reika.aimation.aimation_camera.camera.sensors.MotionSensors
import games.reika.aimation.aimation_camera.camera.stream.FrameStream
import kotlinx.coroutines.CompletableDeferred

/**
 * Serial Camera2 session owner running on `aimation-camera` HandlerThread:
 * orchestrates device lifecycle, VideoEncoder, AimTexture surface rebuilds,
 * optional DEPTH16 ImageReader, and live control commands.
 */
class CameraCaptureSession(
    context: Context,
    private val aimTexture: AimTexture,
    private val sensors: MotionSensors,
    private val frameStream: FrameStream,
    private val log: (level: String, message: String) -> Unit,
) {
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private val thread = HandlerThread("aimation-camera").apply { start() }
    private val handler = Handler(thread.looper)
    private val opener = CameraDeviceOpener(cameraManager, handler, log)
    private val pipeline = SessionPipeline(handler, sensors, frameStream, log)
    private val encoder = VideoEncoder(
        log = log,
        onEncodedFrame = pipeline::onEncodedOutput,
        onBaselineFallbackNeeded = { handler.post { reopenBaselineSession() } },
        onError = { err -> frameStream.fail(err) },
    )

    private var device: CameraDevice? = null
    private var openCameraId: String? = null
    private var session: AndroidCaptureSession? = null
    private var depthReader: ImageReader? = null
    private var activeLens: ResolvedLens? = null
    private var previewSize: Pair<Int, Int>? = null
    private var depthSrcSize: Pair<Int, Int>? = null

    init {
        aimTexture.onSurfaceCleanup = { handler.post { closeSessionAndDepth() } }
        aimTexture.onSurfaceAvailable = { handler.post { onPreviewAvailable() } }
    }

    /** Configures lens, resolution, encoder, optional depth, and capture session. */
    suspend fun configure(config: CameraConfig, lens: ResolvedLens?): String = runOnCamera { done ->
        configureOnThread(config, lens, done)
    }

    /** Applies live controls and waits until TotalCaptureResult settles or times out. */
    suspend fun applyControls(asked: CameraControls): String = runOnCamera { done ->
        pipeline.finishPendingSettings()
        if (activeLens == null) {
            done(pipeline.buildSettingsJson(listOf(Refusal("camera", "set", "AImation sets controls only after configuring the camera."))))
            return@runOnCamera
        }
        val res = ControlApply.apply(asked, pipeline.caps, pipeline.controls, pipeline.lastLive?.exposureNs, pipeline.lastLive?.iso)
        if (pipeline.streamingActive && !pipeline.streamingPaused && session != null) {
            submitRepeating(res.afTrigger)
            pipeline.deliverSettings(res.refused, asked, done)
        } else {
            done(pipeline.buildSettingsJson(res.refused))
        }
    }

    /** Starts capture, IMU sampling, and repeating requests. */
    suspend fun start() = runUnitOnCamera { done, fail ->
        pipeline.streamingActive = true; pipeline.streamingPaused = false; pipeline.isRecording = false
        pipeline.resetPerSession(); sensors.start()
        if (activeLens == null) { done(); return@runUnitOnCamera }
        if (encoder.inputSurface == null) encoder.reopenIfClosed(handler)
        ensureSessionReady(
            onReady = { submitRepeating(AfTriggerAction.NONE); encoder.requestKeyFrame(); done() },
            onError = fail,
        )
    }

    /** Stops capture, encoder, depth reader, and IMU sensors while keeping config. */
    suspend fun stop() = runUnitOnCamera { done, _ ->
        pipeline.finishPendingSettings()
        pipeline.streamingActive = false; pipeline.streamingPaused = false; pipeline.isRecording = false
        pipeline.autoLock.reset()
        closeSessionAndDepth(); closeDevice(); encoder.stop(); sensors.stop()
        pipeline.resetPerSession()
        done()
    }

    /** Marks recording start, optionally engages AF/AWB auto-lock, and requests IDR. */
    suspend fun startRecording(shouldAutoLock: Boolean) = runUnitOnCamera { done, _ ->
        pipeline.isRecording = true; pipeline.autoLock.reset()
        val trigger = if (shouldAutoLock) pipeline.autoLock.engage(pipeline.controls, pipeline.caps) else AfTriggerAction.NONE
        if (pipeline.streamingActive && !pipeline.streamingPaused && session != null) submitRepeating(trigger)
        encoder.requestKeyFrame(); done()
    }

    /** Marks recording stop and releases recording-scoped AF/AWB auto-lock. */
    suspend fun stopRecording() = runUnitOnCamera { done, _ ->
        pipeline.isRecording = false
        val trigger = pipeline.autoLock.release(pipeline.controls)
        if (pipeline.streamingActive && !pipeline.streamingPaused && session != null) submitRepeating(trigger)
        done()
    }

    /** Pauses or resumes live encoding for exclusive offline upload mode. */
    suspend fun setStreamingPaused(paused: Boolean) = runUnitOnCamera { done, fail ->
        if (paused == pipeline.streamingPaused) { done(); return@runUnitOnCamera }
        if (paused) {
            pipeline.streamingPaused = true; pipeline.finishPendingSettings()
            closeSessionAndDepth(); encoder.stop(); done(); return@runUnitOnCamera
        }
        pipeline.streamingPaused = false
        if (!pipeline.streamingActive || activeLens == null) { done(); return@runUnitOnCamera }
        encoder.reopenIfClosed(handler)
        ensureSessionReady(
            onReady = { submitRepeating(AfTriggerAction.NONE); encoder.requestKeyFrame(); done() },
            onError = fail,
        )
    }

    /** Requests an immediate H.264 IDR keyframe from any thread. */
    fun requestKeyFrame() = encoder.requestKeyFrame()

    /** Releases the HandlerThread and all hardware resources on activity teardown. */
    fun release() {
        aimTexture.onSurfaceCleanup = null; aimTexture.onSurfaceAvailable = null
        handler.post {
            pipeline.finishPendingSettings(); opener.cancelPendingOpen()
            closeSessionAndDepth(); closeDevice(); encoder.stop(); sensors.stop()
        }
        thread.quitSafely()
    }

    private fun configureOnThread(config: CameraConfig, lens: ResolvedLens?, onDone: (String) -> Unit) {
        pipeline.finishPendingSettings()
        val (plan, earlyRefused) = SessionRequests.resolveConfigurePlan(cameraManager, config, lens)
        if (plan == null) { onDone(pipeline.buildSettingsJson(earlyRefused)); return }

        activeLens = plan.lens; previewSize = plan.previewSize; depthSrcSize = plan.depthSrcSize
        aimTexture.setSize(plan.previewSize.first, plan.previewSize.second)
        pipeline.subPhysicalId = plan.lens.physicalId; pipeline.caps = plan.caps
        pipeline.geometry = plan.geometry; pipeline.isRealtimeClock = plan.isRealtimeClock; pipeline.stream = plan.stream
        val ctrlRes = ControlApply.apply(pipeline.controls.asControls(), plan.caps, pipeline.controls, pipeline.lastLive?.exposureNs, pipeline.lastLive?.iso)
        plan.refused.addAll(ctrlRes.refused)

        closeSessionAndDepth()
        if (openCameraId != plan.lens.cameraId) closeDevice()
        val s = plan.stream
        encoder.configure(EncoderConfig(s.width, s.height, s.fps, s.mbps, s.keyIntervalS), handler)
        pipeline.resetPerSession()
        ensureSessionReady(
            onReady = {
                if (pipeline.streamingActive && !pipeline.streamingPaused) {
                    submitRepeating(ctrlRes.afTrigger); pipeline.deliverSettings(plan.refused, null, onDone)
                } else onDone(pipeline.buildSettingsJson(plan.refused))
            },
            onError = { err ->
                plan.refused.add(Refusal("camera", plan.lens.id, err.message ?: err.code))
                onDone(pipeline.buildSettingsJson(plan.refused))
            },
        )
    }

    private fun ensureSessionReady(onReady: () -> Unit, onError: (FlutterError) -> Unit) {
        val lens = activeLens ?: return onError(FlutterError("camera.configure", "No lens configured.", null))
        val curDevice = device
        if (curDevice != null && openCameraId == lens.cameraId) {
            if (session != null) onReady() else buildCaptureSession(curDevice, lens, onReady, onError); return
        }
        closeSessionAndDepth(); closeDevice()
        opener.openDevice(
            cameraId = lens.cameraId,
            onOpened = { opened -> device = opened; openCameraId = lens.cameraId; buildCaptureSession(opened, lens, onReady, onError) },
            onDisconnected = { closeSessionAndDepth(); closeDevice() },
            onError = onError,
        )
    }

    private fun buildCaptureSession(cam: CameraDevice, lens: ResolvedLens, onReady: () -> Unit, onError: (FlutterError) -> Unit) {
        closeSessionAndDepth()
        val encSurf = encoder.inputSurface ?: encoder.reopenIfClosed(handler)
            ?: return onError(FlutterError("camera.encoder.create", "Encoder input surface unavailable.", null))
        previewSize?.let { (pw, ph) -> aimTexture.setSize(pw, ph) }
        val surfaces = ArrayList<Surface>(3).apply { add(encSurf); aimTexture.surface?.let(::add) }
        if (pipeline.stream.depthEnabled) {
            depthSrcSize?.let { (dw, dh) ->
                depthReader = ImageReader.newInstance(dw, dh, ImageFormat.DEPTH16, 4).also { r ->
                    r.setOnImageAvailableListener(pipeline::onDepthImageAvailable, handler); surfaces.add(r.surface)
                }
            }
        }
        opener.createSession(cam, surfaces, lens.physicalId, { session = it; onReady() }, onError)
    }

    private fun submitRepeating(afTrigger: AfTriggerAction) =
        pipeline.applyRepeating(device, session, encoder.inputSurface, aimTexture.surface, depthReader?.surface, afTrigger)

    private fun onPreviewAvailable() {
        if (pipeline.streamingPaused || activeLens == null) return
        ensureSessionReady(
            onReady = { if (pipeline.streamingActive && !pipeline.streamingPaused) { submitRepeating(AfTriggerAction.NONE); encoder.requestKeyFrame() } },
            onError = { err -> log("warn", "camera: preview restore failed: ${err.message}") },
        )
    }

    private fun reopenBaselineSession() {
        if (!pipeline.streamingActive || pipeline.streamingPaused || activeLens == null) return
        closeSessionAndDepth()
        try { encoder.reopenIfClosed(handler, forceBaseline = true) } catch (e: Exception) {
            frameStream.fail(e as? FlutterError ?: FlutterError("camera.encoder.create", e.message, null)); return
        }
        ensureSessionReady(
            onReady = { submitRepeating(AfTriggerAction.NONE); encoder.requestKeyFrame() },
            onError = { err -> frameStream.fail(err) },
        )
    }

    private fun closeSessionAndDepth() {
        session?.let { s -> session = null; try { s.stopRepeating() } catch (_: Exception) {}; try { s.close() } catch (_: Exception) {} }
        depthReader?.let { r -> depthReader = null; try { r.close() } catch (_: Exception) {} }
    }

    private fun closeDevice() {
        device?.let { d -> device = null; openCameraId = null; try { d.close() } catch (_: Exception) {} }
    }

    private suspend fun <T> runOnCamera(block: ((T) -> Unit) -> Unit): T {
        val deferred = CompletableDeferred<T>()
        handler.post { try { block { deferred.complete(it) } } catch (e: Throwable) { deferred.completeExceptionally(e) } }
        return deferred.await()
    }

    private suspend fun runUnitOnCamera(block: (() -> Unit, (Throwable) -> Unit) -> Unit) {
        val deferred = CompletableDeferred<Unit>()
        handler.post { try { block({ deferred.complete(Unit) }, { deferred.completeExceptionally(it) }) } catch (e: Throwable) { deferred.completeExceptionally(e) } }
        deferred.await()
    }
}
