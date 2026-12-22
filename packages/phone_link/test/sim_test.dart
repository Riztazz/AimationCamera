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

  test('bin/sim.dart v2 supports --gravity, --panning, --seed-offline-take, autoLock, 100 Hz calibrate gyro, takesList, and stream=1 upload', () async {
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
      '--gravity',
      '0.05,-0.99,0.1',
      '--panning',
      '0.35',
      '--seed-offline-take',
      'take-seeded-1',
      '--loop',
    ]);
    final errBuf = StringBuffer();
    unawaited(proc.stdout.drain<void>());
    unawaited(proc.stderr.transform(utf8.decoder).forEach(errBuf.write));

    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 5));
    // Wait for hello, then send welcome -> sim should emit takesList with take-seeded-1!
    final welcomeDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (pc.controlMessages.whereType<HelloMessage>().isEmpty &&
        DateTime.now().isBefore(welcomeDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    ctrl.add(
      WelcomeMessage(
        protocol: linkProtocol,
        shared: 'a1b2c3d',
        session: pc.controlSessions.first!,
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );

    // Verify takesList arrives containing take-seeded-1.
    final listDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (pc.controlMessages.whereType<TakesListMessage>().isEmpty &&
        DateTime.now().isBefore(listDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final takesList = pc.controlMessages.whereType<TakesListMessage>().first;
    expect(takesList.takes.map((t) => t.take), contains('take-seeded-1'));

    // Verify --gravity and --panning IMU vectors on live frames.
    final liveDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (pc.mediaHeaders.isEmpty && DateTime.now().isBefore(liveDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(pc.mediaHeaders.first.gravity.$1, closeTo(0.05, 1e-4));
    expect(pc.mediaHeaders.first.gravity.$2, closeTo(-0.99, 1e-4));
    expect(pc.mediaHeaders.first.gravity.$3, closeTo(0.1, 1e-4));
    expect(pc.mediaHeaders.first.rotationRateRadPerS.$2, closeTo(0.35, 1e-4));

    // Test calibrate -> 100 Hz gyro batches + cmdAck(replyTo: 5).
    ctrl.add(const CalibrateMessage(cmdId: 5, active: true).toJsonString());
    final gyroDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (pc.controlMessages.whereType<GyroMessage>().isEmpty &&
        DateTime.now().isBefore(gyroDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    ctrl.add(const CalibrateMessage(cmdId: 6, active: false).toJsonString());
    final gyro = pc.controlMessages.whereType<GyroMessage>().first;
    expect(gyro.samples.length, 10);
    expect(gyro.samples.first.y, closeTo(0.35, 1e-4));

    // Test record with autoLock=true -> cmdAck(replyTo: 7) + locked frame flags + stop(replyTo: 8).
    ctrl.add(
      const RecordMessage(
        cmdId: 7,
        take: 'take-sim-lock',
        autoLock: true,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    ctrl.add(const StopMessage(cmdId: 8, take: 'take-sim-lock').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 80));

    // Test stream=1 upload of take-seeded-1 + saved(cmdId: 10).
    ctrl.add(
      const UploadStartMessage(
        cmdId: 9,
        take: 'take-seeded-1',
        ackSeq: 0,
        windowBytes: 4 * 1024 * 1024,
      ).toJsonString(),
    );
    final uploadDeadline = DateTime.now().add(const Duration(seconds: 3));
    while (!pc.mediaHeaders.any(
          (h) => h.stream == uploadMediaStream && h.kind == FrameKind.endOfTake,
        ) &&
        DateTime.now().isBefore(uploadDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    ctrl.add(
      const SavedMessage(cmdId: 10, take: 'take-seeded-1').toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    await pc.closeClients();
    expect(
      await proc.exitCode.timeout(const Duration(seconds: 5)),
      0,
      reason: 'sim stderr: $errBuf',
    );

    final acks = pc.controlMessages.whereType<CmdAckMessage>().toList();
    expect(acks.any((a) => a.replyTo == 5 && a.ok), isTrue);
    expect(acks.any((a) => a.replyTo == 6 && a.ok), isTrue);
    expect(acks.any((a) => a.replyTo == 7 && a.ok), isTrue);
    expect(acks.any((a) => a.replyTo == 9 && a.ok), isTrue);
    expect(acks.any((a) => a.replyTo == 10 && a.ok), isTrue);

    final stopped = pc.controlMessages.whereType<StoppedMessage>().single;
    expect(stopped.replyTo, 8);
    expect(stopped.take, 'take-sim-lock');

    final lockedRecorded = pc.mediaHeaders.where(
      (h) =>
          h.stream == liveMediaStream &&
          (h.flags & FrameFlag.recorded) != 0 &&
          h.kind != FrameKind.endOfTake,
    );
    expect(lockedRecorded, isNotEmpty);
    expect(
      lockedRecorded.every(
        (h) =>
            (h.flags & FrameFlag.exposureLocked) != 0 &&
            (h.flags & FrameFlag.focusLocked) != 0 &&
            (h.flags & FrameFlag.whiteBalanceLocked) != 0,
      ),
      isTrue,
      reason: 'autoLock sets AE/AF/AWB lock bits on recorded frames',
    );

    expect(
      pc.controlMessages.whereType<UploadMetaMessage>().any(
        (m) => m.take == 'take-seeded-1',
      ),
      isTrue,
    );
    expect(
      pc.mediaHeaders.where((h) => h.stream == uploadMediaStream).length,
      greaterThanOrEqualTo(60),
    );
  });

  test('bin/sim.dart --depth streams valid 320x180 lidar AIMD zlib depth frames at decoupled 15 Hz idle / 30 Hz recording', () async {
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
      '60',
      '--depth',
    ]);
    final stderrText = await proc.stderr.transform(utf8.decoder).join();
    expect(await proc.exitCode, 0, reason: 'sim --depth stderr: $stderrText');
    await pc.mediaDone.timeout(const Duration(seconds: 5));

    final depthHeaders = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.depth)
        .toList();
    // 60 frames at 60 fps = 1 second; decoupled 15 Hz idle preview emits ~15 depth frames.
    expect(depthHeaders.length, inInclusiveRange(12, 18));
    for (final h in depthHeaders) {
      expect(h.version, 3);
      expect(h.widthPx, 320);
      expect(h.heightPx, 180);
      expect(h.flags & FrameFlag.recorded, 0);
      expect(h.flags & FrameFlag.intrinsicsValid, isNonZero);
      expect(h.flags & FrameFlag.imuValid, isNonZero);
      expect(h.payloadBytes, greaterThan(aimdHeaderBytes));
    }
  });

  test('bin/sim.dart --depth --loop switches from 15 Hz idle to 30 Hz recorded depth frames', () async {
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
      '60',
      '--loop',
      '--depth',
    ]);
    final stderrBuf = StringBuffer();
    unawaited(proc.stderr.transform(utf8.decoder).forEach(stderrBuf.write));
    final serverControl = await pc.controlSocket.timeout(
      const Duration(seconds: 5),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    serverControl.add(
      const RecordMessage(take: 'take-depth-sim').toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    serverControl.add(const StopMessage(take: 'take-depth-sim').toJsonString());
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await pc.closeClients();
    expect(
      await proc.exitCode.timeout(const Duration(seconds: 5)),
      0,
      reason: 'sim stderr: $stderrBuf',
    );

    final recordedDepth = pc.mediaHeaders
        .where(
          (h) =>
              h.kind == FrameKind.depth && (h.flags & FrameFlag.recorded) != 0,
        )
        .toList();
    expect(recordedDepth.length, greaterThanOrEqualTo(5));
  });

  test('bin/sim.dart --depth --loop stops emitting depth frames after configure(depth: false)', () async {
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
      '60',
      '--loop',
      '--depth',
    ]);
    final stderrBuf = StringBuffer();
    unawaited(proc.stderr.transform(utf8.decoder).forEach(stderrBuf.write));
    final serverControl = await pc.controlSocket.timeout(
      const Duration(seconds: 5),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final depthBeforeOff = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.depth)
        .length;
    expect(depthBeforeOff, greaterThanOrEqualTo(1));

    serverControl.add(
      const ConfigureMessage(
        cmdId: 1,
        lens: 'back-wide',
        widthPx: 640,
        heightPx: 360,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
        depth: false,
      ).toJsonString(),
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final depthAtOff = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.depth)
        .length;
    final videoAtOff = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.key || h.kind == FrameKind.delta)
        .length;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final depthAfterOff = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.depth)
        .length;
    final videoAfterOff = pc.mediaHeaders
        .where((h) => h.kind == FrameKind.key || h.kind == FrameKind.delta)
        .length;

    await pc.closeClients();
    expect(
      await proc.exitCode.timeout(const Duration(seconds: 5)),
      0,
      reason: 'sim stderr: $stderrBuf',
    );
    expect(
      videoAfterOff,
      greaterThan(videoAtOff),
      reason: 'video keeps streaming after depth is disabled',
    );
    expect(
      depthAfterOff,
      depthAtOff,
      reason: 'no depth frames are emitted after configure(depth: false)',
    );
    final settingsReply = pc.controlMessages
        .whereType<SettingsMessage>()
        .firstWhere((m) => m.replyTo == 1);
    expect(settingsReply.depth, isFalse);
    expect(settingsReply.depthFps, 0);
  });
}
