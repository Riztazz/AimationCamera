import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok;

/// Loopback TLS PC that drops the first `/control` socket while leaving the
/// first `/media` socket open, accepts a reconnecting phone on new sockets,
/// and tracks every recorded media frame and status message.
final class _LoopbackDropPc {
  _LoopbackDropPc._(this.server, this.fingerprintHex, this.key) {
    unawaited(_serve());
  }

  final HttpServer server;
  final String fingerprintHex;
  final String key;
  final List<WebSocket> _allSockets = <WebSocket>[];
  final List<pl.ControlMessage> controlMessages = <pl.ControlMessage>[];
  final List<pl.StatusMessage> postReconnectStatuses = <pl.StatusMessage>[];
  final Map<int, pl.FrameHeader> recordedBySeq = <int, pl.FrameHeader>{};
  final Completer<WebSocket> firstControl = Completer<WebSocket>();
  final Completer<WebSocket> secondControl = Completer<WebSocket>();
  final Completer<pl.StoppedMessage> stopped = Completer<pl.StoppedMessage>();

  WebSocket? activeControl;
  int controlConnections = 0;
  int mediaConnections = 0;
  int lastAckSeq = 0;
  bool acceptFirstMedia = true;
  bool sendAcks = true;
  bool reconnected = false;
  String? activeTake;

  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=${pl.linkProtocol}';

  static Future<_LoopbackDropPc> start(Directory certDir) async {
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
    return _LoopbackDropPc._(server, fp, 'testkey123');
  }

  Future<void> _serve() async {
    await for (final req in server) {
      final ws = await WebSocketTransformer.upgrade(req);
      _allSockets.add(ws);
      if (req.uri.path == '/control') {
        controlConnections++;
        final connNum = controlConnections;
        activeControl = ws;
        if (connNum == 1 && !firstControl.isCompleted) {
          firstControl.complete(ws);
        }
        if (connNum == 2 && !secondControl.isCompleted) {
          reconnected = true;
          secondControl.complete(ws);
        }
        ws.listen((raw) {
          if (raw is! String) return;
          if (pl.ControlMessage.parse(raw) case Ok(:final value)) {
            controlMessages.add(value);
            if (value is pl.HelloMessage && connNum >= 2) {
              ws.add(
                pl.WelcomeMessage(
                  protocol: value.protocol,
                  shared: value.shared,
                  ackSeq: lastAckSeq,
                  take: activeTake,
                ).toJsonString(),
              );
            } else if (value is pl.StatusMessage && reconnected) {
              postReconnectStatuses.add(value);
            } else if (value is pl.StoppedMessage && !stopped.isCompleted) {
              stopped.complete(value);
            }
          }
        });
      } else if (req.uri.path == '/media') {
        mediaConnections++;
        final mediaConnNum = mediaConnections;
        ws.listen((raw) {
          if (mediaConnNum == 1 && !acceptFirstMedia) return;
          if (raw is! List<int>) return;
          final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
          if (pl.FrameHeader.decode(bytes) case Ok(:final value)) {
            if ((value.flags & pl.FrameFlag.recorded) != 0) {
              recordedBySeq[value.seq] = value;
              if (value.seq > lastAckSeq) {
                lastAckSeq = value.seq;
                final ctrl = activeControl;
                if (sendAcks &&
                    ctrl != null &&
                    ctrl.readyState == WebSocket.open) {
                  ctrl.add(pl.AckMessage(seq: lastAckSeq).toJsonString());
                }
              }
            }
          }
        });
      }
    }
  }

  Future<void> close() async {
    for (final ws in _allSockets) {
      await ws.close();
    }
    await server.close(force: true);
  }
}

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('aimcam_drop_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('LinkRepository and LiveViewModel deliver every frame and drain spool to 0 when the PC closes /control mid-take', () async {
    final pc = await _LoopbackDropPc.start(certDir);
    addTearDown(pc.close);
    final spoolDir = Directory.systemTemp.createTempSync('aimcam_drop_sp_');
    addTearDown(() {
      if (spoolDir.existsSync()) spoolDir.deleteSync(recursive: true);
    });

    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 16),
    );
    addTearDown(camera.dispose);
    final repo = LinkRepository(
      spoolDir: spoolDir,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 40),
      readDeviceStatus: () async => Ok<DeviceStatus>(
        DeviceStatus(
          batteryPercent: 80,
          charging: true,
          thermalState: 'nominal',
          freeStorageMb: 20000,
        ),
      ),
    );
    addTearDown(repo.dispose);
    final vm = LiveViewModel(
      camera: camera,
      link: repo,
      store: MemoryPairingStore(),
    );
    addTearDown(vm.dispose);

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );
    await vm.start();

    final ctrl1 = await pc.firstControl.future.timeout(
      const Duration(seconds: 3),
    );
    ctrl1.add(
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
    pc.activeTake = 'take-drop-real';
    ctrl1.add(const pl.RecordMessage(take: 'take-drop-real').toJsonString());

    // Wait for at least 5 recorded frames to arrive and be acked.
    final deadline1 = DateTime.now().add(const Duration(seconds: 3));
    while (pc.recordedBySeq.length < 5 && DateTime.now().isBefore(deadline1)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(
      pc.recordedBySeq.length,
      greaterThanOrEqualTo(5),
      reason: 'frames record before the drop',
    );

    // Drop media acceptance on the first socket while frames spool, then close
    // the first /control socket so the client reconnects on new sockets.
    pc.acceptFirstMedia = false;
    pc.sendAcks = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));

    pc.sendAcks = true;
    await ctrl1.close();

    await pc.secondControl.future.timeout(const Duration(seconds: 5));
    final preCount = pc.recordedBySeq.length;

    // Wait for post-reconnect frames and status showing spool drained to 0.
    final deadline2 = DateTime.now().add(const Duration(seconds: 3));
    while ((pc.recordedBySeq.length < preCount + 10 ||
            !pc.postReconnectStatuses.any((s) => s.spoolS == 0.0)) &&
        DateTime.now().isBefore(deadline2)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }

    pc.activeControl!.add(
      const pl.StopMessage(take: 'take-drop-real').toJsonString(),
    );
    final stoppedMsg = await pc.stopped.future.timeout(
      const Duration(seconds: 3),
    );
    final endDeadline = DateTime.now().add(const Duration(seconds: 2));
    while (pc.recordedBySeq[stoppedMsg.lastSeq] == null &&
        DateTime.now().isBefore(endDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    final videoFrames =
        pc.recordedBySeq.values
            .where(
              (h) => h.kind == pl.FrameKind.key || h.kind == pl.FrameKind.delta,
            )
            .toList()
          ..sort((a, b) => a.frameIndex.compareTo(b.frameIndex));

    expect(
      videoFrames.length,
      greaterThanOrEqualTo(15),
      reason: 'recorded video frames continued after reconnect',
    );
    for (var i = 1; i < videoFrames.length; i++) {
      expect(
        videoFrames[i].frameIndex,
        videoFrames[i - 1].frameIndex + 1,
        reason:
            'no frameIndex gap across drop at index ${videoFrames[i].frameIndex}',
      );
    }
    expect(
      pc.postReconnectStatuses,
      isNotEmpty,
      reason: 'status messages continue arriving after reconnect',
    );
    expect(
      pc.postReconnectStatuses.last.spoolS,
      0.0,
      reason: 'spool drains back to 0.0 after reconnect',
    );
    expect(
      pc.recordedBySeq[stoppedMsg.lastSeq]?.kind,
      pl.FrameKind.endOfTake,
      reason: 'stop ends the take with endOfTake at stopped.lastSeq',
    );
  });
}
