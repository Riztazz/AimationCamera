import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/data/camera_api.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'ios/Runner/CameraApi.g.swift',
    swiftOptions: SwiftOptions(),
    kotlinOut: 'android/app/src/main/kotlin/games/reika/aimation/aimation_camera/CameraApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'games.reika.aimation.aimation_camera',
    ),
  ),
)
/// One encoded frame chunk sent over the C1 probe stream.
class ProbeFrame {
  ProbeFrame({
    required this.seq,
    required this.timestampNs,
    required this.payload,
  });

  final int seq;
  final int timestampNs;
  final Uint8List payload;
}

/// Native camera lens summary including physical sensor mounting orientation.
class LensInfo {
  LensInfo({
    required this.id,
    required this.label,
    required this.position,
    required this.sensorOrientationDeg,
  });

  final String id;
  final String label;
  final String position;
  final int sensorOrientationDeg;
}

/// Camera stream configuration sent from Dart to native code.
class CameraConfig {
  CameraConfig({
    required this.lens,
    required this.width,
    required this.height,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
    this.depth = false,
    this.depthFps,
  });

  final String lens;
  final int width;
  final int height;
  final int fps;
  final int mbps;
  final int keyIntervalS;
  final bool depth;
  final int? depthFps;
}

/// Live camera control overrides sent from Dart to native code.
class CameraControls {
  CameraControls({
    this.zoom,
    this.focusMode,
    this.focusPosition,
    this.shutterMode,
    this.shutterCapS,
    this.shutterFixedS,
    this.isoMode,
    this.isoValue,
    this.whiteBalanceMode,
    this.torch,
  });

  final double? zoom;
  final String? focusMode;
  final double? focusPosition;
  final String? shutterMode;
  final double? shutterCapS;
  final double? shutterFixedS;
  final String? isoMode;
  final int? isoValue;
  final String? whiteBalanceMode;
  final bool? torch;
}

/// One encoded H.264 frame with every field of the 96-byte AIMF frame header.
class EncodedFrame {
  EncodedFrame({
    required this.stream,
    required this.kind,
    required this.flags,
    required this.frameIndex,
    required this.captureTimeNs,
    required this.exposureNs,
    required this.iso,
    required this.lensPosition,
    required this.fx,
    required this.fy,
    required this.cx,
    required this.cy,
    required this.zoom,
    required this.width,
    required this.height,
    required this.gravityX,
    required this.gravityY,
    required this.gravityZ,
    required this.rotationRateX,
    required this.rotationRateY,
    required this.rotationRateZ,
    required this.bytes,
  });

  final int stream;
  final int kind;
  final int flags;
  final int frameIndex;
  final int captureTimeNs;
  final int exposureNs;
  final double iso;
  final double lensPosition;
  final double fx;
  final double fy;
  final double cx;
  final double cy;
  final double zoom;
  final int width;
  final int height;
  final double gravityX;
  final double gravityY;
  final double gravityZ;
  final double rotationRateX;
  final double rotationRateY;
  final double rotationRateZ;
  final Uint8List bytes;
}

/// One 100 Hz gyroscope sample emitted during IMU calibration.
class CalibrationGyroSample {
  CalibrationGyroSample({
    required this.timestampNs,
    required this.x,
    required this.y,
    required this.z,
  });

  final int timestampNs;
  final double x;
  final double y;
  final double z;
}

/// Batch of 100 Hz gyroscope samples sent over the calibration gyro stream.
class CalibrationGyroBatch {
  CalibrationGyroBatch({required this.samples});

  final List<CalibrationGyroSample> samples;
}

/// Live device telemetry read from native platform APIs.
class DeviceStatus {
  DeviceStatus({
    this.batteryPercent,
    required this.charging,
    required this.thermalState,
    required this.freeStorageMb,
  });

  final int? batteryPercent;
  final bool charging;
  final String thermalState;
  final int freeStorageMb;
}

/// One on-device double-clap detector event or metered audio level update.
class ClapDetectorEvent {
  ClapDetectorEvent({
    required this.triggered,
    required this.awaitingSecondClap,
    required this.level01,
  });

  final bool triggered;
  final bool awaitingSecondClap;
  final double level01;
}

/// Host API implemented in Swift on iOS for the C1 hardware probe.
@HostApi()
abstract class ProbeHostApi {
  /// Runs the lens, intrinsics, and 4K60 VTCompressionSession probe.
  /// Returns a JSON object string and writes a copy to Documents.
  @async
  String runProbe();

  /// Returns CMClockGetHostTimeClock() time in nanoseconds.
  int hostClockNs();

  /// Writes the complete merged probe JSON to Documents and returns the path.
  String saveProbeReport(String json);

  /// Presents the iOS share sheet for the file at [path].
  void shareProbeFile(String path);

  /// Streams [frameCount] frames of [frameBytes] bytes at 60 fps.
  Stream<ProbeFrame> streamProbeFrames(int frameCount, int frameBytes);
}

/// Host API implemented in native code (C4 on iOS) for live camera capture.
@HostApi()
abstract class CameraApi {
  /// Scans device cameras, encoders, and sensors; returns capability JSON.
  @async
  String scan();

  /// Lists discovered camera lenses with their physical sensor mounting orientation.
  @async
  List<LensInfo> listLenses();

  /// Applies lens, resolution, frame rate, and encoder settings; returns settings JSON.
  @async
  String configure(CameraConfig config);

  /// Applies live exposure, focus, white balance, zoom, or torch; returns settings JSON.
  @async
  String set(CameraControls controls);

  /// Starts camera capture and encoding.
  @async
  void start();

  /// Stops camera capture and encoding.
  @async
  void stop();

  /// Marks recording start and optionally engages AE/AF/AWB [autoLock].
  @async
  void startRecording(bool autoLock);

  /// Marks recording stop and releases any recording-scoped autoLock.
  @async
  void stopRecording();

  /// Pauses or resumes live camera encoding for exclusive offline upload mode.
  @async
  void setStreamingPaused(bool paused);

  /// Enables or disables 100 Hz gyroscope calibration sampling.
  @async
  void setCalibrationGyro(bool enabled);

  /// Marks [path] as excluded from iCloud/platform backup (for persistent TakeStore root).
  @async
  void excludeFromBackup(String path);

  /// Makes the encoder's next frame a key frame, so a take starts at once.
  void requestKeyFrame();

  /// Returns the native steady clock in nanoseconds.
  int hostTimeNs();

  /// Returns the Flutter external texture ID for the aim preview, if registered.
  int? aimTextureId();

  /// Reads battery, charging, thermal state, and free storage on this device.
  @async
  DeviceStatus deviceStatus();

  /// Days until the embedded provisioning profile expires, or null when absent or unreadable.
  int? expiresDays();

  /// Streams encoded H.264 frames with per-frame metadata.
  Stream<EncodedFrame> frames();

  /// Streams batched 100 Hz gyroscope samples while calibration is active.
  Stream<CalibrationGyroBatch> calibrationGyro();

  /// Streams native camera lifecycle log lines (`warn:...` or `info:...`) for PhoneLog.
  Stream<String> logs();

  /// Starts foreground-only on-device double-clap detection, requesting mic permission if needed.
  @async
  void startClapListener();

  /// Stops double-clap detection and releases the microphone immediately.
  @async
  void stopClapListener();

  /// Streams double-clap triggers and metered audio levels while the clap listener is running.
  Stream<ClapDetectorEvent> clapEvents();
}
