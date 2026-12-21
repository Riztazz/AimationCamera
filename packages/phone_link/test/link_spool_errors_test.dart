import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_se_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('a store write error emits link.spool.write once, keeps the link up, and still delivers live frames', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_err_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    // Block 0000.aimf of take-fail with a directory so opening it for write fails on OS I/O.
    Directory(
      '${storeDir.path}${Platform.pathSeparator}take-fail${Platform.pathSeparator}0000.aimf',
    ).createSync(recursive: true);

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      storeDir: storeDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 50),
        retryFor: Duration(seconds: 2),
      ),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final surfaced = <Err<Object?>>[];
    final sub = client.errors.listen(surfaced.add);
    addTearDown(sub.cancel);

    final ctrl = await pc.controlSocket;
    ctrl.add(const RecordMessage(take: 'take-fail').toJsonString());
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
          ),
          payload,
        ),
        isA<Ok<void>>(),
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      surfaced.where((e) => e.id == 'link.spool.write').length,
      1,
      reason:
          'store write error is emitted once and stops writing for that take',
    );
    expect(
      pc.controlMessages
          .whereType<ErrorMessage>()
          .where((e) => e.id == 'link.spool.write')
          .length,
      1,
      reason: 'PC receives link.spool.write once',
    );
    expect(
      client.connectionState,
      LinkConnectionState.connected,
      reason: 'disk error never tears down a healthy link',
    );
    expect(pc.controlConnections, 1);
    expect(pc.mediaHeaders.map((h) => h.seq).toList(), <int>[
      1,
      2,
      3,
    ], reason: 'all live frames still reach the PC despite disk failure');
  });

  test('low storage (< 512 MB) triggers TakeLink auto-stop, sends unsolicited stopped(replyTo: null), and saves take locally', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('phone_link_low_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    var freeBytes = 4 * 1024 * 1024 * 1024;
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final link = (await TakeLink.connect(
      target: target,
      hello: goldenIphoneHello(),
      takes: TakeRecorder(startsAtKeyFrame: false),
      storeDir: storeDir,
      storePolicy: const TakeStorePolicy(
        segmentBytes: 256,
        stopThresholdBytes: 512 * 1024 * 1024,
      ),
      readFreeStorageBytes: () => freeBytes,
      statusInputs: () => StatusInputs(
        fps: 60.0,
        thermal: ThermalState.nominal,
        battery: 0.9,
        charging: true,
        freeStorageMb: freeBytes ~/ (1024 * 1024),
        expiresDays: 6,
      ),
      statusInterval: const Duration(milliseconds: 40),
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
    ctrl.add(const RecordMessage(cmdId: 1, take: 'take-low').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final payload = Uint8List(100);
    link.sendFrame(
      testFrameHeader(
        kind: FrameKind.key,
        seq: 0,
        frameIndex: 0,
        captureTimeNs: 1_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    // Drop free storage below 512 MB -> 1 Hz status tick triggers clean auto-stop!
    freeBytes = 300 * 1024 * 1024;
    await Future<void>.delayed(const Duration(milliseconds: 120));

    final stopped = pc.controlMessages.whereType<StoppedMessage>().toList();
    expect(stopped, hasLength(1));
    expect(stopped.single.take, 'take-low');
    expect(
      stopped.single.replyTo,
      isNull,
      reason: 'auto-stop sends unsolicited stopped(replyTo: null)',
    );
    expect(link.client.takeStore!.manifestFor('take-low')!.complete, isTrue);
  });
}
