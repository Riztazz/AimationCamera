package games.reika.aimation.aimation_camera.camera

import android.media.MediaCodecInfo
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaCodecInfo.CodecProfileLevel
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build

/**
 * Probes MediaCodecList for truthful H.264/HEVC capabilities and constructs
 * 0-B-frame MediaFormats (API 29+ High or Baseline fallback) for VideoEncoder.
 */
object EncoderProbe {
    /** Returns true when [info] is a software codec (Emulator / OMX.google / c2.android). */
    fun isSoftwareCodec(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && info.isSoftwareOnly) return true
        val name = info.name
        return name.startsWith("c2.android.", ignoreCase = true) ||
            name.startsWith("OMX.google.", ignoreCase = true)
    }

    /** Returns the VideoCapabilities of the preferred H.264 encoder, or null if absent. */
    fun primaryAvcVideoCapabilities(): MediaCodecInfo.VideoCapabilities? {
        val chosen = findPrimaryAvcCodec().first ?: return null
        return try {
            chosen.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC).videoCapabilities
        } catch (_: Exception) {
            null
        }
    }

    /** Probes the best H.264 encoder ceiling and whether HEVC encoding is available. */
    fun probeCapabilities(): Pair<EncoderSpec, Boolean> {
        val (chosen, hasHevc) = findPrimaryAvcCodec()
        if (chosen == null) return EncoderSpec("h264", "baseline", 1280, 720, 30, 12) to hasHevc
        val caps = chosen.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
        val vCaps = caps.videoCapabilities
            ?: return EncoderSpec("h264", "baseline", 1280, 720, 30, 12) to hasHevc
        val supportsHigh = !isSoftwareCodec(chosen) && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileHigh) != null
        val profile = if (supportsHigh) "high" else "baseline"
        val (maxW, maxH, maxFps) = probeMaxMode(vCaps)
        val maxMbps = (vCaps.bitrateRange.upper / 1_000_000).coerceIn(1, 120)
        return EncoderSpec("h264", profile, maxW, maxH, maxFps, maxMbps) to hasHevc
    }

    /** Picks the preferred H.264 encoder for ([width] x [height]), preferring hardware. */
    fun selectAvcEncoder(width: Int, height: Int): MediaCodecInfo? {
        val infos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        var hwSupported: MediaCodecInfo? = null
        var hwAny: MediaCodecInfo? = null
        var swSupported: MediaCodecInfo? = null
        var swAny: MediaCodecInfo? = null
        for (info in infos) {
            if (!info.isEncoder) continue
            if (info.supportedTypes.none { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true) }) continue
            val caps = try { info.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC) } catch (_: Exception) { continue }
            val fits = caps.videoCapabilities?.isSizeSupported(width, height) == true
            if (!isSoftwareCodec(info)) {
                if (hwAny == null) hwAny = info
                if (fits && hwSupported == null) hwSupported = info
            } else {
                if (swAny == null) swAny = info
                if (fits && swSupported == null) swSupported = info
            }
        }
        return hwSupported ?: hwAny ?: swSupported ?: swAny
    }

    /** Returns the highest supported H.264 level for [profile], clamped to AVCLevel51. */
    fun highestLevelFor(levels: Array<CodecProfileLevel>, profile: Int): Int? {
        var best: Int? = null
        for (pl in levels) {
            if (pl.profile != profile || pl.level == CodecProfileLevel.AVCLevel1b) continue
            if (best == null || pl.level > best) best = pl.level
        }
        return best?.coerceAtMost(CodecProfileLevel.AVCLevel51)
    }

    /** Builds a zero-copy COLOR_FormatSurface H.264 MediaFormat with 0 B-frames and clamped bitrate. */
    fun buildFormat(cfg: EncoderConfig, caps: CodecCapabilities, useHigh: Boolean): MediaFormat {
        val fmt = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, cfg.width, cfg.height)
        fmt.setInteger(MediaFormat.KEY_COLOR_FORMAT, CodecCapabilities.COLOR_FormatSurface)
        val reqBps = cfg.mbps.coerceAtLeast(1) * 1_000_000
        val bitrateRange = caps.videoCapabilities?.bitrateRange
        val clampedBps = if (bitrateRange != null) reqBps.coerceIn(bitrateRange.lower, bitrateRange.upper) else reqBps
        fmt.setInteger(MediaFormat.KEY_BIT_RATE, clampedBps)
        fmt.setInteger(MediaFormat.KEY_FRAME_RATE, cfg.fps.coerceAtLeast(1))
        fmt.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, cfg.keyIntervalS.coerceAtLeast(1))
        if (useHigh) {
            val highLevel = highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileHigh)
            if (highLevel != null) {
                fmt.setInteger(MediaFormat.KEY_PROFILE, CodecProfileLevel.AVCProfileHigh)
                fmt.setInteger(MediaFormat.KEY_LEVEL, highLevel)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) fmt.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) fmt.setInteger(MediaFormat.KEY_LATENCY, 0)
            fmt.setInteger(MediaFormat.KEY_PRIORITY, 0)
        } else {
            val cbp = highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileConstrainedBaseline)
            val bp = highestLevelFor(caps.profileLevels, CodecProfileLevel.AVCProfileBaseline)
            if (cbp != null) {
                fmt.setInteger(MediaFormat.KEY_PROFILE, CodecProfileLevel.AVCProfileConstrainedBaseline)
                fmt.setInteger(MediaFormat.KEY_LEVEL, cbp)
            } else if (bp != null) {
                fmt.setInteger(MediaFormat.KEY_PROFILE, CodecProfileLevel.AVCProfileBaseline)
                fmt.setInteger(MediaFormat.KEY_LEVEL, bp)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) fmt.setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0)
            fmt.setInteger(MediaFormat.KEY_PRIORITY, 0)
        }
        return fmt
    }

    private fun findPrimaryAvcCodec(): Pair<MediaCodecInfo?, Boolean> {
        val infos = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        var hwAvc: MediaCodecInfo? = null
        var swAvc: MediaCodecInfo? = null
        var hasHevc = false
        for (info in infos) {
            if (!info.isEncoder) continue
            for (type in info.supportedTypes) {
                if (type.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true)) {
                    if (!isSoftwareCodec(info)) {
                        if (hwAvc == null) hwAvc = info
                    } else if (swAvc == null) {
                        swAvc = info
                    }
                } else if (type.equals(MediaFormat.MIMETYPE_VIDEO_HEVC, ignoreCase = true)) {
                    hasHevc = true
                }
            }
        }
        return (hwAvc ?: swAvc) to hasHevc
    }

    private fun probeMaxMode(vCaps: MediaCodecInfo.VideoCapabilities): Triple<Int, Int, Int> {
        val candidates = listOf(
            Triple(3840, 2160, 30),
            Triple(1920, 1080, 60),
            Triple(1920, 1080, 30),
            Triple(1280, 720, 60),
            Triple(1280, 720, 30),
        )
        val bestSize = candidates.firstOrNull { (w, h, f) -> vCaps.areSizeAndRateSupported(w, h, f.toDouble()) }
            ?: return Triple(1280, 720, 30)
        val bestFps = if (vCaps.areSizeAndRateSupported(1920, 1080, 60.0) ||
            vCaps.areSizeAndRateSupported(1280, 720, 60.0)
        ) 60 else bestSize.third
        return Triple(bestSize.first, bestSize.second, bestFps)
    }
}
