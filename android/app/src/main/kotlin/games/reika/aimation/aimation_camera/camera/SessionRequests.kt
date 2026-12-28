package games.reika.aimation.aimation_camera.camera

import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.CaptureRequest
import android.os.Build
import android.util.Range
import games.reika.aimation.aimation_camera.CameraConfig
import games.reika.aimation.aimation_camera.camera.math.FocusMath
import games.reika.aimation.aimation_camera.camera.scan.ResolvedLens
import kotlin.math.max
import kotlin.math.roundToLong

/** Validated hardware configuration resolved for one `CameraApi.configure` request. */
internal data class ResolvedConfigurePlan(
    val lens: ResolvedLens,
    val caps: CameraControlCaps,
    val geometry: SensorGeometry,
    val isRealtimeClock: Boolean,
    val stream: ActiveStream,
    val previewSize: Pair<Int, Int>,
    val depthSrcSize: Pair<Int, Int>?,
    val refused: MutableList<Refusal>,
)

/**
 * Resolves `CameraConfig` against Camera2 characteristics, extracts [CameraControlCaps],
 * and translates [ControlState] into Camera2 [CaptureRequest.Builder] keys.
 */
object SessionRequests {
    /** Validates [config] against [lens] and Camera2 characteristics, returning either a plan or a refusal. */
    internal fun resolveConfigurePlan(
        cameraManager: CameraManager,
        config: CameraConfig,
        lens: ResolvedLens?,
    ): Pair<ResolvedConfigurePlan?, List<Refusal>> {
        if (lens == null) {
            return null to listOf(Refusal("lens", config.lens, "This phone has no physical lens '${config.lens}'."))
        }
        val reqW = config.width.toInt(); val reqH = config.height.toInt(); val reqFps = config.fps.toInt()
        val mode = lens.modes.firstOrNull { it.width == reqW && it.height == reqH }
            ?: return null to listOf(Refusal("w", reqW, "This lens has no mode of ${reqW}x${reqH}."))
        if (reqFps !in mode.fps) {
            return null to listOf(Refusal("fps", reqFps, "This lens gives no $reqFps fps at ${reqW}x${reqH}."))
        }

        val logicalChars = cameraManager.getCameraCharacteristics(lens.cameraId)
        val sensorChars = lens.physicalId?.let { cameraManager.getCameraCharacteristics(it) } ?: logicalChars
        val caps = extractCaps(sensorChars, logicalChars, isSubPhysical = lens.physicalId != null)
        val map = sensorChars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?: logicalChars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
        val previewChoices = map?.getOutputSizes(SurfaceTexture::class.java)?.map { it.width to it.height }.orEmpty()
        val previewSize = AimTexture.selectPreviewSize(previewChoices, reqW, reqH) ?: (1280 to 720)

        val refused = ArrayList<Refusal>()
        var depthEnabled = false; var depthFps = 0; var depthSrcSize: Pair<Int, Int>? = null
        if (config.depth) {
            val dMode = lens.depth?.modes?.firstOrNull { it.width == reqW && it.height == reqH && reqFps in it.fps }
            val rawDepth = map?.getOutputSizes(ImageFormat.DEPTH16)?.maxByOrNull { it.width.toLong() * it.height.toLong() }
            if (dMode != null && rawDepth != null) {
                depthEnabled = true
                depthFps = (config.depthFps?.toInt() ?: dMode.maxDepthFps).coerceIn(1, dMode.maxDepthFps)
                depthSrcSize = rawDepth.width to rawDepth.height
            } else {
                refused.add(Refusal("depth", true, "DEPTH16 is unavailable on ${lens.id} at ${reqW}x${reqH}@$reqFps."))
            }
        }
        val stream = ActiveStream(
            lens.id, reqW, reqH, reqFps, config.mbps.toInt(),
            config.keyIntervalS.toInt().coerceAtLeast(1), depthEnabled, depthFps,
        )
        val realtime = sensorChars.get(CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE) ==
            CameraMetadata.SENSOR_INFO_TIMESTAMP_SOURCE_REALTIME
        return ResolvedConfigurePlan(
            lens, caps, FrameMetaExtractor.readGeometry(sensorChars),
            realtime, stream, previewSize, depthSrcSize, refused,
        ) to emptyList()
    }
    /** Extracts control capabilities from [sensorChars] and its logical parent [logicalChars]. */
    fun extractCaps(
        sensorChars: CameraCharacteristics,
        logicalChars: CameraCharacteristics,
        isSubPhysical: Boolean,
    ): CameraControlCaps {
        val capsArr = sensorChars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
        val hasManualSensor = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR in capsArr
        val aeModes = sensorChars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES) ?: IntArray(0)
        val hasManualExp = hasManualSensor && CameraMetadata.CONTROL_AE_MODE_OFF in aeModes
        val expRange = sensorChars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)?.let {
            it.lower.coerceAtLeast(1L)..it.upper.coerceAtLeast(1L)
        }
        val isoRange = sensorChars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)?.let {
            it.lower.coerceAtLeast(1)..it.upper.coerceAtLeast(1)
        }
        val afModes = sensorChars.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES) ?: IntArray(0)
        val minFocus = sensorChars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        val active = sensorChars.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
        val reqActive = (if (isSubPhysical) logicalChars else sensorChars)
            .get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE) ?: active
        val vStab = sensorChars.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES) ?: IntArray(0)
        val ois = sensorChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION) ?: IntArray(0)

        var minZoom = 1.0
        var maxZoom = (sensorChars.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM) ?: 1f)
            .toDouble().coerceAtLeast(1.0)
        var baseZoom = 1.0
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val zRange = (if (isSubPhysical) logicalChars else sensorChars)
                .get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)
            if (zRange != null) {
                minZoom = zRange.lower.toDouble().coerceAtLeast(0.1)
                maxZoom = zRange.upper.toDouble().coerceAtLeast(1.0)
            }
            if (isSubPhysical) {
                val logF = logicalChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()
                val subF = sensorChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()
                if (logF != null && subF != null && logF > 0f && subF > 0f) {
                    baseZoom = (subF.toDouble() / logF.toDouble()).coerceIn(minZoom, maxZoom)
                }
            }
        }
        val effectiveMaxZoom = if (isSubPhysical && baseZoom > 0.0) {
            (maxZoom / baseZoom).coerceAtLeast(1.0)
        } else {
            maxZoom.coerceAtLeast(1.0)
        }

        return CameraControlCaps(
            minZoomRatio = minZoom, maxZoomRatio = effectiveMaxZoom,
            hasAfContinuousVideo = CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO in afModes,
            hasAfAuto = CameraMetadata.CONTROL_AF_MODE_AUTO in afModes,
            hasManualFocus = hasManualSensor && minFocus > 0f && CameraMetadata.CONTROL_AF_MODE_OFF in afModes,
            minFocusDistance = minFocus,
            hasManualExposure = hasManualExp && expRange != null && isoRange != null,
            shutterRangeNs = if (hasManualExp) expRange else null,
            isoRange = if (hasManualExp) isoRange else null,
            hasAwbLock = sensorChars.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true,
            hasFlash = (sensorChars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true) ||
                (logicalChars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true),
            hasOisOff = CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_OFF in ois,
            hasVideoStabOff = CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_OFF in vStab,
            activeArrayWidth = active?.width()?.coerceAtLeast(1) ?: 1920,
            activeArrayHeight = active?.height()?.coerceAtLeast(1) ?: 1080,
            requestActiveArrayWidth = reqActive?.width()?.coerceAtLeast(1) ?: 1920,
            requestActiveArrayHeight = reqActive?.height()?.coerceAtLeast(1) ?: 1080,
            baseSubPhysicalZoom = baseZoom,
        )
    }

    /** Applies [state] onto [builder], including mandatory SENSOR_FRAME_DURATION in fixed mode. */
    fun applyToRequest(
        builder: CaptureRequest.Builder,
        state: ControlState,
        caps: CameraControlCaps,
        fps: Int,
        afTrigger: Int = CaptureRequest.CONTROL_AF_TRIGGER_IDLE,
    ) {
        val safeFps = fps.coerceAtLeast(1)
        builder.set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
        builder.set(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, Range(safeFps, safeFps))
        if (caps.hasVideoStabOff) {
            builder.set(CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE, CaptureRequest.CONTROL_VIDEO_STABILIZATION_MODE_OFF)
        }
        if (caps.hasOisOff) {
            builder.set(CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE, CaptureRequest.LENS_OPTICAL_STABILIZATION_MODE_OFF)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val hwZoom = (state.zoom * caps.baseSubPhysicalZoom)
                .coerceIn(caps.minZoomRatio, caps.maxZoomRatio * caps.baseSubPhysicalZoom)
                .toFloat()
            builder.set(CaptureRequest.CONTROL_ZOOM_RATIO, hwZoom)
            builder.set(
                CaptureRequest.SCALER_CROP_REGION,
                Rect(0, 0, caps.requestActiveArrayWidth, caps.requestActiveArrayHeight),
            )
        } else {
            val r = ControlApply.computeCropRegion(caps.requestActiveArrayWidth, caps.requestActiveArrayHeight, state.zoom)
            builder.set(CaptureRequest.SCALER_CROP_REGION, Rect(r[0], r[1], r[2], r[3]))
        }

        when (state.focusMode) {
            "position" -> {
                builder.set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_OFF)
                builder.set(
                    CaptureRequest.LENS_FOCUS_DISTANCE,
                    FocusMath.positionToDiopters(state.focusPosition ?: 1.0, caps.minFocusDistance),
                )
                builder.set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
            }
            else -> {
                val afMode = when {
                    caps.hasAfContinuousVideo -> CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_VIDEO
                    caps.hasAfAuto -> CaptureRequest.CONTROL_AF_MODE_AUTO
                    else -> CaptureRequest.CONTROL_AF_MODE_OFF
                }
                builder.set(CaptureRequest.CONTROL_AF_MODE, afMode)
                builder.set(CaptureRequest.CONTROL_AF_TRIGGER, afTrigger)
            }
        }

        if (state.shutterMode == "fixed" && caps.hasManualExposure && caps.shutterRangeNs != null && caps.isoRange != null) {
            val reqNs = ((state.fixedS ?: (1.0 / safeFps)) * 1_000_000_000.0).roundToLong()
            val expNs = reqNs.coerceIn(caps.shutterRangeNs.first, caps.shutterRangeNs.last)
            val iso = (state.isoValue ?: caps.isoRange.first.toLong()).toInt()
                .coerceIn(caps.isoRange.first, caps.isoRange.last)
            val frameDurNs = max(expNs, 1_000_000_000L / safeFps.toLong())
            builder.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_OFF)
            builder.set(CaptureRequest.SENSOR_EXPOSURE_TIME, expNs)
            builder.set(CaptureRequest.SENSOR_SENSITIVITY, iso)
            builder.set(CaptureRequest.SENSOR_FRAME_DURATION, frameDurNs)
        } else {
            builder.set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
            builder.set(CaptureRequest.CONTROL_AE_LOCK, false)
        }

        builder.set(CaptureRequest.CONTROL_AWB_MODE, CaptureRequest.CONTROL_AWB_MODE_AUTO)
        if (caps.hasAwbLock) {
            builder.set(CaptureRequest.CONTROL_AWB_LOCK, state.whiteBalanceMode == "locked")
        }
        builder.set(
            CaptureRequest.FLASH_MODE,
            if (state.torch && caps.hasFlash) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF,
        )
    }
}
