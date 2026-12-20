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
    serverControl.add(
      const ConfigureMessage(
        lens: 'back-wide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
      ).toJsonString(),
    );
    serverControl.add(
      const SetMessage(shutter: ShutterCap(0.004)).toJsonString(),
    );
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

    final settings = pc.controlMessages.whereType<SettingsMessage>().toList();
    expect(
      settings.length,
      2,
      reason: 'sim answers both configure and set with a settings message',
    );
    expect(settings.first.lens, 'back-wide');
    expect(settings.first.widthPx, 640);
    expect(settings.first.heightPx, 360);
    expect(settings.first.fps, 120);
    expect(settings.first.refused.map((r) => r.field).toList(), <String>[
      'w',
      'h',
      'fps',
    ], reason: 'clip mismatch refuses configured w, h, and fps');
    expect(settings.last.shutter.mode, ShutterMode.cap);
    expect(settings.last.shutter.capS, 0.004);
    expect(settings.last.refused, isEmpty);

    final stopped = pc.controlMessages.whereType<StoppedMessage>().toList();
    expect(stopped.length, 1);
    expect(stopped.first.take, 'take-sim-1');

    final endFrames = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.endOfTake)
        .toList();
    expect(endFrames.length, 1);
    expect(endFrames.first.seq, stopped.first.lastSeq);
  });

  test('bin/sim.dart --drop-after --drop-for spools during drop, reconnects, and delivers every recorded frame without gaps', () async {
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);

    var lastAckSeq = 0;
    final recordedBySeq = <int, FrameHeader>{};
    pc.onMedia = (header) {
      if ((header.flags & FrameFlag.recorded) != 0) {
        recordedBySeq[header.seq] = header;
        if (header.seq > lastAckSeq) {
          lastAckSeq = header.seq;
        }
      }
    };
    pc.onControl = (ws, msg) {
      if (msg is HelloMessage) {
        ws.add(
          WelcomeMessage(
            protocol: msg.protocol,
            shared: msg.shared,
            ackSeq: lastAckSeq,
            take: 'take-drop-1',
          ).toJsonString(),
        );
        if (pc.controlConnections == 1) {
          ws.add(const RecordMessage(take: 'take-drop-1').toJsonString());
        }
      }
    };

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
      '60',
      '--drop-after',
      '0.2',
      '--drop-for',
      '0.3',
    ]);
    final stderrText = await proc.stderr.transform(utf8.decoder).join();
    final exit = await proc.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        proc.kill();
        fail('sim with --drop-after timed out. stderr=$stderrText');
      },
    );
    expect(exit, 0, reason: 'sim stderr: $stderrText');
    expect(
      pc.controlConnections,
      greaterThanOrEqualTo(2),
      reason: 'sim dropped and reconnected to the PC',
    );
    expect(pc.mediaConnections, greaterThanOrEqualTo(2));

    final videoFrames =
        recordedBySeq.values
            .where((h) => h.kind == FrameKind.key || h.kind == FrameKind.delta)
            .toList()
          ..sort((a, b) => a.frameIndex.compareTo(b.frameIndex));
    expect(
      videoFrames.length,
      greaterThan(20),
      reason: 'recorded video frames arrived across the drop',
    );
    for (var i = 1; i < videoFrames.length; i++) {
      expect(
        videoFrames[i].frameIndex,
        videoFrames[i - 1].frameIndex + 1,
        reason:
            'no frameIndex gap across simulated drop at index ${videoFrames[i].frameIndex}',
      );
    }
    expect(
      videoFrames.last.frameIndex,
      59,
      reason: 'clip ran through the final frame 59 after reconnecting',
    );
  });

  test('bin/sim.dart shares one clock between synced replies and frame capture times', () async {
    const connectDelay = Duration(milliseconds: 250);
    final pc = await FakePc.start(certDir, connectDelay: connectDelay);
    addTearDown(pc.close);

    final firstVideoFrame = Completer<FrameHeader>();
    pc.onMedia = (header) {
      if (!firstVideoFrame.isCompleted &&
          (header.kind == FrameKind.key || header.kind == FrameKind.delta)) {
        firstVideoFrame.complete(header);
      }
    };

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
      '60',
      '--loop',
    ]);
    final stderrFuture = proc.stderr.transform(utf8.decoder).join();
    unawaited(proc.stdout.drain<void>());

    final serverControl = await pc.controlSocket.timeout(
      const Duration(seconds: 5),
    );
    final frame = await firstVideoFrame.future.timeout(
      const Duration(seconds: 5),
    );
    final syncedReady = Completer<SyncedMessage>();
    pc.onControl = (_, msg) {
      if (msg is SyncedMessage && !syncedReady.isCompleted) {
        syncedReady.complete(msg);
      }
    };
    serverControl.add(const SyncMessage(t0Ns: 1).toJsonString());
    final synced = await syncedReady.future.timeout(const Duration(seconds: 5));

    await pc.closeClients();
    final exit = await proc.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        proc.kill();
        fail('sim timed out');
      },
    );
    expect(exit, 0, reason: 'sim stderr: ${await stderrFuture}');
    expect(
      frame.captureTimeNs,
      greaterThanOrEqualTo(200 * 1000 * 1000),
      reason:
          'SimSession clock must start before the connect handshake, not after',
    );
    expect(
      (synced.t1Ns - frame.captureTimeNs).abs(),
      lessThan(150 * 1000 * 1000),
      reason:
          'synced t1_ns and frame captureTime_ns must come from the same clock',
    );
  });
}
