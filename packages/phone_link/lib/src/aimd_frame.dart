import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'aimd_header.dart';
import 'protocol.dart';
import 'result.dart';

export 'aimd_header.dart';

const int _zlibChunkBytes = 4096;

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

  /// Stream-decompresses an RFC 1950 zlib payload into at most [expectedBytes] bytes,
  /// aborting immediately on expansion past [expectedBytes] or [maxAimdUncompressedBytes].
  static Result<Uint8List> decompressZlib(
    Uint8List compressed,
    int expectedBytes,
  ) {
    if (expectedBytes <= 0 || expectedBytes > maxAimdUncompressedBytes) {
      return Err(
        id: 'phone.depth.size',
        message:
            'Depth decompression size $expectedBytes is empty or exceeds the $maxAimdUncompressedBytes byte limit.',
        fix:
            'Send a valid RFC 1950 zlib stream within the protocol size limit.',
      );
    }
    if (compressed.isEmpty) {
      return const Err(
        id: 'phone.depth.zlib',
        message: 'Compressed depth buffer is empty.',
        fix: 'Send a valid RFC 1950 zlib stream for compressed depth frames.',
      );
    }
    final outSink = _BoundedBytesSink(expectedBytes);
    final inSink = zlib.decoder.startChunkedConversion(outSink);
    try {
      for (
        var offset = 0;
        offset < compressed.length;
        offset += _zlibChunkBytes
      ) {
        final end = offset + _zlibChunkBytes < compressed.length
            ? offset + _zlibChunkBytes
            : compressed.length;
        inSink.addSlice(compressed, offset, end, false);
      }
      inSink.close();
    } on _DecompressOverflow {
      return Err(
        id: 'phone.depth.size',
        message:
            'Decompressed depth payload exceeded the expected $expectedBytes bytes.',
        fix: 'Ensure compressed depth bytes expand to uncompressedBytes.',
      );
    } on Object catch (error) {
      return Err(
        id: 'phone.depth.zlib',
        message: 'zlib decompression failed: $error',
        fix: 'Send a complete RFC 1950 zlib stream matching uncompressedBytes.',
      );
    }
    if (outSink.written != expectedBytes) {
      return Err(
        id: 'phone.depth.size',
        message:
            'Decompressed depth payload is ${outSink.written} bytes; expected $expectedBytes.',
        fix: 'Ensure compressed depth bytes expand to uncompressedBytes.',
      );
    }
    return Ok(outSink.buffer);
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

final class _DecompressOverflow implements Exception {
  const _DecompressOverflow();
}

final class _BoundedBytesSink extends ByteConversionSinkBase {
  final Uint8List buffer;
  int written = 0;

  _BoundedBytesSink(int maxBytes) : buffer = Uint8List(maxBytes);

  @override
  void add(List<int> chunk) => addSlice(chunk, 0, chunk.length, false);

  @override
  void addSlice(List<int> chunk, int start, int end, bool isLast) {
    final count = end - start;
    if (count <= 0) return;
    if (written + count > buffer.length) {
      throw const _DecompressOverflow();
    }
    buffer.setRange(written, written + count, chunk, start);
    written += count;
  }

  @override
  void close() {}
}
