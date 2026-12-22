import 'dart:typed_data';

import 'protocol.dart';
import 'result.dart';

/// Pixel encoding carried in byte 4 of the 16-byte AIMD depth payload subheader.
enum AimdFormat {
  /// Row-major `uint16_le` millimetres (`0` = invalid).
  uint16Mm(1, 2),

  /// Planar `uint16_le` millimetres followed by `uint8` confidence (`0..255`).
  uint16MmConfU8(2, 3);

  /// Wire byte value.
  final int wire;

  /// Bytes per pixel in uncompressed storage.
  final int bytesPerPixel;

  const AimdFormat(this.wire, this.bytesPerPixel);

  /// Decodes a wire byte into an [AimdFormat], or null when unknown.
  static AimdFormat? fromWire(int value) => switch (value) {
    1 => AimdFormat.uint16Mm,
    2 => AimdFormat.uint16MmConfU8,
    _ => null,
  };
}

/// Payload compression carried in byte 5 of the 16-byte AIMD subheader.
enum AimdCompression {
  /// Uncompressed little-endian depth bytes.
  raw(0),

  /// RFC 1950 zlib-compressed depth bytes.
  zlib(1);

  /// Wire byte value.
  final int wire;

  const AimdCompression(this.wire);

  /// Decodes a wire byte into an [AimdCompression], or null when unknown.
  static AimdCompression? fromWire(int value) => switch (value) {
    0 => AimdCompression.raw,
    1 => AimdCompression.zlib,
    _ => null,
  };
}

/// Bit masks carried in byte 6 of the 16-byte AIMD subheader; bits 2-7 are zero.
abstract final class AimdDepthFlag {
  /// Depth grid is temporally or spatially filtered (`0` = raw/unfiltered).
  static const int filtered = 1 << 0;

  /// Depth grid is aligned to the active RGB crop and field of view.
  static const int alignedToRgb = 1 << 1;

  /// Reserved bits 2-7 that must be zero.
  static const int reservedMask = 0xFC;
}

/// Depth sensor source kind carried in byte 7 of the 16-byte AIMD subheader.
enum AimdSourceKind {
  /// LiDAR scanner.
  lidar(1, 'lidar'),

  /// Time-of-flight depth camera.
  tof(2, 'tof'),

  /// Stereo or multi-view stereo depth.
  stereoMvs(3, 'stereo_mvs');

  /// Wire byte value.
  final int wire;

  /// Canonical wire string name (`lidar`, `tof`, or `stereo_mvs`).
  final String nameWire;

  const AimdSourceKind(this.wire, this.nameWire);

  /// Decodes a wire byte into an [AimdSourceKind], or null when unknown.
  static AimdSourceKind? fromWire(int value) => switch (value) {
    1 => AimdSourceKind.lidar,
    2 => AimdSourceKind.tof,
    3 => AimdSourceKind.stereoMvs,
    _ => null,
  };
}

/// Decoded 16-byte little-endian AIMD depth payload subheader.
final class AimdHeader {
  /// Pixel encoding.
  final AimdFormat format;

  /// Payload compression mode.
  final AimdCompression compression;

  /// Bit mask of [AimdDepthFlag] bits.
  final int depthFlags;

  /// Depth sensor source kind.
  final AimdSourceKind sourceKind;

  /// Depth grid width in pixels.
  final int widthPx;

  /// Depth grid height in pixels.
  final int heightPx;

  /// Uncompressed payload byte length (`widthPx * heightPx * format.bytesPerPixel`).
  final int uncompressedBytes;

  /// Creates an AIMD subheader.
  const AimdHeader({
    required this.format,
    required this.compression,
    required this.depthFlags,
    required this.sourceKind,
    required this.widthPx,
    required this.heightPx,
    required this.uncompressedBytes,
  });

  /// Encodes this subheader into its 16-byte little-endian wire layout.
  Uint8List encode() {
    final out = Uint8List(aimdHeaderBytes);
    final data = ByteData.sublistView(out);
    for (var i = 0; i < aimdHeaderMagic.length; i++) {
      out[i] = aimdHeaderMagic[i];
    }
    data.setUint8(4, format.wire);
    data.setUint8(5, compression.wire);
    data.setUint8(6, depthFlags);
    data.setUint8(7, sourceKind.wire);
    data.setUint16(8, widthPx, Endian.little);
    data.setUint16(10, heightPx, Endian.little);
    data.setUint32(12, uncompressedBytes, Endian.little);
    return out;
  }

