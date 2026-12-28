package games.reika.aimation.aimation_camera.camera.sensors

import android.os.BatteryManager
import android.os.PowerManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceTelemetryTest {
    @Test
    fun resolveBatteryPercentPrefersValidPropertyAndClamps() {
        assertEquals(0L, resolveBatteryPercent(0, 50, 100))
        assertEquals(73L, resolveBatteryPercent(73, 50, 100))
        assertEquals(100L, resolveBatteryPercent(100, 50, 100))
        assertEquals(100L, resolveBatteryPercent(145, 50, 100))
    }

    @Test
    fun resolveBatteryPercentFallsBackToStickyIntentWhenPropertyInvalid() {
        assertEquals(50L, resolveBatteryPercent(Int.MIN_VALUE, 50, 100))
        assertEquals(25L, resolveBatteryPercent(-1, 50, 200))
        assertEquals(100L, resolveBatteryPercent(null, 150, 100))
        assertEquals(0L, resolveBatteryPercent(null, 0, 100))
        assertNull(resolveBatteryPercent(-1, -1, 100))
        assertNull(resolveBatteryPercent(null, 50, 0))
        assertNull(resolveBatteryPercent(null, null, null))
    }

    @Test
    fun isBatteryChargingMatchesChargingAndFullOnly() {
        assertTrue(isBatteryCharging(BatteryManager.BATTERY_STATUS_CHARGING))
        assertTrue(isBatteryCharging(BatteryManager.BATTERY_STATUS_FULL))
        assertFalse(isBatteryCharging(BatteryManager.BATTERY_STATUS_DISCHARGING))
        assertFalse(isBatteryCharging(BatteryManager.BATTERY_STATUS_NOT_CHARGING))
        assertFalse(isBatteryCharging(BatteryManager.BATTERY_STATUS_UNKNOWN))
    }

    @Test
    fun mapThermalStatusCoversAllApi29Constants() {
        assertEquals("nominal", mapThermalStatus(PowerManager.THERMAL_STATUS_NONE))
        assertEquals("nominal", mapThermalStatus(PowerManager.THERMAL_STATUS_LIGHT))
        assertEquals("fair", mapThermalStatus(PowerManager.THERMAL_STATUS_MODERATE))
        assertEquals("serious", mapThermalStatus(PowerManager.THERMAL_STATUS_SEVERE))
        assertEquals("critical", mapThermalStatus(PowerManager.THERMAL_STATUS_CRITICAL))
        assertEquals("critical", mapThermalStatus(PowerManager.THERMAL_STATUS_EMERGENCY))
        assertEquals("critical", mapThermalStatus(PowerManager.THERMAL_STATUS_SHUTDOWN))
        assertEquals("nominal", mapThermalStatus(-99))
    }

    @Test
    fun mapBatteryTemperatureTenthsCCoversEveryApi28Threshold() {
        assertEquals("nominal", mapBatteryTemperatureTenthsC(null))
        assertEquals("nominal", mapBatteryTemperatureTenthsC(-1))
        assertEquals("nominal", mapBatteryTemperatureTenthsC(0))
        assertEquals("nominal", mapBatteryTemperatureTenthsC(379))
        assertEquals("fair", mapBatteryTemperatureTenthsC(380))
        assertEquals("fair", mapBatteryTemperatureTenthsC(419))
        assertEquals("serious", mapBatteryTemperatureTenthsC(420))
        assertEquals("serious", mapBatteryTemperatureTenthsC(459))
        assertEquals("critical", mapBatteryTemperatureTenthsC(460))
        assertEquals("critical", mapBatteryTemperatureTenthsC(520))
    }

    @Test
    fun bytesToFreeStorageMbClampsNonPositiveAndTruncatesToMiB() {
        assertEquals(0L, bytesToFreeStorageMb(-1024L))
        assertEquals(0L, bytesToFreeStorageMb(0L))
        assertEquals(0L, bytesToFreeStorageMb(1024L * 1024L - 1L))
        assertEquals(1L, bytesToFreeStorageMb(1024L * 1024L))
        assertEquals(2048L, bytesToFreeStorageMb(2048L * 1024L * 1024L + 500_000L))
    }
}
