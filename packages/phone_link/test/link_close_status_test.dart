import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_cs_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test(
    'close hits its deadline and hard-destroys when a fake PC stops reading',
    () async {
      final pc = await FakePc.start(certDir);
      addTearDown(pc.close);
      final target = (parseLinkAddress(
        pc.qrUrl,
        wsPort: pc.server.port,
      ) as Ok<LinkTarget>).value;

      final client = (await PhoneLinkClient.connect(
        target: target,
        hello: goldenIphoneHello(),
        closeTimeout: const Duration(milliseconds: 200),
      ) as Ok<PhoneLinkClient>).value;

      await pc.controlSocket;
      pc.stallReads();

      final payload = Uint8List(64 * 1024);
      for (var i = 1; i <= 100; i++) {
        client.sendMediaFrame(
          testFrameHeader(
            seq: i,
            frameIndex: i - 1,
            captureTimeNs: i * 16_000_000,
            payloadBytes: payload.length,
            flags: 0,
          ),
          payload,
        );
      }

      final sw = Stopwatch()..start();
      await client.close();
      sw.stop();

      expect(
        sw.elapsedMilliseconds,
        lessThan(1500),
        reason: 'bounded close destroys stalled sockets instead of hanging',
      );
      expect(client.isClosed, isTrue);
    },
  );

  test('status timer reports injected values, measured mbps, spool_s, and frameIndex gaps', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_st_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      storeDir: spoolDir,
      statusInputs: () => const StatusInputs(
        fps: 60.0,
        thermal: ThermalState.nominal,
        battery: 0.85,
        charging: true,
        freeStorageMb: 32000,
        expiresDays: 6,
      ),
      statusInterval: const Duration(milliseconds: 50),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final ctrl = await pc.controlSocket;
    final welcomed = client.incoming.firstWhere((m) => m is WelcomeMessage);
    ctrl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await welcomed.timeout(const Duration(seconds: 2));

    final payload = Uint8List(4096);
    client.sendMediaFrame(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1_000_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    client.sendMediaFrame(
      testFrameHeader(
        seq: 2,
        frameIndex: 3,
        captureTimeNs: 2_500_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );

    await Future<void>.delayed(const Duration(milliseconds: 120));
    final statuses = pc.controlMessages.whereType<StatusMessage>().toList();
    expect(statuses, isNotEmpty);
    final s = statuses.first;
    expect(s.fps, 60.0);
    expect(s.mbps, greaterThan(0.0));
    expect(s.spoolS, closeTo(1.5, 1e-6));
    expect(s.dropped, 2, reason: 'gap from frameIndex 0 to 3 is 2 dropped');
    expect(s.battery, 0.85);
    expect(s.freeStorageMb, 32000);
  });

  test('close persists unsaved takes in storeDir and keeps caller-passed TakeStore open and reusable', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final payload = Uint8List.fromList(<int>[1, 2, 3, 4]);

    final ownedDir = Directory.systemTemp.createTempSync('phone_link_own_');
    addTearDown(() {
      if (ownedDir.existsSync()) ownedDir.deleteSync(recursive: true);
    });
    final ownedClient = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      storeDir: ownedDir,
    ) as Ok<PhoneLinkClient>).value;
    ownedClient.sendMediaFrame(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1_000_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    await ownedClient.close();
    expect(
      ownedDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.aimf')),
      isNotEmpty,
      reason: 'persistent TakeStore keeps unsaved takes on disk across close',
    );

    final callerDir = Directory.systemTemp.createTempSync('phone_link_ext_');
    addTearDown(() {
      if (callerDir.existsSync()) callerDir.deleteSync(recursive: true);
    });
    final callerStore = TakeStore.open(callerDir)..startTake('take-ext');
    addTearDown(callerStore.close);

    final first = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: callerStore,
    ) as Ok<PhoneLinkClient>).value;
    first.sendMediaFrame(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1_000_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    await first.close();
    expect(
      callerStore.filesForTake('take-ext'),
      isNotEmpty,
      reason: 'close does not close or delete a caller-owned TakeStore',
    );

    final second = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      takeStore: callerStore,
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(second.close);
    final errors = <Err<Object?>>[];
    final errSub = second.errors.listen(errors.add);
    addTearDown(errSub.cancel);

    expect(
      second.sendMediaFrame(
        testFrameHeader(
          seq: 2,
          frameIndex: 1,
          captureTimeNs: 2_000_000_000,
          payloadBytes: payload.length,
        ),
        payload,
      ),
      isA<Ok<void>>(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      errors,
      isEmpty,
      reason: 'reusing a caller-owned TakeStore across connects emits no link.spool.closed error',
    );
    expect(callerStore.containsSeq(2), isTrue);
    expect(pc.mediaHeaders.any((h) => h.seq == 2), isTrue);
  });

  test('no log or status leaves before welcome, and a refused hello loses no log line', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;

    final log = PhoneLog(clock: StopwatchClock());
    log.info('buffered before connect');

    final refused = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      log: log,
      statusInputs: () => const StatusInputs(
        fps: 60.0,
        thermal: ThermalState.nominal,
        battery: 0.85,
        charging: false,
        freeStorageMb: 32000,
        expiresDays: 6,
      ),
      statusInterval: const Duration(milliseconds: 20),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(refused.close);

    final ctrl1 = await pc.controlSocket;
    await Future<void>.delayed(const Duration(milliseconds: 70));
    expect(
      pc.controlMessages.whereType<LogMessage>(),
      isEmpty,
      reason: 'no log line leaves before welcome',
    );
    expect(
      pc.controlMessages.whereType<StatusMessage>(),
      isEmpty,
      reason: 'no status message leaves before welcome',
    );

    ctrl1.add(
      const ErrorMessage(
        id: 'camera.app.busy',
        message: 'Another phone is linked.',
        fix: 'Close the other phone.',
      ).toJsonString(),
    );
    await pc.closeClients();
    await refused.done.timeout(const Duration(seconds: 3));

    final nextCtrl = pc.controlSocketStream.first;
    final accepted = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      log: log,
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(accepted.close);

    final ctrl2 = await nextCtrl.timeout(const Duration(seconds: 3));
    ctrl2.add(
      const WelcomeMessage(
        protocol: 1,
        shared: 'a1b2c3d',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
      pc.controlMessages.whereType<LogMessage>().map((m) => m.line),
      contains('buffered before connect'),
      reason: 'refused hello preserves buffered log lines for the next welcome',
    );
  });
}
