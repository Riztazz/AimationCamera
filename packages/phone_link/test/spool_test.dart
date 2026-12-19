import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

FrameHeader _header({
  required FrameKind kind,
  required int flags,
  required int seq,
  required int frameIndex,
  required int captureTimeNs,
  required int payloadBytes,
}) => FrameHeader(
  kind: kind,
  flags: flags,
  seq: seq,
  frameIndex: frameIndex,
  captureTimeNs: captureTimeNs,
  exposureNs: 4000000,
  iso: 320.0,
  lensPosition: 0.5,
  fx: 1000.0,
  fy: 1000.0,
  cx: 960.0,
  cy: 540.0,
  zoom: 1.0,
  widthPx: 1920,
  heightPx: 1080,
  gravity: (0.0, -1.0, 0.0),
  rotationRateRadPerS: (0.0, 0.0, 0.0),
  payloadBytes: payloadBytes,
);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phone_link_spool_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('spool appends recorded frames, drops entries on ack, truncates lazily, and deletes on saved', () {
    final spool = MediaSpool(tempDir)..startTake('take-1');
    addTearDown(spool.close);

    final p1 = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final p2 = Uint8List.fromList(<int>[5, 6, 7, 8, 9]);
    final p3 = Uint8List.fromList(<int>[10, 11]);
    final h1 = _header(
      kind: FrameKind.key,
      flags: FrameFlag.recorded,
      seq: 1,
      frameIndex: 0,
      captureTimeNs: 1_000_000_000,
      payloadBytes: p1.length,
    );
    final h2 = _header(
      kind: FrameKind.delta,
      flags: FrameFlag.recorded,
      seq: 2,
      frameIndex: 1,
      captureTimeNs: 1_500_000_000,
      payloadBytes: p2.length,
    );
    final h3 = _header(
      kind: FrameKind.delta,
      flags: FrameFlag.recorded,
      seq: 3,
      frameIndex: 2,
      captureTimeNs: 2_500_000_000,
      payloadBytes: p3.length,
    );

    expect((spool.record(h1, p1) as Ok<bool>).value, isTrue);
    expect((spool.record(h2, p2) as Ok<bool>).value, isTrue);
    expect((spool.record(h3, p3) as Ok<bool>).value, isTrue);

    final takeFile = spool.fileForTake('take-1');
    expect(takeFile.existsSync(), isTrue);
    final fullLength = takeFile.lengthSync();
    expect(
      fullLength,
      frameHeaderBytes * 3 + p1.length + p2.length + p3.length,
      reason: 'each recorded frame is appended as header + payload',
    );
    expect(
      spool.spoolSeconds,
      closeTo(1.5, 1e-6),
      reason: 'spool_s is newest minus oldest unacked capture time',
    );

    spool.ack(2);
    expect(spool.seqsAfter(0), <int>[3]);
    expect(spool.containsSeq(1), isFalse);
    expect(spool.containsSeq(2), isFalse);
    expect(spool.containsSeq(3), isTrue);
    expect(
      takeFile.lengthSync(),
      fullLength,
      reason: 'partial ack drops index entries without rewriting the file',
    );
    expect(
      spool.spoolSeconds,
      0.0,
      reason: 'one unacked frame has zero span between newest and oldest',
    );

    final pkt3 = (spool.readPacket(3) as Ok<Uint8List?>).value!;
    expect(pkt3, orderedEquals(encodeMediaPacket(h3, p3)));

    spool.ack(3);
    expect(spool.isEmpty, isTrue);
    expect(
      takeFile.lengthSync(),
      0,
      reason: 'file truncates lazily once every entry in the take is acked',
    );

    expect(spool.markSaved('take-1'), isA<Ok<void>>());
    expect(
      takeFile.existsSync(),
      isFalse,
      reason: 'saved deletes the take spool file',
    );
  });

  test('unrecorded frames are never spooled, while kind 0 parameter sets before a recorded key frame are spooled', () {
    final spool = MediaSpool(tempDir)..startTake('take-2');
    addTearDown(spool.close);

    final previewPs = Uint8List.fromList(<int>[0, 0, 0, 1, 0x67]);
    final previewKey = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65]);
    final previewDelta = Uint8List.fromList(<int>[0, 0, 0, 1, 0x41]);

    expect(
      (spool.record(
        _header(
          kind: FrameKind.parameterSets,
          flags: 0,
          seq: 1,
          frameIndex: 0,
          captureTimeNs: 100,
          payloadBytes: previewPs.length,
        ),
        previewPs,
      ) as Ok<bool>).value,
      isFalse,
    );
    expect(
      (spool.record(
        _header(
          kind: FrameKind.key,
          flags: 0,
          seq: 2,
          frameIndex: 0,
          captureTimeNs: 100,
          payloadBytes: previewKey.length,
        ),
        previewKey,
      ) as Ok<bool>).value,
      isFalse,
    );
    expect(
      (spool.record(
        _header(
          kind: FrameKind.delta,
          flags: 0,
          seq: 3,
          frameIndex: 1,
          captureTimeNs: 200,
          payloadBytes: previewDelta.length,
        ),
        previewDelta,
      ) as Ok<bool>).value,
      isFalse,
    );
    expect(spool.isEmpty, isTrue);
    expect(
      spool.fileForTake('take-2').existsSync(),
      isFalse,
      reason: 'unrecorded preview frames never create or write a spool file',
    );

    final psBeforeRec = Uint8List.fromList(<int>[0, 0, 0, 1, 0x67, 0x42]);
    final recKey = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65, 0x88]);
    final psHeader = _header(
      kind: FrameKind.parameterSets,
      flags: 0,
      seq: 4,
      frameIndex: 2,
      captureTimeNs: 300_000_000,
      payloadBytes: psBeforeRec.length,
    );
    final keyHeader = _header(
      kind: FrameKind.key,
      flags: FrameFlag.recorded,
      seq: 5,
      frameIndex: 2,
      captureTimeNs: 300_000_000,
      payloadBytes: recKey.length,
    );

    expect((spool.record(psHeader, psBeforeRec) as Ok<bool>).value, isFalse);
    expect(spool.isEmpty, isTrue);
    expect((spool.record(keyHeader, recKey) as Ok<bool>).value, isTrue);

    expect(
      spool.seqsAfter(0),
      <int>[4, 5],
      reason: 'kind 0 parameter sets before a recorded key frame are spooled in seq order',
    );
    expect(
      (spool.readPacket(4) as Ok<Uint8List?>).value,
      orderedEquals(encodeMediaPacket(psHeader, psBeforeRec)),
    );
    expect(
      (spool.readPacket(5) as Ok<Uint8List?>).value,
      orderedEquals(encodeMediaPacket(keyHeader, recKey)),
    );
  });
}
