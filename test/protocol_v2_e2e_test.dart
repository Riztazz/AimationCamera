import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/capture_controller.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:aimation_camera/ui/takes/takes_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok;

final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');

/// In-process TLS WebSocket mock PC speaking exact Protocol v2 for end-to-end
/// Flutter/Dart stack integration tests.
final class _ProtocolV2MockPc {
  _ProtocolV2MockPc._(this.server, this.fingerprintHex, this.key) {
    unawaited(_serve());
  }

  final HttpServer server;
  final String fingerprintHex;
  final String key;

  final List<WebSocket> _allSockets = <WebSocket>[];
  final List<String?> controlKeys = <String?>[];
  final List<String?> controlSessions = <String?>[];
  final List<String?> mediaKeys = <String?>[];
  final List<String?> mediaSessions = <String?>[];
  final List<pl.ControlMessage> controlMessages = <pl.ControlMessage>[];
  final List<pl.FrameHeader> liveMedia = <pl.FrameHeader>[];
  final List<pl.FrameHeader> uploadMedia = <pl.FrameHeader>[];
  final Map<int, pl.FrameHeader> recordedBySeq = <int, pl.FrameHeader>{};

  final StreamController<pl.ControlMessage> _controlStream =
      StreamController<pl.ControlMessage>.broadcast();
  final StreamController<pl.FrameHeader> _mediaStream =
      StreamController<pl.FrameHeader>.broadcast();
  final StreamController<WebSocket> _controlSockets =
      StreamController<WebSocket>.broadcast();

  /// Optional per-message hook on incoming `/control` traffic.
  void Function(WebSocket ws, pl.ControlMessage msg, int connNum)? onControl;

  /// Optional per-frame hook on incoming `/media` packets.
  void Function(pl.FrameHeader header)? onMedia;

  WebSocket? activeControl;
  int controlConnections = 0;
  int mediaConnections = 0;
  int lastLiveAckSeq = 0;
  bool autoAckLive = true;

  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=${pl.linkProtocol}';

  Stream<pl.ControlMessage> get controlEvents => _controlStream.stream;
  Stream<pl.FrameHeader> get mediaEvents => _mediaStream.stream;
  Stream<WebSocket> get controlSocketEvents => _controlSockets.stream;

  static Future<_ProtocolV2MockPc> start(
    Directory certDir, {
    String key = 'v2e2ekey',
  }) async {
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
      if (res.exitCode != 0) fail('openssl req failed: ${res.stderr}');
      final der = Process.runSync('openssl', <String>[
        'x509',
        '-in',
        certPath,
        '-outform',
        'DER',
        '-out',
        derPath,
      ]);
      if (der.exitCode != 0) fail('openssl x509 failed: ${der.stderr}');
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
    return _ProtocolV2MockPc._(server, fp, key);
  }

  /// Sends a [pl.ControlMessage] over the currently active `/control` socket.
  void send(pl.ControlMessage msg) {
    final ws = activeControl;
    if (ws == null || ws.readyState != WebSocket.open) {
      fail('Cannot send ${msg.runtimeType}: no open /control socket');
    }
    ws.add(msg.toJsonString());
  }

  /// Waits until [controlMessages] contains a message matching [test].
  Future<T> waitForControl<T extends pl.ControlMessage>(
    bool Function(T msg) test, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    for (final existing in controlMessages) {
      if (existing is T && test(existing)) return existing;
    }
    return controlEvents
        .where((m) => m is T && test(m))
        .cast<T>()
        .first
        .timeout(timeout);
  }

  /// Closes the active `/control` socket only (triggers reconnect).
  Future<void> dropControl() async {
    final ws = activeControl;
    activeControl = null;
    await ws?.close();
  }

