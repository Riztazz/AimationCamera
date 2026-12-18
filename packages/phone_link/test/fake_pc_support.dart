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
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final Completer<void> _mediaDone = Completer<void>();
  WebSocket? _mediaSocket;

  FakePc._(this.server, this.fingerprintHex, this.key) {
    unawaited(_serve());
  }

  static Future<FakePc> start(
    Directory certDir, {
    String key = 'testkey123',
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
    return FakePc._(server, fp, key);
  }

  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=1';
  Future<WebSocket> get controlSocket => _controlReady.future;
  Future<void> get mediaDone => _mediaDone.future;

  Future<void> closeClients() async {
    if (_controlReady.isCompleted) {
      await (await _controlReady.future).close();
    }
    await _mediaSocket?.close();
  }

  Future<void> _serve() async {
    await for (final req in server) {
      if (req.uri.queryParameters['key'] != key) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        continue;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      if (req.uri.path == '/control') {
        if (!_controlReady.isCompleted) _controlReady.complete(ws);
        ws.listen((raw) {
          if (raw is String) {
            final parsed = ControlMessage.parse(raw);
            if (parsed case Ok(:final value)) controlMessages.add(value);
          }
        });
      } else if (req.uri.path == '/media') {
        _mediaSocket = ws;
        ws.listen(
          (raw) {
            if (raw is List<int>) {
              final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
              final decoded = FrameHeader.decode(bytes);
              if (decoded case Ok(:final value)) mediaHeaders.add(value);
            }
          },
          onDone: () {
            if (!_mediaDone.isCompleted) _mediaDone.complete();
          },
        );
      } else {
        await ws.close();
      }
    }
  }

  Future<void> close() async {
    await closeClients();
    await server.close(force: true);
  }
}
