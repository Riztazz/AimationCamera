import 'dart:io';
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
      return Err(
        id: 'phone.depth.short',
        message:
            'AIMD subheader has ${bytes.length} bytes; expected at least $aimdHeaderBytes.',
        fix: 'Send a complete 16-byte AIMD subheader followed by depth bytes.',
      );
    }
    for (var i = 0; i < aimdHeaderMagic.length; i++) {
      if (bytes[i] != aimdHeaderMagic[i]) {
        return const Err(
          id: 'phone.depth.magic',
          message: 'AIMD subheader magic does not match AIMD.',
          fix: 'Check FrameKind.depth payload framing on the sender.',
        );
      }
    }
    final data = ByteData.sublistView(bytes, 0, aimdHeaderBytes);
    final rawFormat = data.getUint8(4);
    final format = AimdFormat.fromWire(rawFormat);
    if (format == null) {
      return Err(
        id: 'phone.depth.format',
        message: 'AIMD depth format $rawFormat is unknown.',
        fix: 'Use format 1 (uint16_le mm) or 2 (uint16_le mm + uint8 conf).',
      );
    }
    final rawComp = data.getUint8(5);
    final compression = AimdCompression.fromWire(rawComp);
    if (compression == null) {
      return Err(
        id: 'phone.depth.compression',
        message: 'AIMD compression $rawComp is unknown.',
        fix: 'Use compression 0 (raw) or 1 (zlib RFC 1950).',
      );
    }
    final depthFlags = data.getUint8(6);
    if ((depthFlags & AimdDepthFlag.reservedMask) != 0) {
      return Err(
        id: 'phone.depth.flags',
        message:
            'AIMD depthFlags has reserved bits set (0x${depthFlags.toRadixString(16)}).',
        fix: 'Clear reserved bits 2-7 of AIMD depthFlags.',
      );
    }
    final rawSource = data.getUint8(7);
    final sourceKind = AimdSourceKind.fromWire(rawSource);
    if (sourceKind == null) {
      return Err(
        id: 'phone.depth.source',
        message: 'AIMD sourceKind $rawSource is unknown.',
        fix: 'Use sourceKind 1 (lidar), 2 (tof), or 3 (stereo_mvs).',
      );
    }
    final widthPx = data.getUint16(8, Endian.little);
    final heightPx = data.getUint16(10, Endian.little);
    final uncompressedBytes = data.getUint32(12, Endian.little);
    final header = AimdHeader(
      format: format,
      compression: compression,
      depthFlags: depthFlags,
      sourceKind: sourceKind,
      widthPx: widthPx,
      heightPx: heightPx,
      uncompressedBytes: uncompressedBytes,
    );
    if (validateAimdHeader(header) case final Err<void> err) {
      return err.retype();
    }
    return Ok(header);
  }
}

/// Validates [header] dimensions, flags, and `uncompressedBytes` invariants.
Result<void> validateAimdHeader(AimdHeader header) {
  if ((header.depthFlags & AimdDepthFlag.reservedMask) != 0) {
    return Err(
      id: 'phone.depth.flags',
      message:
          'AIMD depthFlags has reserved bits set (0x${header.depthFlags.toRadixString(16)}).',
      fix: 'Clear reserved bits 2-7 of AIMD depthFlags.',
    );
  }
  if (header.widthPx <= 0 ||
      header.heightPx <= 0 ||
      header.widthPx > 0xFFFF ||
      header.heightPx > 0xFFFF) {
    return Err(
      id: 'phone.depth.dims',
      message:
          'AIMD depth dimensions ${header.widthPx}x${header.heightPx} must be positive 16-bit integers.',
      fix: 'Send a non-empty depth grid matching FrameHeader width and height.',
    );
  }
  final expected =
      header.widthPx * header.heightPx * header.format.bytesPerPixel;
  if (header.uncompressedBytes != expected) {
    return Err(
      id: 'phone.depth.size',
      message:
          'AIMD uncompressedBytes is ${header.uncompressedBytes}, expected $expected for ${header.widthPx}x${header.heightPx} format ${header.format.wire}.',
      fix: 'Set uncompressedBytes to width * height * bytesPerPixel.',
    );
  }
  return const Ok(null);
}

/// Decoded AIMD depth payload carrying its validated subheader and uncompressed bytes.
final class AimdFrame {
  /// Validated 16-byte AIMD subheader.
  final AimdHeader header;

  /// Uncompressed depth bytes (`widthPx * heightPx * bytesPerPixel`).
  final Uint8List uncompressedData;

  /// Creates a decoded AIMD depth frame.
  const AimdFrame({required this.header, required this.uncompressedData});

