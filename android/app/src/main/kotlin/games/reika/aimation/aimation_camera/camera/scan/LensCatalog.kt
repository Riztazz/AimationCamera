package games.reika.aimation.aimation_camera.camera.scan

import games.reika.aimation.aimation_camera.camera.codec.DepthEncoder
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

/** Pure-Kotlin mirror of Android CameraCharacteristics.LENS_FACING_*. */
enum class LensFacing { BACK, FRONT, EXTERNAL }

/** One supported RGB resolution and frame-rate set for a lens. */
data class ModeSpec(val width: Int, val height: Int, val fps: List<Int>)

/** One raw Camera2 DEPTH16 output size and maximum frame rate. */
data class RawDepthMode(val width: Int, val height: Int, val maxFps: Int)

/** One depth-capable RGB mode entry in the protocol capability report. */
data class DepthModeSpec(
    val width: Int,
    val height: Int,
    val fps: List<Int>,
    val depthWidth: Int,
    val depthHeight: Int,
    val maxDepthFps: Int,
)

/** Depth capability summary attached to back-wide when ToF depth is available. */
data class DepthSpec(val kind: String, val modes: List<DepthModeSpec>)

/** Raw facts extracted from one Camera2 logical or physical camera device. */
data class RawCameraDescriptor(
    val cameraId: String,
    val physicalId: String? = null,
    val facing: LensFacing,
    val sensorOrientationDeg: Int,
    val focalLengthMm: Double,
    val sensorWidthMm: Double,
    val sensorHeightMm: Double,
    val supportedModes: List<ModeSpec>,
    val depthModes: List<RawDepthMode> = emptyList(),
    val shutterRangeNs: LongRange? = null,
    val isoRange: IntRange? = null,
    val focus: List<String> = listOf("auto"),
    val whiteBalance: List<String> = listOf("auto"),
    val stabilizationOff: Boolean = false,
    val intrinsics: String = "none",
    val distortion: Boolean = false,
    val torch: Boolean = false,
)

/** Canonicalized lens entry ready for hello JSON and Camera2 open lookup. */
data class ResolvedLens(
    val id: String,
    val label: String,
    val position: String,
    val cameraId: String,
    val physicalId: String?,
    val sensorOrientationDeg: Int,
    val focal35Mm: Int,
    val modes: List<ModeSpec>,
    val shutterRangeNs: LongRange?,
    val isoRange: IntRange?,
    val focus: List<String>,
    val whiteBalance: List<String>,
    val stabilizationOff: Boolean,
    val intrinsics: String,
    val distortion: Boolean,
    val torch: Boolean,
    val depth: DepthSpec?,
)

/**
 * Pure-Kotlin catalog mapping discovered Camera2 logical/physical descriptors
 * to canonical protocol lens IDs, labels, 35mm equivalent focal lengths,
 * ceiling-filtered RGB modes, and back-wide ToF depth modes.
 */
object LensCatalog {
    private const val FULL_FRAME_DIAGONAL_MM = 43.2666153
    private const val TARGET_BACK_WIDE_MM = 26
    private const val TARGET_FRONT_WIDE_MM = 23
    private const val MAX_DEPTH_FPS = 30

    private val TARGET_RESOLUTIONS: List<Pair<Int, Int>> = listOf(
        1280 to 720,
        1920 to 1080,
        3840 to 2160,
    )
    private val CANDIDATE_FPS: List<Int> = listOf(30, 60)
    private val DEPTH_ALLOWED_RESOLUTIONS: Set<Pair<Int, Int>> = setOf(
        1280 to 720,
        1920 to 1080,
    )

