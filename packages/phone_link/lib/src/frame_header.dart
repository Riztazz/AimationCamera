import 'dart:typed_data';

import 'protocol.dart';
import 'result.dart';

/// Media message payload kind carried in byte 6 of the binary frame header.
enum FrameKind {
  /// H.264 SPS + PPS parameter sets.
  parameterSets(0),

  /// H.264 key frame (IDR).
  key(1),

  /// H.264 delta frame.
  delta(2),

  /// End-of-take sentinel with zero payload.
  endOfTake(3);

  /// Wire byte value.
  final int wire;

  const FrameKind(this.wire);

  /// Decodes a wire byte into a [FrameKind], or null when unknown.
  static FrameKind? fromWire(int value) => switch (value) {
    0 => FrameKind.parameterSets,
    1 => FrameKind.key,
    2 => FrameKind.delta,
    3 => FrameKind.endOfTake,
    _ => null,
  };
}

/// Bit masks carried in byte 7 of the binary frame header; bits 6-7 are zero.
abstract final class FrameFlag {
  /// Frame belongs to an active recording.
  static const int recorded = 1 << 0;

  /// Exposure is locked.
  static const int exposureLocked = 1 << 1;

  /// Focus is locked.
  static const int focusLocked = 1 << 2;

  /// White balance is locked.
  static const int whiteBalanceLocked = 1 << 3;

  /// Camera intrinsics (fx, fy, cx, cy) are valid.
  static const int intrinsicsValid = 1 << 4;

  /// IMU gravity and rotation rate are valid.
  static const int imuValid = 1 << 5;

  /// Reserved bits 6-7 that must be zero.
  static const int reservedMask = 0xC0;
}

/// Decoded 96-byte binary frame header preceding each H.264 Annex B payload.
final class FrameHeader {
  /// Protocol version (equals [linkProtocol]).
  final int version;

  /// Stream index (`0` = main camera).
  final int stream;

  /// Payload kind.
  final FrameKind kind;

  /// Bit mask of [FrameFlag] bits.
  final int flags;

  /// Monotonic media message sequence number starting at 1.
  final int seq;

  /// Camera frame index starting at 0; gaps mark dropped frames.
  final int frameIndex;

  /// Phone monotonic capture timestamp in nanoseconds.
  final int captureTimeNs;

  /// Exposure duration in nanoseconds.
  final int exposureNs;

  /// Sensor ISO (IEEE 754 binary32 on the wire).
  final double iso;

  /// Focus lens position (binary32 on the wire).
  final double lensPosition;

  /// Horizontal focal length in pixels.
  final double fx;

  /// Vertical focal length in pixels.
  final double fy;

  /// Principal point X in pixels.
  final double cx;

  /// Principal point Y in pixels.
  final double cy;

  /// Zoom factor.
  final double zoom;

  /// Frame width in pixels.
  final int widthPx;

  /// Frame height in pixels.
  final int heightPx;

  /// Unit gravity vector `(x, y, z)` in phone frame.
  final (double, double, double) gravity;

  /// Angular velocity `(x, y, z)` in rad/s in phone frame.
  final (double, double, double) rotationRateRadPerS;

  /// Byte length of the H.264 Annex B payload following this header.
  final int payloadBytes;

  /// Creates a binary frame header.
  const FrameHeader({
    this.version = linkProtocol,
    this.stream = 0,
    required this.kind,
    required this.flags,
    required this.seq,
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
    required this.widthPx,
    required this.heightPx,
    required this.gravity,
    required this.rotationRateRadPerS,
    required this.payloadBytes,
  });

