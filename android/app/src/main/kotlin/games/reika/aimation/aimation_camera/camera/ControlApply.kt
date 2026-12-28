package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.CameraControls
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/** One refused control entry matching Protocol v3 `settings.refused`. */
data class Refusal(val field: String, val asked: Any, val reason: String)

/** One-shot AF trigger transition required after a control change. */
enum class AfTriggerAction { NONE, LOCK_START, UNLOCK_CANCEL }

/** Pure-Kotlin capabilities extracted from CameraCharacteristics for control validation. */
data class CameraControlCaps(
    val minZoomRatio: Double = 1.0,
    val maxZoomRatio: Double = 1.0,
    val hasAfContinuousVideo: Boolean = true,
    val hasAfAuto: Boolean = true,
    val hasManualFocus: Boolean = false,
    val minFocusDistance: Float = 0f,
    val hasManualExposure: Boolean = false,
    val shutterRangeNs: LongRange? = null,
    val isoRange: IntRange? = null,
    val hasAwbLock: Boolean = false,
    val hasFlash: Boolean = false,
    val hasOisOff: Boolean = false,
    val hasVideoStabOff: Boolean = true,
    val activeArrayWidth: Int = 1920,
    val activeArrayHeight: Int = 1080,
    val requestActiveArrayWidth: Int = activeArrayWidth,
    val requestActiveArrayHeight: Int = activeArrayHeight,
    val baseSubPhysicalZoom: Double = 1.0,
)

/** Mutable active control modes mirrored in the settings reply and CaptureRequests. */
data class ControlState(
    var zoom: Double = 1.0,
    var focusMode: String = "auto",
    var focusPosition: Double? = null,
    var shutterMode: String = "auto",
    var fixedS: Double? = null,
    var isoMode: String = "auto",
    var isoValue: Long? = null,
    var whiteBalanceMode: String = "auto",
    var torch: Boolean = false,
) {
    /** Reconstructs a [CameraControls] snapshot to reapply after lens switch or resume. */
    fun asControls(): CameraControls = CameraControls(
        zoom = zoom, focusMode = focusMode, focusPosition = focusPosition,
        shutterMode = shutterMode, shutterCapS = null, shutterFixedS = fixedS,
        isoMode = isoMode, isoValue = isoValue, whiteBalanceMode = whiteBalanceMode,
        torch = torch,
    )
}

/** Result of applying [CameraControls] onto [ControlState]. */
data class ControlApplyResult(
    val refused: List<Refusal>,
    val afTrigger: AfTriggerAction,
)

/**
 * Pure-Kotlin live control validator mirroring `ControlApply.swift` with
 * Android-specific AE/AF/AWB/zoom rules.
 */
object ControlApply {
    /**
     * Validates and applies [asked] onto [state], collecting any out-of-range refusals.
     * When [syncOnRefusal] is true (used on `configure`), any refused axis resets to a
     * safe supported default so unsupported settings never leak across lens switches.
     */
    fun apply(
        asked: CameraControls,
        caps: CameraControlCaps,
        state: ControlState,
        currentExposureNs: Long? = null,
        currentIso: Int? = null,
        syncOnRefusal: Boolean = false,
    ): ControlApplyResult {
        val refused = ArrayList<Refusal>()
        var afTrigger = AfTriggerAction.NONE

        asked.zoom?.let { applyZoom(it, caps, state, refused, syncOnRefusal) }
        asked.focusMode?.let { mode ->
            afTrigger = applyFocus(mode, asked.focusPosition, caps, state, refused, syncOnRefusal)
        }
        if (asked.shutterMode != null || asked.isoMode != null) {
            applyExposure(asked, caps, state, currentExposureNs, currentIso, refused, syncOnRefusal)
        }
        asked.whiteBalanceMode?.let { applyWhiteBalance(it, caps, state, refused, syncOnRefusal) }
        asked.torch?.let { applyTorch(it, caps, state, refused) }

        return ControlApplyResult(refused = refused, afTrigger = afTrigger)
    }

