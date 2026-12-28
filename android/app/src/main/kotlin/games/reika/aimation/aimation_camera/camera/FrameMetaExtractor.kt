package games.reika.aimation.aimation_camera.camera

import android.graphics.Rect
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.TotalCaptureResult
import android.os.Build
import games.reika.aimation.aimation_camera.camera.math.CropRect
import games.reika.aimation.aimation_camera.camera.math.FocusMath
import games.reika.aimation.aimation_camera.camera.math.IntrinsicsMath
import games.reika.aimation.aimation_camera.camera.math.RawIntrinsics
import games.reika.aimation.aimation_camera.camera.math.ScaledIntrinsics
import games.reika.aimation.aimation_camera.camera.sensors.MotionSensors
import games.reika.aimation.aimation_camera.camera.stream.FrameMetaData

/** Static sensor geometry cached when a lens is configured. */
data class SensorGeometry(
    val preArrayW: Int,
    val preArrayH: Int,
    val activeArray: Rect,
    val staticIntrinsics: RawIntrinsics?,
)

/**
 * Extracts Protocol v3 per-frame RGB and depth metadata from Camera2
 * TotalCaptureResult (supporting physicalCameraResults for sub-physical lenses).
 */
object FrameMetaExtractor {
    /** Reads static sensor geometry from [sensorChars]. */
    fun readGeometry(sensorChars: CameraCharacteristics): SensorGeometry {
        val active = sensorChars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            ?: Rect(0, 0, 1920, 1080)
        val pre = sensorChars.get(CameraCharacteristics.SENSOR_INFO_PRE_CORRECTION_ACTIVE_ARRAY_SIZE) ?: active
        val rawK = sensorChars.get(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION)?.let(::toRawIntrinsics)
        return SensorGeometry(
            preArrayW = pre.width().coerceAtLeast(1),
            preArrayH = pre.height().coerceAtLeast(1),
            activeArray = active,
            staticIntrinsics = rawK,
        )
    }

    /** Extracts RGB [FrameMetaData], scaled intrinsics, and [LiveFrameState] from [result]. */
    fun extractRgb(
        result: TotalCaptureResult,
        subPhysicalId: String?,
        geometry: SensorGeometry,
        caps: CameraControlCaps,
        state: ControlState,
        sensors: MotionSensors,
        outW: Int,
        outH: Int,
        alignedCaptureNs: Long,
        isRecording: Boolean,
    ): Triple<FrameMetaData, ScaledIntrinsics?, LiveFrameState> {
        val meta = physicalOrTotal(result, subPhysicalId)
        val exposureNs = meta.get(CaptureResult.SENSOR_EXPOSURE_TIME) ?: 0L
        val isoInt = meta.get(CaptureResult.SENSOR_SENSITIVITY)
        val diopters = meta.get(CaptureResult.LENS_FOCUS_DISTANCE)
        val lensPos = diopters?.let { FocusMath.dioptersToPosition(it, caps.minFocusDistance) }
            ?: state.focusPosition
            ?: 1.0
        val crop = meta.get(CaptureResult.SCALER_CROP_REGION) ?: geometry.activeArray
        val rawZoomRatio = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            meta.get(CaptureResult.CONTROL_ZOOM_RATIO)?.toDouble()
        } else null
        val (zoom, zoomForK) = resolveZoomAndIntrinsicsRatio(
            physZoomRatio = rawZoomRatio,
            physActiveW = geometry.activeArray.width(),
            physCropW = crop.width(),
            isSubPhysical = subPhysicalId != null,
            apiLevel = Build.VERSION.SDK_INT,
            fallback = state.zoom,
        )

        val rawK = meta.get(CaptureResult.LENS_INTRINSIC_CALIBRATION)?.let(::toRawIntrinsics)
            ?: geometry.staticIntrinsics
        val scaledK = rawK?.let {
            IntrinsicsMath.compute(
                raw = it,
                preArrayW = geometry.preArrayW,
                preArrayH = geometry.preArrayH,
                cropRect = CropRect(crop.left, crop.top, crop.right, crop.bottom),
                outW = outW,
                outH = outH,
                zoomRatio = zoomForK,
            )
        }

