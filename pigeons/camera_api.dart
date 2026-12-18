import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/data/camera_api.g.dart',
    dartOptions: DartOptions(),
    swiftOut: 'ios/Runner/CameraApi.g.swift',
    swiftOptions: SwiftOptions(),
  ),
)
/// One encoded frame chunk sent over the probe event channel.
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