    /**
     * Computes 35mm full-frame equivalent focal length in millimeters:
     * round(f_mm * 43.2666153 / hypot(w_mm, h_mm)), or null when invalid.
     */
    fun focal35Mm(focalLengthMm: Double, sensorWidthMm: Double, sensorHeightMm: Double): Int? {
        if (!focalLengthMm.isFinite() || focalLengthMm <= 0.0) return null
        if (!sensorWidthMm.isFinite() || sensorWidthMm <= 0.0) return null
        if (!sensorHeightMm.isFinite() || sensorHeightMm <= 0.0) return null
        val diag = hypot(sensorWidthMm, sensorHeightMm)
        if (!diag.isFinite() || diag <= 0.0) return null
        return (focalLengthMm * FULL_FRAME_DIAGONAL_MM / diag).roundToInt()
    }

    /** Normalizes [deg] to {0, 90, 180, 270}, falling back to 270 (front) or 90 (back). */
    fun canonicalOrientation(deg: Int, position: String): Int {
        val norm = ((deg % 360) + 360) % 360
        return if (norm == 0 || norm == 90 || norm == 180 || norm == 270) {
            norm
        } else if (position == "front") {
            270
        } else {
            90
        }
    }

    /** Enforces the protocol 4K@30 and 1080p@60 frame-rate ceiling. */
    fun withinCeiling(width: Int, height: Int, fps: Int): Boolean {
        if (fps <= 0) return false
        return if (width >= 3840 && height >= 2160) fps <= 30 else fps <= 60
    }

    /** Filters [rawModes] to allowed protocol resolutions and ceiling-valid fps. */
    fun filterModes(rawModes: List<ModeSpec>): List<ModeSpec> {
        val out = ArrayList<ModeSpec>(TARGET_RESOLUTIONS.size)
        for ((tw, th) in TARGET_RESOLUTIONS) {
            val fpsSet = LinkedHashSet<Int>()
            for (mode in rawModes) {
                if (mode.width != tw || mode.height != th) continue
                for (f in mode.fps) {
                    if (f in CANDIDATE_FPS && withinCeiling(tw, th, f)) {
                        fpsSet.add(f)
                    }
                }
            }
            if (fpsSet.isNotEmpty()) {
                out.add(ModeSpec(width = tw, height = th, fps = fpsSet.sorted()))
            }
        }
        return out
    }

    /** Resolves and orders all usable lenses: back lenses (back-wide first), then front. */
    fun resolve(descriptors: List<RawCameraDescriptor>): List<ResolvedLens> {
        val usable = descriptors.mapNotNull { desc ->
            val modes = filterModes(desc.supportedModes)
            if (modes.isEmpty()) null else Candidate(desc, modes)
        }
        val backRaw = usable.filter { it.desc.facing == LensFacing.BACK }
        val backGroup = backRaw.ifEmpty { usable.filter { it.desc.facing == LensFacing.EXTERNAL } }
        val frontGroup = usable.filter { it.desc.facing == LensFacing.FRONT }
        return resolveBack(backGroup) + resolveFront(frontGroup)
    }

    private data class Candidate(val desc: RawCameraDescriptor, val modes: List<ModeSpec>)

    private fun resolveBack(group: List<Candidate>): List<ResolvedLens> {
        if (group.isEmpty()) return emptyList()
        val withFocal = group.map { it to (focalOf(it.desc) ?: TARGET_BACK_WIDE_MM) }
        val wide = pickPrimary(withFocal, targetMm = TARGET_BACK_WIDE_MM, band = 20..40)
        val remaining = withFocal.filterNot { it.first === wide.first }
        val ultrawides = remaining.filter { it.second < wide.second }.sortedBy { it.second }
        val teles = remaining.filter { it.second >= wide.second }.sortedBy { it.second }

        val out = ArrayList<ResolvedLens>(group.size)
        out.add(buildLens(wide.first, "back-wide", "Wide 1x", "back", wide.second))
        ultrawides.forEachIndexed { idx, (cand, f35) ->
            val id = if (idx == 0) "back-ultrawide" else "back-ultrawide-${idx + 1}"
            val label = if (idx == 0) "Ultra Wide 0.5x" else "Ultra Wide ${idx + 1}"
            out.add(buildLens(cand, id, label, "back", f35))
        }
        teles.forEachIndexed { idx, (cand, f35) ->
            val id = if (idx == 0) "back-tele" else "back-tele-${idx + 1}"
            val label = if (idx == 0) "Telephoto" else "Telephoto ${idx + 1}"
            out.add(buildLens(cand, id, label, "back", f35))
        }
        return out
    }

