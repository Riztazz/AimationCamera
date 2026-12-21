import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

/// A loopback PC: a TLS WebSocket server on 127.0.0.1 with a self-signed certificate made by openssl.
final class FakePc {
  final HttpServer server;
  final String fingerprintHex;
  final String key;
  final List<ControlMessage> controlMessages = <ControlMessage>[];
  final List<FrameHeader> mediaHeaders = <FrameHeader>[];
  final List<String?> controlSessions = <String?>[];
  final List<String?> mediaSessions = <String?>[];
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final Completer<void> _mediaDone = Completer<void>();
  final StreamController<WebSocket> _controlConnections =
      StreamController<WebSocket>.broadcast();

  /// Optional callback invoked for every parsed incoming control message.
  void Function(WebSocket control, ControlMessage message)? onControl;

  /// Optional callback invoked for every decoded incoming media frame header.
  void Function(FrameHeader header)? onMedia;

  WebSocket? _controlSocket;
  WebSocket? _mediaSocket;
  StreamSubscription<Object?>? _controlSub;
  StreamSubscription<Object?>? _mediaSub;
  bool _stalled = false;
  int controlConnections = 0;
  int mediaConnections = 0;

  /// Delay before upgrading `/media`, used to test clock sharing across connect.
  final Duration connectDelay;

  FakePc._(
    this.server,
    this.fingerprintHex,
    this.key, {
    this.connectDelay = Duration.zero,
  }) {
    unawaited(_serve());
  }

  static Future<FakePc> start(
    Directory certDir, {
    String key = 'testkey123',
    Duration connectDelay = Duration.zero,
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
      if (res.exitCode != 0) fail('openssl failed: ${res.stderr}');
      final derRes = Process.runSync('openssl', <String>[
        'x509',
        '-in',
        certPath,
        '-outform',
        'DER',
        '-out',
        derPath,
      ]);
      if (derRes.exitCode != 0) fail('openssl der failed: ${derRes.stderr}');
    }
    final fp = sha256.convert(File(derPath).readAsBytesSync()).toString();
    final ctx = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      ctx,
    );
    return FakePc._(server, fp, key, connectDelay: connectDelay);
  }

  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=$linkProtocol';
  Future<WebSocket> get controlSocket => _controlReady.future;
  Stream<WebSocket> get controlSocketStream => _controlConnections.stream;
  Future<void> get mediaDone => _mediaDone.future;

  /// Pauses all server WebSocket reads so the fake PC stops reading and never answers close.
  void stallReads() {
    _stalled = true;
    _controlSub?.pause();
    _mediaSub?.pause();
  }

  /// Closes the current `/media` socket only, simulating a single-socket drop.
  Future<void> dropMediaSocket() async {
    await _mediaSocket?.close();
  }

  Future<void> closeClients() async {
    if (_stalled) {
      _controlSub?.resume();
      _mediaSub?.resume();
      _stalled = false;
    }
    await _controlSocket?.close();
    await _mediaSocket?.close();
  }

  Future<void> _serve() async {
    await for (final req in server) {
      if (req.uri.queryParameters['key'] != key) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        continue;
      }
      if (req.uri.path == '/media' && connectDelay > Duration.zero) {
        await Future<void>.delayed(connectDelay);
      }
      final ws = await WebSocketTransformer.upgrade(req);
      final sid = req.uri.queryParameters['session'];
      if (req.uri.path == '/control') {
        controlConnections++;
        controlSessions.add(sid);
        _controlSocket = ws;
        if (!_controlReady.isCompleted) _controlReady.complete(ws);
        if (!_controlConnections.isClosed) _controlConnections.add(ws);
        _controlSub = ws.listen((raw) {
          if (raw is String) {
            final parsed = ControlMessage.parse(raw);
            if (parsed case Ok(:final value)) {
              controlMessages.add(value);
              onControl?.call(ws, value);
            }
          }
        });
        if (_stalled) _controlSub?.pause();
      } else if (req.uri.path == '/media') {
        mediaConnections++;
        mediaSessions.add(sid);
        _mediaSocket = ws;
        _mediaSub = ws.listen(
          (raw) {
            if (raw is List<int>) {
              final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
              final decoded = FrameHeader.decode(bytes);
              if (decoded case Ok(:final value)) {
                mediaHeaders.add(value);
                onMedia?.call(value);
              }
            }
          },
          onDone: () {
            if (!_mediaDone.isCompleted) _mediaDone.complete();
          },
        );
        if (_stalled) _mediaSub?.pause();
      } else {
        await ws.close();
      }
    }
  }

  Future<void> close() async {
    await closeClients();
    await _controlConnections.close();
    await server.close(force: true);
  }
}
