import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

final class _SequenceClock implements Clock {
  final List<int> _values;
  int _index = 0;

  _SequenceClock(this._values);

  @override
  int nowNs() =>
      _values[_index < _values.length ? _index++ : _values.length - 1];
}

final class _FakePc {
  final HttpServer server;
  final String fingerprintHex;
  final String key;
  final List<ControlMessage> controlMessages = <ControlMessage>[];
  final List<FrameHeader> mediaHeaders = <FrameHeader>[];
  final Completer<WebSocket> _controlReady = Completer<WebSocket>();
  final Completer<void> _mediaDone = Completer<void>();
  WebSocket? _mediaSocket;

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
    return _FakePc._(server, fp, key);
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

void main() {
  late Directory certDir;

  setUpAll(() {
    certDir = Directory.systemTemp.createTempSync('phone_link_tls_');
  });

  tearDownAll(() {
    if (certDir.existsSync()) certDir.deleteSync(recursive: true);
  });

  test('parseLinkAddress parses valid QR URL and refuses invalid URLs with link.url', () {
    final fp = 'a' * 64;
    final ok = parseLinkAddress('https://127.0.0.1:47613/?key=abc&fp=$fp&v=1');
    expect(ok, isA<Ok<LinkTarget>>());
    final target = (ok as Ok<LinkTarget>).value;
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

    final target = LinkTarget(
      host: '127.0.0.1',
      key: pc.key,
      fingerprintHex: '0' * 64,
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

  test('PhoneLinkClient stamps exact injected Clock t1/t2 on synced and surfaces parse errors', () async {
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
    final fakeClock = _SequenceClock(<int>[100, 200]);

    final res = await PhoneLinkClient.connect(
      target: target,
      hello: hello,
      clock: fakeClock,
    );
    expect(res, isA<Ok<PhoneLinkClient>>());
    final client = (res as Ok<PhoneLinkClient>).value;
    addTearDown(client.close);

    final surfacedErrors = <Err<Object?>>[];
    final errSub = client.errors.listen(surfacedErrors.add);
    addTearDown(errSub.cancel);

    final serverControl = await pc.controlSocket;
    const t0 = 512345600000000;
    serverControl.add(const SyncMessage(t0Ns: t0).toJsonString());
    serverControl.add('{bad json');

    await Future<void>.delayed(const Duration(milliseconds: 80));
    final synced = pc.controlMessages.whereType<SyncedMessage>().toList();
    expect(synced.length, 1);
    expect(synced.first.t0Ns, t0);
    expect(synced.first.t1Ns, 100);
    expect(synced.first.t2Ns, 200);

    expect(surfacedErrors.any((e) => e.id == 'phone.message.json'), isTrue);
    expect(
      pc.controlMessages.whereType<ErrorMessage>().any(
        (e) => e.id == 'phone.message.json',
      ),
      isTrue,
    );
  });

  test('bin/sim.dart streams 60 frames with SPS 640x360, matching paramSet timestamps, and printed pin', () async {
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
