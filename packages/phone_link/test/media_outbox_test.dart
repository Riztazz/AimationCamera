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

  test('MediaOutbox resends from ackSeq + 1 and merges live unrecorded and recorded frames in strict seq order', () async {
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
    expect(sentSeqs, <int>[1, 2]);

    final res = await outbox.drainOnWelcome(
      1,
      writeBatch: (batch) async {
        for (final packet in batch) {
          recordWrite(packet);
        }
        return const Ok(null);
      },
      isCancelled: () => false,
    );
    expect(res, isA<Ok<void>>());
    expect(sentSeqs, <int>[1, 2, 2, 3, 5, 6, 7, 8]);
    expect(outbox.isBuffering, isFalse);
  });

  test('drainOnWelcome never holds more than drainBudgetBytes and keeps seq order when live frames arrive mid-drain', () async {
    const budget = 4096;
    final payload = Uint8List(1024 - frameHeaderBytes);
    final spool = MediaSpool(tempDir)..startTake('take-drain');
    addTearDown(spool.close);
    final outbox = MediaOutbox(spool: spool, drainBudgetBytes: budget);

    outbox.onDisconnected();
    for (var seq = 1; seq <= 80; seq++) {
      outbox.send(
        testFrameHeader(
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1000,
          payloadBytes: payload.length,
        ),
        payload,
        connected: false,
        writeSocket: (_) => const Ok(null),
      );
    }

    var peakBatchBytes = 0;
    var batchCount = 0;
    final drainedSeqs = <int>[];
    var injectedLive = false;

    final res = await outbox.drainOnWelcome(
      0,
      writeBatch: (batch) async {
        batchCount++;
        var bytes = 0;
        for (final packet in batch) {
          bytes += packet.length;
          final h = (FrameHeader.decode(packet) as Ok<FrameHeader>).value;
          drainedSeqs.add(h.seq);
        }
        if (bytes > peakBatchBytes) peakBatchBytes = bytes;
        if (!injectedLive && batchCount == 3) {
          injectedLive = true;
          // Live unrecorded and recorded frames arrive mid-drain while flush awaits.
          outbox.send(
            testFrameHeader(
              seq: 81,
              frameIndex: 80,
              captureTimeNs: 81_000,
              payloadBytes: payload.length,
              flags: 0,
            ),
            payload,
            connected: true,
            writeSocket: (_) => const Ok(null),
          );
          outbox.send(
            testFrameHeader(
              seq: 82,
              frameIndex: 81,
              captureTimeNs: 82_000,
              payloadBytes: payload.length,
            ),
            payload,
            connected: true,
            writeSocket: (_) => const Ok(null),
          );
        }
        await Future<void>.delayed(Duration.zero);
        return const Ok(null);
      },
      isCancelled: () => false,
    );

    expect(res, isA<Ok<void>>());
    expect(
      peakBatchBytes,
      lessThanOrEqualTo(budget),
      reason: 'drain never holds more than drainBudgetBytes per flush',
    );
    expect(
      batchCount,
      greaterThanOrEqualTo(20),
      reason: '82 x 1 KB packets drain in at least 21 bounded batches of 4 KB',
    );
    expect(
      drainedSeqs,
      List<int>.generate(82, (i) => i + 1),
      reason:
          'all spooled and mid-drain live frames arrive in strict seq order',
    );
    expect(outbox.isBuffering, isFalse);
  });
}
