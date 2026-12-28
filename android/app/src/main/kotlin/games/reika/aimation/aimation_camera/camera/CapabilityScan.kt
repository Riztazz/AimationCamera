package games.reika.aimation.aimation_camera.camera

import android.content.Context
import android.graphics.ImageFormat
import android.hardware.Sensor
import android.hardware.SensorManager
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CameraMetadata
import android.hardware.camera2.params.StreamConfigurationMap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.os.Build
import android.provider.Settings
import games.reika.aimation.aimation_camera.LensInfo
import games.reika.aimation.aimation_camera.camera.scan.LensCatalog
import games.reika.aimation.aimation_camera.camera.scan.LensFacing
import games.reika.aimation.aimation_camera.camera.scan.ModeSpec
import games.reika.aimation.aimation_camera.camera.scan.RawCameraDescriptor
import games.reika.aimation.aimation_camera.camera.scan.RawDepthMode
import games.reika.aimation.aimation_camera.camera.scan.ResolvedLens
import java.util.UUID
import kotlin.math.roundToInt

/**
 * Discovers Camera2 lenses (including API 28+ logical multi-camera physical IDs),
 * truthful MediaCodec H.264 ceilings, and IMU sensors to build Protocol v3 `hello`.
 */
class CapabilityScan(private val context: Context) {
    private val lock = Any()
    private var cachedJson: String? = null
    private var cachedLenses: List<ResolvedLens>? = null

