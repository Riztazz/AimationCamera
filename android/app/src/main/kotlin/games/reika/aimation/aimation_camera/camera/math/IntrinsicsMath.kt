package games.reika.aimation.aimation_camera.camera.math

import kotlin.math.abs
import kotlin.math.max

/** Camera2 LENS_INTRINSIC_CALIBRATION values in pre-correction sensor pixels. */
data class RawIntrinsics(
    val fx0: Double,
    val fy0: Double,
    val cx0: Double,
    val cy0: Double,
    val skew: Double = 0.0,
)

/** Active sensor crop rectangle in pre-correction sensor pixel coordinates. */
data class CropRect(
    val left: Double,
    val top: Double,
    val right: Double,
    val bottom: Double,
) {
    constructor(left: Int, top: Int, right: Int, bottom: Int) : this(
        left.toDouble(),
        top.toDouble(),
        right.toDouble(),
        bottom.toDouble(),
    )
}

/** Pinhole intrinsics expressed in pixels of an output RGB or depth grid. */
data class ScaledIntrinsics(
    val fx: Double,
    val fy: Double,
    val cx: Double,
    val cy: Double,
)

/**
 * Pure pinhole intrinsics projection from Camera2 pre-correction array pixels
 * through scaler crop, API 30+ CONTROL_ZOOM_RATIO, and aspect-ratio center
 * crop onto the encoded RGB or aligned depth pixel grid.
 */
object IntrinsicsMath {
    private const val MIN_FOCAL_PX = 50.0
    private const val ASPECT_EPSILON = 0.01

    /**
     * Projects [raw] intrinsics from the pre-correction sensor array
     * ([preArrayW] x [preArrayH]) through [cropRect] and [zoomRatio] onto an
     * output frame of [outW] x [outH] pixels. Returns null when any input is
     * invalid or out of range.
     */
    fun compute(
        raw: RawIntrinsics,
        preArrayW: Int,
        preArrayH: Int,
        cropRect: CropRect,
        outW: Int,
        outH: Int,
        zoomRatio: Double = 1.0,
    ): ScaledIntrinsics? {
        if (preArrayW <= 0 || preArrayH <= 0 || outW <= 0 || outH <= 0) return null
        if (!isValidRaw(raw, preArrayW, preArrayH)) return null
        if (!isValidCrop(cropRect)) return null

        val z = if (zoomRatio.isFinite() && zoomRatio > 0.0) zoomRatio else 1.0
        val cropW = (cropRect.right - cropRect.left) / z
        val cropH = (cropRect.bottom - cropRect.top) / z
        if (!cropW.isFinite() || !cropH.isFinite() || cropW <= 0.0 || cropH <= 0.0) return null

        val cropCenterX = 0.5 * (cropRect.left + cropRect.right)
        val cropCenterY = 0.5 * (cropRect.top + cropRect.bottom)
        val cropLeftEff = cropCenterX - 0.5 * cropW
        val cropTopEff = cropCenterY - 0.5 * cropH

        val outWd = outW.toDouble()
        val outHd = outH.toDouble()
        val scale = max(outWd / cropW, outHd / cropH)
        if (!scale.isFinite() || scale <= 0.0) return null

        val effLeft = cropLeftEff + 0.5 * (cropW - outWd / scale)
        val effTop = cropTopEff + 0.5 * (cropH - outHd / scale)

        val fx = raw.fx0 * scale
        val fy = raw.fy0 * scale
        val cx = (raw.cx0 - effLeft) * scale
        val cy = (raw.cy0 - effTop) * scale
        if (!fx.isFinite() || !fy.isFinite() || !cx.isFinite() || !cy.isFinite()) return null
        return ScaledIntrinsics(fx = fx, fy = fy, cx = cx, cy = cy)
    }

    /**
     * Scales active RGB intrinsics [rgbK] at ([rgbW] x [rgbH]) onto the depth
     * grid ([depthW] x [depthH]), matching iOS DepthEncoder.scaledIntrinsics.
     */
    fun scaleToDepthGrid(
        rgbK: ScaledIntrinsics,
        rgbW: Int,
        rgbH: Int,
        depthW: Int,
        depthH: Int,
    ): ScaledIntrinsics? {
        if (rgbW <= 0 || rgbH <= 0 || depthW <= 0 || depthH <= 0) return null
        if (!rgbK.fx.isFinite() || !rgbK.fy.isFinite() || !rgbK.cx.isFinite() || !rgbK.cy.isFinite()) {
            return null
        }
        val rw = rgbW.toDouble()
        val rh = rgbH.toDouble()
        val dw = depthW.toDouble()
        val dh = depthH.toDouble()
        if (abs((rw / rh) - (dw / dh)) < ASPECT_EPSILON) {
            val sx = dw / rw
            val sy = dh / rh
            return ScaledIntrinsics(
                fx = rgbK.fx * sx,
                fy = rgbK.fy * sy,
                cx = rgbK.cx * sx,
                cy = rgbK.cy * sy,
            )
        }
        val scale = max(dw / rw, dh / rh)
        val offX = (rw * scale - dw) * 0.5
        val offY = (rh * scale - dh) * 0.5
        return ScaledIntrinsics(
            fx = rgbK.fx * scale,
            fy = rgbK.fy * scale,
            cx = rgbK.cx * scale - offX,
            cy = rgbK.cy * scale - offY,
        )
    }

    private fun isValidRaw(raw: RawIntrinsics, preArrayW: Int, preArrayH: Int): Boolean {
        if (!raw.fx0.isFinite() || !raw.fy0.isFinite() ||
            !raw.cx0.isFinite() || !raw.cy0.isFinite() || !raw.skew.isFinite()
        ) {
            return false
        }
        return raw.fx0 > MIN_FOCAL_PX &&
            raw.fy0 > MIN_FOCAL_PX &&
            raw.cx0 > 0.0 && raw.cx0 < preArrayW.toDouble() &&
            raw.cy0 > 0.0 && raw.cy0 < preArrayH.toDouble()
    }

    private fun isValidCrop(crop: CropRect): Boolean {
        if (!crop.left.isFinite() || !crop.top.isFinite() ||
            !crop.right.isFinite() || !crop.bottom.isFinite()
        ) {
            return false
        }
        return crop.right > crop.left && crop.bottom > crop.top
    }
}
