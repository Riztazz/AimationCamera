import '../frame_header.dart';
import '../protocol.dart';

/// Picture size of the simulated camera, with the fixed pinhole the simulator stamps on each frame.
final class SimVideo {
  final int widthPx;
  final int heightPx;

  const SimVideo({required this.widthPx, required this.heightPx});

  /// Focal length in pixels, 0.75 of the width, the same on both axes.
  double get focalPx => 0.75 * widthPx;
}

/// Default IMU profile for simulated frames and 100 Hz calibration gyro batches.
final class SimImuConfig {
  /// Unit gravity vector `(x, y, z)` in phone frame (default `(0, -1, 0)`).
  final (double, double, double) gravity;

  /// Simulated angular velocity around the phone Y axis in rad/s (default `0.0`).
  final double panningRadPerS;

  /// Creates an IMU simulation profile.
  const SimImuConfig({
    this.gravity = (0.0, -1.0, 0.0),
    this.panningRadPerS = 0.0,
  });

  /// Angular velocity vector `(x, y, z)` in rad/s.
  (double, double, double) get rotationRate => (0.0, panningRadPerS, 0.0);
}

/// Flags of a simulated video frame when all controls are locked, intrinsics and IMU valid.
const int simFrameFlags =
    FrameFlag.exposureLocked |
    FrameFlag.focusLocked |
    FrameFlag.whiteBalanceLocked |
    FrameFlag.intrinsicsValid |
    FrameFlag.imuValid;

/// Header of one simulated parameter-sets, key, or delta frame with Protocol v2 IMU vectors.
FrameHeader simVideoHeader({
  required int protocol,
  int stream = liveMediaStream,
  required FrameKind kind,
  required int flags,
  required int seq,
  required int frameIndex,
  required int captureTimeNs,
  required SimVideo video,
  required int payloadBytes,
  (double, double, double) gravity = (0.0, -1.0, 0.0),
  (double, double, double) rotationRateRadPerS = (0.0, 0.0, 0.0),
}) => FrameHeader(
  version: protocol,
  stream: stream,
  kind: kind,
  flags: flags,
  seq: seq,
  frameIndex: frameIndex,
  captureTimeNs: captureTimeNs,
  exposureNs: 4000000,
  iso: 320.0,
  lensPosition: 0.5,
  fx: video.focalPx,
  fy: video.focalPx,
  cx: video.widthPx / 2.0,
  cy: video.heightPx / 2.0,
  zoom: 1.0,
  widthPx: video.widthPx,
  heightPx: video.heightPx,
  gravity: gravity,
  rotationRateRadPerS: rotationRateRadPerS,
  payloadBytes: payloadBytes,
);
