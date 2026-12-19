import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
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
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final List<WebSocket> _sockets = <WebSocket>[];

  Stream<pl.ControlMessage> get incoming => _incoming.stream;
  Future<WebSocket> get controlSocket => _controlReady.future;
  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=1';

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
        ws.listen((raw) {
          if (raw is! String) return;
          if (pl.ControlMessage.parse(raw) case Ok(:final value)) {
            if (!_incoming.isClosed) _incoming.add(value);
          }
        });
      } else {
        ws.listen((_) {});
      }
    }
  }

  Future<void> close() async {
    for (final ws in _sockets) {
      await ws.close();
    }
    await server.close(force: true);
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
    ctrl.add(
      jsonEncode(<String, Object?>{
        'type': 'welcome',
        'protocol': 1,
        'shared': 'a1b2c3d',
        'ack_seq': 0,
        'take': null,
      }),
    );
    ctrl.add(jsonEncode(<String, Object?>{'type': 'sync', 't0_ns': 42000}));

    final status = await statusCompleter.future.timeout(
      const Duration(seconds: 3),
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

      final warn = await warnCompleter.future.timeout(
        const Duration(seconds: 3),
      );
      expect(warn.line, contains('camera.clock'));
      expect(warn.line, contains('Host clock channel unavailable.'));
    },
  );
}
