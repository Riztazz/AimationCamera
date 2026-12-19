import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

List<File> _spoolFiles(Directory dir) => dir.existsSync()
    ? dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.spool'))
          .toList()
    : <File>[];

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_se_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('a spool write error emits link.spool.write once, keeps the link up, and still delivers live frames', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_err_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });
    // Block segment 0 of take-fail with a directory so opening it for write fails on OS I/O.
    Directory('${spoolDir.path}${Platform.pathSeparator}take-fail.seg0.spool')
        .createSync();

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      spoolDir: spoolDir,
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
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(
      surfaced.where((e) => e.id == 'link.spool.write').length,
      1,
      reason:
          'spool write error is emitted once and stops spooling for that take',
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
      reason: 'spool disk error never tears down a healthy link',
    );
    expect(pc.controlConnections, 1);
    expect(pc.mediaHeaders.map((h) => h.seq).toList(), <int>[
      1,
      2,
      3,
    ], reason: 'all live frames still reach the PC despite spool failure');
  });

  test('past the spool cap, spooling stops and sends link.spool.cap to the PC while live frames keep flowing', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_cap_');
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
      spoolPolicy: const SpoolPolicy(segmentBytes: 256, maxBytes: 300),
    ) as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final payload = Uint8List(100);
    for (var s = 1; s <= 4; s++) {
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
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(
      pc.controlMessages
          .whereType<ErrorMessage>()
          .where((e) => e.id == 'link.spool.cap')
          .length,
      1,
      reason: 'PC sees link.spool.cap once when the cap is exceeded',
    );
    expect(pc.mediaHeaders.map((h) => h.seq).toList(), <int>[1, 2, 3, 4]);
  });

  test('closing before saved deletes unsaved spool takes, and connect deletes stale spool files from earlier runs', () async {
    final pc = await FakePc.start(certDir);
    final spoolDir = Directory.systemTemp.createTempSync('phone_link_r1_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final staleA = File(
      '${spoolDir.path}${Platform.pathSeparator}old-take.seg0.spool',
    )..writeAsBytesSync(<int>[1, 2, 3]);
    final staleB = File(
      '${spoolDir.path}${Platform.pathSeparator}old-take.seg1.spool',
    )..writeAsBytesSync(<int>[4, 5, 6]);
    final unrelated = File('${spoolDir.path}${Platform.pathSeparator}keep.txt')
      ..writeAsStringSync('keep');

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final client = (await PhoneLinkClient.connect(
      target: target,
      hello: goldenIphoneHello(),
      spoolDir: spoolDir,
      reconnect: const ReconnectConfig(
        retryEvery: Duration(milliseconds: 40),
        retryFor: Duration(milliseconds: 120),
      ),
    ) as Ok<PhoneLinkClient>).value;

    expect(
      staleA.existsSync(),
      isFalse,
      reason: 'connect purges stale spool files',
    );
    expect(
      staleB.existsSync(),
      isFalse,
      reason: 'connect purges stale spool files',
    );
    expect(
      unrelated.existsSync(),
      isTrue,
      reason: 'unrelated files in cache dir stay',
    );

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

    final payload = Uint8List.fromList(<int>[7, 8, 9]);
    client.sendMediaFrame(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1_000_000_000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    expect(_spoolFiles(spoolDir), isNotEmpty);

    // Force reconnect timeout before saved arrives.
    await pc.close();
    await client.done.timeout(const Duration(seconds: 3));

    expect(
      _spoolFiles(spoolDir),
      isEmpty,
      reason: 'closing after reconnect timeout deletes unsaved spool files',
    );
    expect(unrelated.existsSync(), isTrue);
  });
}
