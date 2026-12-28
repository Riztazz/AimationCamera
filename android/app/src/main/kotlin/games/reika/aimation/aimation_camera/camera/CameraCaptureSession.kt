package games.reika.aimation.aimation_camera.camera

import android.content.Context
import android.hardware.camera2.CameraManager
import android.os.Handler
import android.os.HandlerThread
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
    private val pipeline = SessionPipeline(handler, sensors, frameStream, log)
    private val encoder = VideoEncoder(
        log = log,
        onEncodedFrame = pipeline::onEncodedOutput,
        onBaselineFallbackNeeded = { handler.post { reopenBaselineSession() } },
        onError = { err -> frameStream.fail(err) },
    )
    private val res = SessionResources(cameraManager, handler, aimTexture, pipeline, encoder, log)

    init {
        aimTexture.onSurfaceCleanup = { handler.post { if (!res.hasPendingCreate) res.closeSessionAndDepth() } }
        aimTexture.onSurfaceAvailable = { handler.post { onPreviewAvailable() } }
    }

    /** Configures lens, resolution, encoder, optional depth, and capture session. */
    suspend fun configure(config: CameraConfig, lens: ResolvedLens?): String = runOnCamera { done ->
        configureOnThread(config, lens, done)
    }

    /** Applies live controls and waits until TotalCaptureResult settles or times out. */
    suspend fun applyControls(asked: CameraControls): String = runOnCamera { done ->
        pipeline.finishPendingSettings()
        if (res.activeLens == null) {
            done(pipeline.buildSettingsJson(listOf(Refusal("camera", "set", "AImation sets controls only after configuring the camera."))))
            return@runOnCamera
        }
        val applied = ControlApply.apply(asked, pipeline.caps, pipeline.controls, pipeline.lastLive?.exposureNs, pipeline.lastLive?.iso)
        if (pipeline.streamingActive && !pipeline.streamingPaused && res.session != null) {
            submitRepeating(applied.afTrigger)
            pipeline.deliverSettings(applied.refused, asked, done)
        } else {
            done(pipeline.buildSettingsJson(applied.refused))
        }
    }

    /** Starts capture, IMU sampling, and repeating requests. */
    suspend fun start() = runUnitOnCamera { done, fail ->
        res.cancelInFlight("Superseded by start.")
        pipeline.streamingActive = true; pipeline.streamingPaused = false; pipeline.isRecording = false
        pipeline.resetPerSession(); sensors.start()
        if (res.activeLens == null) { done(); return@runUnitOnCamera }
        if (encoder.inputSurface == null) encoder.reopenIfClosed(handler)
        res.ensureSessionReady(
            onReady = { submitRepeating(initialAfTrigger()); encoder.requestKeyFrame(); done() },
            onError = fail,
            onLatePreviewSurface = ::onPreviewAvailable,
        )
    }

    /** Stops capture, encoder, depth reader, and IMU sensors while keeping config. */
    suspend fun stop() = runUnitOnCamera { done, _ ->
        res.cancelInFlight("Camera stopped.")
        pipeline.finishPendingSettings()
        pipeline.streamingActive = false; pipeline.streamingPaused = false; pipeline.isRecording = false
        pipeline.autoLock.reset()
        res.closeSessionAndDepth(); res.closeDevice(); encoder.stop(); sensors.stop()
        pipeline.resetPerSession()
        done()
    }

    /** Marks recording start, optionally engages AF/AWB auto-lock, and requests IDR. */
    suspend fun startRecording(shouldAutoLock: Boolean) = runUnitOnCamera { done, _ ->
        pipeline.isRecording = true; pipeline.autoLock.reset()
        val trigger = if (shouldAutoLock) pipeline.autoLock.engage(pipeline.controls, pipeline.caps) else AfTriggerAction.NONE
        if (pipeline.streamingActive && !pipeline.streamingPaused && res.session != null) submitRepeating(trigger)
        encoder.requestKeyFrame(); done()
    }

    /** Marks recording stop and releases recording-scoped AF/AWB auto-lock. */
    suspend fun stopRecording() = runUnitOnCamera { done, _ ->
        pipeline.isRecording = false
        val trigger = pipeline.autoLock.release(pipeline.controls)
        if (pipeline.streamingActive && !pipeline.streamingPaused && res.session != null) submitRepeating(trigger)
        done()
    }

    /** Pauses or resumes live encoding for exclusive offline upload mode. */
    suspend fun setStreamingPaused(paused: Boolean) = runUnitOnCamera { done, fail ->
        if (paused == pipeline.streamingPaused) { done(); return@runUnitOnCamera }
        if (paused) {
            res.cancelInFlight("Streaming paused.")
            pipeline.streamingPaused = true; pipeline.finishPendingSettings()
            res.closeSessionAndDepth(); encoder.stop(); done(); return@runUnitOnCamera
        }
        pipeline.streamingPaused = false
        if (!pipeline.streamingActive || res.activeLens == null) { done(); return@runUnitOnCamera }
        encoder.reopenIfClosed(handler)
        res.ensureSessionReady(
            onReady = { submitRepeating(initialAfTrigger()); encoder.requestKeyFrame(); done() },
            onError = fail,
            onLatePreviewSurface = ::onPreviewAvailable,
        )
    }

    /** Recovers active capture on Activity.onResume (especially API 28 surface resume). */
    fun onHostResume() {
        handler.post {
            if (!pipeline.streamingActive || pipeline.streamingPaused || res.activeLens == null) return@post
            if (res.hasPendingOpen || res.hasPendingCreate) return@post
            val previewChanged = aimTexture.surface !== res.configuredPreviewSurface
            if (res.device != null && res.session != null && !previewChanged && encoder.inputSurface != null) return@post
            if (previewChanged) res.closeSessionAndDepth()
            if (encoder.inputSurface == null) {
                try { encoder.reopenIfClosed(handler) } catch (_: Exception) { return@post }
            }
            res.ensureSessionReady(
                onReady = { submitRepeating(initialAfTrigger()); encoder.requestKeyFrame() },
                onError = { err -> log("warn", "camera: resume recovery failed: ${err.message}") },
                onLatePreviewSurface = ::onPreviewAvailable,
            )
        }
    }

    /** Requests an immediate H.264 IDR keyframe from any thread. */
    fun requestKeyFrame() = encoder.requestKeyFrame()

    /** Releases the HandlerThread and all hardware resources on activity teardown. */
    fun release() {
        aimTexture.onSurfaceCleanup = null; aimTexture.onSurfaceAvailable = null
        handler.post {
            res.cancelInFlight("Camera released.")
            pipeline.finishPendingSettings(); res.closeSessionAndDepth(); res.closeDevice()
            encoder.stop(); sensors.stop()
        }
        thread.quitSafely()
    }

    private fun configureOnThread(config: CameraConfig, lens: ResolvedLens?, onDone: (String) -> Unit) {
        res.cancelInFlight("Superseded by configure.")
        pipeline.finishPendingSettings()
        val (plan, earlyRefused) = SessionRequests.resolveConfigurePlan(cameraManager, config, lens)
        if (plan == null) { onDone(pipeline.buildSettingsJson(earlyRefused)); return }

        res.activeLens = plan.lens; res.previewSize = plan.previewSize; res.depthSrcSize = plan.depthSrcSize
        aimTexture.setSize(plan.previewSize.first, plan.previewSize.second)
        pipeline.subPhysicalId = plan.lens.physicalId; pipeline.caps = plan.caps
        pipeline.geometry = plan.geometry; pipeline.isRealtimeClock = plan.isRealtimeClock
        pipeline.stream = plan.stream; pipeline.lastLive = null
        val ctrlRes = ControlApply.apply(pipeline.controls.asControls(), plan.caps, pipeline.controls, syncOnRefusal = true)
        plan.refused.addAll(ctrlRes.refused)

        res.closeSessionAndDepth()
        if (res.openCameraId != plan.lens.cameraId) res.closeDevice()
        val s = plan.stream
        encoder.configure(EncoderConfig(s.width, s.height, s.fps, s.mbps, s.keyIntervalS), handler)
        pipeline.resetPerSession()
        val afTrig = if (ctrlRes.afTrigger != AfTriggerAction.NONE) ctrlRes.afTrigger else initialAfTrigger()
        res.ensureSessionReady(
            onReady = {
                if (pipeline.streamingActive && !pipeline.streamingPaused) {
                    submitRepeating(afTrig); pipeline.deliverSettings(plan.refused, null, onDone)
                } else onDone(pipeline.buildSettingsJson(plan.refused))
            },
            onError = { err ->
                plan.refused.add(Refusal("camera", plan.lens.id, err.message ?: err.code))
                onDone(pipeline.buildSettingsJson(plan.refused))
            },
            onLatePreviewSurface = ::onPreviewAvailable,
        )
    }

    private fun submitRepeating(afTrigger: AfTriggerAction) = pipeline.applyRepeating(
        res.device, res.session, encoder.inputSurface, res.configuredPreviewSurface, res.depthReader?.surface, afTrigger,
    )

    private fun onPreviewAvailable() {
        if (!pipeline.streamingActive || pipeline.streamingPaused || res.activeLens == null) return
        if (res.hasPendingOpen || res.hasPendingCreate) return
        val curSurf = aimTexture.surface
        if (res.session != null && res.configuredPreviewSurface === curSurf && curSurf?.isValid == true) {
            encoder.requestKeyFrame(); return
        }
        res.closeSessionAndDepth()
        res.ensureSessionReady(
            onReady = { submitRepeating(initialAfTrigger()); encoder.requestKeyFrame() },
            onError = { err -> log("warn", "camera: preview restore failed: ${err.message}") },
            onLatePreviewSurface = ::onPreviewAvailable,
        )
    }

    private fun reopenBaselineSession() {
        if (!pipeline.streamingActive || pipeline.streamingPaused || res.activeLens == null) return
        res.closeSessionAndDepth()
        try { encoder.reopenIfClosed(handler, forceBaseline = true) } catch (e: Exception) {
            frameStream.fail(e as? FlutterError ?: FlutterError("camera.encoder.create", e.message, null)); return
        }
        res.ensureSessionReady(
            onReady = { submitRepeating(initialAfTrigger()); encoder.requestKeyFrame() },
            onError = { err -> frameStream.fail(err) },
            onLatePreviewSurface = ::onPreviewAvailable,
        )
    }

    private fun initialAfTrigger(): AfTriggerAction =
        if (pipeline.controls.focusMode == "locked") AfTriggerAction.LOCK_START else AfTriggerAction.NONE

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
