package games.reika.aimation.aimation_camera.camera

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.view.Surface
import games.reika.aimation.aimation_camera.FlutterError
import games.reika.aimation.aimation_camera.camera.codec.AnnexBParameterCache
import games.reika.aimation.aimation_camera.camera.codec.ParsedFrame
import java.nio.ByteBuffer

/** Target H.264 stream dimensions, frame rate, bitrate, and keyframe cadence. */
data class EncoderConfig(
    val width: Int,
    val height: Int,
    val fps: Int,
    val mbps: Int,
    val keyIntervalS: Int,
)

/**
 * Zero-copy MediaCodec H.264 surface encoder running asynchronously on the
 * shared camera HandlerThread with strict 0-B-frame enforcement and PTS watchdog.
 */
class VideoEncoder(
    private val log: (level: String, message: String) -> Unit,
    private val onEncodedFrame: (ptsUs: Long, frame: ParsedFrame) -> Unit,
    private val onBaselineFallbackNeeded: () -> Unit,
    private val onError: (FlutterError) -> Unit,
) {
    private val stateLock = Any()
    private val paramCache = AnnexBParameterCache()
    private var codec: MediaCodec? = null
    private var surface: Surface? = null
    private var config: EncoderConfig? = null
    private var executing: Boolean = false
    private var pendingSyncFrame: Boolean = false
    private var generation: Int = 0
    private var lastPtsUs: Long = Long.MIN_VALUE
    private var fallbackTriggered: Boolean = false
    private var forceBaselineMode: Boolean = false

    /** Input surface attached to Camera2 capture sessions, or null when closed. */
    val inputSurface: Surface?
        get() = synchronized(stateLock) { surface }

    /** Configures and starts the encoder for [newConfig] on [handler], returning its input Surface. */
    fun configure(
        newConfig: EncoderConfig,
        handler: Handler,
        forceBaseline: Boolean = false,
    ): Surface {
        stop()
        synchronized(stateLock) {
            config = newConfig
            forceBaselineMode = forceBaseline
            fallbackTriggered = forceBaseline
            lastPtsUs = Long.MIN_VALUE
        }
        return open(newConfig, handler, forceBaseline)
    }

    /** Reopens from the last [EncoderConfig] when stopped, returning its new Surface. */
    fun reopenIfClosed(handler: Handler, forceBaseline: Boolean? = null): Surface? {
        val currentSurface = synchronized(stateLock) { surface }
        if (currentSurface != null && forceBaseline == null) return currentSurface
        val kept = synchronized(stateLock) { config } ?: return null
        val useBaseline = forceBaseline ?: synchronized(stateLock) { forceBaselineMode }
        return configure(kept, handler, forceBaseline = useBaseline)
    }

    /** Requests an immediate IDR keyframe, latching if the codec is not yet Executing. */
    fun requestKeyFrame() {
        val active: MediaCodec? = synchronized(stateLock) {
            if (!executing || codec == null) {
                pendingSyncFrame = true
                null
            } else {
                codec
            }
        }
        if (active != null) {
            try {
                active.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) })
            } catch (_: IllegalStateException) {
                synchronized(stateLock) { pendingSyncFrame = true }
            }
        }
    }

    /** Stops and releases the codec and input Surface while preserving [config]. */
    fun stop() {
        val oldCodec: MediaCodec?
        val oldSurface: Surface?
        synchronized(stateLock) {
            generation += 1
            executing = false
            oldCodec = codec
            oldSurface = surface
            codec = null
            surface = null
            lastPtsUs = Long.MIN_VALUE
        }
        paramCache.reset()
        if (oldCodec != null) {
            try { oldCodec.stop() } catch (_: Exception) {}
            try { oldCodec.release() } catch (_: Exception) {}
        }
        try { oldSurface?.release() } catch (_: Exception) {}
    }

    private fun open(cfg: EncoderConfig, handler: Handler, forceBaseline: Boolean): Surface {
        val info = EncoderProbe.selectAvcEncoder(cfg.width, cfg.height)
            ?: throw encoderError("camera.encoder.create", "No H.264 encoder is available on this device.")
        val caps = info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
        val tryHigh = !forceBaseline && !EncoderProbe.isSoftwareCodec(info) &&
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            EncoderProbe.highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileHigh) != null

        val instance = try {
            configureCodec(info, cfg, caps, useHigh = tryHigh)
        } catch (firstErr: Exception) {
            if (!tryHigh) {
                throw encoderError("camera.encoder.create", "MediaCodec failed to configure H.264: ${firstErr.message}")
            }
            log("warn", "camera: High profile configure failed (${firstErr.message}); falling back to Baseline")
            synchronized(stateLock) { forceBaselineMode = true; fallbackTriggered = true }
            try {
                configureCodec(info, cfg, caps, useHigh = false)
            } catch (secondErr: Exception) {
                throw encoderError("camera.encoder.create", "MediaCodec Baseline configure failed: ${secondErr.message}")
            }
        }

        val gen = synchronized(stateLock) { generation + 1 }
        paramCache.reset()
        instance.setCallback(buildCallback(gen), handler)
        val createdSurface = try {
            instance.createInputSurface()
        } catch (e: Exception) {
            try { instance.release() } catch (_: Exception) {}
            throw encoderError("camera.encoder.create", "MediaCodec createInputSurface failed: ${e.message}")
        }
        try {
            instance.start()
        } catch (e: Exception) {
            try { createdSurface.release() } catch (_: Exception) {}
            try { instance.release() } catch (_: Exception) {}
            throw encoderError("camera.encoder.create", "MediaCodec start failed: ${e.message}")
        }

        val flushSync = synchronized(stateLock) {
            generation = gen
            codec = instance
            surface = createdSurface
            executing = true
            val hadPending = pendingSyncFrame
            pendingSyncFrame = false
            hadPending
        }
        if (flushSync) requestKeyFrame()
        return createdSurface
    }

    private fun configureCodec(
        info: MediaCodecInfo,
        cfg: EncoderConfig,
        caps: CodecCapabilities,
        useHigh: Boolean,
    ): MediaCodec {
        val instance = MediaCodec.createByCodecName(info.name)
        try {
            instance.configure(EncoderProbe.buildFormat(cfg, caps, useHigh), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            return instance
        } catch (e: Exception) {
            try { instance.release() } catch (_: Exception) {}
            throw e
        }
    }

    private fun buildCallback(gen: Int): MediaCodec.Callback = object : MediaCodec.Callback() {
        override fun onInputBufferAvailable(codec: MediaCodec, index: Int) = Unit

        override fun onOutputFormatChanged(codec: MediaCodec, format: MediaFormat) {
            if (!isCurrent(gen)) return
            paramCache.updateFromCsd(copyBuffer(format.getByteBuffer("csd-0")), copyBuffer(format.getByteBuffer("csd-1")))
        }

        override fun onOutputBufferAvailable(codec: MediaCodec, index: Int, info: MediaCodec.BufferInfo) {
            val bytes = try {
                val buf = codec.getOutputBuffer(index)
                if (buf != null && info.size > 0 && isCurrent(gen)) {
                    ByteArray(info.size).also { out ->
                        buf.position(info.offset); buf.limit(info.offset + info.size); buf.get(out)
                    }
                } else null
            } catch (_: Exception) { null } finally {
                try { codec.releaseOutputBuffer(index, false) } catch (_: Exception) {}
            }
            if (bytes == null || !isCurrent(gen)) return

            val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
            val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
            val parsed = paramCache.processFrameBuffer(bytes, isConfig, isKey) ?: return

            if (lastPtsUs != Long.MIN_VALUE && info.presentationTimeUs < lastPtsUs) {
                log("warn", "camera: non-monotonic PTS ${info.presentationTimeUs} < $lastPtsUs; switching to Baseline")
                val trigger = synchronized(stateLock) {
                    if (!fallbackTriggered) { fallbackTriggered = true; forceBaselineMode = true; true } else false
                }
                if (trigger) onBaselineFallbackNeeded()
                return
            }
            lastPtsUs = info.presentationTimeUs
            onEncodedFrame(info.presentationTimeUs, parsed)
        }

        override fun onError(codec: MediaCodec, e: MediaCodec.CodecException) {
            if (!isCurrent(gen)) return
            log("error", "camera: MediaCodec error: ${e.diagnosticInfo}")
            onError(encoderError("camera.encoder.output", "MediaCodec failed: ${e.message}"))
        }
    }

    private fun isCurrent(gen: Int): Boolean = synchronized(stateLock) { executing && generation == gen }

    companion object {
        private fun copyBuffer(buf: ByteBuffer?): ByteArray? {
            if (buf == null) return null
            val dup = buf.duplicate()
            return ByteArray(dup.remaining()).also { dup.get(it) }
        }

        private fun encoderError(code: String, message: String): FlutterError = FlutterError(
            code = code,
            message = message,
            details = "Choose another mode or lens in AImation Record, or tap Disconnect then Reconnect.",
        )
    }
}
