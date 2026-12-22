import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  test('golden depth-payload.bin decodes AIMD header, decompresses zlib grid, and round-trips', () {
    final raw = goldenFile('depth-payload.bin').readAsBytesSync();
    expect(raw.length, greaterThan(aimdHeaderBytes));

    final res = AimdCodec.decode(raw);
    expect(res, isA<Ok<AimdFrame>>());
    final frame = (res as Ok<AimdFrame>).value;

    expect(frame.header.format, AimdFormat.uint16Mm);
    expect(frame.header.compression, AimdCompression.zlib);
    expect(frame.header.depthFlags, AimdDepthFlag.alignedToRgb);
    expect(frame.header.sourceKind, AimdSourceKind.lidar);
    expect(frame.header.sourceKind.nameWire, 'lidar');
    expect(frame.header.widthPx, 4);
    expect(frame.header.heightPx, 2);
    expect(frame.header.uncompressedBytes, 16);

    expect(frame.decodeDepthMmGrid(), <int>[
      1500,
      1520,
      0,
      1800,
      2100,
      2150,
      2200,
      2250,
    ]);
    expect(
      frame.header.encode(),
      orderedEquals(Uint8List.sublistView(raw, 0, aimdHeaderBytes)),
    );

    final reencoded = AimdCodec.encode(frame.header, frame.uncompressedData);
    expect(reencoded, isA<Ok<Uint8List>>());
    final decodedAgain = (AimdCodec.decode(
      (reencoded as Ok<Uint8List>).value,
    ) as Ok<AimdFrame>).value;
    expect(
      decodedAgain.uncompressedData,
      orderedEquals(frame.uncompressedData),
    );
    expect(decodedAgain.header.widthPx, frame.header.widthPx);
    expect(decodedAgain.header.heightPx, frame.header.heightPx);
  });

  test(
    'AimdCodec round-trips raw uint16 mm and zlib uint16 mm plus confidence',
    () {
      const rawHdr = AimdHeader(
        format: AimdFormat.uint16Mm,
        compression: AimdCompression.raw,
        depthFlags: AimdDepthFlag.filtered | AimdDepthFlag.alignedToRgb,
        sourceKind: AimdSourceKind.tof,
        widthPx: 3,
        heightPx: 2,
        uncompressedBytes: 12,
      );
      final rawBytes = Uint8List.fromList(
        List<int>.generate(12, (i) => (i * 17) & 0xFF),
      );
      final encRaw =
          (AimdCodec.encode(rawHdr, rawBytes) as Ok<Uint8List>).value;
      expect(encRaw.length, aimdHeaderBytes + 12);
      final decRaw = (AimdCodec.decode(encRaw) as Ok<AimdFrame>).value;
      expect(decRaw.header.sourceKind, AimdSourceKind.tof);
      expect(decRaw.uncompressedData, orderedEquals(rawBytes));

      const confHdr = AimdHeader(
        format: AimdFormat.uint16MmConfU8,
        compression: AimdCompression.zlib,
        depthFlags: AimdDepthFlag.alignedToRgb,
        sourceKind: AimdSourceKind.stereoMvs,
        widthPx: 8,
        heightPx: 4,
        uncompressedBytes: 8 * 4 * 3,
      );
      final confBytes = Uint8List.fromList(
        List<int>.generate(8 * 4 * 3, (i) => (i * 13) & 0xFF),
      );
      final encConf =
          (AimdCodec.encode(confHdr, confBytes) as Ok<Uint8List>).value;
      final decConf = (AimdCodec.decode(encConf) as Ok<AimdFrame>).value;
      expect(decConf.header.format, AimdFormat.uint16MmConfU8);
      expect(decConf.header.sourceKind, AimdSourceKind.stereoMvs);
      expect(decConf.uncompressedData, orderedEquals(confBytes));
    },
  );

  test('AimdCodec.decode refuses malformed AIMD headers, wrong sizes, and corrupt zlib streams', () {
    final valid = goldenFile('depth-payload.bin').readAsBytesSync();

    expect(
      (AimdCodec.decode(
        Uint8List.sublistView(valid, 0, 15),
      ) as Err<AimdFrame>).id,
      'phone.depth.short',
    );

    final badMagic = Uint8List.fromList(valid)..[3] = 0x58;
    expect(
      (AimdCodec.decode(badMagic) as Err<AimdFrame>).id,
      'phone.depth.magic',
    );

    final badFormat = Uint8List.fromList(valid)..[4] = 3;
    expect(
      (AimdCodec.decode(badFormat) as Err<AimdFrame>).id,
      'phone.depth.format',
    );

    final badComp = Uint8List.fromList(valid)..[5] = 2;
    expect(
      (AimdCodec.decode(badComp) as Err<AimdFrame>).id,
      'phone.depth.compression',
    );

    final badFlags = Uint8List.fromList(valid)..[6] = 0x04;
    expect(
      (AimdCodec.decode(badFlags) as Err<AimdFrame>).id,
      'phone.depth.flags',
    );

    final badSource = Uint8List.fromList(valid)..[7] = 0;
    expect(
      (AimdCodec.decode(badSource) as Err<AimdFrame>).id,
      'phone.depth.source',
    );

    final zeroDims = Uint8List.fromList(valid)
      ..[8] = 0
      ..[9] = 0;
    expect(
      (AimdCodec.decode(zeroDims) as Err<AimdFrame>).id,
      'phone.depth.dims',
    );

    final badSize = Uint8List.fromList(valid)..[12] = 18;
    expect(
      (AimdCodec.decode(badSize) as Err<AimdFrame>).id,
      'phone.depth.size',
    );

    final badZlib = Uint8List.fromList(valid)..[aimdHeaderBytes + 2] ^= 0xFF;
    expect(
      (AimdCodec.decode(badZlib) as Err<AimdFrame>).id,
      'phone.depth.zlib',
    );

    const rawHdr = AimdHeader(
      format: AimdFormat.uint16Mm,
      compression: AimdCompression.raw,
      depthFlags: 0,
      sourceKind: AimdSourceKind.lidar,
      widthPx: 4,
      heightPx: 2,
      uncompressedBytes: 16,
    );
    final shortRaw = Uint8List(aimdHeaderBytes + 10)
      ..setRange(0, aimdHeaderBytes, rawHdr.encode());
    expect(
      (AimdCodec.decode(shortRaw) as Err<AimdFrame>).id,
      'phone.depth.size',
    );
  });

  test('AimdCodec refuses oversized headers above 8 MiB and aborts zlib decompression bombs', () {
    const oversized = AimdHeader(
      format: AimdFormat.uint16Mm,
      compression: AimdCompression.zlib,
      depthFlags: 0,
      sourceKind: AimdSourceKind.lidar,
      widthPx: 4096,
      heightPx: 2048,
      uncompressedBytes: 4096 * 2048 * 2,
    );
    expect(
      (AimdHeader.decode(oversized.encode()) as Err<AimdHeader>).id,
      'phone.depth.size',
    );

    final valid = goldenFile('depth-payload.bin').readAsBytesSync();
    expect(
      (AimdCodec.decompressZlib(
        Uint8List.sublistView(valid, aimdHeaderBytes),
        maxAimdUncompressedBytes + 1,
      ) as Err<Uint8List>).id,
      'phone.depth.size',
    );

    final bomb =
        (AimdCodec.compressZlib(Uint8List(64 * 1024)) as Ok<Uint8List>).value;
    const smallHdr = AimdHeader(
      format: AimdFormat.uint16Mm,
      compression: AimdCompression.zlib,
      depthFlags: 0,
      sourceKind: AimdSourceKind.lidar,
      widthPx: 4,
      heightPx: 2,
      uncompressedBytes: 16,
    );
    final payload = Uint8List(aimdHeaderBytes + bomb.length)
      ..setRange(0, aimdHeaderBytes, smallHdr.encode())
      ..setRange(aimdHeaderBytes, aimdHeaderBytes + bomb.length, bomb);
    expect(
      (AimdCodec.decode(payload) as Err<AimdFrame>).id,
      'phone.depth.size',
    );
  });
}
