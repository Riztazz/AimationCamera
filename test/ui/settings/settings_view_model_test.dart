import 'dart:async';
import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/capture_controller.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' show Result, SettingsMessage;

void main() {
  test(
    'SettingsViewModel removes disabled capability from the next hello',
    () async {
      final camera = FakeCameraBackend();
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = SettingsViewModel(camera: camera, link: link, store: store);

      await vm.init();
      expect(
        vm.state.hasDepth,
        isTrue,
        reason: 'back-wide advertises LiDAR depth capability',
      );
      expect(
        vm.state.notUsedYetLabels,
        containsAll(<String>['HEVC encoder', 'Second camera at once']),
        reason: 'notUsedYet labels match fake iPhone scan',
      );
      expect(
        vm.state.notUsedYetLabels,
        isNot(contains('LiDAR depth')),
        reason: 'supported LiDAR depth is removed from notUsedYet',
      );

      final pairing = PairingRecord(
        address: 'https://192.168.1.20:47613/?key=k&fp=${'0' * 64}&v=1',
        pcName: 'DESKTOP',
        host: '192.168.1.20',
        key: 'k',
        fingerprint: '0' * 64,
      );
      await link.connect(pairing, const <String, Object?>{});

      await vm.setSendCameraMatrix(false);
      await vm.setSendImu(false);

      final lenses = link.lastHello!['lenses']! as List<Object?>;
      final firstLens = lenses.first! as Map<String, Object?>;
      expect(
        firstLens['intrinsics'],
        'none',
        reason: 'turning off Camera matrix removes intrinsics from hello',
      );
      final imu = link.lastHello!['imu']! as Map<String, Object?>;
      expect(
        imu['gravity'],
        isFalse,
        reason: 'turning off Gravity and gyroscope disables gravity in hello',
      );
      expect(
        imu['gyro_hz'],
        0,
        reason: 'turning off Gravity and gyroscope sets gyro_hz to 0',
      );

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test('turning Allow torch OFF turns off active hardware torch and pushes unsolicited settings(replyTo: null)', () async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = SettingsViewModel(camera: camera, link: link, store: store);
    await vm.init();

    // Turn hardware torch on first and connect link.
    await camera.set(CameraControls(torch: true));
    expect(camera.torchOn, isTrue);
    final pairing = PairingRecord(
      address: 'https://192.168.1.20:47613/?key=k&fp=${'0' * 64}&v=2',
      pcName: 'DESKTOP',
      host: '192.168.1.20',
      key: 'k',
      fingerprint: '0' * 64,
    );
    await link.connect(pairing, const <String, Object?>{});

    await vm.setAllowTorch(false);

    expect(
      camera.lastControls?.torch,
      isFalse,
      reason: 'disabling Allow torch sends torch=false to camera hardware',
    );
    expect(
      camera.torchOn,
      isFalse,
      reason: 'active hardware torch turns off immediately',
    );
    expect(
      link.sentSettings,
      hasLength(1),
      reason: 'unsolicited settings message pushed to linked PC',
    );
    expect(
      link.sentSettings.single.replyTo,
      isNull,
      reason: 'pushed settings has replyTo: null (unsolicited)',
    );
    expect(link.sentSettings.single.torch, isFalse);

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test('SettingsViewModel reuses cached CaptureController scan and routes setAllowTorch(false) through CaptureController queue', () async {
    final dir = Directory.systemTemp.createTempSync('aimcam_settings_cap_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final takeStore = TakeStoreRepository.open(takesDir: dir);
    addTearDown(takeStore.close);
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    addTearDown(camera.dispose);
    final link = FakeLinkClient();
    addTearDown(link.dispose);
    final store = MemoryPairingStore();
    final capture = CaptureController(
      camera: camera,
      link: link,
      takeStore: takeStore,
    );
    addTearDown(capture.dispose);

    // Pre-scan before capture starts, matching LiveView.start().
    await capture.scanCapabilities();
    expect(camera.scanCalls, 1);

    final vm = SettingsViewModel(
      camera: camera,
      link: link,
      store: store,
      capture: capture,
    );
    addTearDown(vm.dispose);

    // Opening Settings reuses CaptureController.lastReport without re-probing.
    await vm.init();
    expect(
      camera.scanCalls,
      1,
      reason: 'opening Settings while capture exists does not re-call scan()',
    );

    await capture.setControls(CameraControls(torch: true));
    expect(capture.lastSettings?.torch, isTrue);
    final pairing = PairingRecord(
      address: 'https://192.168.1.20:47613/?key=k&fp=${'0' * 64}&v=2',
      pcName: 'DESKTOP',
      host: '192.168.1.20',
      key: 'k',
      fingerprint: '0' * 64,
    );
    await link.connect(pairing, const <String, Object?>{});

    // Gate an in-flight configure on CaptureController to prove serialization.
    final gate = Completer<void>();
    camera.configureGate = gate;
    final cfgFuture = capture.enqueue(
      () => capture.configure(
        CameraConfig(
          lens: 'back-wide',
          width: 1920,
          height: 1080,
          fps: 60,
          mbps: 24,
          keyIntervalS: 1,
        ),
      ),
    );
    camera.calls.clear();
    final torchFuture = vm.setAllowTorch(false);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      camera.torchOn,
      isTrue,
      reason:
          'setAllowTorch(false) waits behind in-flight CaptureController work',
    );

    gate.complete();
    await Future.wait<void>(<Future<void>>[cfgFuture, torchFuture]);
    expect(camera.torchOn, isFalse);
    expect(
      capture.lastSettings?.torch,
      isFalse,
      reason:
          'CaptureController.lastSettings stays in sync after torch opt-out',
    );
    expect(link.sentSettings, hasLength(1));
    expect(link.sentSettings.single.replyTo, isNull);
    expect(link.sentSettings.single.torch, isFalse);
  });

  test(
    'SettingsViewModel does not notify listeners when disposed during init',
    () async {
      final gate = Completer<void>();
      final camera = _GatedScanCamera(gate);
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = SettingsViewModel(camera: camera, link: link, store: store);

      final initFuture = vm.init();
      vm.dispose();
      gate.complete();
      await initFuture;

      await camera.dispose();
      await link.dispose();
    },
  );
}

final class _GatedScanCamera implements CameraBackend {
  _GatedScanCamera(this._gate);

  final Completer<void> _gate;
  final FakeCameraBackend _inner = FakeCameraBackend();

  @override
  Future<Result<CapabilityReport>> scan() async {
    await _gate.future;
    return _inner.scan();
  }

  @override
  Future<Result<List<LensInfo>>> listLenses() => _inner.listLenses();

  @override
  Future<Result<SettingsMessage>> configure(CameraConfig config) =>
      _inner.configure(config);

  @override
  Future<Result<SettingsMessage>> set(CameraControls controls) =>
      _inner.set(controls);

  @override
  Future<Result<void>> start() => _inner.start();

  @override
  Future<Result<void>> stop() => _inner.stop();

  @override
  Future<Result<void>> startRecording({required bool autoLock}) =>
      _inner.startRecording(autoLock: autoLock);

  @override
  Future<Result<void>> stopRecording() => _inner.stopRecording();

  @override
  Future<Result<void>> setStreamingPaused(bool paused) =>
      _inner.setStreamingPaused(paused);

  @override
  Future<Result<void>> setCalibrationGyro(bool enabled) =>
      _inner.setCalibrationGyro(enabled);

  @override
  Future<Result<void>> excludeFromBackup(String path) =>
      _inner.excludeFromBackup(path);

  @override
  Stream<Result<EncodedFrame>> get frames => _inner.frames;

  @override
  Stream<CalibrationGyroBatch> get calibrationGyro => _inner.calibrationGyro;

  @override
  Stream<String> get logs => _inner.logs;

  @override
  Future<Result<void>> startClapListener() => _inner.startClapListener();

  @override
  Future<Result<void>> stopClapListener() => _inner.stopClapListener();

  @override
  Stream<ClapDetectorEvent> get clapEvents => _inner.clapEvents;

  @override
  Future<Result<void>> requestKeyFrame() => _inner.requestKeyFrame();

  @override
  Future<Result<int?>> aimTextureId() => _inner.aimTextureId();

  @override
  Future<Result<int>> hostTimeNs() => _inner.hostTimeNs();

  @override
  Future<Result<DeviceStatus>> deviceStatus() => _inner.deviceStatus();

  @override
  Future<Result<int?>> expiresDays() => _inner.expiresDays();

  Future<void> dispose() => _inner.dispose();
}
