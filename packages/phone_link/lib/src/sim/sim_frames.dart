import '../frame_header.dart';

/// Picture size of the simulated camera, with the fixed pinhole the simulator stamps on each frame.
final class SimVideo {
  final int widthPx;
  final int heightPx;

  const SimVideo({required this.widthPx, required this.heightPx});

  /// Focal length in pixels, 0.75 of the width, the same on both axes.
  double get focalPx => 0.75 * widthPx;
}

/// Flags of a simulated video frame: every control locked, intrinsics and IMU valid. [TakeRecorder] adds `recorded`.
const int simFrameFlags =
    FrameFlag.exposureLocked |
    FrameFlag.focusLocked |
    FrameFlag.whiteBalanceLocked |
    FrameFlag.intrinsicsValid |
    FrameFlag.imuValid;

/// Header of one simulated parameter-sets, key or delta frame: 4 ms exposure, ISO 320, gravity (0, -1, 0).
FrameHeader simVideoHeader({
  required int protocol,
  required FrameKind kind,
  required int flags,
  required int seq,
  required int frameIndex,
  required int captureTimeNs,
  required SimVideo video,
  required int payloadBytes,
}) => FrameHeader(
  version: protocol,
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
  gravity: (0.0, -1.0, 0.0),
  rotationRateRadPerS: (0.0, 0.0, 0.0),
  payloadBytes: payloadBytes,
);
