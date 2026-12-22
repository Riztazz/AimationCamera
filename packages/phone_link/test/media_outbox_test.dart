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

  test('LivePreviewRing keeps at most 4 unrecorded preview frames and drops oldest when full', () {
    final ring = LivePreviewRing();
    expect(ring.capacity, 4);
    final payload = Uint8List.fromList(<int>[1, 2, 3]);
    for (var seq = 1; seq <= 10; seq++) {
      ring.push(seq, payload);
    }
    expect(ring.length, 4);
    expect(ring.droppedCount, 6);
    final remaining = <int>[];
    while (ring.isNotEmpty) {
      remaining.add(ring.removeFirst().seq);
    }
    expect(remaining, <int>[
      7,
      8,
      9,
      10,
    ], reason: 'bounded 4-frame preview ring drops oldest 6 preview frames');
  });

  test('MediaOutbox bounds buffered unrecorded preview frames to 4 during drain while keeping all recorded frames', () async {
    final store = TakeStore.open(tempDir)..startTake('take-ring');
    addTearDown(store.close);
    final outbox = MediaOutbox(store: store);
    final payload = Uint8List.fromList(<int>[9, 8, 7]);

    outbox.onDisconnected();
    for (var seq = 1; seq <= 3; seq++) {
      outbox.enqueue(
        testFrameHeader(
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1000,
          payloadBytes: payload.length,
        ),
        payload,
        connected: false,
      );
    }
    // Reconnected, awaiting welcome: 10 unrecorded preview frames arrive.
    for (var seq = 4; seq <= 13; seq++) {
      outbox.enqueue(
        testFrameHeader(
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1000,
          payloadBytes: payload.length,
          flags: 0,
        ),
        payload,
        connected: true,
      );
    }
    expect(outbox.queuedLiveCount, 4);
    expect(outbox.droppedPreviewCount, 6);

    final drained = <int>[];
    final res = await outbox.drainOnWelcome(
      0,
      writeBatch: (batch) async {
        for (final pkt in batch) {
          drained.add((FrameHeader.decode(pkt) as Ok<FrameHeader>).value.seq);
        }
        return const Ok(null);
      },
      isCancelled: () => false,
    );
    expect(res, isA<Ok<void>>());
    expect(
      drained,
      <int>[1, 2, 3, 10, 11, 12, 13],
      reason: 'all recorded frames 1..3 drain followed by only the 4 newest preview frames 10..13',
    );
  });

  test('MediaOutbox resends from ackSeq + 1 and merges live unrecorded and recorded frames in strict seq order', () async {
    final store = TakeStore.open(tempDir)..startTake('take-order');
    addTearDown(store.close);
    final outbox = MediaOutbox(store: store);
    final sentSeqs = <int>[];

    void flushLive() {
      while (outbox.hasPendingPackets) {
        final batch = outbox.nextBatch();
        if (batch.isEmpty) break;
        for (final pkt in batch) {
          sentSeqs.add((FrameHeader.decode(pkt) as Ok<FrameHeader>).value.seq);
        }
      }
    }

    final payload = Uint8List.fromList(<int>[9, 8, 7]);
    for (var s = 1; s <= 2; s++) {
      outbox.enqueue(
        testFrameHeader(
          seq: s,
          frameIndex: s - 1,
          captureTimeNs: s * 1000,
          payloadBytes: payload.length,
        ),
        payload,
        connected: true,
      );
    }
    flushLive();
    expect(sentSeqs, <int>[1, 2]);

    outbox.onDisconnected();
    outbox.enqueue(
      testFrameHeader(
        seq: 3,
        frameIndex: 2,
        captureTimeNs: 3000,
        payloadBytes: payload.length,
      ),
      payload,
      connected: false,
    );
    outbox.enqueue(
      testFrameHeader(
        seq: 4,
        frameIndex: 3,
        captureTimeNs: 4000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
      connected: false,
    );
    outbox.enqueue(
      testFrameHeader(
        seq: 5,
        frameIndex: 4,
        captureTimeNs: 5000,
        payloadBytes: payload.length,
      ),
      payload,
      connected: false,
    );

    outbox.enqueue(
      testFrameHeader(
        seq: 6,
        frameIndex: 5,
        captureTimeNs: 6000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
      connected: true,
    );
    outbox.enqueue(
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
    );
    outbox.enqueue(
      testFrameHeader(
        seq: 8,
        frameIndex: 6,
        captureTimeNs: 7000,
        payloadBytes: payload.length,
        kind: FrameKind.key,
      ),
      payload,
      connected: true,
    );
    expect(sentSeqs, <int>[1, 2]);

    final res = await outbox.drainOnWelcome(
      1,
      writeBatch: (batch) async {
        for (final packet in batch) {
          sentSeqs.add(
            (FrameHeader.decode(packet) as Ok<FrameHeader>).value.seq,
          );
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
    final store = TakeStore.open(tempDir)..startTake('take-drain');
    addTearDown(store.close);
    final outbox = MediaOutbox(store: store, drainBudgetBytes: budget);

    outbox.onDisconnected();
    for (var seq = 1; seq <= 80; seq++) {
      outbox.enqueue(
        testFrameHeader(
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1000,
          payloadBytes: payload.length,
        ),
        payload,
        connected: false,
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
          outbox.enqueue(
            testFrameHeader(
              seq: 81,
              frameIndex: 80,
              captureTimeNs: 81_000,
              payloadBytes: payload.length,
              flags: 0,
            ),
            payload,
            connected: true,
          );
          outbox.enqueue(
            testFrameHeader(
              seq: 82,
              frameIndex: 81,
              captureTimeNs: 82_000,
              payloadBytes: payload.length,
            ),
            payload,
            connected: true,
          );
        }
        await Future<void>.delayed(Duration.zero);
        return const Ok(null);
      },
      isCancelled: () => false,
    );

    expect(res, isA<Ok<void>>());
    expect(peakBatchBytes, lessThanOrEqualTo(budget));
    expect(batchCount, greaterThanOrEqualTo(20));
    expect(drainedSeqs, List<int>.generate(82, (i) => i + 1));
    expect(outbox.isBuffering, isFalse);
  });

  test('idle preview depth sits in a dedicated 1-slot drop-oldest slot outside LivePreviewRing and never evicts H.264 frames', () {
    final outbox = MediaOutbox();
    final videoPayload = Uint8List.fromList(<int>[0, 0, 0, 1, 0x41]);
    final depthPayload = goldenFile('depth-payload.bin').readAsBytesSync();

    // Fill the 4-slot H.264 LivePreviewRing completely.
    for (var seq = 1; seq <= 4; seq++) {
      outbox.enqueue(
        testFrameHeader(
          kind: seq == 1 ? FrameKind.key : FrameKind.delta,
          flags: 0,
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1000,
          payloadBytes: videoPayload.length,
        ),
        videoPayload,
        connected: true,
      );
    }
    // Enqueue 10 idle preview depth frames (flags bit0 == 0).
    for (var i = 0; i < 10; i++) {
      outbox.enqueue(
        testFrameHeader(
          kind: FrameKind.depth,
          flags: FrameFlag.intrinsicsValid | FrameFlag.imuValid,
          seq: 5 + i,
          frameIndex: 3,
          captureTimeNs: (5 + i) * 1000,
          payloadBytes: depthPayload.length,
        ),
        depthPayload,
        connected: true,
      );
    }

    expect(
      outbox.queuedLiveCount,
      4,
      reason: 'H.264 preview ring kept all 4 frames',
    );
    expect(
      outbox.droppedPreviewCount,
      0,
      reason: 'depth never evicted any H.264 preview frame',
    );
    expect(outbox.hasPreviewDepth, isTrue);
    expect(
      outbox.droppedPreviewDepthCount,
      9,
      reason: '1-slot depth buffer dropped 9 older depth frames',
    );

    final drained = <(int, FrameKind)>[];
    while (outbox.hasPendingPackets) {
      for (final pkt in outbox.nextBatch()) {
        final h = (FrameHeader.decode(pkt) as Ok<FrameHeader>).value;
        drained.add((h.seq, h.kind));
      }
    }
    expect(drained, <(int, FrameKind)>[
      (1, FrameKind.key),
      (2, FrameKind.delta),
      (3, FrameKind.delta),
      (4, FrameKind.delta),
      (14, FrameKind.depth),
    ]);
    expect(outbox.hasPreviewDepth, isFalse);

    // Disconnect drops any queued idle preview depth packet.
    outbox.enqueue(
      testFrameHeader(
        kind: FrameKind.depth,
        flags: 0,
        seq: 15,
        frameIndex: 4,
        captureTimeNs: 15000,
        payloadBytes: depthPayload.length,
      ),
      depthPayload,
      connected: true,
    );
    expect(outbox.hasPreviewDepth, isTrue);
    outbox.onDisconnected();
    expect(outbox.hasPreviewDepth, isFalse);
  });
}
