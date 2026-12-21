import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok;

/// Minimal loopback TLS WebSocket PC for end-to-end [LinkRepository] tests.
final class _LoopbackPc {
  _LoopbackPc._(this.server, this.fingerprintHex, this.key) {
    unawaited(_serve());
  }

  final HttpServer server;
  final String fingerprintHex;
  final String key;
  final StreamController<pl.ControlMessage> _incoming =
      StreamController<pl.ControlMessage>.broadcast();
  final StreamController<WebSocket> _controlSockets =
      StreamController<WebSocket>.broadcast();
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final List<WebSocket> _sockets = <WebSocket>[];
  final List<pl.FrameHeader> mediaHeaders = <pl.FrameHeader>[];

  Stream<pl.ControlMessage> get incoming => _incoming.stream;
  Stream<WebSocket> get controlSockets => _controlSockets.stream;
  Future<WebSocket> get controlSocket => _controlReady.future;
  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=${pl.linkProtocol}';

  static Future<_LoopbackPc> start(Directory certDir) async {
    final certPath = '${certDir.path}/cert.pem';
    final keyPath = '${certDir.path}/key.pem';
    final derPath = '${certDir.path}/cert.der';
    if (!File(certPath).existsSync()) {
      final res = Process.runSync('openssl', <String>[
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-keyout',
        keyPath,
        '-out',
        certPath,
        '-days',
        '1',
        '-nodes',
        '-subj',
        '/CN=127.0.0.1',
      ]);
      if (res.exitCode != 0) fail('openssl failed: ${res.stderr}');
      final der = Process.runSync('openssl', <String>[
        'x509',
        '-in',
        certPath,
        '-outform',
        'DER',
        '-out',
        derPath,
      ]);
      if (der.exitCode != 0) fail('openssl der failed: ${der.stderr}');
    }
    final digest = Process.runSync('openssl', <String>[
      'dgst',
      '-sha256',
      '-r',
      derPath,
    ]);
    if (digest.exitCode != 0) fail('openssl dgst failed: ${digest.stderr}');
    final fp = (digest.stdout as String).trim().split(RegExp(r'\s+')).first;
    final ctx = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      ctx,
    );
    return _LoopbackPc._(server, fp, 'testkey123');
  }

  Future<void> _serve() async {
    await for (final req in server) {
      final ws = await WebSocketTransformer.upgrade(req);
      _sockets.add(ws);
      if (req.uri.path == '/control') {
        if (!_controlReady.isCompleted) _controlReady.complete(ws);
        if (!_controlSockets.isClosed) _controlSockets.add(ws);
        ws.listen((raw) {
          if (raw is! String) return;
          if (pl.ControlMessage.parse(raw) case Ok(:final value)) {
            if (!_incoming.isClosed) _incoming.add(value);
          }
        });
      } else {
        ws.listen((raw) {
          if (raw is! List<int>) return;
          final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
          if (pl.FrameHeader.decode(bytes) case Ok(:final value)) {
            mediaHeaders.add(value);
          }
        });
      }
    }
  }

  Future<void> dropClients() async {
    final open = List<WebSocket>.of(_sockets);
    _sockets.clear();
    for (final ws in open) {
      await ws.close();
    }
  }

  Future<void> close() async {
    await dropClients();
    await server.close(force: true);
    await _controlSockets.close();
    await _incoming.close();
  }
}

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('aimcam_link_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('LinkRepository sends real deviceStatus in status messages, forwards phase logs, and answers sync on the host clock', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final received = <pl.ControlMessage>[];
    final statusCompleter = Completer<pl.StatusMessage>();
    final firstLogCompleter = Completer<pl.LogMessage>();
    final syncedCompleter = Completer<pl.SyncedMessage>();
    final sub = pc.incoming.listen((msg) {
      received.add(msg);
      if (msg is pl.StatusMessage && !statusCompleter.isCompleted) {
        statusCompleter.complete(msg);
      }
      if (msg is pl.LogMessage && !firstLogCompleter.isCompleted) {
        firstLogCompleter.complete(msg);
      }
      if (msg is pl.SyncedMessage && !syncedCompleter.isCompleted) {
        syncedCompleter.complete(msg);
      }
    });
    addTearDown(sub.cancel);

    const hostBaseNs = 8000000000000;
    final repo = LinkRepository(
      spoolDir: spoolDir,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 50),
      readHostTimeNs: () async => const Ok<int>(hostBaseNs),
      readDeviceStatus: () async => Ok<DeviceStatus>(
        DeviceStatus(
          batteryPercent: 64,
          charging: true,
          thermalState: 'fair',
          freeStorageMb: 12345,
        ),
      ),
    );
    addTearDown(repo.dispose);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final hello = Map<String, Object?>.from(
      scan.toFilteredHello(const PhoneSendPrefs()),
    )..['expires_days'] = 5;

    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    final connected = await repo.connect(pairing, hello);
    expect(connected, isA<Ok<void>>(), reason: 'connect succeeds');

    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(
      received.whereType<pl.StatusMessage>(),
      isEmpty,
      reason: 'no status message leaves before welcome',
    );
    expect(
      received.whereType<pl.LogMessage>(),
      isEmpty,
      reason: 'no log message leaves before welcome',
    );

    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'welcome',
        'protocol': pl.linkProtocol,
        'shared': 'a1b2c3d',
        'session': '0123456789abcdef0123456789abcdef',
        'ackSeq': 0,
        'take': null,
        'savedTakes': <String>[],
      }),
    );
    ctrl.add(jsonEncode(<String, Object?>{'type': 'sync', 't0_ns': 42000}));

    final status = await statusCompleter.future.timeout(
      const Duration(seconds: 3),
    );
    expect(
      repo.lastWelcome,
      isNotNull,
      reason: 'welcome parsed and cached before status arrived',
    );
    expect(status.battery, closeTo(0.64, 0.001));
    expect(status.charging, isTrue);
    expect(status.thermal, pl.ThermalState.fair);
    expect(status.freeStorageMb, 12345);
    expect(status.spoolS, 0.0);
    expect(status.expiresDays, 5);

    final firstLog = await firstLogCompleter.future.timeout(
      const Duration(seconds: 3),
    );
    expect(firstLog.level, pl.LogLevel.info);
    expect(firstLog.line, contains('link: connecting'));
    expect(
      firstLog.tNs,
      greaterThanOrEqualTo(hostBaseNs - 100000000),
      reason: 'the very first log line uses the synced host clock',
    );

    final synced = await syncedCompleter.future.timeout(
      const Duration(seconds: 3),
    );
    expect(synced.t0Ns, 42000);
    expect(
      synced.t1Ns,
      greaterThanOrEqualTo(hostBaseNs),
      reason: 'sync answers on the native host clock epoch',
    );
    expect(synced.t2Ns, greaterThanOrEqualTo(synced.t1Ns));
  });

  test(
    'a failing host clock sync writes one warn line with its id and message',
    () async {
      final pc = await _LoopbackPc.start(certDir);
      addTearDown(pc.close);
      final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_err_');
      addTearDown(() {
        if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
      });

      final warnCompleter = Completer<pl.LogMessage>();
      final sub = pc.incoming.listen((msg) {
        if (msg is pl.LogMessage &&
            msg.level == pl.LogLevel.warn &&
            !warnCompleter.isCompleted) {
          warnCompleter.complete(msg);
        }
      });
      addTearDown(sub.cancel);

      final repo = LinkRepository(
        spoolDir: spoolDir,
        wsPort: pc.server.port,
        readHostTimeNs: () async => const pl.Err<int>(
          id: 'camera.clock',
          message: 'Host clock channel unavailable.',
          fix: 'Check Pigeon registration.',
        ),
      );
      addTearDown(repo.dispose);

      final camera = FakeCameraBackend();
      addTearDown(camera.dispose);
      final scan = (await camera.scan() as Ok<CapabilityReport>).value;
      final pairing =
          (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
      expect(
        await repo.connect(
          pairing,
          scan.toFilteredHello(const PhoneSendPrefs()),
        ),
        isA<Ok<void>>(),
      );

      final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
      ctrl.add(
        jsonEncode(<String, Object?>{
          'type': 'welcome',
          'protocol': pl.linkProtocol,
          'shared': 'a1b2c3d',
          'session': '0123456789abcdef0123456789abcdef',
          'ackSeq': 0,
          'take': null,
          'savedTakes': <String>[],
        }),
      );

      final warn = await warnCompleter.future.timeout(
        const Duration(seconds: 3),
      );
      expect(warn.line, contains('camera.clock'));
      expect(warn.line, contains('Host clock channel unavailable.'));
    },
  );

  test('LinkRepository logs client errors, emits LinkError, and names the last error on close', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_e_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final log = pl.PhoneLog(clock: pl.StopwatchClock());
    final repo = LinkRepository(
      spoolDir: spoolDir,
      wsPort: pc.server.port,
      log: log,
    );
    addTearDown(repo.dispose);

    final linkErrors = <LinkError>[];
    final disconnected = Completer<LinkDisconnected>();
    final evSub = repo.events.listen((ev) {
      if (ev is LinkError) linkErrors.add(ev);
      if (ev is LinkDisconnected && !disconnected.isCompleted) {
        disconnected.complete(ev);
      }
    });
    addTearDown(evSub.cancel);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );

    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
    ctrl.add('{not-json');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
      linkErrors.any((e) => e.id == 'phone.message.json'),
      isTrue,
      reason: 'client parse error surfaces as LinkError',
    );
    expect(
      log.lines.any(
        (l) =>
            l.level == pl.LogLevel.warn &&
            l.line.contains('phone.message.json'),
      ),
      isTrue,
      reason: 'client error is logged as a warning',
    );

    await pc.dropClients();
    final disc = await disconnected.future.timeout(const Duration(seconds: 3));
    expect(
      disc.reason,
      isNot('Link closed by AImation.'),
      reason: 'closing message names the last link error',
    );
  });

  test('a failed deviceStatus read during prime logs a warning and does not disable spooling', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_s_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final log = pl.PhoneLog(clock: pl.StopwatchClock());
    final repo = LinkRepository(
      spoolDir: spoolDir,
      wsPort: pc.server.port,
      log: log,
      readDeviceStatus: () async => const pl.Err<DeviceStatus>(
        id: 'camera.status',
        message: 'Status unavailable.',
        fix: 'Retry.',
      ),
    );
    addTearDown(repo.dispose);

    final linkErrors = <LinkError>[];
    final evSub = repo.events.listen((ev) {
      if (ev is LinkError) linkErrors.add(ev);
    });
    addTearDown(evSub.cancel);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );
    expect(
      log.lines.any(
        (l) => l.level == pl.LogLevel.warn && l.line.contains('camera.status'),
      ),
      isTrue,
      reason: 'prime logs the failed deviceStatus read before welcome',
    );

    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'welcome',
        'protocol': pl.linkProtocol,
        'shared': 'a1b2c3d',
        'session': '0123456789abcdef0123456789abcdef',
        'ackSeq': 0,
        'take': null,
        'savedTakes': <String>[],
      }),
    );
    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'record',
        'cmdId': 1,
        'take': 'take-sp',
        'autoLock': false,
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    repo.beginTake('take-sp');

    await repo.sendFrame(
      EncodedFrame(
        stream: 0,
        kind: 1,
        flags: 0x36,
        frameIndex: 0,
        captureTimeNs: 1000000,
        exposureNs: 4000000,
        iso: 320,
        lensPosition: 0.5,
        fx: 2800,
        fy: 2800,
        cx: 1920,
        cy: 1080,
        zoom: 1.0,
        width: 3840,
        height: 2160,
        gravityX: 0,
        gravityY: -1,
        gravityZ: 0,
        rotationRateX: 0,
        rotationRateY: 0,
        rotationRateZ: 0,
        bytes: Uint8List.fromList(const <int>[0, 0, 0, 1, 0x65]),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(
      linkErrors.any((e) => e.id == 'link.storage.low'),
      isFalse,
      reason: 'unread storage never triggers link.storage.low',
    );
    expect(
      spoolDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.aimf')),
      isNotEmpty,
      reason: 'take segment file is written when storage read failed',
    );
  });

  test('disposing LinkRepository during a pending connect closes the new link and starts no poller', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_d_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    var deviceReads = 0;
    final repo = LinkRepository(
      spoolDir: spoolDir,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 20),
      readDeviceStatus: () async {
        deviceReads++;
        return Ok<DeviceStatus>(
          DeviceStatus(
            batteryPercent: 80,
            charging: false,
            thermalState: 'nominal',
            freeStorageMb: 8000,
          ),
        );
      },
    );
    addTearDown(repo.dispose);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;

    Future<void>? disposeFuture;
    final ctrlSub = pc.controlSockets.listen((ws) {
      disposeFuture ??= repo.dispose();
      ws.add(
        jsonEncode(<String, Object?>{
          'type': 'welcome',
          'protocol': pl.linkProtocol,
          'shared': 'a1b2c3d',
          'session': '0123456789abcdef0123456789abcdef',
          'ackSeq': 0,
          'take': null,
          'savedTakes': <String>[],
        }),
      );
    });
    addTearDown(ctrlSub.cancel);

    final result = await repo.connect(
      pairing,
      scan.toFilteredHello(const PhoneSendPrefs()),
    );
    await disposeFuture;
    final readsAtDispose = deviceReads;
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      result,
      isA<pl.Err<void>>(),
      reason: 'connect returning after dispose reports closed error',
    );
    expect(
      repo.isConnected,
      isFalse,
      reason: 'disposed repository does not attach the late TakeLink',
    );
    expect(
      deviceReads,
      readsAtDispose,
      reason: 'disposed repository starts no status poller timer',
    );
  });

  test('sendHello updates the hello sent on reconnect', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_spool_h_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final hellos = <pl.HelloMessage>[];
    final hello3 = Completer<pl.HelloMessage>();
    final sub = pc.incoming.listen((msg) {
      if (msg is pl.HelloMessage) {
        hellos.add(msg);
        if (hellos.length == 3 && !hello3.isCompleted) {
          hello3.complete(msg);
        }
      }
    });
    addTearDown(sub.cancel);

    final repo = LinkRepository(spoolDir: spoolDir, wsPort: pc.server.port);
    addTearDown(repo.dispose);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );

    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'welcome',
        'protocol': pl.linkProtocol,
        'shared': 'a1b2c3d',
        'session': '0123456789abcdef0123456789abcdef',
        'ackSeq': 0,
        'take': null,
        'savedTakes': <String>[],
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final updated = scan.toFilteredHello(
      const PhoneSendPrefs(sendImu: false, allowTorch: false),
    );
    expect(await repo.sendHello(updated), isA<Ok<void>>());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await pc.dropClients();
    final reconnectedHello = await hello3.future.timeout(
      const Duration(seconds: 5),
    );
    expect(
      reconnectedHello.imu.gravity,
      isFalse,
      reason: 'reconnect transmits the latest hello opt-outs',
    );
    expect(reconnectedHello.imu.gyroHz, 0);
  });

  test('sendUploadAbort cancels local UploadEngine, notifies PC with valid error, and resumes live preview frames', () async {
    final pc = await _LoopbackPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_abort_up_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });
    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);

    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final helloMap = scan.toFilteredHello(const PhoneSendPrefs());
    final helloMsg =
        (pl.ControlMessage.parse(
              jsonEncode(helloMap),
            ) as Ok<pl.ControlMessage>).value
            as pl.HelloMessage;
    final settingsMsg = (await camera.configure(
      CameraConfig(
        lens: 'back-wide',
        width: 1920,
        height: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
      ),
    ) as Ok<pl.SettingsMessage>).value;

    // Seed a multi-packet take that stalls on a small upload window so
    // UploadEngine stays active until sendUploadAbort cancels it.
    takeStore.store.startTake(
      'take-abort-local',
      hello: helloMsg,
      settings: settingsMsg,
      lens: 'back-wide',
      facing: 'back',
      sensorOrientationDeg: 90,
      widthPx: 1920,
      heightPx: 1080,
      fps: 60,
      isLive: false,
    );
    for (var i = 1; i <= 4; i++) {
      takeStore.store.record(
        pl.FrameHeader(
          kind: i == 1 ? pl.FrameKind.key : pl.FrameKind.delta,
          flags: pl.FrameFlag.recorded,
          seq: i,
          frameIndex: i - 1,
          captureTimeNs: i * 16666667,
          exposureNs: 4000000,
          iso: 320.0,
          lensPosition: 0.5,
          fx: 1400.0,
          fy: 1400.0,
          cx: 960.0,
          cy: 540.0,
          zoom: 1.0,
          widthPx: 1920,
          heightPx: 1080,
          gravity: (0.0, -1.0, 0.0),
          rotationRateRadPerS: (0.0, 0.0, 0.0),
          payloadBytes: 1024,
        ),
        Uint8List(1024),
      );
    }
    takeStore.store.ack(4, take: 'take-abort-local');
    takeStore.store.finishTake('take-abort-local', complete: true);

    final received = <pl.ControlMessage>[];
    final uploadStarted = Completer<void>();
    final uploadEnded = Completer<LinkUploadEnded>();
    final abortErrCompleter = Completer<pl.ErrorMessage>();
    final pcSub = pc.incoming.listen((msg) {
      received.add(msg);
      if (msg is pl.ErrorMessage &&
          msg.id == 'phone.upload.aborted' &&
          !abortErrCompleter.isCompleted) {
        abortErrCompleter.complete(msg);
      }
    });
    addTearDown(pcSub.cancel);

    final repo = LinkRepository(takeStore: takeStore, wsPort: pc.server.port);
    addTearDown(repo.dispose);
    final evSub = repo.events.listen((ev) {
      if (ev is LinkUploadStarted && !uploadStarted.isCompleted) {
        uploadStarted.complete();
      }
      if (ev is LinkUploadEnded && !uploadEnded.isCompleted) {
        uploadEnded.complete(ev);
      }
    });
    addTearDown(evSub.cancel);

    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(await repo.connect(pairing, helloMap), isA<Ok<void>>());
    final ctrl = await pc.controlSocket.timeout(const Duration(seconds: 3));
    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'welcome',
        'protocol': pl.linkProtocol,
        'shared': 'a1b2c3d',
        'session': '0123456789abcdef0123456789abcdef',
        'ackSeq': 0,
        'take': null,
        'savedTakes': <String>[],
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Small window (500 bytes) stalls pump after packet 1 until acked or aborted.
    ctrl.add(
      const pl.UploadStartMessage(
        cmdId: 3,
        take: 'take-abort-local',
        ackSeq: 0,
        windowBytes: 500,
      ).toJsonString(),
    );
    await uploadStarted.future.timeout(const Duration(seconds: 3));
    expect(repo.isUploading, isTrue);

    await repo.sendUploadAbort('take-abort-local');
    final ended = await uploadEnded.future.timeout(const Duration(seconds: 3));
    expect(ended.aborted, isTrue);
    expect(
      repo.isUploading,
      isFalse,
      reason: 'local abort immediately clears UploadEngine isUploading state',
    );
    final abortErr = await abortErrCompleter.future.timeout(
      const Duration(seconds: 3),
    );
    expect(abortErr.replyTo, isNull);
    expect(
      received.whereType<pl.UploadAbortMessage>(),
      isEmpty,
      reason: 'phone does not transmit invalid cmdId: 0 uploadAbort',
    );

    // Resumed unrecorded preview frames flow over /media (stream=0) immediately.
    await repo.sendFrame(
      EncodedFrame(
        stream: 0,
        kind: 1,
        flags: 0x36,
        frameIndex: 77,
        captureTimeNs: 900000000,
        exposureNs: 4000000,
        iso: 320,
        lensPosition: 0.5,
        fx: 1400,
        fy: 1400,
        cx: 960,
        cy: 540,
        zoom: 1.0,
        width: 1920,
        height: 1080,
        gravityX: 0,
        gravityY: -1,
        gravityZ: 0,
        rotationRateX: 0,
        rotationRateY: 0,
        rotationRateZ: 0,
        bytes: Uint8List.fromList(const <int>[0, 0, 0, 1, 0x65]),
      ),
    );
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (!pc.mediaHeaders.any((h) => h.stream == 0 && h.frameIndex == 77) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    expect(
      pc.mediaHeaders.any((h) => h.stream == 0 && h.frameIndex == 77),
      isTrue,
      reason: 'resumed live preview frame reaches PC after local upload abort',
    );
  });
}
