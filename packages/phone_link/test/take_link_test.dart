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
      spoolDir: spoolDir,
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
      spoolDir: spoolDir,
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
      spoolDir: spoolDir,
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
      spoolDir: spoolDir,
      clock: clock,
      log: phoneLog,
    ) as Ok<TakeLink>).value;
    addTearDown(link.close);

    final ctrl = await pc.controlSocket;
    ctrl.add(const SyncMessage(t0Ns: 12345).toJsonString());

    final syncedMsg = await synced.future.timeout(const Duration(seconds: 2));
    expect(syncedMsg.t1Ns, 9000000000000);
    expect(syncedMsg.t2Ns, 9000000000000);

    final logMsg = await logged.future.timeout(const Duration(seconds: 2));
    expect(logMsg.tNs, 9000000000000);
    expect(logMsg.level, LogLevel.info);
    expect(logMsg.line, 'link: phase test');
  });
}

final class _FixedClock implements Clock {
  _FixedClock(this._ns);
  final int _ns;
  @override
  int nowNs() => _ns;
}