  /// Encodes this header into its 96-byte little-endian wire layout.
  Uint8List encode() {
    final out = Uint8List(frameHeaderBytes);
    final data = ByteData.sublistView(out);
    for (var i = 0; i < frameHeaderMagic.length; i++) {
      out[i] = frameHeaderMagic[i];
    }
    data.setUint8(4, version);
    data.setUint8(5, stream);
    data.setUint8(6, kind.wire);
    data.setUint8(7, flags);
    data.setUint64(8, seq, Endian.little);
    data.setUint64(16, frameIndex, Endian.little);
    data.setInt64(24, captureTimeNs, Endian.little);
    data.setUint32(32, exposureNs, Endian.little);
    data.setFloat32(36, iso, Endian.little);
    data.setFloat32(40, lensPosition, Endian.little);
    data.setFloat32(44, fx, Endian.little);
    data.setFloat32(48, fy, Endian.little);
    data.setFloat32(52, cx, Endian.little);
    data.setFloat32(56, cy, Endian.little);
    data.setFloat32(60, zoom, Endian.little);
    data.setUint16(64, widthPx, Endian.little);
    data.setUint16(66, heightPx, Endian.little);
    data.setFloat32(68, gravity.$1, Endian.little);
    data.setFloat32(72, gravity.$2, Endian.little);
    data.setFloat32(76, gravity.$3, Endian.little);
    data.setFloat32(80, rotationRateRadPerS.$1, Endian.little);
    data.setFloat32(84, rotationRateRadPerS.$2, Endian.little);
    data.setFloat32(88, rotationRateRadPerS.$3, Endian.little);
    data.setUint32(92, payloadBytes, Endian.little);
    return out;
  }

  /// Decodes a 96-byte little-endian binary frame header.
  static Result<FrameHeader> decode(Uint8List bytes) {
    if (bytes.length < frameHeaderBytes) {
      return Err(
        id: 'phone.header.short',
        message:
            'Frame header has ${bytes.length} bytes; expected at least $frameHeaderBytes.',
        fix: 'Check the media WebSocket framing on the sender.',
      );
    }
    for (var i = 0; i < frameHeaderMagic.length; i++) {
      if (bytes[i] != frameHeaderMagic[i]) {
        return const Err(
          id: 'phone.header.magic',
          message: 'Frame header magic does not match AIMF.',
          fix: 'Reconnect so both sides speak the same media stream.',
        );
      }
    }
    final data = ByteData.sublistView(bytes, 0, frameHeaderBytes);
    final version = data.getUint8(4);
    if (version != linkProtocol) {
      return Err(
        id: 'phone.header.version',
        message: 'Frame header version is $version, expected $linkProtocol.',
        fix: 'Update AImation or the phone app so their protocol versions match.',
      );
    }
    final rawKind = data.getUint8(6);
    final kind = FrameKind.fromWire(rawKind);
    if (kind == null) {
      return Err(
        id: 'phone.header.kind',
        message: 'Frame header kind $rawKind is unknown.',
        fix: 'Update AImation or the phone app so their media kinds match.',
      );
    }
    final flags = data.getUint8(7);
    if ((flags & FrameFlag.reservedMask) != 0) {
      return Err(
        id: 'phone.header.flags',
        message:
            'Frame header has reserved flag bits set (0x${flags.toRadixString(16)}).',
        fix: 'Clear reserved flag bits 6-7 on the sender.',
      );
    }
    return Ok(
      FrameHeader(
        version: version,
        stream: data.getUint8(5),
        kind: kind,
        flags: flags,
        seq: data.getUint64(8, Endian.little),
        frameIndex: data.getUint64(16, Endian.little),
        captureTimeNs: data.getInt64(24, Endian.little),
        exposureNs: data.getUint32(32, Endian.little),
        iso: data.getFloat32(36, Endian.little),
        lensPosition: data.getFloat32(40, Endian.little),
        fx: data.getFloat32(44, Endian.little),
        fy: data.getFloat32(48, Endian.little),
        cx: data.getFloat32(52, Endian.little),
        cy: data.getFloat32(56, Endian.little),
        zoom: data.getFloat32(60, Endian.little),
        widthPx: data.getUint16(64, Endian.little),
        heightPx: data.getUint16(66, Endian.little),
        gravity: (
          data.getFloat32(68, Endian.little),
          data.getFloat32(72, Endian.little),
          data.getFloat32(76, Endian.little),
        ),
        rotationRateRadPerS: (
          data.getFloat32(80, Endian.little),
          data.getFloat32(84, Endian.little),
          data.getFloat32(88, Endian.little),
        ),
        payloadBytes: data.getUint32(92, Endian.little),
      ),
    );
  }
}
