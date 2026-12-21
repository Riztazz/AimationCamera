import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

SettingsMessage _sampleSettings() => const SettingsMessage(
  lens: 'back-wide',
  widthPx: 3840,
  heightPx: 2160,
  fps: 60,
  mbps: 80,
  keyIntervalS: 1,
  zoom: 1.0,
  focus: FocusControl(mode: FocusMode.locked, position: 0.62),
  shutter: ShutterControl(mode: ShutterMode.cap, capS: 0.004, nowS: 0.004),
  iso: IsoControl(mode: IsoMode.auto, now: 320),
  whiteBalance: WhiteBalanceMode.locked,
  stabilization: 'off',
  torch: false,
  refused: <RefusedSetting>[],
);

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phone_link_takestore_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('TakeStore persists <root>/<takeId>/manifest.json and .aimf segments, builds takesList/uploadMeta, and rewrites stream=1 for upload', () {
    final hello = goldenIphoneHello();
    final settings = _sampleSettings();
    final store = TakeStore.open(
      tempDir,
      nowUtc: () => DateTime.utc(2026, 12, 21, 9, 0, 0),
      readFreeStorageBytes: () => 4 * 1024 * 1024 * 1024,
    );
    addTearDown(store.close);

    expect(
      store.startTake(
        'take-001',
        hello: hello,
        settings: settings,
        lens: 'back-wide',
        facing: 'back',
        sensorOrientationDeg: 90,
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        isLive: true,
      ),
      isA<Ok<void>>(),
    );

    final ps = Uint8List.fromList(<int>[0, 0, 0, 1, 0x67, 0x64]);
    final key = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65, 0x88, 0x01]);
    final delta = Uint8List.fromList(<int>[0, 0, 0, 1, 0x41, 0x99]);

    // Kind 0 parameterSets before a recorded key frame is cached and persisted.
    expect(
      (store.record(
        testFrameHeader(
          kind: FrameKind.parameterSets,
          flags: 0,
          seq: 1,
          frameIndex: 0,
          captureTimeNs: 1_000_000_000,
          payloadBytes: ps.length,
        ),
        ps,
      ) as Ok<bool>).value,
      isFalse,
    );
    expect(
      (store.record(
        testFrameHeader(
          kind: FrameKind.key,
          seq: 2,
          frameIndex: 0,
          captureTimeNs: 1_000_000_000,
          payloadBytes: key.length,
        ),
        key,
      ) as Ok<bool>).value,
      isTrue,
    );
    expect(
      (store.record(
        testFrameHeader(
          kind: FrameKind.delta,
          seq: 3,
          frameIndex: 1,
          captureTimeNs: 2_000_000_000,
          payloadBytes: delta.length,
        ),
        delta,
      ) as Ok<bool>).value,
      isTrue,
    );
    expect(
      (store.record(
        testFrameHeader(
          kind: FrameKind.endOfTake,
          seq: 4,
          frameIndex: 2,
          captureTimeNs: 2_000_000_000,
          payloadBytes: 0,
        ),
        Uint8List(0),
      ) as Ok<bool>).value,
      isTrue,
    );

    expect(store.spoolSeconds, closeTo(1.0, 1e-6));
    // Free space >= 2 GB: ack clears spoolSeconds but keeps full segment on disk!
    store.ack(4, take: 'take-001');
    expect(store.spoolSeconds, 0.0);
    expect(store.filesForTake('take-001'), hasLength(1));
    expect(store.filesForTake('take-001').single.existsSync(), isTrue);

    expect(store.finishTake('take-001', complete: true), isA<Ok<void>>());
    final takeDir = Directory(
      '${tempDir.path}${Platform.pathSeparator}take-001',
    );
    expect(
      File('${takeDir.path}${Platform.pathSeparator}manifest.json')
          .existsSync(),
      isTrue,
    );
    expect(
      File('${takeDir.path}${Platform.pathSeparator}0000.aimf').existsSync(),
      isTrue,
    );

    final takesList = store.buildTakesList();
    expect(takesList.takes, hasLength(1));
    final summary = takesList.takes.single;
    expect(summary.take, 'take-001');
    expect(summary.createdUtc, '2026-12-21T09:00:00Z');
    expect(summary.frames, 2);
    expect(summary.lastSeq, 4);
    expect(summary.complete, isTrue);

    final metaRes = store.buildUploadMeta('take-001');
    expect(metaRes, isA<Ok<UploadMetaMessage>>());
    final meta = (metaRes as Ok<UploadMetaMessage>).value;
    expect(meta.sensorOrientationDeg, 90);
    expect(meta.facing, 'back');
    expect(meta.hello.phoneId, hello.phoneId);
    expect(meta.settings.lens, 'back-wide');

    // Resuming from ackSeq=1 skips seq 1 and rewrites stream=1 in byte 5.
    final uploadRes = store.readUploadPackets('take-001', ackSeq: 1);
    expect(uploadRes, isA<Ok<List<StoredUploadPacket>>>());
    final packets = (uploadRes as Ok<List<StoredUploadPacket>>).value;
    expect(packets.map((p) => p.seq).toList(), <int>[2, 3, 4]);
    for (final item in packets) {
      final decoded =
          (FrameHeader.decode(item.packet) as Ok<FrameHeader>).value;
      expect(decoded.stream, uploadMediaStream);
    }

    // markSaved deletes <root>/take-001/.
    expect(store.markSaved('take-001'), isA<Ok<void>>());
    expect(takeDir.existsSync(), isFalse);
    expect(store.buildTakesList().takes, isEmpty);
  });

  test('TakeStore retention tiers: >= 2 GB keeps all segments, 512 MB..2 GB prunes acked head segments, < 512 MB signals auto-stop', () {
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    var freeBytes = 3 * gb;
    final stoppedTakes = <String>[];
    final store = TakeStore.open(
      tempDir,
      policy: const TakeStorePolicy(
        segmentBytes: 400,
        pruneThresholdBytes: 2 * gb,
        stopThresholdBytes: 512 * mb,
      ),
      readFreeStorageBytes: () => freeBytes,
      onLowStorageStop: stoppedTakes.add,
    );
    addTearDown(store.close);
    store.startTake('take-tiers', isLive: true);

    final payload = Uint8List(
      200,
    ); // 96 + 200 = 296 bytes -> 1 packet per segment.
    for (var seq = 1; seq <= 4; seq++) {
      expect(
        store.record(
          testFrameHeader(
            seq: seq,
            frameIndex: seq - 1,
            captureTimeNs: seq * 16_000_000,
            payloadBytes: payload.length,
          ),
          payload,
        ),
        isA<Ok<bool>>(),
      );
    }
    expect(store.filesForTake('take-tiers').length, 4);

    // Tier 1 (>= 2 GB): acking seq 2 keeps ALL 4 segments on disk.
    store.ack(2, take: 'take-tiers');
    expect(store.filesForTake('take-tiers').length, 4);
    expect(store.manifestFor('take-tiers')!.prunedThroughSeq, 0);

    // Tier 2 (512 MB <= free < 2 GB): checkStorage / ack prunes fully-acked head segments!
    freeBytes = 1 * gb;
    expect(store.checkStorage(), StorageTier.pruneAcked);
    expect(store.filesForTake('take-tiers').length, 2);
    expect(store.manifestFor('take-tiers')!.prunedThroughSeq, 2);
    expect(store.manifestFor('take-tiers')!.segments, <String>[
      '0002.aimf',
      '0003.aimf',
    ]);

    // Tier 3 (< 512 MB): checked on 1 Hz tick AND on segment roll -> signals clean auto-stop!
    freeBytes = 400 * mb;
    expect(store.checkStorage(), StorageTier.lowSpaceStop);
    expect(stoppedTakes, <String>['take-tiers']);

    // Rolling to next segment under 512 MB refuses with link.storage.low.
    final lowRes = store.record(
      testFrameHeader(
        seq: 5,
        frameIndex: 4,
        captureTimeNs: 5 * 16_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    expect(lowRes, isA<Err<bool>>());
    expect((lowRes as Err<bool>).id, 'link.storage.low');
    expect(store.isTakeStopped('take-tiers'), isTrue);
  });

  test('TakeStore.open() crash recovery truncates torn trailing packets, keeps interrupted takes recoverable, and deletes savedOnPc takes', () {
    final hello = goldenIphoneHello();
    final settings = _sampleSettings();
    final store1 = TakeStore.open(tempDir);
    store1.startTake(
      'take-crash',
      hello: hello,
      settings: settings,
      widthPx: 1920,
      heightPx: 1080,
      fps: 30,
      isLive: true,
    );
    final payload = Uint8List.fromList(List<int>.generate(64, (i) => i));
    for (var seq = 1; seq <= 3; seq++) {
      store1.record(
        testFrameHeader(
          kind: seq == 1 ? FrameKind.key : FrameKind.delta,
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 33_000_000,
          payloadBytes: payload.length,
        ),
        payload,
      );
    }
    store1.startTake(
      'take-already-saved',
      hello: hello,
      settings: settings,
      isLive: false,
    );
    store1.record(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    store1.close();

    // Simulate crash artifacts:
    // 1. Append a torn 4th packet (valid 96-byte header claiming 500 bytes, only 20 bytes written).
    final segFile = File(
      '${tempDir.path}${Platform.pathSeparator}take-crash${Platform.pathSeparator}0000.aimf',
    );
    final validLen = segFile.lengthSync();
    final tornHeader = testFrameHeader(
      seq: 4,
      frameIndex: 3,
      captureTimeNs: 4 * 33_000_000,
      payloadBytes: 500,
    ).encode();
    final raf = segFile.openSync(mode: FileMode.append);
    raf.writeFromSync(tornHeader);
    raf.writeFromSync(Uint8List(20));
    raf.closeSync();

    // 2. Leave a stray manifest.json.tmp file.
    final tmpFile = File(
      '${tempDir.path}${Platform.pathSeparator}take-crash${Platform.pathSeparator}manifest.json.tmp',
    )..writeAsStringSync('{partial');

    // 3. Mark take-already-saved as savedOnPc: true as if app crashed before folder delete.
    final savedDir = Directory(
      '${tempDir.path}${Platform.pathSeparator}take-already-saved',
    );
    final savedManifest = (readManifestFile(savedDir) as Ok<TakeManifest>).value
        .copyWith(savedOnPc: true);
    writeManifestAtomic(savedDir, savedManifest);

    // Reopen store: crash recovery runs automatically!
    final store2 = TakeStore.open(tempDir);
    addTearDown(store2.close);

    expect(
      savedDir.existsSync(),
      isFalse,
      reason: 'takes marked savedOnPc: true are deleted on TakeStore.open()',
    );
    expect(
      tmpFile.existsSync(),
      isFalse,
      reason: 'stray manifest.json.tmp is cleaned up on TakeStore.open()',
    );
    expect(
      segFile.lengthSync(),
      validLen,
      reason: 'torn trailing packet is truncated back to exact valid boundary',
    );

    final recovered = store2.manifestFor('take-crash');
    expect(recovered, isNotNull);
    expect(recovered!.complete, isFalse);
    expect(recovered.frames, 3);
    expect(recovered.lastSeq, 3);
    expect(recovered.bytes, validLen);
    expect(store2.buildTakesList().takes.map((t) => t.take), <String>[
      'take-crash',
    ]);
    final upload = (store2.readUploadPackets(
      'take-crash',
    ) as Ok<List<StoredUploadPacket>>).value;
    expect(upload.map((p) => p.seq).toList(), <int>[1, 2, 3]);
  });

  test('TakeStore refuses reopening a complete take and refuses openUploadReader below prunedThroughSeq', () {
    const gb = 1024 * 1024 * 1024;
    final store = TakeStore.open(
      tempDir,
      policy: const TakeStorePolicy(
        segmentBytes: 400,
        pruneThresholdBytes: 2 * gb,
        stopThresholdBytes: 512 * 1024 * 1024,
      ),
      readFreeStorageBytes: () => 1 * gb,
    );
    addTearDown(store.close);

    store.startTake(
      'take-pruned',
      hello: goldenIphoneHello(),
      settings: _sampleSettings(),
      isLive: true,
    );
    final payload = Uint8List(200);
    for (var seq = 1; seq <= 4; seq++) {
      store.record(
        testFrameHeader(
          kind: seq == 1 ? FrameKind.key : FrameKind.delta,
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 16_000_000,
          payloadBytes: payload.length,
        ),
        payload,
      );
    }
    store.ack(2, take: 'take-pruned');
    expect(store.manifestFor('take-pruned')!.prunedThroughSeq, 2);
    store.finishTake('take-pruned', complete: true);
    final bytesAfterFinish = store.manifestFor('take-pruned')!.bytes;
    final segLenAfterFinish = store
        .filesForTake('take-pruned')
        .last
        .lengthSync();

    // Appending directly to a completed active take must fail without touching disk.
    final directAppend = store.record(
      testFrameHeader(
        seq: 5,
        frameIndex: 4,
        captureTimeNs: 5 * 16_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    expect(directAppend, isA<Err<bool>>());
    expect((directAppend as Err<bool>).id, 'phone.store.completed');
    expect(store.manifestFor('take-pruned')!.bytes, bytesAfterFinish);
    expect(
      store.filesForTake('take-pruned').last.lengthSync(),
      segLenAfterFinish,
    );

    // Starting a new take and then trying to reopen take-pruned must keep activeTake intact.
    expect(store.startTake('take-next', isLive: true), isA<Ok<void>>());
    final reopen = store.startTake('take-pruned', isLive: true);
    expect(reopen, isA<Err<void>>());
    expect((reopen as Err<void>).id, 'phone.store.completed');
    expect(
      store.activeTake,
      'take-next',
      reason: 'refused startTake must not clobber _activeTake',
    );

    final badUpload = store.openUploadReader('take-pruned', ackSeq: 0);
    expect(badUpload, isA<Err<TakeUploadReader>>());
    expect((badUpload as Err<TakeUploadReader>).id, 'phone.upload.pruned');

    final okUpload = store.openUploadReader('take-pruned', ackSeq: 2);
    expect(okUpload, isA<Ok<TakeUploadReader>>());
    final reader = (okUpload as Ok<TakeUploadReader>).value;
    final seqs = <int>[];
    try {
      while (true) {
        final next = (reader.nextPacket() as Ok<StoredUploadPacket?>).value;
        if (next == null) break;
        seqs.add(next.seq);
        expect(
          (FrameHeader.decode(next.packet) as Ok<FrameHeader>).value.stream,
          uploadMediaStream,
        );
      }
    } finally {
      reader.close();
    }
    expect(seqs, <int>[3, 4]);
  });

  test('reconcileActiveTake finishes stale live takes as incomplete and evicts only other takes from unacked', () {
    final store = TakeStore.open(tempDir);
    addTearDown(store.close);
    store.startTake('take-old', isLive: true);
    final payload = Uint8List(32);
    for (var seq = 1; seq <= 3; seq++) {
      store.record(
        testFrameHeader(
          kind: seq == 1 ? FrameKind.key : FrameKind.delta,
          seq: seq,
          frameIndex: seq - 1,
          captureTimeNs: seq * 1_000_000_000,
          payloadBytes: payload.length,
        ),
        payload,
      );
    }
    expect(store.listTakes(), isEmpty, reason: 'live take hidden while live');
    expect(store.spoolSeconds, closeTo(2.0, 1e-6));

    final stale = store.reconcileActiveTake(null);
    expect(stale, <String>['take-old']);
    expect(store.spoolSeconds, 0.0);
    expect(store.isEmpty, isTrue);
    final listed = store.listTakes();
    expect(listed, hasLength(1));
    expect(listed.single.take, 'take-old');
    expect(listed.single.complete, isFalse);
  });
}
