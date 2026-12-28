package games.reika.aimation.aimation_camera.probe

import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaFormat
import android.os.Build
import android.os.SystemClock
import games.reika.aimation.aimation_camera.camera.EncoderProbe

/**
 * Benchmarks MediaCodec H.264 encoding at the highest supported device mode
 * and builds the Android C1 probe JSON report via [ProbeReportJson].
 */
object ProbeEncoder {
    private const val WALL_BUDGET_NS = 12_000_000_000L
    private const val DRAIN_TIMEOUT_NS = 2_000_000_000L
    private const val HW_FRAME_COUNT = 180
    private const val SW_FRAME_COUNT = 60

    /** Picks the highest benchmark mode supported by [supports] for hardware or software codecs. */
    fun selectBenchmarkConfig(
        software: Boolean,
        supports: (width: Int, height: Int, fps: Int) -> Boolean,
    ): ProbeBenchConfig {
        val candidates = if (software) {
            listOf(
                ProbeBenchConfig(1920, 1080, 30, 16, SW_FRAME_COUNT, true),
                ProbeBenchConfig(1280, 720, 30, 10, SW_FRAME_COUNT, true),
                ProbeBenchConfig(640, 480, 30, 4, SW_FRAME_COUNT, true),
            )
        } else {
            listOf(
                ProbeBenchConfig(3840, 2160, 60, 80, HW_FRAME_COUNT, false),
                ProbeBenchConfig(3840, 2160, 30, 50, HW_FRAME_COUNT, false),
                ProbeBenchConfig(1920, 1080, 60, 40, HW_FRAME_COUNT, false),
                ProbeBenchConfig(1920, 1080, 30, 24, HW_FRAME_COUNT, false),
                ProbeBenchConfig(1280, 720, 60, 20, HW_FRAME_COUNT, false),
                ProbeBenchConfig(1280, 720, 30, 12, HW_FRAME_COUNT, false),
            )
        }
        return candidates.firstOrNull { supports(it.width, it.height, it.fps) } ?: candidates.last()
    }

    /** Delegates JSON construction to [ProbeReportJson]. */
    fun buildProbeJson(
        capabilityJson: String,
        encoder: ProbeEncoderResult,
        cameraAuth: String = "authorized",
    ): String = ProbeReportJson.buildProbeJson(capabilityJson, encoder, cameraAuth)

    /** Runs a synthetic YUV MediaCodec H.264 encode benchmark, never throwing. */
    fun runBenchmark(clockNs: () -> Long = { SystemClock.elapsedRealtimeNanos() }): ProbeEncoderResult {
        val (spec, _) = EncoderProbe.probeCapabilities()
        val info = EncoderProbe.selectAvcEncoder(spec.maxW, spec.maxH)
            ?: return ProbeEncoderResult(error = "No H.264 MediaCodec encoder available.")
        val software = EncoderProbe.isSoftwareCodec(info)
        val caps = try {
            info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
        } catch (e: Exception) {
            return ProbeEncoderResult(codecName = info.name, software = software, error = "Codec caps failed: ${e.message}")
        }
        val vCaps = caps.videoCapabilities
            ?: return ProbeEncoderResult(codecName = info.name, software = software, error = "VideoCapabilities missing.")
        val cfg = selectBenchmarkConfig(software) { w, h, f -> vCaps.areSizeAndRateSupported(w, h, f.toDouble()) }
        val colorFormat = pickColorFormat(caps.colorFormats)
            ?: return ProbeEncoderResult(codecName = info.name, software = software, error = "No YUV420 input format supported.")
        val useHigh = !software && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            EncoderProbe.highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileHigh) != null
        val profile = if (useHigh) "high" else "baseline"
        val bpsRange = vCaps.bitrateRange
        val clampedBps = (cfg.mbps * 1_000_000).coerceIn(bpsRange.lower, bpsRange.upper)
        val targetMbps = (clampedBps / 1_000_000).coerceAtLeast(1)

        var codec: MediaCodec? = null
        return try {
            codec = MediaCodec.createByCodecName(info.name)
            codec.configure(buildYuvFormat(cfg, clampedBps, colorFormat, caps, useHigh), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            executeLoop(codec, info.name, profile, cfg, targetMbps, colorFormat, clockNs)
        } catch (e: Exception) {
            ProbeEncoderResult(
                codecName = info.name, software = software, profile = profile,
                width = cfg.width, height = cfg.height, targetFps = cfg.fps, targetBitrateMbps = targetMbps,
                error = "MediaCodec benchmark failed: ${e.message ?: e.javaClass.simpleName}",
            )
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            try { codec?.release() } catch (_: Exception) {}
        }
    }

