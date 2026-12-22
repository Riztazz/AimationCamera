import 'dart:math' as math;
import 'dart:typed_data';

import '../aimd_frame.dart';
import '../frame_header.dart';
import '../protocol.dart';
import '../result.dart';

/// Default synthetic depth grid width in pixels.
const int simDepthWidthPx = 320;

/// Default synthetic depth grid height in pixels.
const int simDepthHeightPx = 180;

/// Decoupled depth frame rate while idle (live preview depth).
const int simIdleDepthFps = 15;

/// Decoupled depth frame rate while recording a take.
const int simRecordDepthFps = 30;

/// Generates one synthetic 320x180 `uint16_le` mm depth frame (moving silhouette + floor plane)
/// encoded as an `AIMD` zlib payload with `sourceKind = lidar`.
Uint8List generateSyntheticDepthPayload({
  required int depthFrameIndex,
  int widthPx = simDepthWidthPx,
  int heightPx = simDepthHeightPx,
}) {
  final raw = Uint8List(widthPx * heightPx * 2);
  final data = ByteData.sublistView(raw);

  final phase = depthFrameIndex * 0.12;
  final bodyCx = widthPx * (0.5 + 0.18 * math.sin(phase));
  final bodyDepthMm = (1950.0 + 200.0 * math.cos(depthFrameIndex * 0.08))
      .round();
  final headCy = heightPx * 0.28;
  final headR = heightPx * 0.09;
  final torsoTop = heightPx * 0.37;
  final torsoBottom = heightPx * 0.78;
  final torsoHalfW = widthPx * 0.085;
  final horizonY = (heightPx * 0.58).round();

  for (var y = 0; y < heightPx; y++) {
    final rowOffset = y * widthPx;
    final int bgMm;
    if (y < 8) {
      bgMm = 0; // Invalid sky/far border pixels.
    } else if (y >= horizonY) {
      final t = (y - horizonY) / math.max(1, heightPx - 1 - horizonY);
      bgMm = (3600.0 - 2200.0 * t).round();
    } else {
      bgMm = 4500;
    }

    for (var x = 0; x < widthPx; x++) {
      var depthMm = bgMm;
      final dx = x - bodyCx;
      final dyHead = y - headCy;
      final inHead = dx * dx + dyHead * dyHead <= headR * headR;
      final inTorso =
          y >= torsoTop && y <= torsoBottom && dx.abs() <= torsoHalfW;
      if (inHead || inTorso) {
        final curvature = ((dx * dx) / math.max(1.0, torsoHalfW * torsoHalfW))
            .clamp(0.0, 1.0);
        depthMm = bodyDepthMm + (120.0 * curvature).round();
      }
      data.setUint16((rowOffset + x) * 2, depthMm, Endian.little);
    }
  }

  final header = AimdHeader(
    format: AimdFormat.uint16Mm,
    compression: AimdCompression.zlib,
    depthFlags: AimdDepthFlag.alignedToRgb,
    sourceKind: AimdSourceKind.lidar,
    widthPx: widthPx,
    heightPx: heightPx,
    uncompressedBytes: raw.length,
  );
  return switch (AimdCodec.encode(header, raw)) {
    Ok(:final value) => value,
    Err(:final message) => throw StateError(message),
  };
}

/// Builds a Protocol v3 `FrameKind.depth` 96-byte AIMF header for the synthetic depth grid.
FrameHeader simDepthHeader({
  required int protocol,
  int stream = liveMediaStream,
  required int flags,
  required int seq,
  required int nearestRgbFrameIndex,
  required int captureTimeNs,
  required int payloadBytes,
  int widthPx = simDepthWidthPx,
  int heightPx = simDepthHeightPx,
  (double, double, double) gravity = (0.0, -1.0, 0.0),
  (double, double, double) rotationRateRadPerS = (0.0, 0.0, 0.0),
}) {
  final focalPx = 0.75 * widthPx;
  return FrameHeader(
    version: protocol,
    stream: stream,
    kind: FrameKind.depth,
    flags: flags,
    seq: seq,
    frameIndex: nearestRgbFrameIndex,
    captureTimeNs: captureTimeNs,
    exposureNs: 0,
    iso: 0.0,
    lensPosition: 0.0,
    fx: focalPx,
    fy: focalPx,
    cx: widthPx / 2.0,
    cy: heightPx / 2.0,
    zoom: 1.0,
    widthPx: widthPx,
    heightPx: heightPx,
    gravity: gravity,
    rotationRateRadPerS: rotationRateRadPerS,
    payloadBytes: payloadBytes,
  );
}