  Future<void> _serve() async {
    await for (final req in server) {
      final reqKey = req.uri.queryParameters['key'];
      final reqSession = req.uri.queryParameters['session'];
      if (reqKey != key) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        continue;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      _allSockets.add(ws);
      if (req.uri.path == '/control') {
        controlConnections++;
        final connNum = controlConnections;
        controlKeys.add(reqKey);
        controlSessions.add(reqSession);
        activeControl = ws;
        if (!_controlSockets.isClosed) _controlSockets.add(ws);
        ws.listen((raw) {
          if (raw is! String) return;
          if (pl.ControlMessage.parse(raw) case Ok(:final value)) {
            controlMessages.add(value);
            if (!_controlStream.isClosed) _controlStream.add(value);
            onControl?.call(ws, value, connNum);
          }
        });
      } else if (req.uri.path == '/media') {
        mediaConnections++;
        mediaKeys.add(reqKey);
        mediaSessions.add(reqSession);
        ws.listen((raw) {
          if (raw is! List<int>) return;
          final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
          if (pl.FrameHeader.decode(bytes) case Ok(:final value)) {
            if (value.stream == pl.uploadMediaStream) {
              uploadMedia.add(value);
            } else {
              liveMedia.add(value);
              if ((value.flags & pl.FrameFlag.recorded) != 0) {
                recordedBySeq[value.seq] = value;
                if (value.seq > lastLiveAckSeq) {
                  lastLiveAckSeq = value.seq;
                  final ctrl = activeControl;
                  if (autoAckLive &&
                      ctrl != null &&
                      ctrl.readyState == WebSocket.open) {
                    try {
                      ctrl.add(
                        pl.AckMessage(seq: lastLiveAckSeq).toJsonString(),
                      );
                    } on Object {
                      // Socket closed concurrently during simulated drop.
                    }
                  }
                }
              }
            }
            if (!_mediaStream.isClosed) _mediaStream.add(value);
            onMedia?.call(value);
          }
        });
      } else {
        await ws.close();
      }
    }
  }

