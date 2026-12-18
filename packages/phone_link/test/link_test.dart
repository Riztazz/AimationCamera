import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

final class _FakePc {
  final HttpServer server;
  final String fingerprintHex;
  final String key;
  final List<ControlMessage> controlMessages = <ControlMessage>[];
  final List<FrameHeader> mediaHeaders = <FrameHeader>[];
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final Completer<void> _mediaDone = Completer<void>();

  _FakePc._(this.server, this.fingerprintHex, this.key) {
    unawaited(_serve());
  }

  static Future<_FakePc> start(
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
      if (res.exitCode != 0) {
        fail('openssl failed: ${res.stderr}');
      }
      final derRes = Process.runSync('openssl', <String>[
        'x509',
        '-in',
        certPath,
        '-outform',
        'DER',
        '-out',
        derPath,
      ]);
      if (derRes.exitCode != 0) {
        fail('openssl der failed: ${derRes.stderr}');
      }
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
    return _FakePc._(server, fp, key);
  }

  String get qrUrl =>
      'https://127.0.0.1:47613/?key=$key&fp=$fingerprintHex&v=1';

  Future<WebSocket> get controlSocket => _controlReady.future;
  Future<void> get mediaDone => _mediaDone.future;

  Future<void> _serve() async {
    await for (final req in server) {
      if (req.uri.queryParameters['key'] != key) {
        req.response.statusCode = HttpStatus.forbidden;
        await req.response.close();
        continue;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      if (req.uri.path == '/control') {
        if (!_controlReady.isCompleted) {
          _controlReady.complete(ws);
        }
        ws.listen((raw) {
          if (raw is String) {
            final parsed = ControlMessage.parse(raw);
            if (parsed case Ok(:final value)) {
              controlMessages.add(value);
            }
          }
        });
      } else if (req.uri.path == '/media') {
        ws.listen(
          (raw) {
            if (raw is List<int>) {
              final bytes = raw is Uint8List ? raw : Uint8List.fromList(raw);
              final decoded = FrameHeader.decode(bytes);
              if (decoded case Ok(:final value)) {
                mediaHeaders.add(value);
              }
            }
          },
          onDone: () {
            if (!_mediaDone.isCompleted) {
              _mediaDone.complete();
            }
          },
        );
      } else {
        await ws.close();
      }
    }
  }

  Future<void> close() async {
    await server.close(force: true);
  }
}

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) {
      certDir.deleteSync(recursive: true);
    }
  });

  test('parseLinkAddress parses valid QR URL and refuses invalid URLs with link.url', () {
    final fp = 'a' * 64;
    final ok = parseLinkAddress('https://127.0.0.1:47613/?key=abc&fp=$fp&v=1');
    expect(ok, isA<Ok<LinkTarget>>());
    final target = (ok as Ok<LinkTarget>).value;
    expect(target.host, '127.0.0.1');
    expect(target.key, 'abc');
    expect(target.fingerprintHex, fp);
    expect(
      target.controlUri.toString(),
      'wss://127.0.0.1:47614/control?key=abc',
    );
    expect(target.mediaUri.toString(), 'wss://127.0.0.1:47614/media?key=abc');

    expect(
      (parseLinkAddress(
        'http://127.0.0.1:47613/?key=abc&fp=$fp&v=1',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
    expect(
      (parseLinkAddress(
        'https://127.0.0.1:47613/?fp=$fp&v=1',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
    expect(
      (parseLinkAddress(
        'https://127.0.0.1:47613/?key=abc&fp=short&v=1',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
    expect(
      (parseLinkAddress(
        'https://127.0.0.1:47613/?key=abc&fp=$fp&v=2',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
  });

  test('PhoneLinkClient refuses wrong certificate fingerprint with link.certificate', () async {
    final pc = await _FakePc.start(certDir);
    addTearDown(pc.close);

    final wrongFp = '0' * 64;
    final target = LinkTarget(
      host: '127.0.0.1',
      key: pc.key,
      fingerprintHex: wrongFp,
      version: 1,
      wsPort: pc.server.port,
    );
    final hello =
        (ControlMessage.parse(
              goldenFile('hello-iphone.json').readAsStringSync(),
            ) as Ok<ControlMessage>).value
            as HelloMessage;

    final res = await PhoneLinkClient.connect(target: target, hello: hello);
    expect(res, isA<Err<PhoneLinkClient>>());
    expect((res as Err<PhoneLinkClient>).id, 'link.certificate');
  });

  test('PhoneLinkClient connects on loopback, sends hello, and answers sync with t1 <= t2', () async {
    final pc = await _FakePc.start(certDir);
    addTearDown(pc.close);

    final target = (parseLinkAddress(
      pc.qrUrl,
      wsPort: pc.server.port,
    ) as Ok<LinkTarget>).value;
    final hello =
        (ControlMessage.parse(
              goldenFile('hello-iphone.json').readAsStringSync(),
            ) as Ok<ControlMessage>).value
            as HelloMessage;

    final res = await PhoneLinkClient.connect(target: target, hello: hello);
    expect(res, isA<Ok<PhoneLinkClient>>());
    final client = (res as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final serverControl = await pc.controlSocket;
    serverControl.add(
      const WelcomeMessage(
        protocol: 1,
        shared: '7575f59',
        ackSeq: 0,
        take: null,
      ).toJsonString(),
    );
    final welcome = await client.incoming.firstWhere(
      (m) => m is WelcomeMessage,
    );
    expect((welcome as WelcomeMessage).protocol, 1);

    const t0 = 512345600000000;
    serverControl.add(const SyncMessage(t0Ns: t0).toJsonString());

    await Future<void>.delayed(const Duration(milliseconds: 50));
    final synced = pc.controlMessages.whereType<SyncedMessage>().toList();
    expect(synced.length, 1);
    expect(synced.first.t0Ns, t0);
    expect(synced.first.t1Ns, lessThanOrEqualTo(synced.first.t2Ns));
    expect(pc.controlMessages.whereType<HelloMessage>().length, 1);
  });

  test(
    'bin/sim.dart streams 60 frames of clip_360p30.h264 to loopback fake PC',
    () async {
      final pc = await _FakePc.start(certDir);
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
      final stderrText = await proc.stderr.transform(utf8.decoder).join();
      final exit = await proc.exitCode;
      expect(exit, 0, reason: 'sim stderr: $stderrText');

      await pc.mediaDone.timeout(const Duration(seconds: 5));
      expect(pc.controlMessages.whereType<HelloMessage>().length, 1);

      final paramSets = pc.mediaHeaders
          .where((h) => h.kind == FrameKind.parameterSets)
          .toList();
      final videoFrames = pc.mediaHeaders
          .where((h) => h.kind == FrameKind.key || h.kind == FrameKind.delta)
          .toList();
      expect(paramSets.length, 2);
      expect(videoFrames.length, 60);
      expect(videoFrames.where((h) => h.kind == FrameKind.key).length, 2);
      expect(videoFrames.first.frameIndex, 0);
      expect(videoFrames.last.frameIndex, 59);
    },
  );
}
