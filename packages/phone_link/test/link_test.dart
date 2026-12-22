import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'fake_pc_support.dart';
import 'golden_support.dart';

final class _SequenceClock implements Clock {
  final List<int> _values;
  int _index = 0;

  _SequenceClock(this._values);

  @override
  int nowNs() =>
      _values[_index < _values.length ? _index++ : _values.length - 1];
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
    final ok = parseLinkAddress('https://127.0.0.1:47613/?key=abc&fp=$fp&v=3');
    expect(ok, isA<Ok<LinkTarget>>());
    final target = (ok as Ok<LinkTarget>).value;
    expect(
      target.controlUri.toString(),
      'wss://127.0.0.1:47614/control?key=abc',
    );
    expect(target.mediaUri.toString(), 'wss://127.0.0.1:47614/media?key=abc');
    expect(
      target.controlUriFor('0123456789abcdef0123456789abcdef').toString(),
      'wss://127.0.0.1:47614/control?key=abc&session=0123456789abcdef0123456789abcdef',
    );
    expect(
      target.mediaUriFor('0123456789abcdef0123456789abcdef').toString(),
      'wss://127.0.0.1:47614/media?key=abc&session=0123456789abcdef0123456789abcdef',
    );

    expect(
      (parseLinkAddress(
        'http://127.0.0.1:47613/?key=abc&fp=$fp&v=3',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
    expect(
      (parseLinkAddress(
        'https://127.0.0.1:47613/?fp=$fp&v=3',
      ) as Err<LinkTarget>).id,
      'link.url',
    );
    expect(
      (parseLinkAddress(
        'https://127.0.0.1:47613/?key=abc&fp=short&v=3',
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
    final pc = await FakePc.start(certDir);
    addTearDown(pc.close);

    final target = LinkTarget(
      host: '127.0.0.1',
      key: pc.key,
      fingerprintHex: '0' * 64,
      version: linkProtocol,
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
    final pc = await FakePc.start(certDir);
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

  test(
    'close returns only after the PC read every media frame queued before it',
    () async {
      final pc = await FakePc.start(certDir);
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
      final storeDir = Directory.systemTemp.createTempSync('phone_link_cl_');
      addTearDown(() {
        if (storeDir.existsSync()) storeDir.deleteSync(recursive: true);
      });
      final client = (await PhoneLinkClient.connect(
        target: target,
        hello: hello,
        storeDir: storeDir,
      ) as Ok<PhoneLinkClient>).value;

      const frames = 300;
      final payload = Uint8List(64 * 1024);
      for (var i = 0; i < frames; i++) {
        final header = FrameHeader(
          version: linkProtocol,
          kind: FrameKind.delta,
          flags: FrameFlag.recorded,
          seq: i + 1,
          frameIndex: i,
          captureTimeNs: i,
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
          payloadBytes: payload.length,
        );
        expect(client.sendMediaFrame(header, payload), isA<Ok<void>>());
      }
      await client.close();

      expect(
        pc.mediaHeaders.length,
        frames,
        reason: 'close returns only after the PC read every queued frame',
      );
      expect(pc.mediaHeaders.last.seq, frames);
      expect(client.isClosed, isTrue);
    },
  );
}