  /// Reads row-major `uint16_le` millimetre depth values (`0` = invalid).
  Uint16List decodeDepthMmGrid() {
    final pixels = header.widthPx * header.heightPx;
    final view = ByteData.sublistView(uncompressedData);
    final out = Uint16List(pixels);
    for (var i = 0; i < pixels; i++) {
      out[i] = view.getUint16(i * 2, Endian.little);
    }
    return out;
  }
}

/// Encodes and decodes `FrameKind.depth` AIMD payloads using RFC 1950 zlib (`dart:io`).
abstract final class AimdCodec {
  /// Compresses [raw] with RFC 1950 zlib at [level] (`0..9`).
  static Result<Uint8List> compressZlib(Uint8List raw, {int level = 6}) {
    if (level < 0 || level > 9) {
      return Err(
        id: 'phone.depth.zlib',
        message: 'Invalid zlib compression level $level; expected 0..9.',
        fix: 'Use a zlib compression level between 0 and 9.',
      );
    }
    try {
      final codec = ZLibCodec(level: level);
      final encoded = codec.encode(raw);
      return Ok(encoded is Uint8List ? encoded : Uint8List.fromList(encoded));
    } on Object catch (error) {
      return Err(
        id: 'phone.depth.zlib',
        message: 'zlib compression failed: $error',
        fix: 'Check the depth input buffer and retry.',
      );
    }
  }

  /// Decompresses an RFC 1950 zlib stream and checks exact length [expectedBytes].
  static Result<Uint8List> decompressZlib(
    Uint8List compressed,
    int expectedBytes,
  ) {
    if (compressed.isEmpty) {
      return const Err(
        id: 'phone.depth.zlib',
        message: 'Compressed depth buffer is empty.',
        fix: 'Send a valid RFC 1950 zlib stream for compressed depth frames.',
      );
    }
    try {
      final decoded = zlib.decode(compressed);
      if (decoded.length != expectedBytes) {
        return Err(
          id: 'phone.depth.size',
          message:
              'Decompressed depth payload is ${decoded.length} bytes; expected $expectedBytes.',
          fix: 'Ensure compressed depth bytes expand to uncompressedBytes.',
        );
      }
      return Ok(decoded is Uint8List ? decoded : Uint8List.fromList(decoded));
    } on Object catch (error) {
      return Err(
        id: 'phone.depth.zlib',
        message: 'zlib decompression failed: $error',
        fix: 'Send a complete RFC 1950 zlib stream matching uncompressedBytes.',
      );
    }
  }

  /// Encodes [header] and [uncompressedData] into one `FrameKind.depth` wire payload.
  static Result<Uint8List> encode(
    AimdHeader header,
    Uint8List uncompressedData, {
    int zlibLevel = 6,
  }) {
    if (validateAimdHeader(header) case final Err<void> err) {
      return err.retype();
    }
    if (uncompressedData.length != header.uncompressedBytes) {
      return Err(
        id: 'phone.depth.size',
        message:
            'Depth input has ${uncompressedData.length} bytes, but AIMD header expects ${header.uncompressedBytes}.',
        fix: 'Pass uncompressed depth bytes matching width * height * bytesPerPixel.',
      );
    }
    final body = switch (header.compression) {
      AimdCompression.raw => Ok(uncompressedData),
      AimdCompression.zlib => compressZlib(uncompressedData, level: zlibLevel),
    };
    if (body case final Err<Uint8List> err) {
      return err.retype();
    }
    final payloadBody = (body as Ok<Uint8List>).value;
    final out = Uint8List(aimdHeaderBytes + payloadBody.length);
    out.setRange(0, aimdHeaderBytes, header.encode());
    out.setRange(aimdHeaderBytes, out.length, payloadBody);
    return Ok(out);
  }

  /// Decodes one `FrameKind.depth` wire payload (16-byte AIMD header + raw or zlib data).
  static Result<AimdFrame> decode(Uint8List payload) {
    final hdrRes = AimdHeader.decode(payload);
    if (hdrRes case final Err<AimdHeader> err) {
      return err.retype();
    }
    final header = (hdrRes as Ok<AimdHeader>).value;
    final body = Uint8List.sublistView(payload, aimdHeaderBytes);
    if (header.compression == AimdCompression.raw) {
      if (body.length != header.uncompressedBytes) {
        return Err(
          id: 'phone.depth.size',
          message:
              'Raw AIMD depth payload has ${body.length} bytes; expected ${header.uncompressedBytes}.',
          fix: 'Send raw depth bytes matching uncompressedBytes.',
        );
      }
      return Ok(
        AimdFrame(header: header, uncompressedData: Uint8List.fromList(body)),
      );
    }
    final rawRes = decompressZlib(body, header.uncompressedBytes);
    if (rawRes case final Err<Uint8List> err) {
      return err.retype();
    }
    return Ok(
      AimdFrame(
        header: header,
        uncompressedData: (rawRes as Ok<Uint8List>).value,
      ),
    );
  }
}
