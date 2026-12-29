import 'dart:io';

import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/local_network_permission.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

const _sampleFp =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

final class _FakeLocalNetworkPermission implements LocalNetworkPermission {
  _FakeLocalNetworkPermission(this._result);

  final Result<void> _result;
  int calls = 0;

  @override
  Future<Result<void>> ensureGranted() async {
    calls++;
    return _result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(
    MethodChannelLocalNetworkPermission.channelName,
  );

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'MethodChannelLocalNetworkPermission skips platform channel on non-Android',
    () async {
      var channelCalls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            channelCalls++;
            return false;
          });

      final gate = MethodChannelLocalNetworkPermission(
        channel: channel,
        isAndroid: false,
      );
      final result = await gate.ensureGranted();

      expect(result, isA<Ok<void>>());
      expect(channelCalls, 0);
    },
  );

  test(
    'MethodChannelLocalNetworkPermission returns Ok when Android grants access',
    () async {
      final methods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            methods.add(call.method);
            return true;
          });

      final gate = MethodChannelLocalNetworkPermission(
        channel: channel,
        isAndroid: true,
      );
      final result = await gate.ensureGranted();

      expect(result, isA<Ok<void>>());
      expect(methods, <String>['ensureGranted']);
    },
  );

  test('MethodChannelLocalNetworkPermission returns link.local_network_permission when Android denies access', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);

    final gate = MethodChannelLocalNetworkPermission(
      channel: channel,
      isAndroid: true,
    );
    final result = await gate.ensureGranted();

    expect(result, isA<Err<void>>());
    final err = result as Err<void>;
    expect(err.id, 'link.local_network_permission');
    expect(err.message, 'Local network permission was denied.');
    expect(
      err.fix,
      'Allow Nearby devices / Local network access for AImation Camera in Android Settings and retry.',
    );
  });

  test('LinkRepository and PairViewModel block pairing with link.local_network_permission when denied', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttp);

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    var acceptedSockets = 0;
    final sub = server.listen((socket) {
      acceptedSockets++;
      socket.destroy();
    });
    addTearDown(() async {
      await sub.cancel();
      await server.close();
    });

    final spool = await Directory.systemTemp.createTemp('lan_perm_denied_');
    addTearDown(() async {
      if (spool.existsSync()) {
        await spool.delete(recursive: true);
      }
    });

    final perm = _FakeLocalNetworkPermission(localNetworkPermissionDeniedErr);
    final repo = LinkRepository(
      spoolDir: spool,
      wsPort: server.port,
      localNetworkPermission: perm,
    );
    final camera = FakeCameraBackend();
    final store = MemoryPairingStore();
    final vm = PairViewModel(camera: camera, link: repo, store: store);
    addTearDown(() async {
      vm.dispose();
      await repo.dispose();
      await camera.dispose();
    });

    final qrUrl =
        'https://127.0.0.1:${server.port}/?key=secret123&fp=$_sampleFp&v=${pl.linkProtocol}';
    final ok = await vm.pairWithUrl(qrUrl);

    expect(ok, isFalse);
    expect(perm.calls, 1);
    expect(acceptedSockets, 0);
    expect(vm.state.isPaired, isFalse);
    expect(vm.state.errorMessage, 'Local network permission was denied.');
  });

  test('LinkRepository proceeds to open LAN socket when local network permission is granted', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttp);

    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    var acceptedSockets = 0;
    final sub = server.listen((socket) {
      acceptedSockets++;
      socket.destroy();
    });
    addTearDown(() async {
      await sub.cancel();
      await server.close();
    });

    final spool = await Directory.systemTemp.createTemp('lan_perm_granted_');
    addTearDown(() async {
      if (spool.existsSync()) {
        await spool.delete(recursive: true);
      }
    });

    final perm = _FakeLocalNetworkPermission(const Ok<void>(null));
    final repo = LinkRepository(
      spoolDir: spool,
      wsPort: server.port,
      localNetworkPermission: perm,
    );
    final camera = FakeCameraBackend();
    addTearDown(() async {
      await repo.dispose();
      await camera.dispose();
    });

    final qrUrl =
        'https://127.0.0.1:${server.port}/?key=secret123&fp=$_sampleFp&v=${pl.linkProtocol}';
    final pairing =
        (PairingRecord.parseQrUrl(qrUrl) as Ok<PairingRecord>).value;
    final scan = (await camera.scan() as Ok<CapabilityReport>).value;
    final result = await repo.connect(
      pairing,
      scan.toFilteredHello(const PhoneSendPrefs()),
    );

    expect(perm.calls, 1);
    expect(acceptedSockets, greaterThan(0));
    if (result case Err(:final id)) {
      expect(id, isNot('link.local_network_permission'));
    }
  });
}
