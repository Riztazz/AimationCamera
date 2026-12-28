package games.reika.aimation.aimation_camera.probe

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import games.reika.aimation.aimation_camera.FlutterError
import games.reika.aimation.aimation_camera.ProbeFrame
import games.reika.aimation.aimation_camera.ProbeHostApi
import games.reika.aimation.aimation_camera.camera.CameraPermissionGate
import games.reika.aimation.aimation_camera.camera.CapabilityScan
import java.io.File
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.withContext

/**
 * Android Pigeon [ProbeHostApi] implementation for the C1 hardware probe.
 *
 * Scans Camera2/IMU capabilities, benchmarks MediaCodec H.264 encoding, saves
 * reports under `noBackupFilesDir/probes`, shares report text via Android's
 * system chooser, and streams paced synthetic frames for channel throughput.
 */
class ProbeApiHandler(
    private val probeDir: File,
    private val ensureCameraPermission: suspend () -> Unit,
    private val scanCapabilities: () -> String,
    private val benchmarkEncoder: () -> ProbeEncoderResult = { ProbeEncoder.runBenchmark() },
    private val clockNs: () -> Long = { SystemClock.elapsedRealtimeNanos() },
    private val shareText: (subject: String, text: String) -> Unit,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
    private val streamDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val frameIntervalNs: Long = FRAME_INTERVAL_60FPS_NS,
) : ProbeHostApi {
    constructor(
        context: Context,
        permissionGate: CameraPermissionGate,
        capabilityScan: CapabilityScan = CapabilityScan(context.applicationContext),
        runOnUiThread: (Runnable) -> Unit = { task -> Handler(Looper.getMainLooper()).post(task) },
    ) : this(
        probeDir = File(context.noBackupFilesDir, PROBES_SUBDIR),
        ensureCameraPermission = { permissionGate.ensureGranted() },
        scanCapabilities = { capabilityScan.scan(hasCameraPermission = permissionGate.isGranted()) },
        shareText = { subject, text ->
            runOnUiThread(
                Runnable {
                    val sendIntent = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_SUBJECT, subject)
                        putExtra(Intent.EXTRA_TEXT, text)
                    }
                    val chooser = Intent.createChooser(sendIntent, SHARE_CHOOSER_TITLE)
                    if (context !is android.app.Activity) {
                        chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(chooser)
                },
            )
        },
    )

    override suspend fun runProbe(): String {
        ensureCameraPermission()
        return withContext(ioDispatcher) {
            val capabilityJson = scanCapabilities()
            val encoderResult = benchmarkEncoder()
            val reportJson = ProbeEncoder.buildProbeJson(
                capabilityJson = capabilityJson,
                encoder = encoderResult,
                cameraAuth = "authorized",
            )
            writeProbeFile(LATEST_FILENAME, reportJson)
            reportJson
        }
    }

    override fun hostClockNs(): Long = clockNs()

    override fun saveProbeReport(json: String): String =
        writeProbeFile(REPORT_FILENAME, json).absolutePath

    override fun shareProbeFile(path: String) {
        val text = try {
            val allowedRoot = probeDir.canonicalPath
            val target = File(path).canonicalFile
            if (!target.path.startsWith(allowedRoot + File.separator)) {
                throw FlutterError(
                    code = "probe.share",
                    message = "Probe report path is outside the probes directory.",
                    details = "Share only reports saved by AImation Camera.",
                )
            }
            if (!target.isFile) {
                throw FlutterError(
                    code = "probe.share",
                    message = "Probe report file not found: $path",
                    details = "Run the probe again before sharing.",
                )
            }
            target.readText(Charsets.UTF_8)
        } catch (e: FlutterError) {
            throw e
        } catch (e: Exception) {
            throw FlutterError(
                code = "probe.share",
                message = "Could not read probe report: ${e.message}",
                details = "Copy the JSON text directly from the screen.",
            )
        }
        shareText(SHARE_SUBJECT, text)
    }

    override fun streamProbeFrames(frameCount: Long, frameBytes: Long): Flow<ProbeFrame> = flow {
        val count = frameCount.coerceAtLeast(0L).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
        val size = frameBytes.coerceAtLeast(0L).coerceAtMost(MAX_FRAME_BYTES).toInt()
        val payload = ByteArray(size) { PAYLOAD_FILL_BYTE }
        val startNs = clockNs()
        for (idx in 0 until count) {
            currentCoroutineContext().ensureActive()
            val targetNs = startNs + idx.toLong() * frameIntervalNs
            val remainingNs = targetNs - clockNs()
            if (remainingNs > 0L) {
                val waitMs = (remainingNs + 500_000L) / 1_000_000L
                if (waitMs > 0L) delay(waitMs)
            }
            emit(
                ProbeFrame(
                    seq = idx.toLong(),
                    timestampNs = clockNs(),
                    payload = payload,
                ),
            )
        }
    }.flowOn(streamDispatcher)

    private fun writeProbeFile(filename: String, content: String): File {
        try {
            if (!probeDir.exists() && !probeDir.mkdirs()) {
                throw FlutterError(
                    code = "probe.save",
                    message = "Could not create probe directory: ${probeDir.absolutePath}",
                    details = "Check app storage permissions and free space.",
                )
            }
            val target = File(probeDir, filename)
            target.writeText(content, Charsets.UTF_8)
            return target
        } catch (e: FlutterError) {
            throw e
        } catch (e: Exception) {
            throw FlutterError(
                code = "probe.save",
                message = "Could not write probe file $filename: ${e.message}",
                details = "Check app storage permissions and free space.",
            )
        }
    }

    companion object {
        const val PROBES_SUBDIR: String = "probes"
        const val LATEST_FILENAME: String = "probe-latest.json"
        const val REPORT_FILENAME: String = "probe-report.json"
        const val SHARE_SUBJECT: String = "AImation Camera Probe Report"
        const val SHARE_CHOOSER_TITLE: String = "Share probe report"
        const val FRAME_INTERVAL_60FPS_NS: Long = 16_666_667L
        private const val MAX_FRAME_BYTES: Long = 4L * 1024L * 1024L
        private const val PAYLOAD_FILL_BYTE: Byte = 0xA5.toByte()
    }
}