    private fun executeLoop(
        codec: MediaCodec,
        codecName: String,
        profile: String,
        cfg: ProbeBenchConfig,
        targetMbps: Int,
        colorFormat: Int,
        clockNs: () -> Long,
    ): ProbeEncoderResult {
        val ySize = cfg.width * cfg.height
        val yuvSize = ySize * 3 / 2
        val chunk = ByteArray(65536)
        val submitTimes = HashMap<Long, Long>(cfg.frameCount * 2)
        val outInfo = MediaCodec.BufferInfo()
        val intervalNs = 1_000_000_000L / cfg.fps.coerceAtLeast(1)
        val startNs = clockNs()
        var submitted = 0
        var framesOut = 0
        var totalBytes = 0L
        var encodeSumMs = 0.0
        var encodeMaxMs = 0.0
        var eosSeen = false

        fun drainOnce(timeoutUs: Long): Boolean {
            val outIdx = codec.dequeueOutputBuffer(outInfo, timeoutUs)
            if (outIdx < 0) return false
            val doneNs = clockNs()
            if ((outInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) eosSeen = true
            if (outInfo.size > 0 && (outInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) == 0) {
                framesOut += 1
                totalBytes += outInfo.size.toLong()
                submitTimes.remove(outInfo.presentationTimeUs)?.let { sNs ->
                    val ms = (doneNs - sNs) / 1e6
                    if (ms >= 0.0) {
                        encodeSumMs += ms
                        if (ms > encodeMaxMs) encodeMaxMs = ms
                    }
                }
            }
            codec.releaseOutputBuffer(outIdx, false)
            return true
        }

        for (idx in 0 until cfg.frameCount) {
            if (clockNs() - startNs >= WALL_BUDGET_NS) break
            val targetNs = startNs + idx.toLong() * intervalNs
            val waitMs = (targetNs - clockNs()) / 1_000_000L
            if (waitMs > 0L) try { Thread.sleep(waitMs.coerceAtMost(50L)) } catch (_: InterruptedException) { break }
            while (drainOnce(0L)) { /* drain ready outputs */ }
            val inIdx = codec.dequeueInputBuffer(10_000L)
            if (inIdx < 0) continue
            val ptsUs = idx.toLong() * 1_000_000L / cfg.fps.coerceAtLeast(1)
            val queuedBytes = fillInput(codec, inIdx, colorFormat, ySize, yuvSize, idx, chunk)
            submitTimes[ptsUs] = clockNs()
            codec.queueInputBuffer(inIdx, 0, queuedBytes, ptsUs, 0)
            submitted += 1
        }

        val eosIdx = codec.dequeueInputBuffer(50_000L)
        if (eosIdx >= 0) {
            val eosPtsUs = submitted.toLong() * 1_000_000L / cfg.fps.coerceAtLeast(1)
            codec.queueInputBuffer(eosIdx, 0, 0, eosPtsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
        }
        val drainDeadline = clockNs() + DRAIN_TIMEOUT_NS
        while (!eosSeen && clockNs() < drainDeadline) {
            if (!drainOnce(10_000L) && framesOut >= submitted) break
        }

        val elapsedS = (clockNs() - startNs).coerceAtLeast(1L) / 1e9
        val meanMs = if (framesOut > 0) encodeSumMs / framesOut else 0.0
        val actualMbps = (totalBytes * 8.0 / elapsedS) / 1e6
        return ProbeEncoderResult(
            codec = "h264", codecName = codecName, software = cfg.software, profile = profile,
            width = cfg.width, height = cfg.height, targetFps = cfg.fps, targetBitrateMbps = targetMbps,
            framesIn = submitted, framesOut = framesOut, dropped = (submitted - framesOut).coerceAtLeast(0),
            meanEncodeMs = ProbeReportJson.round3(meanMs), maxEncodeMs = ProbeReportJson.round3(encodeMaxMs),
            totalBytes = totalBytes, elapsedS = ProbeReportJson.round3(elapsedS),
            actualBitrateMbps = ProbeReportJson.round3(actualMbps),
        )
    }

    private fun fillInput(
        codec: MediaCodec,
        index: Int,
        colorFormat: Int,
        ySize: Int,
        yuvSize: Int,
        frameIdx: Int,
        chunk: ByteArray,
    ): Int {
        val yVal = ((frameIdx * 53 + 32) and 0xFF).toByte()
        if (colorFormat == CodecCapabilities.COLOR_FormatYUV420Flexible) {
            val image = try { codec.getInputImage(index) } catch (_: Exception) { null }
            if (image != null) {
                image.planes.forEachIndexed { planeIdx, plane ->
                    chunk.fill(if (planeIdx == 0) yVal else 128.toByte())
                    val buf = plane.buffer
                    buf.clear()
                    while (buf.hasRemaining()) buf.put(chunk, 0, minOf(buf.remaining(), chunk.size))
                }
                return yuvSize
            }
        }
        val buf = codec.getInputBuffer(index) ?: return 0
        buf.clear()
        val limit = minOf(yuvSize, buf.capacity())
        val yBytes = minOf(ySize, limit)
        chunk.fill(yVal)
        var rem = yBytes
        while (rem > 0) { val n = minOf(rem, chunk.size); buf.put(chunk, 0, n); rem -= n }
        chunk.fill(128.toByte())
        rem = limit - yBytes
        while (rem > 0) { val n = minOf(rem, chunk.size); buf.put(chunk, 0, n); rem -= n }
        return limit
    }

    @Suppress("DEPRECATION")
    private fun pickColorFormat(formats: IntArray): Int? = listOf(
        CodecCapabilities.COLOR_FormatYUV420SemiPlanar,
        CodecCapabilities.COLOR_FormatYUV420Planar,
        CodecCapabilities.COLOR_FormatYUV420Flexible,
    ).firstOrNull { it in formats }

    private fun buildYuvFormat(
        cfg: ProbeBenchConfig,
        bps: Int,
        colorFormat: Int,
        caps: CodecCapabilities,
        useHigh: Boolean,
    ): MediaFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, cfg.width, cfg.height).apply {
        setInteger(MediaFormat.KEY_COLOR_FORMAT, colorFormat)
        setInteger(MediaFormat.KEY_BIT_RATE, bps)
        setInteger(MediaFormat.KEY_FRAME_RATE, cfg.fps)
        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        val profile = if (useHigh) CodecProfileLevel.AVCProfileHigh else CodecProfileLevel.AVCProfileBaseline
        EncoderProbe.highestLevelFor(caps.profileLevels, profile)?.let { lvl ->
            setInteger(MediaFormat.KEY_PROFILE, profile)
            setInteger(MediaFormat.KEY_LEVEL, lvl)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
    }
}
