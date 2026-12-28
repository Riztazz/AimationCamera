package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.CameraControls
import kotlin.math.abs
import kotlin.math.max

/** Active stream parameters reported in Protocol v3 `settings`. */
data class ActiveStream(
    val lens: String = "",
    val width: Int = 0,
    val height: Int = 0,
    val fps: Int = 0,
    val mbps: Int = 0,
    val keyIntervalS: Int = 1,
    val depthEnabled: Boolean = false,
    val depthFps: Int = 0,
)

/** Live sensor readings observed from the most recent TotalCaptureResult. */
data class LiveFrameState(
    val exposureNs: Long? = null,
    val iso: Int? = null,
    val lensPosition: Double? = null,
    val zoom: Double? = null,
    val torchOn: Boolean? = null,
    val aeSettled: Boolean = true,
    val afSettled: Boolean = true,
)

/**
 * Formats compact Protocol v3 `settings` JSON matching `control-settings.json`
 * and `SettingsReport.swift`.
 */
object SettingsReport {
    fun buildJson(
        stream: ActiveStream,
        state: ControlState,
        live: LiveFrameState?,
        refused: List<Refusal>,
    ): String {
        val nowS = live?.exposureNs?.takeIf { it > 0L }?.let { it / 1_000_000_000.0 }
        val nowIso = live?.iso?.takeIf { it > 0 }
        val reportedZoom = cleanDouble(live?.zoom ?: state.zoom, fallback = 1.0)
        val reportedTorch = live?.torchOn ?: state.torch

        val sb = StringBuilder(512)
        sb.append("{\"type\":\"settings\",\"replyTo\":null")
        sb.append(",\"lens\":"); CapabilityJson.appendJsonString(sb, stream.lens)
        sb.append(",\"w\":").append(stream.width)
        sb.append(",\"h\":").append(stream.height)
        sb.append(",\"fps\":").append(stream.fps)
        sb.append(",\"mbps\":").append(stream.mbps)
        sb.append(",\"keyInterval_s\":").append(stream.keyIntervalS)
        sb.append(",\"zoom\":").append(reportedZoom)

        sb.append(",\"focus\":{\"mode\":"); CapabilityJson.appendJsonString(sb, state.focusMode)
        if (state.focusMode != "auto") {
            val pos = live?.lensPosition ?: state.focusPosition
            if (pos != null && pos.isFinite()) {
                sb.append(",\"position\":").append(cleanDouble(pos, fallback = 1.0))
            }
        }
        sb.append('}')

        sb.append(",\"shutter\":{\"mode\":"); CapabilityJson.appendJsonString(sb, state.shutterMode)
        if (state.shutterMode == "fixed" && state.fixedS != null) {
            sb.append(",\"fixed_s\":").append(cleanDouble(state.fixedS!!, fallback = 0.0))
        }
        if (nowS != null && nowS.isFinite()) {
            sb.append(",\"now_s\":").append(cleanDouble(nowS, fallback = 0.0))
        }
        sb.append('}')

        sb.append(",\"iso\":{\"mode\":"); CapabilityJson.appendJsonString(sb, state.isoMode)
        if (state.isoMode == "fixed") {
            val isoVal = state.isoValue?.toInt() ?: nowIso
            if (isoVal != null) sb.append(",\"iso\":").append(isoVal)
        }
        if (nowIso != null) sb.append(",\"now\":").append(nowIso)
        sb.append('}')

        sb.append(",\"whiteBalance\":{\"mode\":"); CapabilityJson.appendJsonString(sb, state.whiteBalanceMode)
        sb.append('}')
        sb.append(",\"stabilization\":\"off\"")
        sb.append(",\"torch\":").append(reportedTorch)
        sb.append(",\"depth\":").append(stream.depthEnabled)
        sb.append(",\"depthFps\":").append(if (stream.depthEnabled) stream.depthFps else 0)
        sb.append(",\"refused\":[")
        refused.forEachIndexed { i, r ->
            if (i > 0) sb.append(',')
            sb.append("{\"field\":"); CapabilityJson.appendJsonString(sb, r.field)
            sb.append(",\"asked\":"); appendAny(sb, r.asked)
            sb.append(",\"reason\":"); CapabilityJson.appendJsonString(sb, r.reason)
            sb.append('}')
        }
        sb.append("]}")
        return sb.toString()
    }

    private fun cleanDouble(value: Double, fallback: Double): Double {
        if (!value.isFinite()) return fallback
        return if (value == 0.0) 0.0 else value
    }

