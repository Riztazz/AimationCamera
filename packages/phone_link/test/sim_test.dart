import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('bin/sim.dart streams 60 frames with SPS 640x360, matching paramSet timestamps, and printed pin', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);

    final proc = await Process.start(Platform.resolvedExecutable, <String>[
      'run',
      'bin/sim.dart',
      '--link',
      pc.qrUrl,
      '--port',
      '${pc.server.port}',
      '--clip',
      'test/fixtures/clip_360p30.h264',
      '--report',
      '../../shared/phone-link/hello-iphone.json',
      '--fps',
      '600',
    ]);
    final stdoutText = await proc.stdout.transform(utf8.decoder).join();
    final stderrText = await proc.stderr.transform(utf8.decoder).join();
    expect(await proc.exitCode, 0, reason: 'sim stderr: $stderrText');
    expect(stdoutText, contains('shared pin: '));

    await pc.mediaDone.timeout(const Duration(seconds: 5));
    final paramSets = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.parameterSets)
        .toList();
    final videoFrames = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.key || h.kind == FrameKind.delta)
        .toList();
    expect(paramSets.length, 2);
    expect(videoFrames.length, 60);
    expect(videoFrames.first.widthPx, 640);
    expect(videoFrames.first.heightPx, 360);
    expect(videoFrames.first.fx, closeTo(480.0, 1e-3));
    expect(paramSets.first.captureTimeNs, videoFrames.first.captureTimeNs);
  });

  test('bin/sim.dart --loop honours record, stop, endOfTake + stopped, sync, and exits on close', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);

    final proc = await Process.start(Platform.resolvedExecutable, <String>[
      'run',
      'bin/sim.dart',
      '--link',
      pc.qrUrl,
      '--port',
      '${pc.server.port}',
      '--clip',
      'test/fixtures/clip_360p30.h264',
      '--report',
      '../../shared/phone-link/hello-iphone.json',
      '--fps',
      '120',
      '--loop',
    ]);

    final outBuf = StringBuffer();
    final errBuf = StringBuffer();
    unawaited(proc.stdout.transform(utf8.decoder).forEach(outBuf.write));
    unawaited(proc.stderr.transform(utf8.decoder).forEach(errBuf.write));
    final serverControl = await pc.controlSocket.timeout(
      const Duration(seconds: 5),
    );
    serverControl.add(const SyncMessage(t0Ns: 123456).toJsonString());
    serverControl.add(const RecordMessage(take: 'take-sim-1').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 120));
    serverControl.add(const StopMessage(take: 'take-sim-1').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 120));

    await pc.closeClients();
    final exit = await proc.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        proc.kill();
        fail(
          'sim timed out. stdout=$outBuf stderr=$errBuf control=${pc.controlMessages.length} media=${pc.mediaHeaders.length}',
        );
      },
    );
    expect(exit, 0);

    final synced = pc.controlMessages.whereType<SyncedMessage>().toList();
    expect(synced.length, 1);
    expect(synced.first.t0Ns, 123456);
    expect(synced.first.t1Ns, lessThanOrEqualTo(synced.first.t2Ns));

    final stopped = pc.controlMessages.whereType<StoppedMessage>().toList();
    expect(stopped.length, 1);
    expect(stopped.first.take, 'take-sim-1');

    final endFrames = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.endOfTake)
        .toList();
    expect(endFrames.length, 1);
    expect(endFrames.first.seq, stopped.first.lastSeq);
  });
}
