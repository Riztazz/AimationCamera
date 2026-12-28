package games.reika.aimation.aimation_camera.camera.sensors

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import games.reika.aimation.aimation_camera.DeviceStatus
import kotlin.math.roundToLong

/**
 * Resolves battery percentage from BatteryManager.BATTERY_PROPERTY_CAPACITY when valid
 * (non-negative, clamped to 0..100), falling back to ACTION_BATTERY_CHANGED level/scale.
 */
fun resolveBatteryPercent(
    propertyCapacity: Int?,
    intentLevel: Int?,
    intentScale: Int?,
): Long? {
    if (propertyCapacity != null && propertyCapacity >= 0) {
        return propertyCapacity.coerceIn(0, 100).toLong()
    }
    if (intentLevel != null && intentScale != null && intentLevel >= 0 && intentScale > 0) {
        return ((intentLevel * 100.0) / intentScale).roundToLong().coerceIn(0L, 100L)
    }
    return null
}

/** Returns true when BatteryManager.EXTRA_STATUS reports CHARGING or FULL. */
fun isBatteryCharging(extraStatus: Int): Boolean {
    return extraStatus == BatteryManager.BATTERY_STATUS_CHARGING ||
        extraStatus == BatteryManager.BATTERY_STATUS_FULL
}

/** Maps API 29+ PowerManager thermal status constants to Protocol v3 thermal state strings. */
fun mapThermalStatus(status: Int): String = when (status) {
    PowerManager.THERMAL_STATUS_NONE,
    PowerManager.THERMAL_STATUS_LIGHT,
    -> "nominal"
    PowerManager.THERMAL_STATUS_MODERATE -> "fair"
    PowerManager.THERMAL_STATUS_SEVERE -> "serious"
    PowerManager.THERMAL_STATUS_CRITICAL,
    PowerManager.THERMAL_STATUS_EMERGENCY,
    PowerManager.THERMAL_STATUS_SHUTDOWN,
    -> "critical"
    else -> "nominal"
}

/** Maps API 28 battery EXTRA_TEMPERATURE (tenths of degrees Celsius) to thermal state strings. */
fun mapBatteryTemperatureTenthsC(tempTenthsC: Int?): String {
    if (tempTenthsC == null || tempTenthsC < 0) return "nominal"
    return when {
        tempTenthsC < 380 -> "nominal"
        tempTenthsC < 420 -> "fair"
        tempTenthsC < 460 -> "serious"
        else -> "critical"
    }
}

/** Converts available storage bytes into non-negative whole MiB. */
fun bytesToFreeStorageMb(availableBytes: Long): Long {
    if (availableBytes <= 0L) return 0L
    return availableBytes / (1024L * 1024L)
}

/** Reads live battery, charging, thermal state, and free storage for Pigeon DeviceStatus. */
fun readDeviceStatus(context: Context): DeviceStatus = DeviceTelemetry.readDeviceStatus(context)

object DeviceTelemetry {
    fun readDeviceStatus(context: Context): DeviceStatus {
        val batteryIntent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val batteryManager = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
        val propertyCapacity = batteryManager?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        val intentLevel = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val intentScale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        val batteryPercent = resolveBatteryPercent(propertyCapacity, intentLevel, intentScale)

        val status = batteryIntent?.getIntExtra(
            BatteryManager.EXTRA_STATUS,
            BatteryManager.BATTERY_STATUS_UNKNOWN,
        ) ?: BatteryManager.BATTERY_STATUS_UNKNOWN
        val charging = isBatteryCharging(status)

        val thermalState = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (powerManager != null) mapThermalStatus(powerManager.currentThermalStatus) else "nominal"
        } else {
            val tempTenthsC = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1)
            mapBatteryTemperatureTenthsC(tempTenthsC)
        }

        val freeStorageMb = try {
            val path = context.noBackupFilesDir.absolutePath
            bytesToFreeStorageMb(StatFs(path).availableBytes)
        } catch (_: RuntimeException) {
            0L
        }

        return DeviceStatus(
            batteryPercent = batteryPercent,
            charging = charging,
            thermalState = thermalState,
            freeStorageMb = freeStorageMb,
        )
    }
}