  Future<void> close() async {
    for (final ws in _allSockets) {
      await ws.close();
    }
    await _controlStream.close();
    await _mediaStream.close();
    await _controlSockets.close();
    await server.close(force: true);
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 4),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting${reason == null ? '' : ': $reason'}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
}

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('aimcam_v2_e2e_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('1. Live connect (?key=&session=), hello (sensorOrientation_deg, 4K30), welcome, correlated configure/set/record(autoLock)/stop/saved lifecycle', () async {
    final pc = await _ProtocolV2MockPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_e2e_1_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 16),
    );
    addTearDown(camera.dispose);
    final prefsStore = MemoryPairingStore();
    final repo = LinkRepository(
      takeStore: takeStore,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 50),
      readDeviceStatus: camera.deviceStatus,
      readHostTimeNs: camera.hostTimeNs,
    );
    addTearDown(repo.dispose);
    final capture = CaptureController(
      camera: camera,
      link: repo,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: repo,
      store: prefsStore,
      takeStore: takeStore,
      capture: capture,
    );
    addTearDown(liveVm.dispose);

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );

    final hello = await pc.waitForControl<pl.HelloMessage>((_) => true);
    expect(pc.controlKeys.single, pc.key);
    expect(pc.mediaKeys.single, pc.key);
    expect(pc.controlSessions.single, isNotNull);
    expect(_hex32.hasMatch(pc.controlSessions.single!), isTrue);
    expect(pc.mediaSessions.single, pc.controlSessions.single);
    expect(hello.protocol, pl.linkProtocol);
    expect(hello.lenses.single.sensorOrientationDeg, 90);
    expect(hello.encoders.single.max.widthPx, 3840);
    expect(hello.encoders.single.max.heightPx, 2160);
    expect(hello.encoders.single.max.fps, 30);

    await liveVm.start();
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello.shared,
        session: pc.controlSessions.single!,
        ackSeq: 0,
        take: null,
        savedTakes: const <String>[],
      ),
    );

    // configure(cmdId=1) -> settings(replyTo=1)
    pc.send(
      const pl.ConfigureMessage(
        cmdId: 1,
        lens: 'back-wide',
        widthPx: 1920,
        heightPx: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
      ),
    );
    final cfgReply = await pc.waitForControl<pl.SettingsMessage>(
      (m) => m.replyTo == 1,
    );
    expect(cfgReply.widthPx, 1920);
    expect(cfgReply.heightPx, 1080);
    expect(cfgReply.fps, 60);

    // set(cmdId=2) -> settings(replyTo=2)
    pc.send(const pl.SetMessage(cmdId: 2, zoom: 1.5, torch: true));
    final setReply = await pc.waitForControl<pl.SettingsMessage>(
      (m) => m.replyTo == 2,
    );
    expect(setReply.torch, isTrue);

    // record(cmdId=3, autoLock=true) -> cmdAck(replyTo=3, ok=true) + autoLock engaged
    pc.send(
      const pl.RecordMessage(cmdId: 3, take: 'take-v2-live', autoLock: true),
    );
    final recAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 3,
    );
    expect(recAck.ok, isTrue);
    expect(camera.lastAutoLock, isTrue);
    expect(liveVm.state.isRecording, isTrue);
    expect(liveVm.state.canDisconnect, isFalse);

    await _waitUntil(
      () => pc.recordedBySeq.length >= 5,
      reason: 'recorded live frames received and acked',
    );
    expect(takeStore.manifestFor('take-v2-live'), isNotNull);

    // stop(cmdId=4) -> stopped(replyTo=4) + autoLock restored
    pc.send(const pl.StopMessage(cmdId: 4, take: 'take-v2-live'));
    final stopped = await pc.waitForControl<pl.StoppedMessage>(
      (m) => m.replyTo == 4,
    );
    expect(stopped.take, 'take-v2-live');
    expect(stopped.lastSeq, greaterThanOrEqualTo(5));
    await _waitUntil(
      () => !liveVm.state.isRecording && camera.stopRecordingCalls == 1,
      reason: 'LiveViewModel exits recording and releases autoLock',
    );
    expect(liveVm.state.canDisconnect, isTrue);

    // saved(cmdId=5) -> cmdAck(replyTo=5, ok=true) + take deleted from TakeStore
    pc.send(const pl.SavedMessage(cmdId: 5, take: 'take-v2-live'));
    final savedAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 5,
    );
    expect(savedAck.ok, isTrue);
    await _waitUntil(
      () => takeStore.manifestFor('take-v2-live') == null,
      reason: 'saved command deletes take from TakeStore',
    );
  });

  test('2. Mid-take drop + reconnect resume + Stop & Save Locally fallback retains take in TakeStore', () async {
    final pc = await _ProtocolV2MockPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_e2e_2_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 16),
    );
    addTearDown(camera.dispose);
    final prefsStore = MemoryPairingStore();
    final repo = LinkRepository(
      takeStore: takeStore,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 50),
      readDeviceStatus: camera.deviceStatus,
      readHostTimeNs: camera.hostTimeNs,
    );
    addTearDown(repo.dispose);
    final capture = CaptureController(
      camera: camera,
      link: repo,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: repo,
      store: prefsStore,
      takeStore: takeStore,
      capture: capture,
    );
    addTearDown(liveVm.dispose);

    // Reconnect #2 resumes the active take; attempt #3 refuses permanently so
    // the phone enters "Stop & Save Locally" fallback cleanly without waiting 30s.
    var refuseNextReconnect = false;
    pc.onControl = (ws, msg, connNum) {
      if (msg is! pl.HelloMessage) return;
      if (connNum == 2 && !refuseNextReconnect) {
        ws.add(
          pl.WelcomeMessage(
            protocol: pl.linkProtocol,
            shared: msg.shared,
            session: pc.controlSessions.last!,
            ackSeq: pc.lastLiveAckSeq,
            take: 'take-drop-resume',
          ).toJsonString(),
        );
      } else if (connNum >= 3 && refuseNextReconnect) {
        ws.add(
          const pl.ErrorMessage(
            replyTo: null,
            id: 'camera.app.closed',
            message: 'PC closed session.',
            fix: 'Save locally and upload later.',
          ).toJsonString(),
        );
        unawaited(ws.close());
      }
    };

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );
    final hello1 = await pc.waitForControl<pl.HelloMessage>((_) => true);
    await liveVm.start();
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello1.shared,
        session: pc.controlSessions.single!,
        ackSeq: 0,
        take: null,
      ),
    );
    pc.send(
      const pl.ConfigureMessage(
        cmdId: 1,
        lens: 'back-wide',
        widthPx: 1920,
        heightPx: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
      ),
    );
    await pc.waitForControl<pl.SettingsMessage>((m) => m.replyTo == 1);

    pc.send(
      const pl.RecordMessage(
        cmdId: 2,
        take: 'take-drop-resume',
        autoLock: true,
      ),
    );
    await pc.waitForControl<pl.CmdAckMessage>((m) => m.replyTo == 2);
    await _waitUntil(
      () => pc.recordedBySeq.length >= 4,
      reason: 'pre-drop frames recorded',
    );

    // Drop #1 -> reconnect resume on fresh session ID.
    final sid1 = pc.controlSessions.first!;
    final preDropCount = pc.recordedBySeq.length;
    await pc.dropControl();
    await _waitUntil(
      () =>
          pc.controlConnections >= 2 &&
          pc.recordedBySeq.length >= preDropCount + 4,
      reason: 'reconnect resumes active take with fresh frames',
    );
    expect(pc.controlSessions[1], isNot(sid1));
    expect(liveVm.state.isRecording, isTrue);

    // Drop #2 (permanent refusal) -> LiveViewModel enters Stop & Save Locally fallback.
    refuseNextReconnect = true;
    await pc.dropControl();
    await _waitUntil(
      () =>
          liveVm.state.canStopAndSaveLocally &&
          liveVm.state.disconnectedReason != null,
      reason: 'permanent drop mid-take enables Stop & Save Locally',
    );
    expect(liveVm.state.isRecording, isTrue);
    expect(liveVm.state.canDisconnect, isFalse);

    // Let additional frames write locally in fallback mode before saving.
    final framesBeforeFallback =
        takeStore.manifestFor('take-drop-resume')?.frames ?? 0;
    await _waitUntil(
      () =>
          (takeStore.manifestFor('take-drop-resume')?.frames ?? 0) >
          framesBeforeFallback,
      reason: 'fallback mode continues appending frames to TakeStore',
    );

    await liveVm.stopAndSaveLocally();
    expect(liveVm.state.isRecording, isFalse);
    expect(liveVm.state.canDisconnect, isTrue);
    expect(camera.stopRecordingCalls, 1);

    final retained = takeStore.manifestFor('take-drop-resume');
    expect(retained, isNotNull);
    expect(retained!.complete, isTrue);
    expect(retained.frames, greaterThan(framesBeforeFallback));
    expect(
      takeStore.listTakes().map((t) => t.take),
      contains('take-drop-resume'),
    );
  });

  test('3. Offline recording -> restart TakeStore.open() recovery -> connect -> takesList -> TakesView upload -> pause live -> stream=1 windowed upload -> saved auto-delete -> resume live', () async {
    final pc = await _ProtocolV2MockPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_e2e_3_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    // Phase 1: Offline local recording into persistent TakeStore.
    late String offlineTakeId;
    {
      final store1 = TakeStoreRepository.open(takesDir: storeDir);
      final cam1 = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 12),
      );
      final link1 = FakeLinkClient();
      final cap1 = CaptureController(
        camera: cam1,
        link: link1,
        takeStore: store1,
        nowUtc: () => DateTime.utc(2026, 5, 1, 9, 15, 0),
      );
      final live1 = LiveViewModel(
        camera: cam1,
        link: link1,
        store: MemoryPairingStore(),
        takeStore: store1,
        capture: cap1,
      );

      await live1.startOffline();
      await live1.toggleOfflineRecording();
      await _waitUntil(
        () => (store1.manifestFor('offline_20260501_091500')?.frames ?? 0) >= 6,
        reason: 'offline frames written to disk',
      );
      await live1.toggleOfflineRecording();
      offlineTakeId = store1.listTakes().single.take;
      expect(offlineTakeId, 'offline_20260501_091500');
      expect(store1.manifestFor(offlineTakeId)!.complete, isTrue);

      await live1.disconnect();
      live1.dispose();
      cap1.dispose();
      await link1.dispose();
      await cam1.dispose();
      store1.close();
    }

    // Phase 2: Simulated app restart -> TakeStore.open() recovers take.
    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);
    final recovered = takeStore.manifestFor(offlineTakeId);
    expect(recovered, isNotNull);
    expect(recovered!.complete, isTrue);
    expect(recovered.frames, greaterThanOrEqualTo(6));

    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 20),
    );
    addTearDown(camera.dispose);
    final prefsStore = MemoryPairingStore();
    final repo = LinkRepository(
      takeStore: takeStore,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 50),
      readDeviceStatus: camera.deviceStatus,
      readHostTimeNs: camera.hostTimeNs,
    );
    addTearDown(repo.dispose);
    final capture = CaptureController(
      camera: camera,
      link: repo,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: repo,
      store: prefsStore,
      takeStore: takeStore,
      capture: capture,
    );
    addTearDown(liveVm.dispose);
    final takesVm = TakesViewModel(
      takeStore: takeStore,
      link: repo,
      capture: capture,
    );
    addTearDown(takesVm.dispose);

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );
    final hello = await pc.waitForControl<pl.HelloMessage>((_) => true);
    await liveVm.start();
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello.shared,
        session: pc.controlSessions.single!,
        ackSeq: 0,
        take: null,
        savedTakes: const <String>[],
      ),
    );

    // takesList arrives automatically after welcome listing the recovered take.
    final takesList = await pc.waitForControl<pl.TakesListMessage>(
      (m) => m.takes.any((t) => t.take == offlineTakeId),
    );
    expect(
      takesList.takes.singleWhere((t) => t.take == offlineTakeId).complete,
      isTrue,
    );

    // User taps Upload in TakesView -> uploadRequest sent + live capture paused.
    await takesVm.uploadTake(offlineTakeId);
    final uploadReq = await pc.waitForControl<pl.UploadRequestMessage>(
      (m) => m.take == offlineTakeId,
    );
    expect(uploadReq.take, offlineTakeId);
    expect(camera.streamingPaused, isTrue);

    // PC responds uploadStart with a tight 35 KB window (~2 packets at 16 KB)
    // so we prove windowed pacing + ack(stream=1) advances until endOfTake.
    pc.onMedia = (header) {
      if (header.stream == pl.uploadMediaStream) {
        pc.send(
          pl.AckMessage(
            stream: pl.uploadMediaStream,
            take: offlineTakeId,
            seq: header.seq,
          ),
        );
      }
    };
    pc.send(
      pl.UploadStartMessage(
        cmdId: 10,
        take: offlineTakeId,
        ackSeq: 0,
        windowBytes: 35000,
      ),
    );

    final upAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 10,
    );
    expect(upAck.ok, isTrue);
    final upMeta = await pc.waitForControl<pl.UploadMetaMessage>(
      (m) => m.take == offlineTakeId,
    );
    expect(upMeta.sensorOrientationDeg, 90);
    expect(upMeta.lastSeq, recovered.lastSeq);

    await _waitUntil(
      () => pc.uploadMedia.any((h) => h.kind == pl.FrameKind.endOfTake),
      reason: 'stream=1 upload streams every packet through endOfTake',
    );
    expect(
      pc.uploadMedia.every((h) => h.stream == pl.uploadMediaStream),
      isTrue,
    );
    expect(pc.uploadMedia.last.seq, recovered.lastSeq);

    // PC sends saved(cmdId=11) -> cmdAck(ok: true), auto-delete, live capture resumes.
    pc.send(pl.SavedMessage(cmdId: 11, take: offlineTakeId));
    final savedAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 11,
    );
    expect(savedAck.ok, isTrue);
    await _waitUntil(
      () =>
          takeStore.manifestFor(offlineTakeId) == null &&
          !camera.streamingPaused &&
          !liveVm.state.isUploading &&
          !takesVm.state.isUploading,
      reason: 'saved deletes take from TakeStore and resumes live streaming',
    );
  });

  test('4. Low-storage (<512 MB) auto-stop while linked releases isRecording/autoLock, torch opt-out routes via CaptureController, and calibrate streams 100 Hz gyro', () async {
    final pc = await _ProtocolV2MockPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_e2e_4_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 16),
    );
    addTearDown(camera.dispose);
    final prefsStore = MemoryPairingStore();
    final repo = LinkRepository(
      takeStore: takeStore,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 40),
      readDeviceStatus: camera.deviceStatus,
      readHostTimeNs: camera.hostTimeNs,
    );
    addTearDown(repo.dispose);
    final capture = CaptureController(
      camera: camera,
      link: repo,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: repo,
      store: prefsStore,
      takeStore: takeStore,
      capture: capture,
    );
    addTearDown(liveVm.dispose);
    final settingsVm = SettingsViewModel(
      camera: camera,
      link: repo,
      store: prefsStore,
      capture: capture,
    );
    addTearDown(settingsVm.dispose);

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(
      await repo.connect(pairing, scan.toFilteredHello(const PhoneSendPrefs())),
      isA<Ok<void>>(),
    );
    final hello = await pc.waitForControl<pl.HelloMessage>((_) => true);
    await liveVm.start();
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello.shared,
        session: pc.controlSessions.single!,
        ackSeq: 0,
        take: null,
      ),
    );

    pc.send(
      const pl.ConfigureMessage(
        cmdId: 1,
        lens: 'back-wide',
        widthPx: 1920,
        heightPx: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
      ),
    );
    await pc.waitForControl<pl.SettingsMessage>((m) => m.replyTo == 1);

    // Record with autoLock, then drop freeStorageMb below 512 MB.
    pc.send(
      const pl.RecordMessage(
        cmdId: 2,
        take: 'take-low-storage',
        autoLock: true,
      ),
    );
    await pc.waitForControl<pl.CmdAckMessage>((m) => m.replyTo == 2);
    expect(liveVm.state.isRecording, isTrue);
    expect(liveVm.state.canDisconnect, isFalse);

    camera.status = DeviceStatus(
      batteryPercent: 80,
      charging: false,
      thermalState: 'nominal',
      freeStorageMb: 400,
    );

    final autoStopped = await pc.waitForControl<pl.StoppedMessage>(
      (m) => m.take == 'take-low-storage',
    );
    expect(autoStopped.replyTo, isNull);
    await _waitUntil(
      () =>
          !liveVm.state.isRecording &&
          liveVm.state.canDisconnect &&
          camera.stopRecordingCalls == 1,
      reason: 'low-storage auto-stop exits recording and releases autoLock',
    );

    // Subsequent Configure is accepted (not refused with camera.configure.recording).
    pc.send(
      const pl.ConfigureMessage(
        cmdId: 3,
        lens: 'back-wide',
        widthPx: 1280,
        heightPx: 720,
        fps: 30,
        mbps: 12,
        keyIntervalS: 1,
      ),
    );
    final postStopCfg = await pc.waitForControl<pl.SettingsMessage>(
      (m) => m.replyTo == 3,
    );
    expect(postStopCfg.widthPx, 1280);
    expect(postStopCfg.heightPx, 720);

    // Turn torch ON, open Settings (must NOT re-scan), disable Allow Torch ->
    // turns off via CaptureController and pushes settings(replyTo: null).
    pc.send(const pl.SetMessage(cmdId: 4, torch: true));
    final torchOnReply = await pc.waitForControl<pl.SettingsMessage>(
      (m) => m.replyTo == 4,
    );
    expect(torchOnReply.torch, isTrue);
    expect(capture.lastSettings?.torch, isTrue);

    final scansBeforeSettings = camera.scanCalls;
    await settingsVm.init();
    expect(
      camera.scanCalls,
      scansBeforeSettings,
      reason: 'opening Settings from LiveView reuses cached scan without re-probing',
    );
    await settingsVm.setAllowTorch(false);
    final unsolicitedTorchOff = await pc.waitForControl<pl.SettingsMessage>(
      (m) => m.replyTo == null && !m.torch,
    );
    expect(unsolicitedTorchOff.torch, isFalse);
    expect(camera.torchOn, isFalse);
    expect(capture.lastSettings?.torch, isFalse);

    // calibrate(active: true) -> cmdAck + 100 Hz gyro batches -> calibrate(false).
    pc.send(const pl.CalibrateMessage(cmdId: 5, active: true));
    final calOnAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 5,
    );
    expect(calOnAck.ok, isTrue);
    expect(camera.calibrationGyroEnabled, isTrue);

    camera.emitCalibrationGyro(
      CalibrationGyroBatch(
        samples: <CalibrationGyroSample>[
          CalibrationGyroSample(
            timestampNs: 10_000_000,
            x: 0.12,
            y: -0.34,
            z: 0.56,
          ),
          CalibrationGyroSample(
            timestampNs: 20_000_000,
            x: 0.15,
            y: -0.31,
            z: 0.58,
          ),
        ],
      ),
    );
    final gyroMsg = await pc.waitForControl<pl.GyroMessage>(
      (m) => m.samples.length == 2,
    );
    expect(gyroMsg.samples.first.tNs, 10_000_000);
    expect(gyroMsg.samples.first.x, closeTo(0.12, 1e-6));
    expect(gyroMsg.samples.last.tNs, 20_000_000);

    pc.send(const pl.CalibrateMessage(cmdId: 6, active: false));
    final calOffAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 6,
    );
    expect(calOffAck.ok, isTrue);
    expect(camera.calibrationGyroEnabled, isFalse);
  });

  test('5. Upload holds isUploading across pump EOF until PC Saved, ignores trailing Ack(stream=1), and ends cleanly on PC UploadAbort', () async {
    final pc = await _ProtocolV2MockPc.start(certDir);
    addTearDown(pc.close);
    final storeDir = Directory.systemTemp.createTempSync('aimcam_e2e_5_');
    addTearDown(() {
      if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
    });

    final takeStore = TakeStoreRepository.open(takesDir: storeDir);
    addTearDown(takeStore.close);
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    addTearDown(camera.dispose);
    final repo = LinkRepository(
      takeStore: takeStore,
      wsPort: pc.server.port,
      statusInterval: const Duration(milliseconds: 50),
      readDeviceStatus: camera.deviceStatus,
      readHostTimeNs: camera.hostTimeNs,
    );
    addTearDown(repo.dispose);
    final capture = CaptureController(
      camera: camera,
      link: repo,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: repo,
      store: MemoryPairingStore(),
      takeStore: takeStore,
      capture: capture,
    );
    addTearDown(liveVm.dispose);
    final takesVm = TakesViewModel(
      takeStore: takeStore,
      link: repo,
      capture: capture,
    );
    addTearDown(takesVm.dispose);

    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final helloMap = scan.toFilteredHello(const PhoneSendPrefs());
    final parsedHello =
        (pl.ControlMessage.parse(
              jsonEncode(helloMap),
            ) as Ok<pl.ControlMessage>).value
            as pl.HelloMessage;
    const settings = pl.SettingsMessage(
      lens: 'back-wide',
      widthPx: 1920,
      heightPx: 1080,
      fps: 60,
      mbps: 24,
      keyIntervalS: 1,
      zoom: 1.0,
      focus: pl.FocusControl(mode: pl.FocusMode.auto),
      shutter: pl.ShutterControl(mode: pl.ShutterMode.auto),
      iso: pl.IsoControl(mode: pl.IsoMode.auto),
      whiteBalance: pl.WhiteBalanceMode.auto,
      stabilization: 'off',
      torch: false,
      refused: <pl.RefusedSetting>[],
    );
    void seedSmallTake(String takeId) {
      takeStore.store.startTake(
        takeId,
        hello: parsedHello,
        settings: settings,
        lens: 'back-wide',
        facing: 'back',
        sensorOrientationDeg: 90,
        widthPx: 1920,
        heightPx: 1080,
        fps: 60,
        isLive: false,
      );
      final payload = Uint8List(128);
      for (var seq = 1; seq <= 2; seq++) {
        takeStore.store.record(
          pl.FrameHeader(
            kind: seq == 1 ? pl.FrameKind.key : pl.FrameKind.delta,
            flags: pl.FrameFlag.recorded,
            seq: seq,
            frameIndex: seq - 1,
            captureTimeNs: seq * 16_000_000,
            exposureNs: 4_000_000,
            iso: 200.0,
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
            payloadBytes: payload.length,
          ),
          payload,
        );
      }
      takeStore.store.record(
        const pl.FrameHeader(
          kind: pl.FrameKind.endOfTake,
          flags: pl.FrameFlag.recorded,
          seq: 3,
          frameIndex: 2,
          captureTimeNs: 48_000_000,
          exposureNs: 0,
          iso: 0.0,
          lensPosition: 0.0,
          fx: 0.0,
          fy: 0.0,
          cx: 0.0,
          cy: 0.0,
          zoom: 0.0,
          widthPx: 0,
          heightPx: 0,
          gravity: (0.0, 0.0, 0.0),
          rotationRateRadPerS: (0.0, 0.0, 0.0),
          payloadBytes: 0,
        ),
        Uint8List(0),
      );
      takeStore.store.ack(3, take: takeId);
      takeStore.store.finishTake(takeId, complete: true);
    }

    seedSmallTake('take-eof-wait');
    seedSmallTake('take-pc-abort');

    final pairing =
        (PairingRecord.parseQrUrl(pc.qrUrl) as Ok<PairingRecord>).value;
    expect(await repo.connect(pairing, helloMap), isA<Ok<void>>());
    final hello = await pc.waitForControl<pl.HelloMessage>((_) => true);
    await liveVm.start();
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello.shared,
        session: pc.controlSessions.single!,
        ackSeq: 0,
        take: null,
      ),
    );
    await pc.waitForControl<pl.TakesListMessage>(
      (m) => m.takes.any((t) => t.take == 'take-eof-wait'),
    );

    final progressEvents = <LinkUploadProgress>[];
    final progressSub = repo.events.listen((e) {
      if (e is LinkUploadProgress) progressEvents.add(e);
    });
    addTearDown(progressSub.cancel);

    // Paced window: pump starts on seq 1, holds before EOF while mismatched aborts arrive.
    pc.send(
      const pl.UploadStartMessage(
        cmdId: 100,
        take: 'take-eof-wait',
        ackSeq: 0,
        windowBytes: 256,
      ),
    );
    await _waitUntil(
      () => repo.isUploading && pc.uploadMedia.isNotEmpty,
      reason: 'upload started and sent initial window packet',
    );

    // Mismatched PC UploadAbortMessage and mismatched local sendUploadAbort
    // must NOT set _uploadAborted or abort take-eof-wait!
    pc.send(const pl.UploadAbortMessage(cmdId: 104, take: 'take-wrong'));
    final mismatchAck = await pc.waitForControl<pl.CmdAckMessage>(
      (m) => m.replyTo == 104,
    );
    expect(mismatchAck.ok, isFalse);
    expect(mismatchAck.id, 'phone.upload.mismatch');
    expect(await repo.sendUploadAbort('take-wrong'), isA<Ok<void>>());
    expect(repo.isUploading, isTrue);

    // Ack window so pump finishes through endOfTake (EOF) BEFORE PC sends Saved!
    pc.send(
      const pl.AckMessage(
        stream: pl.uploadMediaStream,
        take: 'take-eof-wait',
        seq: 1,
      ),
    );
    await _waitUntil(() => pc.uploadMedia.any((h) => h.seq == 2));
    pc.send(
      const pl.AckMessage(
        stream: pl.uploadMediaStream,
        take: 'take-eof-wait',
        seq: 2,
      ),
    );
    await _waitUntil(
      () => pc.uploadMedia.any((h) => h.kind == pl.FrameKind.endOfTake),
      reason: 'upload pump reaches EOF before PC sends Saved',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Pump reached EOF, but PC has NOT sent Saved yet -> upload MUST stay active!
    expect(
      repo.isUploading,
      isTrue,
      reason: 'LinkRepository holds _uploadingTake across pump EOF until Saved',
    );
    expect(liveVm.state.isUploading, isTrue);
    expect(takesVm.state.isUploading, isTrue);
    expect(camera.streamingPaused, isTrue);

    // Late window Ack before Saved still updates progress.
    pc.send(
      const pl.AckMessage(
        stream: pl.uploadMediaStream,
        take: 'take-eof-wait',
        seq: 3,
      ),
    );
    await _waitUntil(() => takesVm.state.uploadAckSeq == 3);

    // PC confirms Saved -> upload ends cleanly and live capture resumes.
    pc.send(const pl.SavedMessage(cmdId: 101, take: 'take-eof-wait'));
    await _waitUntil(
      () =>
          !repo.isUploading &&
          !liveVm.state.isUploading &&
          !takesVm.state.isUploading &&
          !camera.streamingPaused,
      reason: 'Saved clears upload state and resumes live capture',
    );

    // Trailing Ack(stream=1) after Saved MUST be ignored by both LinkRepository and TakesViewModel!
    final progressCountBeforeTrailing = progressEvents.length;
    pc.send(
      const pl.AckMessage(
        stream: pl.uploadMediaStream,
        take: 'take-eof-wait',
        seq: 3,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      progressEvents.length,
      progressCountBeforeTrailing,
      reason: 'LinkRepository drops Ack(stream=1) when no upload is active',
    );
    expect(takesVm.state.isUploading, isFalse);
    expect(takesVm.state.uploadingTake, isNull);

    // PC UploadAbort on a paused/finished pump ends the upload cleanly.
    pc.send(
      const pl.UploadStartMessage(
        cmdId: 102,
        take: 'take-pc-abort',
        ackSeq: 0,
        windowBytes: 65536,
      ),
    );
    await _waitUntil(() => repo.isUploading && takesVm.state.isUploading);
    pc.send(const pl.UploadAbortMessage(cmdId: 103, take: 'take-pc-abort'));
    await _waitUntil(
      () =>
          !repo.isUploading &&
          !takesVm.state.isUploading &&
          !camera.streamingPaused,
      reason: 'UploadAbort clears uploading state and resumes streaming',
    );

    // Reconnecting after disconnect resets LinkRepository._takes and keeps a
    // locally completed take unrecorded on welcome(take: 'take-pc-abort').
    final linkErrors = <LinkError>[];
    final errSub = repo.events.listen((e) {
      if (e is LinkError) linkErrors.add(e);
    });
    addTearDown(errSub.cancel);
    await liveVm.disconnect();
    expect(await repo.connect(pairing, helloMap), isA<Ok<void>>());
    await liveVm.start();
    await _waitUntil(
      () => pc.controlConnections >= 2,
      reason: 'second control socket connected',
    );
    pc.send(
      pl.WelcomeMessage(
        protocol: pl.linkProtocol,
        shared: hello.shared,
        session: pc.controlSessions.last!,
        ackSeq: 12,
        take: 'take-pc-abort',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(liveVm.state.isRecording, isFalse);
    await repo.sendFrame(
      EncodedFrame(
        stream: 0,
        kind: 1,
        flags: 0,
        frameIndex: 0,
        captureTimeNs: 100_000_000,
        exposureNs: 4_000_000,
        iso: 200,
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
    await _waitUntil(() => pc.liveMedia.isNotEmpty);
    expect(
      pc.liveMedia.last.flags & pl.FrameFlag.recorded,
      0,
      reason: 'preview frame stays unrecorded after welcome for completed take',
    );
    expect(linkErrors, isEmpty);
    expect(takeStore.manifestFor(pl.TakeStore.defaultTake), isNull);
  });
}