  /// Decodes and validates a 16-byte little-endian AIMD subheader.
  static Result<AimdHeader> decode(Uint8List bytes) {
    if (bytes.length < aimdHeaderBytes) {
      return _aimdErr(
        'phone.depth.short',
        'AIMD subheader has ${bytes.length} bytes; expected at least $aimdHeaderBytes.',
        'Send a complete 16-byte AIMD subheader followed by depth bytes.',
      );
    }
    for (var i = 0; i < aimdHeaderMagic.length; i++) {
      if (bytes[i] != aimdHeaderMagic[i]) {
        return _aimdErr(
          'phone.depth.magic',
          'AIMD subheader magic does not match AIMD.',
          'Check FrameKind.depth payload framing on the sender.',
        );
      }
    }
    final data = ByteData.sublistView(bytes, 0, aimdHeaderBytes);
    final rawFormat = data.getUint8(4);
    final format = AimdFormat.fromWire(rawFormat);
    if (format == null) {
      return _aimdErr(
        'phone.depth.format',
        'AIMD depth format $rawFormat is unknown.',
        'Use format 1 (uint16_le mm) or 2 (uint16_le mm + uint8 conf).',
      );
    }
    final rawComp = data.getUint8(5);
    final compression = AimdCompression.fromWire(rawComp);
    if (compression == null) {
      return _aimdErr(
        'phone.depth.compression',
        'AIMD compression $rawComp is unknown.',
        'Use compression 0 (raw) or 1 (zlib RFC 1950).',
      );
    }
    final depthFlags = data.getUint8(6);
    final rawSource = data.getUint8(7);
    final sourceKind = AimdSourceKind.fromWire(rawSource);
    if (sourceKind == null) {
      return _aimdErr(
        'phone.depth.source',
        'AIMD sourceKind $rawSource is unknown.',
        'Use sourceKind 1 (lidar), 2 (tof), or 3 (stereo_mvs).',
      );
    }
    final header = AimdHeader(
      format: format,
      compression: compression,
      depthFlags: depthFlags,
      sourceKind: sourceKind,
      widthPx: data.getUint16(8, Endian.little),
      heightPx: data.getUint16(10, Endian.little),
      uncompressedBytes: data.getUint32(12, Endian.little),
    );
    if (validateAimdHeader(header) case final Err<void> err) {
      return err.retype();
    }
    return Ok(header);
  }
}

/// Validates [header] dimensions, flags, and bounded `uncompressedBytes` invariants.
Result<void> validateAimdHeader(AimdHeader header) {
  if ((header.depthFlags & AimdDepthFlag.reservedMask) != 0) {
    return _aimdErr(
      'phone.depth.flags',
      'AIMD depthFlags has reserved bits set (0x${header.depthFlags.toRadixString(16)}).',
      'Clear reserved bits 2-7 of AIMD depthFlags.',
    );
  }
  if (header.widthPx <= 0 ||
      header.heightPx <= 0 ||
      header.widthPx > 0xFFFF ||
      header.heightPx > 0xFFFF) {
    return _aimdErr(
      'phone.depth.dims',
      'AIMD depth dimensions ${header.widthPx}x${header.heightPx} must be positive 16-bit integers.',
      'Send a non-empty depth grid matching FrameHeader width and height.',
    );
  }
  final expected =
      header.widthPx * header.heightPx * header.format.bytesPerPixel;
  if (expected > maxAimdUncompressedBytes) {
    return _aimdErr(
      'phone.depth.size',
      'AIMD uncompressed byte count $expected exceeds the $maxAimdUncompressedBytes byte limit.',
      'Reduce the depth grid dimensions within the protocol limit.',
    );
  }
  if (header.uncompressedBytes != expected) {
    return _aimdErr(
      'phone.depth.size',
      'AIMD uncompressedBytes is ${header.uncompressedBytes}, expected $expected for ${header.widthPx}x${header.heightPx} format ${header.format.wire}.',
      'Set uncompressedBytes to width * height * bytesPerPixel.',
    );
  }
  return const Ok(null);
}

Err<T> _aimdErr<T>(String id, String message, String fix) =>
    Err<T>(id: id, message: message, fix: fix);