        var flags = if (isRecording) 0x01L else 0L
        flags = flags or lockFlags(meta, state)
        if (scaledK != null) flags = flags or 0x10L
        val imu = sensors.nearest(alignedCaptureNs)
        if (imu != null) flags = flags or 0x20L

        val frameMeta = FrameMetaData(
            frameIndex = 0L, captureTimeNs = alignedCaptureNs,
            exposureNs = exposureNs.coerceAtLeast(0L), iso = (isoInt ?: 0).toDouble(),
            lensPosition = lensPos,
            fx = scaledK?.fx ?: 0.0, fy = scaledK?.fy ?: 0.0, cx = scaledK?.cx ?: 0.0, cy = scaledK?.cy ?: 0.0,
            zoom = zoom, width = outW.toLong(), height = outH.toLong(), flags = flags,
            gravityX = imu?.gx ?: 0.0, gravityY = imu?.gy ?: 0.0, gravityZ = imu?.gz ?: 0.0,
            rotationRateX = imu?.rx ?: 0.0, rotationRateY = imu?.ry ?: 0.0, rotationRateZ = imu?.rz ?: 0.0,
        )

        val aeState = meta.get(CaptureResult.CONTROL_AE_STATE)
        val afState = meta.get(CaptureResult.CONTROL_AF_STATE)
        val flashState = meta.get(CaptureResult.FLASH_STATE)
        val live = LiveFrameState(
            exposureNs = exposureNs.takeIf { it > 0L },
            iso = isoInt,
            lensPosition = lensPos,
            zoom = zoom,
            torchOn = flashState?.let { it == CaptureResult.FLASH_STATE_FIRED } ?: state.torch,
            aeSettled = aeState == null ||
                aeState == CaptureResult.CONTROL_AE_STATE_CONVERGED ||
                aeState == CaptureResult.CONTROL_AE_STATE_LOCKED ||
                aeState == CaptureResult.CONTROL_AE_STATE_INACTIVE,
            afSettled = afState == null ||
                afState == CaptureResult.CONTROL_AF_STATE_FOCUSED_LOCKED ||
                afState == CaptureResult.CONTROL_AF_STATE_PASSIVE_FOCUSED ||
                afState == CaptureResult.CONTROL_AF_STATE_INACTIVE ||
                afState == CaptureResult.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED,
        )
        return Triple(frameMeta, scaledK, live)
    }

    /** Builds Protocol v3 depth [FrameMetaData] scaled onto ([depthW] x [depthH]). */
    fun buildDepthMeta(
        nearestRgbFrameIndex: Long,
        alignedCaptureNs: Long,
        depthW: Int,
        depthH: Int,
        rgbW: Int,
        rgbH: Int,
        lastRgbK: ScaledIntrinsics?,
        lastLockFlags: Long,
        zoom: Double,
        sensors: MotionSensors,
        isRecording: Boolean,
    ): FrameMetaData {
        val depthK = lastRgbK?.let { IntrinsicsMath.scaleToDepthGrid(it, rgbW, rgbH, depthW, depthH) }
        var flags = (if (isRecording) 0x01L else 0L) or lastLockFlags
        if (depthK != null) flags = flags or 0x10L
        val imu = sensors.nearest(alignedCaptureNs)
        if (imu != null) flags = flags or 0x20L
        return FrameMetaData(
            frameIndex = nearestRgbFrameIndex,
            captureTimeNs = alignedCaptureNs,
            exposureNs = 0L,
            iso = 0.0,
            lensPosition = 0.0,
            fx = depthK?.fx ?: 0.0,
            fy = depthK?.fy ?: 0.0,
            cx = depthK?.cx ?: 0.0,
            cy = depthK?.cy ?: 0.0,
            zoom = zoom,
            width = depthW.toLong(),
            height = depthH.toLong(),
            flags = flags,
            gravityX = imu?.gx ?: 0.0,
            gravityY = imu?.gy ?: 0.0,
            gravityZ = imu?.gz ?: 0.0,
            rotationRateX = imu?.rx ?: 0.0,
            rotationRateY = imu?.ry ?: 0.0,
            rotationRateZ = imu?.rz ?: 0.0,
        )
    }

    private fun physicalOrTotal(result: TotalCaptureResult, subPhysicalId: String?): CaptureResult {
        if (subPhysicalId == null) return result
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            result.physicalCameraTotalResults[subPhysicalId] ?: result
        } else {
            @Suppress("DEPRECATION")
            result.physicalCameraResults[subPhysicalId] ?: result
        }
    }

    /**
     * Resolves `(reportedZoom, zoomRatioForIntrinsics)` from a CaptureResult.
     * On hidden physical streams (`isSubPhysical`), Camera2 reports physical zoom in
     * `SCALER_CROP_REGION` (with `CONTROL_ZOOM_RATIO == 1.0`), so reported zoom is
     * `physZoomRatio * (physActiveW / physCropW)` while `zoomForK` stays `physZoomRatio`
     * because `cropRect` already accounts for the physical crop.
     */
    internal fun resolveZoomAndIntrinsicsRatio(
        physZoomRatio: Double?,
        physActiveW: Int,
        physCropW: Int,
        isSubPhysical: Boolean,
        apiLevel: Int,
        fallback: Double,
    ): Pair<Double, Double> {
        val cropZoom = if (physCropW > 0 && physActiveW > 0) {
            (physActiveW.toDouble() / physCropW.toDouble()).coerceAtLeast(1.0)
        } else null
        val validRatio = if (apiLevel >= Build.VERSION_CODES.R && physZoomRatio != null &&
            physZoomRatio.isFinite() && physZoomRatio > 0.0
        ) physZoomRatio else null

        if (isSubPhysical) {
            val zRatio = validRatio ?: 1.0
            val reported = (zRatio * (cropZoom ?: 1.0)).coerceAtLeast(1.0)
            return reported to zRatio
        }
        if (validRatio != null) {
            val reported = (validRatio * (cropZoom ?: 1.0)).coerceAtLeast(1.0)
            return reported to validRatio
        }
        return (cropZoom ?: fallback.coerceAtLeast(1.0)) to 1.0
    }

    private fun lockFlags(meta: CaptureResult, state: ControlState): Long {
        var bits = 0L
        val aeMode = meta.get(CaptureResult.CONTROL_AE_MODE)
        val aeState = meta.get(CaptureResult.CONTROL_AE_STATE)
        if (aeMode == CaptureResult.CONTROL_AE_MODE_OFF || aeState == CaptureResult.CONTROL_AE_STATE_LOCKED) {
            bits = bits or 0x02L
        }
        val afMode = meta.get(CaptureResult.CONTROL_AF_MODE)
        val afState = meta.get(CaptureResult.CONTROL_AF_STATE)
        if (afMode == CaptureResult.CONTROL_AF_MODE_OFF ||
            afState == CaptureResult.CONTROL_AF_STATE_FOCUSED_LOCKED ||
            afState == CaptureResult.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED ||
            state.focusMode != "auto"
        ) {
            bits = bits or 0x04L
        }
        val awbLock = meta.get(CaptureResult.CONTROL_AWB_LOCK)
        val awbState = meta.get(CaptureResult.CONTROL_AWB_STATE)
        if (awbLock == true || awbState == CaptureResult.CONTROL_AWB_STATE_LOCKED) {
            bits = bits or 0x08L
        }
        return bits
    }

    private fun toRawIntrinsics(arr: FloatArray): RawIntrinsics? {
        if (arr.size < 4) return null
        val skew = if (arr.size >= 5) arr[4].toDouble() else 0.0
        return RawIntrinsics(arr[0].toDouble(), arr[1].toDouble(), arr[2].toDouble(), arr[3].toDouble(), skew)
    }
}
