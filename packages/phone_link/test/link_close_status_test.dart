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
      spoolDir: spoolDir,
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
}
