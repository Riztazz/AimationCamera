package games.reika.aimation.aimation_camera.probe

import games.reika.aimation.aimation_camera.FlutterError
import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class ProbeApiHandlerTest {
    private lateinit var tempDir: File

    @Before
    fun setUp() {
        tempDir = Files.createTempDirectory("probe_api_handler_test").toFile()
    }

    @After
    fun tearDown() {
        tempDir.deleteRecursively()
    }

    @Test
    fun runProbeEnsuresPermissionBuildsJsonAndWritesLatestFile() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        var permissionChecked = false
        val probeDir = File(tempDir, "probes")
        val handler = ProbeApiHandler(
            probeDir = probeDir,
            ensureCameraPermission = { permissionChecked = true },
            scanCapabilities = { SAMPLE_CAPABILITY_JSON },
            benchmarkEncoder = {
                ProbeEncoderResult(
                    codec = "h264",
                    codecName = "c2.android.avc.encoder",
                    software = true,
                    profile = "baseline",
                    width = 1280,
                    height = 720,
                    targetFps = 30,
                    targetBitrateMbps = 10,
                    framesIn = 60,
                    framesOut = 60,
                    dropped = 0,
                    meanEncodeMs = 4.25,
                    maxEncodeMs = 9.5,
                    totalBytes = 1_500_000L,
                    elapsedS = 2.0,
                    actualBitrateMbps = 6.0,
                )
            },
            clockNs = { 123_456_789L },
            shareText = { _, _ -> },
            ioDispatcher = dispatcher,
            streamDispatcher = dispatcher,
        )

        val json = handler.runProbe()
        assertTrue(permissionChecked)
        assertTrue(json.contains("\"platform\":\"android\""))
        assertTrue(json.contains("\"cameraAuth\":\"authorized\""))
        assertTrue(json.contains("\"device\":{\"platform\":\"android\",\"model\":\"Pixel 7\",\"os\":\"15\",\"name\":\"Pixel\"}"))
        assertTrue(json.contains("\"cameraClock\":\"sensor\""))
        assertFalse(json.contains("\"clock\":"))
        assertTrue(json.contains("\"lenses\":[{\"id\":\"back-wide\",\"label\":\"Wide 1x\"}]"))
        assertTrue(json.contains("\"imu\":{\"gravity\":true,\"gyro_hz\":100}"))
        assertTrue(json.contains("\"encoder\":{\"codec\":\"h264\",\"codecName\":\"c2.android.avc.encoder\",\"software\":true"))
        assertTrue(json.contains("\"framesOut\":60,\"dropped\":0"))

        val latestFile = File(probeDir, ProbeApiHandler.LATEST_FILENAME)
        assertTrue(latestFile.isFile)
        assertEquals(json, latestFile.readText(Charsets.UTF_8))
    }

    @Test
    fun runProbePropagatesCameraPermissionFailureWithoutWritingFile() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        val probeDir = File(tempDir, "probes")
        val handler = ProbeApiHandler(
            probeDir = probeDir,
            ensureCameraPermission = {
                throw FlutterError("camera.permission", "Camera permission was denied.", null)
            },
            scanCapabilities = { SAMPLE_CAPABILITY_JSON },
            benchmarkEncoder = { ProbeEncoderResult() },
            shareText = { _, _ -> },
            ioDispatcher = dispatcher,
            streamDispatcher = dispatcher,
        )

        try {
            handler.runProbe()
            fail("Expected FlutterError")
        } catch (e: FlutterError) {
            assertEquals("camera.permission", e.code)
        }
        assertFalse(File(probeDir, ProbeApiHandler.LATEST_FILENAME).exists())
    }

    @Test
    fun hostClockNsReturnsInjectedMonotonicClock() {
        var now = 9_000_000_000L
        val handler = ProbeApiHandler(
            probeDir = File(tempDir, "probes"),
            ensureCameraPermission = {},
            scanCapabilities = { "{}" },
            clockNs = { now },
            shareText = { _, _ -> },
        )
        assertEquals(9_000_000_000L, handler.hostClockNs())
        now = 9_016_666_667L
        assertEquals(9_016_666_667L, handler.hostClockNs())
    }

    @Test
    fun saveProbeReportAndShareProbeFileRoundTrip() {
        var sharedSubject = ""
        var sharedBody = ""
        val handler = ProbeApiHandler(
            probeDir = File(tempDir, "probes"),
            ensureCameraPermission = {},
            scanCapabilities = { "{}" },
            shareText = { subject, body ->
                sharedSubject = subject
                sharedBody = body
            },
        )
        val payload = "{\"platform\":\"android\",\"ok\":true}"
        val savedPath = handler.saveProbeReport(payload)
        assertTrue(savedPath.endsWith(ProbeApiHandler.REPORT_FILENAME))
        assertEquals(payload, File(savedPath).readText(Charsets.UTF_8))

        handler.shareProbeFile(savedPath)
        assertEquals(ProbeApiHandler.SHARE_SUBJECT, sharedSubject)
        assertEquals(payload, sharedBody)
    }

    @Test
    fun shareProbeFileThrowsFlutterErrorWhenFileMissingOrOutsideProbeDir() {
        var launched = false
        val probeDir = File(tempDir, "probes").apply { mkdirs() }
        val outside = File(tempDir, "secret.txt").apply { writeText("do-not-share", Charsets.UTF_8) }
        val handler = ProbeApiHandler(
            probeDir = probeDir,
            ensureCameraPermission = {},
            scanCapabilities = { "{}" },
            shareText = { _, _ -> launched = true },
        )
        for (badPath in listOf(
            File(probeDir, "missing.json").absolutePath,
            outside.absolutePath,
            File(probeDir, "../secret.txt").path,
        )) {
            try {
                handler.shareProbeFile(badPath)
                fail("Expected FlutterError for $badPath")
            } catch (e: FlutterError) {
                assertEquals("probe.share", e.code)
            }
        }
        assertFalse(launched)
    }

    @Test
    fun streamProbeFramesEmitsExpectedCountSeqAndPayloadSize() = runTest {
        val dispatcher = UnconfinedTestDispatcher(testScheduler)
        var clock = 1_000_000_000L
        val handler = ProbeApiHandler(
            probeDir = File(tempDir, "probes"),
            ensureCameraPermission = {},
            scanCapabilities = { "{}" },
            clockNs = {
                clock += 5_000_000L
                clock
            },
            shareText = { _, _ -> },
            ioDispatcher = dispatcher,
            streamDispatcher = dispatcher,
            frameIntervalNs = 16_666_667L,
        )

        val frames = handler.streamProbeFrames(frameCount = 5L, frameBytes = 128L).toList()
        assertEquals(5, frames.size)
        for (i in frames.indices) {
            assertEquals(i.toLong(), frames[i].seq)
            assertEquals(128, frames[i].payload.size)
            assertEquals(0xA5.toByte(), frames[i].payload[0])
            assertTrue(frames[i].timestampNs > 1_000_000_000L)
        }
        assertEquals(0, handler.streamProbeFrames(0L, 64L).toList().size)
    }

    @Test
    fun selectBenchmarkConfigRespectsHardwareAndSoftwareLimits() {
        val hw4k = ProbeEncoder.selectBenchmarkConfig(software = false) { w, h, f ->
            w <= 3840 && h <= 2160 && f <= 60
        }
        assertEquals(3840, hw4k.width)
        assertEquals(2160, hw4k.height)
        assertEquals(60, hw4k.fps)
        assertFalse(hw4k.software)

        val hw1080 = ProbeEncoder.selectBenchmarkConfig(software = false) { w, h, f ->
            w <= 1920 && h <= 1080 && f <= 30
        }
        assertEquals(1920, hw1080.width)
        assertEquals(1080, hw1080.height)
        assertEquals(30, hw1080.fps)

        val sw720 = ProbeEncoder.selectBenchmarkConfig(software = true) { w, h, f ->
            w <= 1280 && h <= 720 && f <= 30
        }
        assertEquals(1280, sw720.width)
        assertEquals(720, sw720.height)
        assertEquals(30, sw720.fps)
        assertTrue(sw720.software)
    }

    @Test
    fun buildProbeJsonIncludesErrorWhenEncoderUnavailable() {
        val json = ProbeEncoder.buildProbeJson(
            capabilityJson = SAMPLE_CAPABILITY_JSON,
            encoder = ProbeEncoderResult(error = "No H.264 encoder \"found\""),
            cameraAuth = "authorized",
        )
        assertTrue(json.contains("\"error\":\"No H.264 encoder \\\"found\\\"\""))
        assertTrue(json.contains("\"device\":{"))
        assertTrue(json.contains("\"imu\":{\"gravity\":true,\"gyro_hz\":100}"))
    }

    companion object {
        private const val SAMPLE_CAPABILITY_JSON =
            "{\"type\":\"hello\",\"app\":\"0.3.1\",\"protocol\":3,\"shared\":\"unknown\"," +
                "\"phoneId\":\"abc\",\"device\":{\"platform\":\"android\",\"model\":\"Pixel 7\"," +
                "\"os\":\"15\",\"name\":\"Pixel\"},\"clock\":\"sensor\",\"expires_days\":null," +
                "\"lenses\":[{\"id\":\"back-wide\",\"label\":\"Wide 1x\"}]," +
                "\"encoders\":[{\"codec\":\"h264\",\"profile\":\"high\",\"max\":{\"w\":1920,\"h\":1080,\"fps\":60,\"mbps\":40}}]," +
                "\"imu\":{\"gravity\":true,\"gyro_hz\":100},\"status\":[\"thermal\",\"battery\",\"storage\"]}"
    }
}