    /** Computes API 28-29 center-cropped SCALER_CROP_REGION rectangle (l, t, r, b). */
    fun computeCropRegion(activeW: Int, activeH: Int, zoom: Double): IntArray {
        val w = activeW.coerceAtLeast(1)
        val h = activeH.coerceAtLeast(1)
        val z = if (zoom.isFinite() && zoom > 1.0) zoom else 1.0
        val cropW = (w.toDouble() / z).roundToInt().coerceIn(1, w)
        val cropH = (h.toDouble() / z).roundToInt().coerceIn(1, h)
        val left = (w - cropW) / 2
        val top = (h - cropH) / 2
        return intArrayOf(left, top, left + cropW, top + cropH)
    }

    private fun applyZoom(
        zoom: Double, caps: CameraControlCaps, state: ControlState,
        refused: MutableList<Refusal>, syncOnRefusal: Boolean,
    ) {
        if (!zoom.isFinite() || zoom < 1.0 || zoom > caps.maxZoomRatio) {
            if (syncOnRefusal) state.zoom = 1.0
            refused.add(Refusal("zoom", zoom, "This mode zooms from 1 to ${short(caps.maxZoomRatio)}."))
            return
        }
        state.zoom = zoom
    }

    private fun applyFocus(
        mode: String, position: Double?, caps: CameraControlCaps,
        state: ControlState, refused: MutableList<Refusal>, syncOnRefusal: Boolean,
    ): AfTriggerAction {
        val wasLocked = state.focusMode == "locked"
        fun resetFocus() { if (syncOnRefusal) { state.focusMode = "auto"; state.focusPosition = null } }
        return when (mode) {
            "auto" -> {
                state.focusMode = "auto"; state.focusPosition = null
                if (wasLocked) AfTriggerAction.UNLOCK_CANCEL else AfTriggerAction.NONE
            }
            "locked" -> if (!caps.hasAfContinuousVideo && !caps.hasAfAuto) {
                resetFocus(); refused.add(Refusal("focus", mode, "This lens has no focus mode 'locked'."))
                AfTriggerAction.NONE
            } else {
                state.focusMode = "locked"; state.focusPosition = null; AfTriggerAction.LOCK_START
            }
            "position" -> if (!caps.hasManualFocus) {
                resetFocus(); refused.add(Refusal("focus", mode, "This lens has no focus mode 'position'."))
                AfTriggerAction.NONE
            } else if (position == null || !position.isFinite() || position < 0.0 || position > 1.0) {
                resetFocus(); refused.add(Refusal("focus", position ?: mode, "A lens position runs from 0 to 1."))
                AfTriggerAction.NONE
            } else {
                state.focusMode = "position"; state.focusPosition = position
                if (wasLocked) AfTriggerAction.UNLOCK_CANCEL else AfTriggerAction.NONE
            }
            else -> {
                resetFocus(); refused.add(Refusal("focus", mode, "This lens has no focus mode '$mode'."))
                AfTriggerAction.NONE
            }
        }
    }

    private fun applyExposure(
        c: CameraControls, caps: CameraControlCaps, state: ControlState,
        currentExposureNs: Long?, currentIso: Int?, refused: MutableList<Refusal>, syncOnRefusal: Boolean,
    ) {
        val shutter = c.shutterMode ?: state.shutterMode
        if (shutter == "fixed") { applyFixedExposure(c, caps, state, currentExposureNs, currentIso, refused, syncOnRefusal); return }
        if (shutter == "cap") {
            refused.add(Refusal("shutter", c.shutterCapS ?: "cap", "Android does not support capped auto shutter; use auto or fixed."))
            if (c.isoMode == "fixed") refused.add(Refusal("iso", c.isoValue ?: "fixed", "Android fixes the ISO only with a fixed shutter."))
            resetExposure(state); return
        }
        if (shutter != "auto") {
            if (syncOnRefusal) resetExposure(state)
            refused.add(Refusal("shutter", shutter, "The shutter modes are auto, cap and fixed.")); return
        }
        if (c.isoMode == "fixed") {
            refused.add(Refusal("iso", c.isoValue ?: "fixed", "Android fixes the ISO only with a fixed shutter. Set the shutter to fixed, or the ISO to auto."))
            if (c.shutterMode == null) { if (syncOnRefusal) resetExposure(state); return }
        }
        resetExposure(state)
    }

