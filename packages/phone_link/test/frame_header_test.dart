import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  test('golden PROTOCOL equals linkProtocol', () {
    final text = goldenFile('PROTOCOL').readAsStringSync();
    expect(text, '$linkProtocol');
  });

  test(
    'header-delta.bin decodes to README values and encodes back identically',
    () {
      final raw = goldenFile('header-delta.bin').readAsBytesSync();
      expect(raw.length, frameHeaderBytes);

      final res = FrameHeader.decode(raw);
      expect(res, isA<Ok<FrameHeader>>());
      final h = (res as Ok<FrameHeader>).value;
      expect(h.version, 3);
      expect(h.stream, 0);
      expect(h.kind, FrameKind.delta);
      expect(h.flags, 0x37);
      expect(h.seq, 1240);
      expect(h.frameIndex, 1234);
      expect(h.captureTimeNs, 8123456789012);
      expect(h.exposureNs, 4000000);
      expect(h.iso, closeTo(320.0, 1e-4));
      expect(h.lensPosition, closeTo(0.62, 1e-4));
      expect(h.fx, closeTo(2871.3, 1e-2));
      expect(h.fy, closeTo(2871.3, 1e-2));
      expect(h.cx, closeTo(1921.4, 1e-2));
      expect(h.cy, closeTo(1079.2, 1e-2));
      expect(h.zoom, closeTo(1.0, 1e-5));
      expect(h.widthPx, 3840);
      expect(h.heightPx, 2160);
      expect(h.gravity.$1, closeTo(0.01, 1e-5));
      expect(h.gravity.$2, closeTo(-0.99, 1e-5));
      expect(h.gravity.$3, closeTo(0.05, 1e-5));
      expect(h.rotationRateRadPerS.$1, closeTo(0.001, 1e-6));
      expect(h.rotationRateRadPerS.$2, closeTo(0.0, 1e-6));
      expect(h.rotationRateRadPerS.$3, closeTo(-0.002, 1e-6));
      expect(h.payloadBytes, 183211);

      expect(h.encode(), orderedEquals(raw));
    },
  );

  test(
    'header-key.bin decodes to README values and encodes back identically',
    () {
      final raw = goldenFile('header-key.bin').readAsBytesSync();
      final h = (FrameHeader.decode(raw) as Ok<FrameHeader>).value;
      expect(h.kind, FrameKind.key);
      expect(h.flags, 0x3F);
      expect(h.seq, 1206);
      expect(h.frameIndex, 1200);
      expect(h.captureTimeNs, 8122890122345);
      expect(h.rotationRateRadPerS, (0.0, 0.0, 0.0));
      expect(h.payloadBytes, 912345);
      expect(h.encode(), orderedEquals(raw));
    },
  );

  test(
    'header-end.bin decodes to README values and encodes back identically',
    () {
      final raw = goldenFile('header-end.bin').readAsBytesSync();
      final h = (FrameHeader.decode(raw) as Ok<FrameHeader>).value;
      expect(h.kind, FrameKind.endOfTake);
      expect(h.flags, 0x01);
      expect(h.seq, 2461);
      expect(h.frameIndex, 2400);
      expect(h.captureTimeNs, 8143456789012);
      expect(h.widthPx, 0);
      expect(h.heightPx, 0);
      expect(h.payloadBytes, 0);
      expect(h.encode(), orderedEquals(raw));
    },
  );

  test(
    'header-upload.bin decodes as stream 1 and encodes back identically',
    () {
      final raw = goldenFile('header-upload.bin').readAsBytesSync();
      final h = (FrameHeader.decode(raw) as Ok<FrameHeader>).value;
      expect(h.version, 3);
      expect(h.stream, uploadMediaStream);
      expect(h.kind, FrameKind.key);
      expect(h.flags, 0x3F);
      expect(h.seq, 1);
      expect(h.frameIndex, 0);
      expect(h.payloadBytes, 412000);
      expect(h.encode(), orderedEquals(raw));
    },
  );

  test('header-depth.bin decodes as kind depth (4) with depth-grid intrinsics and encodes back identically', () {
    final raw = goldenFile('header-depth.bin').readAsBytesSync();
    expect(raw.length, frameHeaderBytes);
    final h = (FrameHeader.decode(raw) as Ok<FrameHeader>).value;
    expect(h.version, 3);
    expect(h.stream, liveMediaStream);
    expect(h.kind, FrameKind.depth);
    expect(h.flags, 0x31);
    expect(h.seq, 1241);
    expect(h.frameIndex, 1234);
    expect(h.captureTimeNs, 8123456790123);
    expect(h.exposureNs, 0);
    expect(h.iso, 0.0);
    expect(h.lensPosition, 0.0);
    expect(h.fx, closeTo(239.275, 1e-3));
    expect(h.fy, closeTo(239.275, 1e-3));
    expect(h.cx, closeTo(160.117, 1e-3));
    expect(h.cy, closeTo(89.933, 1e-3));
    expect(h.zoom, closeTo(1.0, 1e-5));
    expect(h.widthPx, 320);
    expect(h.heightPx, 180);
    expect(h.payloadBytes, 14832);
    expect(h.encode(), orderedEquals(raw));
  });

  test('decode refuses short buffer, wrong magic, wrong version, bad stream, bad kind, and reserved flags', () {
    final valid = const FrameHeader(
      kind: FrameKind.delta,
      flags: 0,
      seq: 1,
      frameIndex: 0,
      captureTimeNs: 0,
      exposureNs: 0,
      iso: 0,
      lensPosition: 0,
      fx: 0,
      fy: 0,
      cx: 0,
      cy: 0,
      zoom: 1,
      widthPx: 0,
      heightPx: 0,
      gravity: (0, 0, 0),
      rotationRateRadPerS: (0, 0, 0),
      payloadBytes: 0,
    ).encode();

    expect(
      (FrameHeader.decode(
        Uint8List.sublistView(valid, 0, 95),
      ) as Err<FrameHeader>).id,
      'phone.header.short',
    );

    final badMagic = Uint8List.fromList(valid)..[0] = 0x58;
    expect(
      (FrameHeader.decode(badMagic) as Err<FrameHeader>).id,
      'phone.header.magic',
    );

    final badVer = Uint8List.fromList(valid)..[4] = 2;
    expect(
      (FrameHeader.decode(badVer) as Err<FrameHeader>).id,
      'phone.header.version',
    );

    final badStream = Uint8List.fromList(valid)..[5] = 2;
    expect(
      (FrameHeader.decode(badStream) as Err<FrameHeader>).id,
      'phone.header.stream',
    );

    final badKind = Uint8List.fromList(valid)..[6] = 5;
    expect(
      (FrameHeader.decode(badKind) as Err<FrameHeader>).id,
      'phone.header.kind',
    );

    final badFlags = Uint8List.fromList(valid)..[7] = 0x40;
    expect(
      (FrameHeader.decode(badFlags) as Err<FrameHeader>).id,
      'phone.header.flags',
    );
  });
}
