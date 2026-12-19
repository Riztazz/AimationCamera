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

/// Camera stream configuration sent from Dart to native code.
class CameraConfig {
  CameraConfig({
    required this.lens,
    required this.width,
    required this.height,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
  });

  final String lens;
  final int width;
  final int height;
  final int fps;
  final int mbps;
  final int keyIntervalS;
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

  /// Streams native camera lifecycle log lines (`warn:...` or `info:...`) for PhoneLog.
  Stream<String> logs();
}