    private fun applyFixedExposure(
        c: CameraControls, caps: CameraControlCaps, state: ControlState,
        currentExposureNs: Long?, currentIso: Int?, refused: MutableList<Refusal>, syncOnRefusal: Boolean,
    ) {
        val expRange = caps.shutterRangeNs; val isoRange = caps.isoRange
        if (!caps.hasManualExposure || expRange == null || isoRange == null) {
            if (syncOnRefusal) resetExposure(state)
            refused.add(Refusal("shutter", "fixed", "This lens has no manual exposure.")); return
        }
        var validShutterS: Double? = null
        val askedS = c.shutterFixedS ?: state.fixedS
        if (askedS != null) {
            val ns = if (askedS.isFinite() && askedS > 0.0) (askedS * 1_000_000_000.0).roundToLong() else -1L
            if (ns in expRange) validShutterS = askedS
            else refused.add(Refusal("shutter", askedS, "This mode takes a shutter from ${short(expRange.first / 1e9)} to ${short(expRange.last / 1e9)} s."))
        } else refused.add(Refusal("shutter", "fixed", "A fixed shutter needs fixed_s in seconds."))

        val isoFixed = (c.isoMode ?: state.isoMode) == "fixed"
        var validIso: Long? = null
        if (isoFixed) {
            val askedIso = c.isoValue ?: state.isoValue
            when {
                askedIso == null -> refused.add(Refusal("iso", "fixed", "A fixed ISO needs iso."))
                askedIso < isoRange.first || askedIso > isoRange.last ->
                    refused.add(Refusal("iso", askedIso, "This mode takes an ISO from ${isoRange.first} to ${isoRange.last}."))
                else -> validIso = askedIso
            }
        }
        if (validShutterS != null) {
            state.shutterMode = "fixed"; state.fixedS = validShutterS; state.isoMode = "fixed"
            state.isoValue = validIso ?: (currentIso ?: isoRange.first).coerceIn(isoRange.first, isoRange.last).toLong()
        } else if (validIso != null) {
            val fallbackNs = (currentExposureNs ?: expRange.first).coerceIn(expRange.first, expRange.last)
            state.shutterMode = "fixed"; state.fixedS = if (syncOnRefusal) (fallbackNs / 1e9) else (state.fixedS ?: (fallbackNs / 1e9))
            state.isoMode = "fixed"; state.isoValue = validIso
        } else {
            if (syncOnRefusal) resetExposure(state)
            return
        }
        if (c.isoMode == "auto") {
            refused.add(Refusal("iso", "auto", "Android holds the ISO at its current value while the shutter is fixed. Set the shutter to auto for an auto ISO."))
        }
    }

    private fun resetExposure(state: ControlState) {
        state.shutterMode = "auto"; state.fixedS = null; state.isoMode = "auto"; state.isoValue = null
    }

    private fun applyWhiteBalance(
        mode: String, caps: CameraControlCaps, state: ControlState,
        refused: MutableList<Refusal>, syncOnRefusal: Boolean,
    ) {
        when (mode) {
            "auto" -> state.whiteBalanceMode = "auto"
            "locked" -> if (caps.hasAwbLock) state.whiteBalanceMode = "locked"
            else {
                if (syncOnRefusal) state.whiteBalanceMode = "auto"
                refused.add(Refusal("whiteBalance", mode, "This lens has no white balance mode 'locked'."))
            }
            else -> {
                if (syncOnRefusal) state.whiteBalanceMode = "auto"
                refused.add(Refusal("whiteBalance", mode, "This lens has no white balance mode '$mode'."))
            }
        }
    }

    private fun applyTorch(on: Boolean, caps: CameraControlCaps, state: ControlState, refused: MutableList<Refusal>) {
        if (!on) state.torch = false
        else if (caps.hasFlash) state.torch = true
        else { state.torch = false; refused.add(Refusal("torch", true, "The torch of this lens is missing or unavailable.")) }
    }

    private fun short(value: Double): String = String.format(java.util.Locale.US, "%.6g", value)
}