    private fun appendAny(sb: StringBuilder, value: Any) {
        when (value) {
            is String -> CapabilityJson.appendJsonString(sb, value)
            is Boolean -> sb.append(value)
            is Int, is Long, is Short, is Byte -> sb.append(value.toString())
            is Double -> sb.append(cleanDouble(value, 0.0))
            is Float -> sb.append(cleanDouble(value.toDouble(), 0.0))
            else -> CapabilityJson.appendJsonString(sb, value.toString())
        }
    }
}

/**
 * Recording-scoped AF/AWB auto-lock that preserves any prior manual lock
 * and restores only the axes it engaged when recording stops.
 */
class RecordingAutoLock {
    private var lockedFocus = false
    private var lockedWhiteBalance = false

    fun reset() {
        lockedFocus = false
        lockedWhiteBalance = false
    }

    /** Engages focus and AWB lock on currently-auto axes, returning any AF trigger needed. */
    fun engage(state: ControlState, caps: CameraControlCaps): AfTriggerAction {
        reset()
        var trigger = AfTriggerAction.NONE
        if (state.focusMode == "auto" && (caps.hasAfContinuousVideo || caps.hasAfAuto)) {
            state.focusMode = "locked"
            state.focusPosition = null
            lockedFocus = true
            trigger = AfTriggerAction.LOCK_START
        }
        if (state.whiteBalanceMode == "auto" && caps.hasAwbLock) {
            state.whiteBalanceMode = "locked"
            lockedWhiteBalance = true
        }
        return trigger
    }

    /** Restores axes locked by [engage], returning any AF cancel trigger needed. */
    fun release(state: ControlState): AfTriggerAction {
        val restoreFocus = lockedFocus
        val restoreWb = lockedWhiteBalance
        reset()
        var trigger = AfTriggerAction.NONE
        if (restoreFocus) {
            state.focusMode = "auto"
            state.focusPosition = null
            trigger = AfTriggerAction.UNLOCK_CANCEL
        }
        if (restoreWb) {
            state.whiteBalanceMode = "auto"
        }
        return trigger
    }
}

/**
 * Waits 2..10 frames (or 300 ms timeout) on the camera HandlerThread until
 * TotalCaptureResult reflects the applied control changes.
 */
class SettingsWaiter(
    val refused: List<Refusal>,
    private val asked: CameraControls?,
    private val minFrames: Int = if (asked == null || asked.shutterMode != null || asked.isoMode != null || asked.focusMode != null) 2 else 1,
    private val maxFrames: Int = 10,
    private val onDone: (List<Refusal>) -> Unit,
) {
    private val refusedFields: Set<String> = refused.mapTo(HashSet()) { it.field }
    private var seenFrames: Int = 0
    private var completed: Boolean = false
    var cancelTimeout: (() -> Unit)? = null

    /** Advances one live capture frame and returns true once settled or capped. */
    fun onFrame(live: LiveFrameState?, state: ControlState): Boolean {
        if (completed) return true
        seenFrames += 1
        if (seenFrames < minFrames) return false
        if (seenFrames >= maxFrames) return true
        if (live == null) return true

        val shutterAsked = (asked == null || asked.shutterMode != null) && "shutter" !in refusedFields
        val isoAsked = (asked == null || asked.isoMode != null) && "iso" !in refusedFields
        if (shutterAsked) {
            val nowS = live.exposureNs?.let { it / 1_000_000_000.0 }
            if (state.shutterMode == "fixed" && state.fixedS != null && nowS != null) {
                if (abs(nowS - state.fixedS!!) > max(state.fixedS!! * 0.1, 0.0001)) return false
            } else if (state.shutterMode == "auto" && !live.aeSettled) {
                return false
            }
        }
        if (isoAsked && state.shutterMode == "fixed" && state.isoValue != null && live.iso != null) {
            if (abs(live.iso.toDouble() - state.isoValue!!.toDouble()) > max(state.isoValue!! * 0.1, 2.0)) {
                return false
            }
        }
        if (asked?.focusMode != null && "focus" !in refusedFields) {
            if (state.focusMode == "position" && state.focusPosition != null && live.lensPosition != null) {
                if (abs(live.lensPosition - state.focusPosition!!) > 0.02) return false
            } else if (!live.afSettled) {
                return false
            }
        }
        if (asked?.torch != null && "torch" !in refusedFields && live.torchOn != null && live.torchOn != asked.torch) {
            return false
        }
        return true
    }

    /** Completes the waiter once and cancels any pending timeout callback. */
    fun finish() {
        if (completed) return
        completed = true
        cancelTimeout?.invoke()
        cancelTimeout = null
        onDone(refused)
    }

    companion object {
        const val TIMEOUT_MS: Long = 300L
    }
}