    private fun resolveFront(group: List<Candidate>): List<ResolvedLens> {
        if (group.isEmpty()) return emptyList()
        val withFocal = group.map { it to (focalOf(it.desc) ?: TARGET_FRONT_WIDE_MM) }
        val wide = pickPrimary(withFocal, targetMm = TARGET_FRONT_WIDE_MM, band = 20..35)
        val remaining = withFocal.filterNot { it.first === wide.first }.sortedBy { it.second }

        val out = ArrayList<ResolvedLens>(group.size)
        out.add(buildLens(wide.first, "front-wide", "Front", "front", wide.second))
        var uwCount = 0
        var extraCount = 1
        for ((cand, f35) in remaining) {
            if (f35 < wide.second) {
                uwCount += 1
                val id = if (uwCount == 1) "front-ultrawide" else "front-ultrawide-$uwCount"
                val label = if (uwCount == 1) "Front Ultra Wide" else "Front Ultra Wide $uwCount"
                out.add(buildLens(cand, id, label, "front", f35))
            } else {
                extraCount += 1
                out.add(buildLens(cand, "front-wide-$extraCount", "Front $extraCount", "front", f35))
            }
        }
        return out
    }

    private fun pickPrimary(
        items: List<Pair<Candidate, Int>>,
        targetMm: Int,
        band: IntRange,
    ): Pair<Candidate, Int> = items.filter { it.second in band }.ifEmpty { items }.minBy { abs(it.second - targetMm) }

    private fun buildLens(
        cand: Candidate,
        id: String,
        label: String,
        position: String,
        focal35: Int,
    ): ResolvedLens {
        val d = cand.desc
        return ResolvedLens(
            id = id, label = label, position = position,
            cameraId = d.cameraId, physicalId = d.physicalId,
            sensorOrientationDeg = canonicalOrientation(d.sensorOrientationDeg, position), focal35Mm = focal35,
            modes = cand.modes, shutterRangeNs = d.shutterRangeNs, isoRange = d.isoRange,
            focus = d.focus, whiteBalance = d.whiteBalance,
            stabilizationOff = d.stabilizationOff, intrinsics = d.intrinsics,
            distortion = d.distortion, torch = d.torch,
            depth = if (id == "back-wide") buildDepthSpec(cand.modes, d.depthModes) else null,
        )
    }

    private fun buildDepthSpec(rgbModes: List<ModeSpec>, rawDepth: List<RawDepthMode>): DepthSpec? {
        val validDepth = rawDepth.filter { it.width > 0 && it.height > 0 && it.maxFps > 0 }
        if (validDepth.isEmpty()) return null
        val bestDepth = validDepth.maxWith(
            compareBy<RawDepthMode> { it.width.toLong() * it.height.toLong() }.thenBy { it.maxFps },
        )
        val crop = DepthEncoder.computeCropWindow(bestDepth.width, bestDepth.height) ?: return null
        val maxDepthFps = bestDepth.maxFps.coerceIn(1, MAX_DEPTH_FPS)
        val modes = rgbModes.mapNotNull { m ->
            if ((m.width to m.height) !in DEPTH_ALLOWED_RESOLUTIONS || 30 !in m.fps) return@mapNotNull null
            DepthModeSpec(m.width, m.height, listOf(30), crop.width, crop.height, maxDepthFps)
        }
        return if (modes.isEmpty()) null else DepthSpec(kind = "tof", modes = modes)
    }

    private fun focalOf(desc: RawCameraDescriptor): Int? =
        focal35Mm(desc.focalLengthMm, desc.sensorWidthMm, desc.sensorHeightMm)
}
