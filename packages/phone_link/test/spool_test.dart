import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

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

  test('spool appends recorded frames, drops entries on ack, deletes acked segment, and deletes on saved', () {
    final spool = MediaSpool(tempDir)..startTake('take-1');
    addTearDown(spool.close);

    final p1 = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final p2 = Uint8List.fromList(<int>[5, 6, 7, 8, 9]);
    final p3 = Uint8List.fromList(<int>[10, 11]);
    final h1 = testFrameHeader(
      kind: FrameKind.key,
      seq: 1,
      frameIndex: 0,
      captureTimeNs: 1_000_000_000,
      payloadBytes: p1.length,
    );
    final h2 = testFrameHeader(
      seq: 2,
      frameIndex: 1,
      captureTimeNs: 1_500_000_000,
      payloadBytes: p2.length,
    );
    final h3 = testFrameHeader(
      seq: 3,
      frameIndex: 2,
      captureTimeNs: 2_500_000_000,
      payloadBytes: p3.length,
    );

    expect((spool.record(h1, p1) as Ok<bool>).value, isTrue);
    expect((spool.record(h2, p2) as Ok<bool>).value, isTrue);
    expect((spool.record(h3, p3) as Ok<bool>).value, isTrue);

    final files = spool.filesForTake('take-1');
    expect(files.length, 1);
    final expectedBytes =
        frameHeaderBytes * 3 + p1.length + p2.length + p3.length;
    expect(files.first.lengthSync(), expectedBytes);
    expect(spool.totalBytes, expectedBytes);
    expect(spool.spoolSeconds, closeTo(1.5, 1e-6));

    spool.ack(2);
    expect(spool.firstSeqAfter(0), 3);
    expect(spool.firstSeqAfter(3), isNull);
    expect(spool.containsSeq(1), isFalse);
    expect(spool.containsSeq(2), isFalse);
    expect(spool.containsSeq(3), isTrue);
    expect(spool.spoolSeconds, 0.0);

    final pkt3 = (spool.readPacket(3) as Ok<Uint8List?>).value!;
    expect(pkt3, orderedEquals(encodeMediaPacket(h3, p3)));

    spool.ack(3);
    expect(spool.isEmpty, isTrue);
    expect(spool.totalBytes, 0);
    expect(
      files.first.existsSync(),
      isFalse,
      reason: 'fully acked segment is deleted immediately to free disk space',
    );

    expect((spool.record(h1, p1) as Ok<bool>).value, isTrue);
    final afterReopen = spool.filesForTake('take-1');
    expect(afterReopen.length, 1);
    expect(spool.markSaved('take-1'), isA<Ok<void>>());
    expect(afterReopen.first.existsSync(), isFalse);
  });

  test('unrecorded frames are never spooled, while kind 0 parameter sets before a recorded key frame are spooled', () {
    final spool = MediaSpool(tempDir)..startTake('take-2');
    addTearDown(spool.close);

    final previewPs = Uint8List.fromList(<int>[0, 0, 0, 1, 0x67]);
    final previewKey = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65]);
    final previewDelta = Uint8List.fromList(<int>[0, 0, 0, 1, 0x41]);

    expect(
      (spool.record(
        testFrameHeader(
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
        testFrameHeader(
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
        testFrameHeader(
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
    expect(spool.filesForTake('take-2'), isEmpty);

    final psBeforeRec = Uint8List.fromList(<int>[0, 0, 0, 1, 0x67, 0x42]);
    final recKey = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65, 0x88]);
    final psHeader = testFrameHeader(
      kind: FrameKind.parameterSets,
      flags: 0,
      seq: 4,
      frameIndex: 2,
      captureTimeNs: 300_000_000,
      payloadBytes: psBeforeRec.length,
    );
    final keyHeader = testFrameHeader(
      kind: FrameKind.key,
      seq: 5,
      frameIndex: 2,
      captureTimeNs: 300_000_000,
      payloadBytes: recKey.length,
    );

    expect((spool.record(psHeader, psBeforeRec) as Ok<bool>).value, isFalse);
    expect(spool.isEmpty, isTrue);
    expect((spool.record(keyHeader, recKey) as Ok<bool>).value, isTrue);
    expect(spool.firstSeqAfter(0), 4);
    expect(spool.firstSeqAfter(4), 5);
    expect(spool.firstSeqAfter(5), isNull);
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
