package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.camera.scan.DepthSpec
import games.reika.aimation.aimation_camera.camera.scan.ModeSpec
import games.reika.aimation.aimation_camera.camera.scan.ResolvedLens

/** Truthful H.264 encoder ceiling probed from MediaCodecList. */
data class EncoderSpec(
    val codec: String,
    val profile: String,
    val maxW: Int,
    val maxH: Int,
    val maxFps: Int,
    val maxMbps: Int,
)

/** Device identity fields embedded in Protocol v3 `hello`. */
data class DeviceDescriptor(
    val platform: String = "android",
    val model: String,
    val os: String,
    val name: String,
)

/** Complete pure-Kotlin input model for a Protocol v3 `hello` capability report. */
data class CapabilityReportData(
    val appVersion: String,
    val phoneId: String,
    val device: DeviceDescriptor,
    val clock: String,
    val lenses: List<ResolvedLens>,
    val encoders: List<EncoderSpec>,
    val hasHevc: Boolean,
    val hasGravity: Boolean,
    val gyroHz: Int,
)

/**
 * Emits compact Protocol v3 `hello` JSON with exact key order and pure-Kotlin
 * formatting so it runs identically on Android and non-Robolectric JVM tests.
 */
object CapabilityJson {
    fun encode(data: CapabilityReportData): String {
        val sb = StringBuilder(1024)
        sb.append('{')
        sb.append("\"type\":\"hello\"")
        sb.append(",\"app\":"); appendJsonString(sb, data.appVersion)
        sb.append(",\"protocol\":3")
        sb.append(",\"shared\":\"unknown\"")
        sb.append(",\"phoneId\":"); appendJsonString(sb, data.phoneId)
        sb.append(",\"device\":{")
        sb.append("\"platform\":"); appendJsonString(sb, data.device.platform)
        sb.append(",\"model\":"); appendJsonString(sb, data.device.model)
        sb.append(",\"os\":"); appendJsonString(sb, data.device.os)
        sb.append(",\"name\":"); appendJsonString(sb, data.device.name)
        sb.append('}')
        sb.append(",\"clock\":"); appendJsonString(sb, data.clock)
        sb.append(",\"expires_days\":null")
        sb.append(",\"lenses\":[")
        data.lenses.forEachIndexed { idx, lens ->
            if (idx > 0) sb.append(',')
            appendLens(sb, lens)
        }
        sb.append(']')
        sb.append(",\"encoders\":[")
        data.encoders.forEachIndexed { idx, enc ->
            if (idx > 0) sb.append(',')
            appendEncoder(sb, enc)
        }
        sb.append(']')
        if (data.hasHevc) {
            sb.append(",\"notUsedYet\":{\"encoders\":[{\"codec\":\"hevc\",\"profile\":\"main\"}]}")
        }
        sb.append(",\"imu\":{\"gravity\":").append(data.hasGravity)
        sb.append(",\"gyro_hz\":").append(data.gyroHz).append('}')
        sb.append(",\"status\":[\"thermal\",\"battery\",\"storage\"]")
        sb.append('}')
        return sb.toString()
    }

    private fun appendLens(sb: StringBuilder, lens: ResolvedLens) {
        sb.append('{')
        sb.append("\"id\":"); appendJsonString(sb, lens.id)
        sb.append(",\"label\":"); appendJsonString(sb, lens.label)
        sb.append(",\"position\":"); appendJsonString(sb, lens.position)
        sb.append(",\"sensorOrientation_deg\":").append(lens.sensorOrientationDeg)
        sb.append(",\"focal35_mm\":").append(lens.focal35Mm)
        sb.append(",\"modes\":[")
        lens.modes.forEachIndexed { i, mode ->
            if (i > 0) sb.append(',')
            appendMode(sb, mode)
        }
        sb.append(']')
        lens.shutterRangeNs?.let { r ->
            sb.append(",\"shutter_ns\":[").append(r.first).append(',').append(r.last).append(']')
        }
        lens.isoRange?.let { r ->
            sb.append(",\"iso\":[").append(r.first).append(',').append(r.last).append(']')
        }
        sb.append(",\"focus\":"); appendStringList(sb, lens.focus)
        sb.append(",\"whiteBalance\":"); appendStringList(sb, lens.whiteBalance)
        sb.append(",\"stabilizationOff\":").append(lens.stabilizationOff)
        sb.append(",\"intrinsics\":"); appendJsonString(sb, lens.intrinsics)
        sb.append(",\"distortion\":").append(lens.distortion)
        sb.append(",\"torch\":").append(lens.torch)
        lens.depth?.let { depth ->
            sb.append(",\"depth\":")
            appendDepth(sb, depth)
        }
        sb.append('}')
    }

    private fun appendMode(sb: StringBuilder, mode: ModeSpec) {
        sb.append("{\"w\":").append(mode.width)
        sb.append(",\"h\":").append(mode.height)
        sb.append(",\"fps\":[")
        mode.fps.forEachIndexed { i, f ->
            if (i > 0) sb.append(',')
            sb.append(f)
        }
        sb.append("]}")
    }

    private fun appendDepth(sb: StringBuilder, depth: DepthSpec) {
        sb.append("{\"kind\":"); appendJsonString(sb, depth.kind)
        sb.append(",\"modes\":[")
        depth.modes.forEachIndexed { i, m ->
            if (i > 0) sb.append(',')
            sb.append("{\"w\":").append(m.width)
            sb.append(",\"h\":").append(m.height)
            sb.append(",\"fps\":[")
            m.fps.forEachIndexed { j, f ->
                if (j > 0) sb.append(',')
                sb.append(f)
            }
            sb.append("],\"depthW\":").append(m.depthWidth)
            sb.append(",\"depthH\":").append(m.depthHeight)
            sb.append(",\"maxDepthFps\":").append(m.maxDepthFps)
            sb.append('}')
        }
        sb.append("]}")
    }

    private fun appendEncoder(sb: StringBuilder, enc: EncoderSpec) {
        sb.append("{\"codec\":"); appendJsonString(sb, enc.codec)
        sb.append(",\"profile\":"); appendJsonString(sb, enc.profile)
        sb.append(",\"max\":{\"w\":").append(enc.maxW)
        sb.append(",\"h\":").append(enc.maxH)
        sb.append(",\"fps\":").append(enc.maxFps)
        sb.append(",\"mbps\":").append(enc.maxMbps)
        sb.append("}}")
    }

    internal fun appendStringList(sb: StringBuilder, items: List<String>) {
        sb.append('[')
        items.forEachIndexed { i, item ->
            if (i > 0) sb.append(',')
            appendJsonString(sb, item)
        }
        sb.append(']')
    }

    internal fun appendJsonString(sb: StringBuilder, value: String) {
        sb.append('"')
        for (ch in value) {
            when (ch) {
                '"' -> sb.append("\\\"")
                '\\' -> sb.append("\\\\")
                '\b' -> sb.append("\\b")
                '\u000C' -> sb.append("\\f")
                '\n' -> sb.append("\\n")
                '\r' -> sb.append("\\r")
                '\t' -> sb.append("\\t")
                else -> if (ch.code < 0x20) {
                    sb.append(String.format("\\u%04x", ch.code))
                } else {
                    sb.append(ch)
                }
            }
        }
        sb.append('"')
    }
}
