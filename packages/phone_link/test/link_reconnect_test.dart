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
    certDir = Directory.systemTemp.createTempSync('phone_link_rec_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('reconnect resends spooled frames from ackSeq + 1 in order, queues live frames behind spool, drops unrecorded offline frames, and flushes PhoneLog', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final log = PhoneLog();
    log.info('boot line');

    final secondControl = Completer<WebSocket>();
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage && pc.controlConnections >= 2) {
        if (!secondControl.isCompleted) secondControl.complete(ws);
      }
    };

    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      storeDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 5),
      ),
      log: log,
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl1 = await pc.controlSocket;
    ctrl1.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    ctrl1.add(const RecordMessage(take: 'take-rec').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);
    for (var s = 1; s <= 3; s++) {
      expect(
        client.sendMediaFrame(
          testFrameHeader(
            seq: s,
            frameIndex: s - 1,
            captureTimeNs: s * 1_000_000_000,
            payloadBytes: payload.length,
            kind: s == 1 ? FrameKind.key : FrameKind.delta,
          ),
          payload,
        ),
        isA<Ok<void>>(),
      );
    }
    ctrl1.add(const AckMessage(seq: 2).toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final reconnecting = client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.reconnecting,
    );
    await pc.dropMediaSocket();
    await reconnecting.timeout(const Duration(seconds: 2));

    log.warn('offline line');
    for (var s = 4; s <= 5; s++) {
      expect(
        client.sendMediaFrame(
          testFrameHeader(
            seq: s,
            frameIndex: s - 1,
            captureTimeNs: s * 1_000_000_000,
            payloadBytes: payload.length,
          ),
          payload,
        ),
        isA<Ok<void>>(),
      );
    }
    // Unrecorded preview frame while offline must never be spooled or resent.
    expect(
      client.sendMediaFrame(
        testFrameHeader(
          seq: 6,
          frameIndex: 5,
          captureTimeNs: 6_000_000_000,
          payloadBytes: payload.length,
          flags: 0,
        ),
        payload,
      ),
      isA<Ok<void>>(),
    );
    expect(
      client.spoolSeconds,
      closeTo(2.0, 1e-6),
      reason: 'unacked seq 3 (3 s) through seq 5 (5 s) spans 2.0 s',
    );

    final ctrl2 = await secondControl.future.timeout(
      const Duration(seconds: 2),
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));

    // Live unrecorded frame sent while awaiting welcome queues behind spool.
    expect(
      client.sendMediaFrame(
        testFrameHeader(
          seq: 7,
          frameIndex: 6,
          captureTimeNs: 7_000_000_000,
          payloadBytes: payload.length,
          flags: 0,
        ),
        payload,
      ),
      isA<Ok<void>>(),
    );

    final countBeforeWelcome = pc.mediaHeaders.length;
    final backConnected = client.connectionStates.firstWhere(
      (s) => s == LinkConnectionState.connected,
    );
    ctrl2.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 2,
        take: 'take-rec',
      ).toJsonString(),
    );
    await backConnected.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final resentAndLive = pc.mediaHeaders
        .sublist(countBeforeWelcome)
        .map((h) => h.seq)
        .toList();
    expect(
      resentAndLive,
      <int>[3, 4, 5, 7],
      reason: 'spooled 3..5 resend from ackSeq + 1, offline preview 6 stays lost, live 7 queues behind spool',
    );

    final logLines = pc.controlMessages
        .whereType<LogMessage>()
        .map((m) => m.line)
        .toList();
    expect(
      logLines,
      <String>['boot line', 'offline line'],
      reason:
          'PhoneLog sends boot line on connect and offline line on reconnect',
    );
  });

  test('reconnect surfaces link.reconnect.timeout and closes when the PC stays unreachable past retryFor', () async {
    final pc = await FakePc.start(certDir);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(milliseconds: 140),
      ),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final errors = <Err<Object?>>[];
    final sub = client.errors.listen(errors.add);
    addTearDown(sub.cancel);
    final ctrl = await pc.controlSocket;
    ctrl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    await pc.close();
    await client.done.timeout(const Duration(seconds: 3));

    expect(client.isClosed, isTrue);
    expect(
      errors.any((e) => e.id == 'link.reconnect.timeout'),
      isTrue,
      reason: 'giving up after retryFor surfaces link.reconnect.timeout',
    );
  });
}
