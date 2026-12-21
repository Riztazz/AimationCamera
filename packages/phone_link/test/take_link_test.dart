import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_take_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('a drop mid-take keeps one link: spooled frames resend after welcome and the seq continues', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_take_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    final secondControl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondControl.isCompleted) secondControl.complete(ws);
      }
    };
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 5),
      ),
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    var frameIndex = 0;
    void send(FrameKind kind) => expect(
      link.sendFrame(
        testFrameHeader(
          seq: 0,
          frameIndex: frameIndex,
          captureTimeNs: ++frameIndex * 1000000,
          payloadBytes: payload.length,
          kind: kind,
          flags: 0,
        ),
        payload,
      ),
      isA<Ok<void>>(),
      reason: 'a frame sends or spools',
    );

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl1.add(const RecordMessage(take: 'take-drop').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    send(FrameKind.key);
    send(FrameKind.delta);
    send(FrameKind.delta);
    ctrl1.add(const AckMessage(seq: 2).toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final reconnecting = link.client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.reconnecting,
    );
    await pc.dropMediaSocket();
    await reconnecting.timeout(const Duration(seconds: 2));
    send(FrameKind.delta);
    send(FrameKind.delta);

    final ctrl2 = await secondControl.future.timeout(
      const Duration(seconds: 2),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final before = pc.mediaHeaders.length;
    final back = link.client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.connected,
    );
    ctrl2.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 2,
        take: 'take-drop',
      ).toJsonString(),
    );
    await back.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    send(FrameKind.delta);
    ctrl2.add(const StopMessage(take: 'take-drop').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final after = pc.mediaHeaders.sublist(before);
    expect(
      after.map((h) => h.seq).toList(),
      <int>[3, 4, 5, 6, 7],
      reason: 'spooled 3..5 resend from ackSeq + 1, live 6 and the end 7 continue the seq',
    );
    expect(
      after.every((h) => (h.flags & FrameFlag.recorded) != 0),
      isTrue,
      reason: 'every frame of the take is recorded',
    );
    expect(after.last.kind, FrameKind.endOfTake, reason: 'stop ends the take');
    final stopped = pc.controlMessages.whereType<StoppedMessage>().single;
    expect(stopped.lastSeq, 7, reason: 'stopped names the end frame seq');
  });

  test('a PC that refuses the hello closes the link at once with its refusal and no retry', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_take_rf_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage) {
        ws.add(
          const ErrorMessage(
            id: 'camera.app.busy',
            message: 'Another phone is linked.',
            fix: 'Unlink the other phone.',
          ).toJsonString(),
        );
        unawaited(pc.closeClients());
      }
    };
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 5),
      ),
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    await link.client.done.timeout(
      const Duration(seconds: 2),
      onTimeout: () => fail('a refused link closes instead of retrying'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      link.refusal?.id,
      'camera.app.busy',
      reason: 'the link keeps the refusal',
    );
    expect(
      link.refusal?.message,
      'Another phone is linked.',
      reason: 'the refusal names why',
    );
    expect(
      pc.controlConnections,
      1,
      reason: 'a refused hello is never sent again',
    );
  });

  test('a welcomed link whose reconnect attempt the PC refuses closes with that refusal and tries no more', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_take_rr_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    pc.onControl = (ws, msg) {
      if (msg is! HelloMessage) return;
      if (pc.controlConnections == 1) {
        ws.add(
          const WelcomeMessage(
            protocol: 1,
            shared: 'a1b2c3d',
            ackSeq: 0,
            take: null,
          ).toJsonString(),
        );
      } else {
        ws.add(
          const ErrorMessage(
            id: 'camera.page.busy',
            message: 'The browser page holds the camera.',
            fix: 'Close the phone page.',
          ).toJsonString(),
        );
        unawaited(pc.closeClients());
      }
    };
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 5),
      ),
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(
      link.refusal,
      isNull,
      reason: 'a welcomed attempt carries no refusal',
    );

    await pc.dropMediaSocket();
    await link.client.done.timeout(
      const Duration(seconds: 3),
      onTimeout: () => fail('a refused reconnect closes the link'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(
      link.refusal?.id,
      'camera.page.busy',
      reason: 'the refusal of the reconnect attempt is kept',
    );
    expect(
      pc.controlConnections,
      2,
      reason: 'no attempt follows the refused one',
    );
  });

  test('TakeLink forwards clock and log to PhoneLinkClient', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_take_cl_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    final synced = Completer<SyncedMessage>();
    final logged = Completer<LogMessage>();
    pc.onControl = (ws, msg) {
      if (msg is SyncedMessage && !synced.isCompleted) synced.complete(msg);
      if (msg is LogMessage && !logged.isCompleted) logged.complete(msg);
    };
    final clock = _FixedClock(9000000000000);
    final phoneLog = PhoneLog(clock: clock);
    phoneLog.info('link: phase test');
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      clock: clock,
      log: phoneLog,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl.add(const SyncMessage(t0Ns: 12345).toJsonString());

    final syncedMsg = await synced.future.timeout(const Duration(seconds: 2));
    expect(syncedMsg.t1Ns, 9000000000000);
    expect(syncedMsg.t2Ns, 9000000000000);

    final logMsg = await logged.future.timeout(const Duration(seconds: 2));
    expect(logMsg.tNs, 9000000000000);
    expect(logMsg.level, LogLevel.info);
    expect(logMsg.line, 'link: phase test');
  });

  test('multi-batch spool drain (> 512 KB) over TLS WebSocket delivers every spooled and post-reconnect frame', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_mb_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    final secondControl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondControl.isCompleted) secondControl.complete(ws);
      }
    };
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 5),
      ),
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final bigPayload = Uint8List(100 * 1024);
    var frameIndex = 0;
    void send(FrameKind kind) => expect(
      link.sendFrame(
        testFrameHeader(
          seq: 0,
          frameIndex: frameIndex,
          captureTimeNs: ++frameIndex * 16000000,
          payloadBytes: bigPayload.length,
          kind: kind,
          flags: 0,
        ),
        bigPayload,
      ),
      isA<Ok<void>>(),
    );

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl1.add(const RecordMessage(take: 'take-mb').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    send(FrameKind.key);
    send(FrameKind.delta);
    ctrl1.add(const AckMessage(seq: 2).toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final reconnecting = link.client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.reconnecting,
    );
    await pc.dropMediaSocket();
    await reconnecting.timeout(const Duration(seconds: 2));

    // Spool 20 x 100 KB (~2 MB = 4 drain batches of 512 KB).
    for (var i = 0; i < 20; i++) {
      send(FrameKind.delta);
    }
    expect(
      link.client.spoolSeconds,
      greaterThan(0.2),
      reason: '20 frames spooled during drop',
    );

    final ctrl2 = await secondControl.future.timeout(
      const Duration(seconds: 2),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final before = pc.mediaHeaders.length;
    final back = link.client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.connected,
    );
    ctrl2.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 2,
        take: 'take-mb',
      ).toJsonString(),
    );
    await back.timeout(const Duration(seconds: 5));
    send(FrameKind.delta);
    send(FrameKind.delta);

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (pc.mediaHeaders.length < before + 22 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final after = pc.mediaHeaders.sublist(before);
    expect(
      after.map((h) => h.seq).toList(),
      List<int>.generate(22, (i) => i + 3),
      reason:
          'all 20 spooled frames (4 batches) and 2 live frames arrive in order',
    );
    ctrl2.add(const AckMessage(seq: 24).toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(
      link.client.spoolSeconds,
      0.0,
      reason: 'spool empties once PC acks the drained and live frames',
    );
  });

  test('deferRecord holds RecordMessage until beginTake, keeping pre-configure frames unrecorded', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_def_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      deferRecord: true,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl.add(const RecordMessage(take: 'take-def').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    var idx = 0;
    void send(FrameKind kind) => link.sendFrame(
      testFrameHeader(
        seq: 0,
        frameIndex: idx,
        captureTimeNs: ++idx * 1000000,
        payloadBytes: payload.length,
        kind: kind,
        flags: 0,
      ),
      payload,
    );

    // Frame sent before beginTake must stay unrecorded.
    send(FrameKind.key);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      pc.mediaHeaders.last.flags & FrameFlag.recorded,
      0,
      reason: 'frames before beginTake are not recorded while configure runs',
    );

    link.beginTake('take-def');
    send(FrameKind.key);
    send(FrameKind.delta);
    ctrl.add(const StopMessage(take: 'take-def').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final recorded = pc.mediaHeaders
        .where((h) => (h.flags & FrameFlag.recorded) != 0)
        .toList();
    expect(recorded.map((h) => h.kind).toList(), <FrameKind>[
      FrameKind.key,
      FrameKind.delta,
      FrameKind.endOfTake,
    ], reason: 'recorded frames begin only after beginTake');
  });

  test('deferRecord still sends endOfTake and stopped if stop arrives before beginTake', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_defs_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: spoolDir,
      deferRecord: true,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl.add(const RecordMessage(take: 'take-early-stop').toJsonString());
    ctrl.add(const StopMessage(take: 'take-early-stop').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final stopped = pc.controlMessages.whereType<StoppedMessage>().toList();
    expect(
      stopped,
      hasLength(1),
      reason: 'early stop still answers with stopped so PC does not hang',
    );
    expect(stopped.single.take, 'take-early-stop');
    expect(
      pc.mediaHeaders.any((h) => h.kind == FrameKind.endOfTake),
      isTrue,
      reason: 'early stop still sends endOfTake',
    );
  });

  test('TakeLink deferRecord creates no orphan take before beginTake, captures SettingsMessage, and replies camera.stop.idle on racing stop', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_tl5_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    const activeSettings = SettingsMessage(
      lens: 'back-wide',
      widthPx: 1920,
      heightPx: 1080,
      fps: 60,
      mbps: 50,
      keyIntervalS: 1,
      zoom: 1.0,
      focus: FocusControl(mode: FocusMode.locked, position: 0.5),
      shutter: ShutterControl(mode: ShutterMode.auto, nowS: 0.004),
      iso: IsoControl(mode: IsoMode.auto, now: 320),
      whiteBalance: WhiteBalanceMode.locked,
      stabilization: 'off',
      torch: false,
      refused: <RefusedSetting>[],
    );
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(),
      storeDir: storeDir,
      deferRecord: true,
      fallbackUploadSettings: () => activeSettings,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: link.client.sessionId,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );

    // Deferred record never confirmed by beginTake must not create an orphan take.
    ctrl.add(const RecordMessage(cmdId: 1, take: 'take-orphan').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(
      link.client.takeStore!.manifestFor('take-orphan'),
      isNull,
      reason:
          'deferred record does not create TakeStore entry before beginTake',
    );

    // Real deferred record started via beginTake captures settings for uploadMeta.
    ctrl.add(const RecordMessage(cmdId: 2, take: 'take-ok').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    link.beginTake('take-ok');
    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    link.sendFrame(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 0,
        frameIndex: 0,
        captureTimeNs: 1_000_000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
    );
    expect(
      link.client.takeStore!.buildUploadMeta('take-ok'),
      isA<Ok<UploadMetaMessage>>(),
      reason: 'TakeLink captures active settings so uploadMeta succeeds',
    );

    // Local auto-stop finishes the take; a racing StopMessage(cmdId: 3) gets camera.stop.idle.
    link.stopLocalAndSave();
    ctrl.add(const StopMessage(cmdId: 3, take: 'take-ok').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final stopReply = pc.controlMessages.whereType<CmdAckMessage>().singleWhere(
      (m) => m.replyTo == 3,
    );
    expect(stopReply.ok, isFalse);
    expect(stopReply.id, 'camera.stop.idle');

    // A RecordMessage targeting already-completed take-ok must be refused with
    // phone.store.completed without arming TakeRecorder or touching its segment!
    final completedSeg = link.client.takeStore!.filesForTake('take-ok').single;
    final completedLen = completedSeg.lengthSync();
    final completedBytes = link.client.takeStore!.manifestFor('take-ok')!.bytes;
    ctrl.add(const RecordMessage(cmdId: 4, take: 'take-ok').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));
    link.beginTake('take-ok');
    link.sendFrame(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 0,
        frameIndex: 1,
        captureTimeNs: 2_000_000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final recReply = pc.controlMessages.whereType<CmdAckMessage>().singleWhere(
      (m) => m.replyTo == 4,
    );
    expect(recReply.ok, isFalse);
    expect(recReply.id, 'phone.store.completed');
    expect(
      completedSeg.lengthSync(),
      completedLen,
      reason: 'completed take segment stays byte-for-byte untouched',
    );
    expect(
      link.client.takeStore!.manifestFor('take-ok')!.bytes,
      completedBytes,
    );
  });

  test('TakeLink does not arm TakeRecorder on welcome(take) when TakeStore already marks take complete, preserves ackSeq, and keeps preview frames unrecorded', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_tl6_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    final store = TakeStore.open(storeDir);
    addTearDown(store.close);
    store.startTake('take-done-local', isLive: false);
    store.finishTake('take-done-local', complete: true);

    final takes = TakeRecorder();
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: takes,
      takeStore: store,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final errors = <Err<Object?>>[];
    final errSub = link.client.errors.listen(errors.add);
    addTearDown(errSub.cancel);

    final ctrl = await pc.controlSocket;
    final welcomed = link.client.incoming.firstWhere(
      (m) => m is WelcomeMessage,
    );
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: link.client.sessionId,
        ackSeq: 40,
        take: 'take-done-local',
      ).toJsonString(),
    );
    await welcomed.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(takes.take, isNull, reason: 'completed take must not arm recorder');
    expect(takes.seq, 40, reason: 'welcome ackSeq is still preserved');

    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    link.sendFrame(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 0,
        frameIndex: 0,
        captureTimeNs: 1_000_000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(
      pc.mediaHeaders.last.flags & FrameFlag.recorded,
      0,
      reason: 'preview frame stays unrecorded',
    );
    expect(
      errors,
      isEmpty,
      reason: 'no phone.store.completed error on preview frames',
    );
    expect(
      store.manifestFor(TakeStore.defaultTake),
      isNull,
      reason: 'no phantom default take directory is created',
    );

    // In-session stopLocalAndSave still resends StoppedMessage if PC welcomes with that take.
    ctrl.add(
      const RecordMessage(cmdId: 7, take: 'take-in-sess').toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    link.sendFrame(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 0,
        frameIndex: 1,
        captureTimeNs: 2_000_000,
        payloadBytes: payload.length,
        flags: 0,
      ),
      payload,
    );
    link.stopLocalAndSave();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final stoppedBefore = pc.controlMessages
        .whereType<StoppedMessage>()
        .where((m) => m.take == 'take-in-sess')
        .length;

    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: link.client.sessionId,
        ackSeq: takes.seq,
        take: 'take-in-sess',
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final stoppedAfter = pc.controlMessages
        .whereType<StoppedMessage>()
        .where((m) => m.take == 'take-in-sess')
        .length;
    expect(
      stoppedAfter,
      greaterThan(stoppedBefore),
      reason: 'in-session ended take still resends StoppedMessage on welcome',
    );
    expect(takes.take, isNull);
  });
}

final class _FixedClock implements Clock {
  _FixedClock(this._ns);
  final int _ns;
  @override
  int nowNs() => _ns;
}
