import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');

SettingsMessage _sampleSettings({int? replyTo}) => SettingsMessage(
  replyTo: replyTo,
  lens: 'back-wide',
  widthPx: 1920,
  heightPx: 1080,
  fps: 60,
  mbps: 50,
  keyIntervalS: 1,
  zoom: 1.0,
  focus: const FocusControl(mode: FocusMode.locked, position: 0.5),
  shutter: const ShutterControl(mode: ShutterMode.auto, nowS: 0.004),
  iso: const IsoControl(mode: IsoMode.auto, now: 320),
  whiteBalance: WhiteBalanceMode.locked,
  stabilization: 'off',
  torch: false,
  refused: const <RefusedSetting>[],
);

void _seedTake(
  TakeStore store,
  String takeId, {
  required int frameCount,
  int payloadBytes = 200,
}) {
  store.startTake(
    takeId,
    hello: goldenIphoneHello(),
    settings: _sampleSettings(),
    lens: 'back-wide',
    facing: 'back',
    sensorOrientationDeg: 90,
    widthPx: 1920,
    heightPx: 1080,
    fps: 60,
    isLive: false,
  );
  final payload = Uint8List(payloadBytes);
  for (var seq = 1; seq <= frameCount; seq++) {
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
  store.record(
    testFrameHeader(
      kind: FrameKind.endOfTake,
      seq: frameCount + 1,
      frameIndex: frameCount,
      captureTimeNs: (frameCount + 1) * 16_000_000,
      payloadBytes: 0,
    ),
    Uint8List(0),
  );
  store.ack(frameCount + 1, take: takeId);
  store.finishTake(takeId, complete: true);
}

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_v2_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('session ID is 32-hex, shared across /control and /media per attempt, and regenerated on reconnect', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final secondCtrl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondCtrl.isCompleted) secondCtrl.complete(ws);
      }
    };

    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(seconds: 3),
      ),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl1 = await pc.controlSocket;
    final sid1 = client.sessionId;
    expect(_hex32.hasMatch(sid1), isTrue);
    expect(pc.controlSessions.first, sid1);
    expect(pc.mediaSessions.first, sid1);

    ctrl1.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: sid1,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    await pc.dropMediaSocket();
    await secondCtrl.future.timeout(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final sid2 = client.sessionId;
    expect(_hex32.hasMatch(sid2), isTrue);
    expect(sid2, isNot(sid1), reason: 'fresh 128-bit session per attempt');
    expect(pc.controlSessions.last, sid2);
    expect(pc.mediaSessions.last, sid2);
  });

  test('CommandFifo serializes stateful commands in FIFO order with exact cmdId/replyTo correlation', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final execOrder = <String>[];
    final cmd1Gate = Completer<void>();

    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      onCommand: (cmd) async {
        switch (cmd) {
          case ConfigureMessage(:final cmdId):
            execOrder.add('start:$cmdId');
            await cmd1Gate.future;
            execOrder.add('end:$cmdId');
            return _sampleSettings();
          case SetMessage(:final cmdId):
            execOrder.add('run:$cmdId');
            return _sampleSettings();
          case RecordMessage(:final cmdId):
            execOrder.add('run:$cmdId');
            return CmdAckMessage(replyTo: cmdId, ok: true);
          case CalibrateMessage(:final cmdId):
            execOrder.add('run:$cmdId');
            return CmdAckMessage(replyTo: cmdId, ok: true);
          case StopMessage(:final cmdId, :final take):
            execOrder.add('run:$cmdId');
            return StoppedMessage(replyTo: cmdId, take: take, lastSeq: 12);
          default:
            return null;
        }
      },
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      const ConfigureMessage(
        cmdId: 10,
        lens: 'back-wide',
        widthPx: 1920,
        heightPx: 1080,
        fps: 60,
        mbps: 50,
        keyIntervalS: 1,
      ).toJsonString(),
    );
    ctrl.add(const SetMessage(cmdId: 11, zoom: 1.5).toJsonString());
    ctrl.add(
      const RecordMessage(
        cmdId: 12,
        take: 'take-fifo',
        autoLock: true,
      ).toJsonString(),
    );
    ctrl.add(const CalibrateMessage(cmdId: 13, active: true).toJsonString());
    ctrl.add(const StopMessage(cmdId: 14, take: 'take-fifo').toJsonString());

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      execOrder,
      <String>['start:10'],
      reason: 'subsequent commands wait behind cmdId 10 in strict serial FIFO',
    );
    cmd1Gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(execOrder, <String>[
      'start:10',
      'end:10',
      'run:11',
      'run:12',
      'run:13',
      'run:14',
    ]);

    final replies = pc.controlMessages
        .where(
          (m) =>
              m is SettingsMessage || m is CmdAckMessage || m is StoppedMessage,
        )
        .toList();
    expect(replies, hasLength(5));
    expect((replies[0] as SettingsMessage).replyTo, 10);
    expect((replies[1] as SettingsMessage).replyTo, 11);
    expect((replies[2] as CmdAckMessage).replyTo, 12);
    expect((replies[3] as CmdAckMessage).replyTo, 13);
    expect((replies[4] as StoppedMessage).replyTo, 14);
  });

  test('welcome.savedTakes reconciles TakeStore, sends takesList, supports uploadRequest, windowed stream=1 upload, abort, and saved', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_up_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    final store = TakeStore.open(storeDir);
    addTearDown(store.close);
    _seedTake(store, 'take-already-pc', frameCount: 2);
    _seedTake(
      store,
      'take-upload',
      frameCount: 5,
      payloadBytes: 204,
    ); // 300 B/pkt

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final uploadStates = <bool>[];
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: store,
      statusInputs: () => const StatusInputs(
        fps: 0.0,
        thermal: ThermalState.nominal,
        battery: 0.9,
        charging: true,
        freeStorageMb: 40000,
        expiresDays: 6,
      ),
      statusInterval: const Duration(milliseconds: 40),
      onUploadStateChanged: uploadStates.add,
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
        savedTakes: const <String>['take-already-pc'],
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      store.manifestFor('take-already-pc'),
      isNull,
      reason: 'welcome.savedTakes deletes already-finalized takes on connect',
    );
    final initialLists = pc.controlMessages
        .whereType<TakesListMessage>()
        .toList();
    expect(initialLists, isNotEmpty);
    expect(initialLists.last.takes.map((t) => t.take).toList(), <String>[
      'take-upload',
    ]);

    // Phone UI triggers uploadRequest.
    expect(client.requestUpload('take-upload'), isA<Ok<void>>());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(
      pc.controlMessages.whereType<UploadRequestMessage>().single.take,
      'take-upload',
    );

    // PC starts upload resuming from ackSeq=1 with a 600-byte window (2 x 300 B packets).
    final statusesBeforeUpload = pc.controlMessages
        .whereType<StatusMessage>()
        .length;
    ctrl.add(
      const UploadStartMessage(
        cmdId: 21,
        take: 'take-upload',
        ackSeq: 1,
        windowBytes: 600,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));

    // Verify cmdAck(replyTo: 21, ok: true) + uploadMeta arrived.
    expect(
      pc.controlMessages.whereType<CmdAckMessage>().any(
        (m) => m.replyTo == 21 && m.ok,
      ),
      isTrue,
    );
    final meta = pc.controlMessages.whereType<UploadMetaMessage>().single;
    expect(meta.take, 'take-upload');
    expect(meta.sensorOrientationDeg, 90);
    expect(meta.lastSeq, 6);

    // Paced by 600-byte window: only seq 2 and 3 (600 bytes) sent before ack!
    final sentBeforeAck = pc.mediaHeaders
        .where((h) => h.stream == uploadMediaStream)
        .map((h) => h.seq)
        .toList();
    expect(sentBeforeAck, <int>[
      2,
      3,
    ], reason: 'upload respects window_bytes and pauses until ack(stream=1)');
    // Status keeps ticking continuously even while paused on upload window!
    expect(
      pc.controlMessages.whereType<StatusMessage>().length,
      greaterThan(statusesBeforeUpload),
    );

    // PC acks seq 3 -> opens window for remaining seq 4, 5, 6 (endOfTake).
    ctrl.add(
      const AckMessage(
        stream: uploadMediaStream,
        take: 'take-upload',
        seq: 3,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));
    ctrl.add(
      const AckMessage(
        stream: uploadMediaStream,
        take: 'take-upload',
        seq: 5,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    final allUploadSeqs = pc.mediaHeaders
        .where((h) => h.stream == uploadMediaStream)
        .map((h) => h.seq)
        .toList();
    expect(allUploadSeqs, <int>[2, 3, 4, 5, 6]);
    expect(uploadStates, <bool>[true, false]);

    // PC sends saved(cmdId: 22) -> deletes take and replies cmdAck(replyTo: 22, ok: true).
    ctrl.add(const SavedMessage(cmdId: 22, take: 'take-upload').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(
      pc.controlMessages.whereType<CmdAckMessage>().any(
        (m) => m.replyTo == 22 && m.ok,
      ),
      isTrue,
    );
    expect(store.manifestFor('take-upload'), isNull);
  });

  test('uploadAbort cancels an active stream=1 upload blocked on window_bytes and replies cmdAck(ok: true)', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_ab_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    final store = TakeStore.open(storeDir);
    addTearDown(store.close);
    _seedTake(store, 'take-abort', frameCount: 6, payloadBytes: 204);

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: store,
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl.add(
      const UploadStartMessage(
        cmdId: 30,
        take: 'take-abort',
        ackSeq: 0,
        windowBytes: 300,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(client.isUploading, isTrue);

    ctrl.add(
      const UploadAbortMessage(cmdId: 31, take: 'take-abort').toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(client.isUploading, isFalse);
    expect(
      pc.controlMessages.whereType<CmdAckMessage>().any(
        (m) => m.replyTo == 31 && m.ok,
      ),
      isTrue,
    );
  });

  test('media write stall timeout (#7858) emits link.media.stall and triggers clean reconnect', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    var stallFirstWrite = true;
    final secondCtrl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondCtrl.isCompleted) secondCtrl.complete(ws);
      }
    };

    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(seconds: 3),
      ),
      liveness: const LivenessConfig(
        mediaWriteTimeout: Duration(milliseconds: 120),
      ),
      mediaWriterOverride: (batch) async {
        if (stallFirstWrite) {
          stallFirstWrite = false;
          await Completer<void>().future; // Hang forever -> stall!
        }
        return const Ok(null);
      },
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final errors = <Err<Object?>>[];
    final errSub = client.errors.listen(errors.add);
    addTearDown(errSub.cancel);

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    client.sendMediaFrame(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1000,
        payloadBytes: payload.length,
      ),
      payload,
    );

    await secondCtrl.future.timeout(const Duration(seconds: 3));
    expect(
      errors.any((e) => e.id == 'link.media.stall'),
      isTrue,
      reason:
          'stalled /media write times out with link.media.stall and reconnects',
    );
  });

  test('RX silence watchdog tears down the pair and reconnects after rxSilenceTimeout', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final secondCtrl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondCtrl.isCompleted) secondCtrl.complete(ws);
      }
    };

    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(seconds: 3),
      ),
      liveness: const LivenessConfig(
        rxSilenceTimeout: Duration(milliseconds: 180),
      ),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final errors = <Err<Object?>>[];
    final errSub = client.errors.listen(errors.add);
    addTearDown(errSub.cancel);

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );

    await secondCtrl.future.timeout(const Duration(seconds: 3));
    expect(
      errors.any((e) => e.id == 'link.liveness.timeout'),
      isTrue,
      reason:
          'RX silence past rxSilenceTimeout tears down sockets and reconnects',
    );
  });

  test('multi-segment lazy upload serializes /media writes, drains queued outbox after upload, keeps completed take on welcome, and refuses ackSeq < prunedThroughSeq', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_ser_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    const gb = 1024 * 1024 * 1024;
    final store = TakeStore.open(
      storeDir,
      policy: const TakeStorePolicy(
        segmentBytes: 400,
        pruneThresholdBytes: 2 * gb,
        stopThresholdBytes: 512 * 1024 * 1024,
      ),
      readFreeStorageBytes: () => 1 * gb,
    );
    addTearDown(store.close);

    store.startTake(
      'take-multi',
      hello: goldenIphoneHello(),
      settings: _sampleSettings(),
      lens: 'back-wide',
      facing: 'back',
      sensorOrientationDeg: 90,
      widthPx: 1920,
      heightPx: 1080,
      fps: 60,
      isLive: true,
    );
    final payload = Uint8List(204);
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
    store.ack(2, take: 'take-multi');
    store.finishTake('take-multi', complete: true);
    expect(store.manifestFor('take-multi')!.prunedThroughSeq, 2);

    var activeWrites = 0;
    var maxConcurrentWrites = 0;
    final writtenPackets = <FrameHeader>[];
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: store,
      mediaWriterOverride: (batch) async {
        activeWrites++;
        if (activeWrites > maxConcurrentWrites) {
          maxConcurrentWrites = activeWrites;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
        for (final pkt in batch) {
          writtenPackets.add(
            (FrameHeader.decode(pkt) as Ok<FrameHeader>).value,
          );
        }
        activeWrites--;
        return const Ok(null);
      },
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 2,
        take: 'take-multi',
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final takesLists = pc.controlMessages
        .whereType<TakesListMessage>()
        .toList();
    expect(
      takesLists.last.takes.map((t) => t.take),
      contains('take-multi'),
      reason: 'completed take stays visible in takesList after welcome(take)',
    );

    ctrl.add(
      const UploadStartMessage(
        cmdId: 40,
        take: 'take-multi',
        ackSeq: 0,
        windowBytes: 300,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final prunedAck = pc.controlMessages.whereType<CmdAckMessage>().singleWhere(
      (m) => m.replyTo == 40,
    );
    expect(prunedAck.ok, isFalse);
    expect(prunedAck.id, 'phone.upload.pruned');
    expect(pc.controlMessages.whereType<UploadMetaMessage>(), isEmpty);

    client.sendMediaFrame(
      testFrameHeader(
        seq: 100,
        frameIndex: 100,
        captureTimeNs: 100_000_000,
        payloadBytes: 4,
        flags: 0,
      ),
      Uint8List(4),
    );
    ctrl.add(
      const UploadStartMessage(
        cmdId: 41,
        take: 'take-multi',
        ackSeq: 2,
        windowBytes: 300,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    store.startTake('take-live-after', isLive: true);
    client.sendMediaFrame(
      testFrameHeader(
        seq: 101,
        frameIndex: 101,
        captureTimeNs: 101_000_000,
        payloadBytes: 4,
        flags: FrameFlag.recorded,
      ),
      Uint8List(4),
    );

    ctrl.add(
      const AckMessage(
        stream: uploadMediaStream,
        take: 'take-multi',
        seq: 3,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 140));

    expect(
      maxConcurrentWrites,
      1,
      reason: 'all /media writes serialize on one chain with zero overlap',
    );
    expect(
      writtenPackets
          .where((h) => h.stream == uploadMediaStream)
          .map((h) => h.seq)
          .toList(),
      <int>[3, 4],
    );
    expect(
      writtenPackets.any((h) => h.stream == liveMediaStream && h.seq == 101),
      isTrue,
      reason: 'packets queued during upload drain once upload finishes',
    );
  });

  test('welcome(take: null) finishes stale live takes as interrupted, evicts unacked frames, drops spoolSeconds to 0, and announces salvaged takes in takesList', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_stale_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    final store = TakeStore.open(storeDir);
    addTearDown(store.close);

    final secondCtrl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondCtrl.isCompleted) secondCtrl.complete(ws);
      }
    };

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: store,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(seconds: 3),
      ),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    // Start a live take and drop the link while unacked frames are spooled.
    store.startTake('take-abandoned', hello: goldenIphoneHello(), isLive: true);
    final reconnecting = client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.reconnecting,
    );
    await pc.dropMediaSocket();
    await reconnecting.timeout(const Duration(seconds: 3));
    final payload = Uint8List(64);
    for (var seq = 1; seq <= 3; seq++) {
      client.sendMediaFrame(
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
    expect(client.spoolSeconds, closeTo(2.0, 1e-6));
    expect(store.listTakes(), isEmpty);

    final mediaBeforeWelcome = pc.mediaHeaders.length;
    final ctrl2 = await secondCtrl.future.timeout(const Duration(seconds: 3));
    ctrl2.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(
      client.spoolSeconds,
      0.0,
      reason: 'evicting abandoned take frames clears spoolSeconds immediately',
    );
    expect(
      pc.mediaHeaders.length,
      mediaBeforeWelcome,
      reason: 'abandoned live frames do not drain onto stream=0 on welcome(take: null)',
    );
    final salvaged = store.listTakes();
    expect(salvaged.map((t) => t.take), contains('take-abandoned'));
    expect(
      salvaged.singleWhere((t) => t.take == 'take-abandoned').complete,
      isFalse,
    );
    final latestList = pc.controlMessages.whereType<TakesListMessage>().last;
    expect(
      latestList.takes.any((t) => t.take == 'take-abandoned' && !t.complete),
      isTrue,
      reason: 'takesList immediately advertises the salvaged interrupted take',
    );
  });
}
