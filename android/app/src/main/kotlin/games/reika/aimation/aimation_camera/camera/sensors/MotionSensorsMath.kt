package games.reika.aimation.aimation_camera.camera.sensors

import kotlin.math.sqrt

/** One gravity and gyroscope reading stamped on CLOCK_BOOTTIME in nanoseconds. */
data class ImuSample(
    val timeNs: Long,
    val gx: Double,
    val gy: Double,
    val gz: Double,
    val rx: Double,
    val ry: Double,
    val rz: Double,
)

/**
 * Converts Android TYPE_GRAVITY upward acceleration (m/s^2) into Protocol v3
 * unit downward gravity in right-handed portrait device coordinates.
 */
fun normalizeAndroidGravity(
    ax: Double,
    ay: Double,
    az: Double,
): Triple<Double, Double, Double>? {
    val n = sqrt(ax * ax + ay * ay + az * az)
    if (!(n > 0.5 && n.isFinite())) return null
    fun clean(v: Double) = if (v == 0.0) 0.0 else v
    return Triple(clean(-ax / n), clean(-ay / n), clean(-az / n))
}

/** Overflow-safe check that |a - b| <= toleranceNs for any signed 64-bit timestamps. */
internal fun withinSignedTolerance(a: Long, b: Long, toleranceNs: Long): Boolean {
    val diff = if (a >= b) a - b else b - a
    return diff in 0L..toleranceNs
}

/** First-order low-pass filter used when TYPE_GRAVITY is absent and TYPE_ACCELEROMETER is used. */
class GravityLowPassFilter(val alpha: Double = DEFAULT_ALPHA) {
    private var initialized = false
    private var gx = 0.0
    private var gy = 0.0
    private var gz = 0.0

    fun update(ax: Double, ay: Double, az: Double): Triple<Double, Double, Double>? {
        if (!ax.isFinite() || !ay.isFinite() || !az.isFinite()) return null
        if (!initialized) {
            gx = ax
            gy = ay
            gz = az
            initialized = true
        } else {
            val beta = 1.0 - alpha
            gx = alpha * gx + beta * ax
            gy = alpha * gy + beta * ay
            gz = alpha * gz + beta * az
        }
        return normalizeAndroidGravity(gx, gy, gz)
    }

    fun reset() {
        initialized = false
        gx = 0.0
        gy = 0.0
        gz = 0.0
    }

    companion object {
        const val DEFAULT_ALPHA = 0.92
    }
}

/** Latches a single offset from raw sensor timestamps onto CLOCK_BOOTTIME. */
class SensorTimestampAligner {
    private var latched = false
    private var offsetNs = 0L

    fun align(rawNs: Long, bootNs: Long, monoNs: Long): Long {
        if (!latched) {
            offsetNs = when {
                withinSignedTolerance(bootNs, rawNs, BOOT_TOLERANCE_NS) -> 0L
                withinSignedTolerance(monoNs, rawNs, MONO_TOLERANCE_NS) -> bootNs - monoNs
                else -> bootNs - rawNs
            }
            latched = true
        }
        return rawNs + offsetNs
    }

    fun reset() {
        latched = false
        offsetNs = 0L
    }

    companion object {
        const val BOOT_TOLERANCE_NS = 5_000_000_000L
        const val MONO_TOLERANCE_NS = 500_000_000L
    }
}
