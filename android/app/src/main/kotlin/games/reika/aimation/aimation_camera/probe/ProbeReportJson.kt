package games.reika.aimation.aimation_camera.probe

import games.reika.aimation.aimation_camera.camera.CapabilityJson
import kotlin.math.roundToLong

/** Selected benchmark target for [ProbeEncoder]. */
data class ProbeBenchConfig(
    val width: Int,
    val height: Int,
    val fps: Int,
    val mbps: Int,
    val frameCount: Int,
    val software: Boolean,
)

/** Summary metrics of one synthetic MediaCodec H.264 encode benchmark. */
data class ProbeEncoderResult(
    val codec: String = "h264",
    val codecName: String = "",
    val software: Boolean = false,
    val profile: String = "baseline",
    val width: Int = 0,
    val height: Int = 0,
    val targetFps: Int = 0,
    val targetBitrateMbps: Int = 0,
    val framesIn: Int = 0,
    val framesOut: Int = 0,
    val dropped: Int = 0,
    val meanEncodeMs: Double = 0.0,
    val maxEncodeMs: Double = 0.0,
    val totalBytes: Long = 0L,
    val elapsedS: Double = 0.0,
    val actualBitrateMbps: Double = 0.0,
    val error: String? = null,
)

/**
 * Pure-Kotlin JSON serializer for the Android C1 probe report matching the
 * iOS probe structure (`device`, `lenses`, `encoder`, `clock`, `imu`).
 */
object ProbeReportJson {
    /** Builds the native probe JSON string without relying on Android `org.json`. */
    fun buildProbeJson(
        capabilityJson: String,
        encoder: ProbeEncoderResult,
        cameraAuth: String = "authorized",
    ): String {
        val fields = extractTopLevelJsonFields(capabilityJson)
        val sb = StringBuilder(2048)
        sb.append("{\"platform\":\"android\",\"cameraAuth\":")
        CapabilityJson.appendJsonString(sb, cameraAuth)
        sb.append(",\"device\":").append(fields["device"] ?: "{\"platform\":\"android\"}")
        sb.append(",\"cameraClock\":").append(fields["clock"] ?: "\"unknown\"")
        sb.append(",\"lenses\":").append(fields["lenses"] ?: "[]")
        sb.append(",\"imu\":").append(fields["imu"] ?: "{\"gravity\":false,\"gyro_hz\":0}")
        sb.append(",\"encoder\":")
        appendEncoderResult(sb, encoder)
        sb.append('}')
        return sb.toString()
    }

    internal fun round3(value: Double): Double =
        if (value.isFinite()) (value * 1000.0).roundToLong() / 1000.0 else -1.0

    internal fun extractTopLevelJsonFields(json: String): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        var i = json.indexOf('{')
        if (i < 0) return out
        i += 1
        val n = json.length
        fun skipWs() {
            while (i < n && json[i].isWhitespace()) i += 1
        }
        fun readStringEnd(start: Int): Int {
            var p = start + 1
            while (p < n) {
                val c = json[p]
                if (c == '\\') p += 2 else if (c == '"') return p + 1 else p += 1
            }
            return n
        }
        while (i < n) {
            skipWs()
            if (i >= n || json[i] == '}') break
            if (json[i] == ',') {
                i += 1
                continue
            }
            if (json[i] != '"') break
            val keyEnd = readStringEnd(i)
            val key = json.substring(i + 1, (keyEnd - 1).coerceAtLeast(i + 1))
            i = keyEnd
            skipWs()
            if (i >= n || json[i] != ':') break
            i += 1
            skipWs()
            val valStart = i
            var depth = 0
            while (i < n) {
                when (json[i]) {
                    '"' -> i = readStringEnd(i)
                    '{', '[' -> {
                        depth += 1
                        i += 1
                    }
                    '}', ']' -> {
                        if (depth == 0) break
                        depth -= 1
                        i += 1
                        if (depth == 0) break
                    }
                    ',' -> if (depth == 0) break else i += 1
                    else -> i += 1
                }
            }
            out[key] = json.substring(valStart, i).trim()
        }
        return out
    }

    private fun appendEncoderResult(sb: StringBuilder, e: ProbeEncoderResult) {
        sb.append("{\"codec\":"); CapabilityJson.appendJsonString(sb, e.codec)
        sb.append(",\"codecName\":"); CapabilityJson.appendJsonString(sb, e.codecName)
        sb.append(",\"software\":").append(e.software)
        sb.append(",\"profile\":"); CapabilityJson.appendJsonString(sb, e.profile)
        sb.append(",\"width\":").append(e.width)
        sb.append(",\"height\":").append(e.height)
        sb.append(",\"targetFps\":").append(e.targetFps)
        sb.append(",\"targetBitrateMbps\":").append(e.targetBitrateMbps)
        sb.append(",\"framesIn\":").append(e.framesIn)
        sb.append(",\"framesOut\":").append(e.framesOut)
        sb.append(",\"dropped\":").append(e.dropped)
        sb.append(",\"meanEncodeMs\":").append(round3(e.meanEncodeMs))
        sb.append(",\"maxEncodeMs\":").append(round3(e.maxEncodeMs))
        sb.append(",\"totalBytes\":").append(e.totalBytes)
        sb.append(",\"elapsedS\":").append(round3(e.elapsedS))
        sb.append(",\"actualBitrateMbps\":").append(round3(e.actualBitrateMbps))
        if (e.error != null) {
            sb.append(",\"error\":")
            CapabilityJson.appendJsonString(sb, e.error)
        }
        sb.append('}')
    }
}