    /** Scans capabilities and caches the report only when [hasCameraPermission] is true. */
    fun scan(hasCameraPermission: Boolean): String {
        synchronized(lock) { cachedJson }?.let { return it }
        val (lenses, allRealtime) = discoverLenses()
        val (h264, hasHevc) = EncoderProbe.probeCapabilities()
        val sm = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        val hasGravity = sm?.getDefaultSensor(Sensor.TYPE_GRAVITY) != null ||
            sm?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER) != null
        val gyroHz = if (sm?.getDefaultSensor(Sensor.TYPE_GYROSCOPE) != null) 100 else 0
        val report = CapabilityReportData(
            appVersion = APP_VERSION,
            phoneId = stablePhoneId(),
            device = DeviceDescriptor(
                platform = "android",
                model = Build.MODEL.orEmpty().ifBlank { "Android" },
                os = Build.VERSION.RELEASE.orEmpty().ifBlank { Build.VERSION.SDK_INT.toString() },
                name = deviceName(),
            ),
            clock = if (lenses.isNotEmpty() && allRealtime) "sensor" else "unknown",
            lenses = lenses,
            encoders = listOf(h264),
            hasHevc = hasHevc,
            hasGravity = hasGravity,
            gyroHz = gyroHz,
        )
        val json = CapabilityJson.encode(report)
        if (hasCameraPermission) {
            synchronized(lock) { cachedJson = json; cachedLenses = lenses }
        }
        return json
    }

    /** Returns discovered lenses formatted for Pigeon `CameraApi.listLenses`. */
    fun listLenses(hasCameraPermission: Boolean): List<LensInfo> =
        resolvedLenses(hasCameraPermission).map {
            LensInfo(it.id, it.label, it.position, it.sensorOrientationDeg.toLong())
        }

    /** Looks up a resolved lens by protocol id, scanning if needed. */
    fun findLens(id: String, hasCameraPermission: Boolean): ResolvedLens? =
        resolvedLenses(hasCameraPermission).firstOrNull { it.id == id }

    private fun resolvedLenses(hasCameraPermission: Boolean): List<ResolvedLens> {
        synchronized(lock) { cachedLenses }?.let { return it }
        val (lenses, _) = discoverLenses()
        if (hasCameraPermission) synchronized(lock) { cachedLenses = lenses }
        return lenses
    }

    private fun discoverLenses(): Pair<List<ResolvedLens>, Boolean> {
        val manager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
            ?: return emptyList<ResolvedLens>() to false
        val idList = try { manager.cameraIdList } catch (_: Exception) { emptyArray() }
        val standaloneIds = idList.toSet()
        val avcCaps = EncoderProbe.primaryAvcVideoCapabilities()
        val seenSensors = HashSet<String>()
        val descriptors = ArrayList<RawCameraDescriptor>()
        val realtimeBySensor = HashMap<String, Boolean>()

        for (cameraId in idList) {
            val chars = safeChars(manager, cameraId) ?: continue
            val caps = chars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
            val isLogical = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_LOGICAL_MULTI_CAMERA in caps
            val physicalIds = if (isLogical) chars.physicalCameraIds else emptySet()
            var hasPhysicalCoverage = false

            for (physId in physicalIds) {
                if (physId in seenSensors) {
                    hasPhysicalCoverage = true
                    continue
                }
                val physChars = safeChars(manager, physId) ?: continue
                val openId = if (physId in standaloneIds) physId else cameraId
                val subId = if (physId in standaloneIds) null else physId
                buildDescriptor(openId, subId, physChars, chars, avcCaps)?.let { desc ->
                    seenSensors.add(physId)
                    descriptors.add(desc)
                    realtimeBySensor[sensorKey(openId, subId)] = isRealtimeClock(physChars)
                    hasPhysicalCoverage = true
                }
            }
            if (!hasPhysicalCoverage && seenSensors.add(cameraId)) {
                buildDescriptor(cameraId, null, chars, chars, avcCaps)?.let { desc ->
                    descriptors.add(desc)
                    realtimeBySensor[sensorKey(cameraId, null)] = isRealtimeClock(chars)
                }
            }
        }
        val resolved = LensCatalog.resolve(descriptors)
        val allRealtime = resolved.isNotEmpty() && resolved.all {
            realtimeBySensor[sensorKey(it.cameraId, it.physicalId)] == true
        }
        return resolved to allRealtime
    }

    private fun buildDescriptor(
        openId: String,
        subPhysicalId: String?,
        sensorChars: CameraCharacteristics,
        logicalChars: CameraCharacteristics,
        avcCaps: MediaCodecInfo.VideoCapabilities?,
    ): RawCameraDescriptor? {
        val streamMap = sensorChars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?: logicalChars.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
            ?: return null
        val modes = extractModes(streamMap, sensorChars, avcCaps)
        if (modes.isEmpty()) return null

        val facing = when (sensorChars.get(CameraCharacteristics.LENS_FACING)) {
            CameraCharacteristics.LENS_FACING_FRONT -> LensFacing.FRONT
            CameraCharacteristics.LENS_FACING_EXTERNAL -> LensFacing.EXTERNAL
            else -> LensFacing.BACK
        }
        val orientation = sensorChars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90
        val focal = sensorChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)?.firstOrNull()?.toDouble() ?: 0.0
        val sensorSize = sensorChars.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
        val caps = sensorChars.get(CameraCharacteristics.REQUEST_AVAILABLE_CAPABILITIES) ?: IntArray(0)
        val hasManualSensor = CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_MANUAL_SENSOR in caps
        val aeModes = sensorChars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_MODES) ?: IntArray(0)
        val canManualExp = hasManualSensor && CameraMetadata.CONTROL_AE_MODE_OFF in aeModes
        val expRange = if (canManualExp) sensorChars.get(CameraCharacteristics.SENSOR_INFO_EXPOSURE_TIME_RANGE)?.let { it.lower.coerceAtLeast(1L)..it.upper.coerceAtLeast(1L) } else null
        val isoRange = if (canManualExp) sensorChars.get(CameraCharacteristics.SENSOR_INFO_SENSITIVITY_RANGE)?.let { it.lower.coerceAtLeast(1)..it.upper.coerceAtLeast(1) } else null

        val afModes = sensorChars.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES) ?: IntArray(0)
        val minFocus = sensorChars.get(CameraCharacteristics.LENS_INFO_MINIMUM_FOCUS_DISTANCE) ?: 0f
        val focus = ArrayList<String>(3).apply {
            add("auto")
            if (CameraMetadata.CONTROL_AF_MODE_CONTINUOUS_VIDEO in afModes || CameraMetadata.CONTROL_AF_MODE_AUTO in afModes) add("locked")
            if (hasManualSensor && minFocus > 0f && CameraMetadata.CONTROL_AF_MODE_OFF in afModes) add("position")
        }
        val wb = if (sensorChars.get(CameraCharacteristics.CONTROL_AWB_LOCK_AVAILABLE) == true) listOf("auto", "locked") else listOf("auto")
        val vStab = sensorChars.get(CameraCharacteristics.CONTROL_AVAILABLE_VIDEO_STABILIZATION_MODES)
        val ois = sensorChars.get(CameraCharacteristics.LENS_INFO_AVAILABLE_OPTICAL_STABILIZATION)
        val stabOff = (vStab == null || vStab.isEmpty() || CameraMetadata.CONTROL_VIDEO_STABILIZATION_MODE_OFF in vStab) &&
            (ois == null || ois.isEmpty() || CameraMetadata.LENS_OPTICAL_STABILIZATION_MODE_OFF in ois)
        val torch = (sensorChars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true) ||
            (logicalChars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true)

        return RawCameraDescriptor(
            cameraId = openId, physicalId = subPhysicalId, facing = facing,
            sensorOrientationDeg = orientation, focalLengthMm = focal,
            sensorWidthMm = sensorSize?.width?.toDouble() ?: 0.0,
            sensorHeightMm = sensorSize?.height?.toDouble() ?: 0.0,
            supportedModes = modes, depthModes = extractDepthModes(sensorChars, streamMap, caps),
            shutterRangeNs = expRange, isoRange = isoRange, focus = focus, whiteBalance = wb,
            stabilizationOff = stabOff, intrinsics = if (hasValidIntrinsics(sensorChars)) "per-frame" else "none",
            distortion = false, torch = torch,
        )
    }

    private fun extractModes(
        map: StreamConfigurationMap,
        chars: CameraCharacteristics,
        avcCaps: MediaCodecInfo.VideoCapabilities?,
    ): List<ModeSpec> {
        val sizes = map.getOutputSizes(MediaCodec::class.java) ?: return emptyList()
        val fpsRanges = chars.get(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES) ?: emptyArray()
        return sizes.map { size ->
            val minDurNs = map.getOutputMinFrameDuration(MediaCodec::class.java, size)
            val maxSizeFps = if (minDurNs > 0L) (1_000_000_000.0 / minDurNs).roundToInt() else 30
            val fps = listOf(30, 60).filter { f ->
                f <= maxSizeFps &&
                    (fpsRanges.isEmpty() || fpsRanges.any { it.lower <= f && it.upper >= f }) &&
                    (avcCaps == null || avcCaps.areSizeAndRateSupported(size.width, size.height, f.toDouble()))
            }
            ModeSpec(size.width, size.height, fps)
        }.filter { it.fps.isNotEmpty() }
    }

    private fun extractDepthModes(chars: CameraCharacteristics, map: StreamConfigurationMap, caps: IntArray): List<RawDepthMode> {
        if (CameraMetadata.REQUEST_AVAILABLE_CAPABILITIES_DEPTH_OUTPUT !in caps) return emptyList()
        if (chars.get(CameraCharacteristics.DEPTH_DEPTH_IS_EXCLUSIVE) == true) return emptyList()
        val depthSizes = map.getOutputSizes(ImageFormat.DEPTH16) ?: return emptyList()
        return depthSizes.map { s ->
            val minDurNs = map.getOutputMinFrameDuration(ImageFormat.DEPTH16, s)
            val maxFps = if (minDurNs > 0L) (1_000_000_000.0 / minDurNs).roundToInt().coerceIn(1, 30) else 30
            RawDepthMode(s.width, s.height, maxFps)
        }
    }

    private fun hasValidIntrinsics(chars: CameraCharacteristics): Boolean {
        val pre = chars.get(CameraCharacteristics.SENSOR_INFO_PRE_CORRECTION_ACTIVE_ARRAY_SIZE) ?: return false
        val k = chars.get(CameraCharacteristics.LENS_INTRINSIC_CALIBRATION) ?: return false
        return k.size >= 4 && k[0] > 50f && k[1] > 50f && k[2] > 0f && k[2] < pre.width() && k[3] > 0f && k[3] < pre.height()
    }

    private fun isRealtimeClock(chars: CameraCharacteristics): Boolean =
        chars.get(CameraCharacteristics.SENSOR_INFO_TIMESTAMP_SOURCE) == CameraMetadata.SENSOR_INFO_TIMESTAMP_SOURCE_REALTIME

    private fun safeChars(manager: CameraManager, id: String): CameraCharacteristics? =
        try { manager.getCameraCharacteristics(id) } catch (_: Exception) { null }

    private fun sensorKey(openId: String, subId: String?): String = if (subId == null) openId else "$openId:$subId"

    private fun stablePhoneId(): String {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val existing = prefs.getString(PHONE_ID_KEY, null)
        if (!existing.isNullOrBlank()) return existing
        val created = UUID.randomUUID().toString().lowercase()
        prefs.edit().putString(PHONE_ID_KEY, created).apply()
        return created
    }

    private fun deviceName(): String {
        val global = try { Settings.Global.getString(context.contentResolver, Settings.Global.DEVICE_NAME) } catch (_: Exception) { null }
        return global?.takeIf { it.isNotBlank() } ?: Build.MODEL.orEmpty().ifBlank { "Android" }
    }

    companion object {
        const val APP_VERSION: String = "0.3.1"
        private const val PREFS_NAME = "aimation_camera_prefs"
        private const val PHONE_ID_KEY = "aimation.camera.phoneId"
    }
}
