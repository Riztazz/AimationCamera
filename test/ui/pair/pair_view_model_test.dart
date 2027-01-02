import 'dart:async';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' show Result, SettingsMessage;

const _validQr =
    'https://192.168.1.20:47613/?key=secret123'
    '&fp=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef&v=1';

void main() {
  test('PairViewModel pairs with a valid QR URL and saves it', () async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = PairViewModel(camera: camera, link: link, store: store);

    final ok = await vm.pairWithUrl(_validQr);

    expect(ok, isTrue, reason: 'valid QR URL pairs successfully');
    expect(vm.state.isPaired, isTrue, reason: 'state marks paired');
    expect(
      vm.state.savedPairing?.host,
      '192.168.1.20',
      reason: 'saved pairing records host IP',
    );
    expect(
      link.lastHello?['shared'],
      sharedPin,
      reason: 'hello sends the SHARED_PIN define',
    );
    await camera.dispose();
    await link.dispose();
    vm.dispose();
  });

  test('PairViewModel refuses an invalid URL with a plain error', () async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = PairViewModel(camera: camera, link: link, store: store);

    final ok = await vm.pairWithUrl('http://not-https');

    expect(ok, isFalse, reason: 'non-https URL is refused');
    expect(
      vm.state.errorMessage,
      isNotNull,
      reason: 'refusal populates errorMessage',
    );
    expect(vm.state.isPaired, isFalse, reason: 'remains unpaired on refusal');
    await camera.dispose();
    await link.dispose();
    vm.dispose();
  });

  test(
    'PairViewModel does not notify listeners when disposed during init',
    () async {
      final gate = Completer<void>();
      final camera = _GatedScanCamera(gate);
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = PairViewModel(camera: camera, link: link, store: store);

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
