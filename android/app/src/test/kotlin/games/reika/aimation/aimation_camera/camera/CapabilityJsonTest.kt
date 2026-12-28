package games.reika.aimation.aimation_camera.camera

import games.reika.aimation.aimation_camera.camera.scan.LensCatalog
import games.reika.aimation.aimation_camera.camera.scan.LensFacing
import games.reika.aimation.aimation_camera.camera.scan.ModeSpec
import games.reika.aimation.aimation_camera.camera.scan.RawCameraDescriptor
import games.reika.aimation.aimation_camera.camera.scan.RawDepthMode
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CapabilityJsonTest {
    @Test
    fun helloJsonMatchesProtocolV3KeyOrderWithDepthAndHevc() {
        val lenses = LensCatalog.resolve(
            listOf(
                RawCameraDescriptor(
                    cameraId = "0",
                    facing = LensFacing.BACK,
                    sensorOrientationDeg = 90,
                    focalLengthMm = 4.2,
                    sensorWidthMm = 5.6,
                    sensorHeightMm = 4.2,
                    supportedModes = listOf(
                        ModeSpec(1280, 720, listOf(30, 60)),
                        ModeSpec(1920, 1080, listOf(30, 60)),
                        ModeSpec(3840, 2160, listOf(30, 60)),
                    ),
                    depthModes = listOf(RawDepthMode(320, 240, 30)),
                    shutterRangeNs = 20_000L..333_333_333L,
                    isoRange = 50..3200,
                    focus = listOf("auto", "locked", "position"),
                    whiteBalance = listOf("auto", "locked"),
                    stabilizationOff = true,
                    intrinsics = "per-frame",
                    distortion = false,
                    torch = true,
                ),
            ),
        )
        val json = CapabilityJson.encode(
            CapabilityReportData(
                appVersion = "0.3.1",
                phoneId = "0b9e7d1c-2f4a-4c8e-b6d3-5a1f9e2c7b40",
                device = DeviceDescriptor("android", "Pixel 7", "16", "Pixel"),
                clock = "sensor",
                lenses = lenses,
                encoders = listOf(EncoderSpec("h264", "high", 1920, 1080, 60, 40)),
                hasHevc = true,
                hasGravity = true,
                gyroHz = 100,
            ),
        )

        val expectedPrefix =
            "{\"type\":\"hello\",\"app\":\"0.3.1\",\"protocol\":3,\"shared\":\"unknown\"," +
                "\"phoneId\":\"0b9e7d1c-2f4a-4c8e-b6d3-5a1f9e2c7b40\"," +
                "\"device\":{\"platform\":\"android\",\"model\":\"Pixel 7\",\"os\":\"16\",\"name\":\"Pixel\"}," +
                "\"clock\":\"sensor\",\"expires_days\":null,\"lenses\":[{"
        assertTrue("Unexpected prefix: $json", json.startsWith(expectedPrefix))
        assertTrue(json.contains("\"id\":\"back-wide\",\"label\":\"Wide 1x\",\"position\":\"back\",\"sensorOrientation_deg\":90"))
        assertTrue(json.contains("\"shutter_ns\":[20000,333333333],\"iso\":[50,3200]"))
        assertTrue(
            json.contains(
                "\"depth\":{\"kind\":\"tof\",\"modes\":[" +
                    "{\"w\":1280,\"h\":720,\"fps\":[30],\"depthW\":320,\"depthH\":180,\"maxDepthFps\":30}," +
                    "{\"w\":1920,\"h\":1080,\"fps\":[30],\"depthW\":320,\"depthH\":180,\"maxDepthFps\":30}]}",
            ),
        )
        assertTrue(json.contains("\"encoders\":[{\"codec\":\"h264\",\"profile\":\"high\",\"max\":{\"w\":1920,\"h\":1080,\"fps\":60,\"mbps\":40}}]"))
        assertTrue(json.contains("\"notUsedYet\":{\"encoders\":[{\"codec\":\"hevc\",\"profile\":\"main\"}]}"))
        assertTrue(json.endsWith(",\"imu\":{\"gravity\":true,\"gyro_hz\":100},\"status\":[\"thermal\",\"battery\",\"storage\"]}"))
    }

    @Test
    fun helloJsonOmitsOptionalFieldsWhenAbsentAndEscapesStrings() {
        val lenses = LensCatalog.resolve(
            listOf(
                RawCameraDescriptor(
                    cameraId = "0",
                    facing = LensFacing.BACK,
                    sensorOrientationDeg = 90,
                    focalLengthMm = 4.2,
                    sensorWidthMm = 5.6,
                    sensorHeightMm = 4.2,
                    supportedModes = listOf(ModeSpec(1280, 720, listOf(30))),
                ),
            ),
        )
        val json = CapabilityJson.encode(
            CapabilityReportData(
                appVersion = "0.3.1",
                phoneId = "id-1",
                device = DeviceDescriptor("android", "Emu \"1\"", "15", "Dev\\Name"),
                clock = "unknown",
                lenses = lenses,
                encoders = listOf(EncoderSpec("h264", "baseline", 1280, 720, 30, 12)),
                hasHevc = false,
                hasGravity = false,
                gyroHz = 0,
            ),
        )
        assertTrue(json.contains("\"model\":\"Emu \\\"1\\\"\""))
        assertTrue(json.contains("\"name\":\"Dev\\\\Name\""))
        assertTrue(json.contains("\"clock\":\"unknown\""))
        assertFalse(json.contains("\"shutter_ns\""))
        assertFalse(json.contains("\"iso\""))
        assertFalse(json.contains("\"depth\""))
        assertFalse(json.contains("\"notUsedYet\""))
        assertTrue(json.endsWith(",\"imu\":{\"gravity\":false,\"gyro_hz\":0},\"status\":[\"thermal\",\"battery\",\"storage\"]}"))
    }

    @Test
    fun aimTexturePreviewSelectionPrefers720pAndCapsBelow4k() {
        val sizes = listOf(
            640 to 480,
            960 to 540,
            1280 to 720,
            1920 to 1080,
            3840 to 2160,
        )
        assertEquals(1280 to 720, AimTexture.selectPreviewSize(sizes, 3840, 2160))
        assertEquals(1280 to 720, AimTexture.selectPreviewSize(sizes, 1920, 1080))
        assertEquals(1280 to 720, AimTexture.selectPreviewSize(sizes, 1280, 720))

        // Falls back to <= 1920x1080 when no <= 1280 matching aspect exists.
        assertEquals(
            1920 to 1080,
            AimTexture.selectPreviewSize(listOf(640 to 480, 1920 to 1080, 3840 to 2160), 3840, 2160),
        )
    }
}
