import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:phone_link/src/media_outbox.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phone_link_outbox_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('MediaOutbox resends from ackSeq + 1 and merges live unrecorded and recorded frames in strict seq order', () {
    final spool = MediaSpool(tempDir)..startTake('take-order');
    addTearDown(spool.close);
    final outbox = MediaOutbox(spool: spool);
    final sentSeqs = <int>[];
    Result<void> recordWrite(Uint8List packet) {
      final header = (FrameHeader.decode(packet) as Ok<FrameHeader>).value;
      sentSeqs.add(header.seq);
      return const Ok(null);
    }

    final payload = Uint8List.fromList(<int>[9, 8, 7]);
    for (var s = 1; s <= 2; s++) {
      outbox.send(
        testFrameHeader(
          seq: s,
          frameIndex: s - 1,
          captureTimeNs: s * 1000,
          payloadBytes: payload.length,
        ),
        payload,
        connected: true,
        writeSocket: recordWrite,
      );
    }
    expect(sentSeqs, <int>[1, 2]);

    outbox.onDisconnected();
    // Offline: recorded seq 3 spooled, unrecorded seq 4 dropped, recorded seq 5 spooled.
    outbox.send(
      testFrameHeader(
        seq: 3,
        frameIndex: 2,
        captureTimeNs: 3000,
        payloadBytes: payload.length,
      ),
      payload,
      connected: false,
      writeSocket: recordWrite,
    );
    outbox.send(
      testFrameHeader(
        seq: 4,
        frameIndex: 3,
        captureTimeNs: 4000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
      connected: false,
      writeSocket: recordWrite,
    );
    outbox.send(
      testFrameHeader(
        seq: 5,
        frameIndex: 4,
        captureTimeNs: 5000,
        payloadBytes: payload.length,
      ),
      payload,
      connected: false,
      writeSocket: recordWrite,
    );

    // Reconnected, awaiting welcome: live unrecorded seq 6, then kind 0 seq 7 + recorded key seq 8.
    outbox.send(
      testFrameHeader(
        seq: 6,
        frameIndex: 5,
        captureTimeNs: 6000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
      connected: true,
      writeSocket: recordWrite,
    );
    outbox.send(
      testFrameHeader(
        seq: 7,
        frameIndex: 6,
        captureTimeNs: 7000,
        payloadBytes: payload.length,
        kind: FrameKind.parameterSets,
        flags: 0,
      ),
      payload,
      connected: true,
      writeSocket: recordWrite,
    );
    outbox.send(
      testFrameHeader(
        seq: 8,
        frameIndex: 6,
        captureTimeNs: 7000,
        payloadBytes: payload.length,
        kind: FrameKind.key,
      ),
      payload,
      connected: true,
      writeSocket: recordWrite,
    );
    expect(sentSeqs, <int>[
      1,
      2,
    ], reason: 'nothing writes to the socket until welcome arrives');

    expect(outbox.onWelcome(1, writeSocket: recordWrite), isA<Ok<void>>());
    expect(
      sentSeqs,
      <int>[1, 2, 2, 3, 5, 6, 7, 8],
      reason: 'welcome(ackSeq=1) resends 2, 3, 5 then queued live 6 and kind-0/key 7, 8 without duplicates or reordering',
    );
    expect(outbox.isBuffering, isFalse);
  });
}
