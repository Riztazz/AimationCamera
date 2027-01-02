import 'dart:async';
import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/fake_camera_fixtures.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' as pl;

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 15));

void main() {
  test('WelcomeMessage resuming an active depth take calls startRecording(autoLock: false) before keyFrame', () async {
    final resumeCfg = CameraConfig(
      lens: 'back-wide',
      width: 1920,
      height: 1080,
      fps: 30,
      mbps: 16,
      keyIntervalS: 1,
      depth: true,
      depthFps: 30,
    );

    // Case 1: welcome cached before LiveViewModel.start().
    {
      final camera = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 10),
      );
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      link.emit(
        LinkWelcome(
          pcName: 'PC',
          activeTake: 't-depth-cached',
          configure: resumeCfg,
        ),
      );
      await vm.start();
      await _settle();

      expect(camera.calls, <String>[
        'configure',
        'start',
        'startRecording',
        'keyFrame',
      ]);
      expect(camera.lastAutoLock, isFalse);
      expect(vm.state.isRecording, isTrue);
      expect(vm.state.depthEnabled, isTrue);
      expect(vm.state.depthFps, 30);

      final depthFrames = <EncodedFrame>[];
      final sub = camera.frames.listen((res) {
        if (res case pl.Ok(:final value)
            when value.kind == pl.FrameKind.depth.wire) {
          depthFrames.add(value);
        }
      });
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 45));
      expect(depthFrames, isNotEmpty);
      expect(
        depthFrames.first.flags & pl.FrameFlag.recorded,
        isNonZero,
        reason: 'resumed depth take runs at native recording rate',
      );
    }

    // Case 2: live welcome arriving after LiveViewModel.start().
    {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      await vm.start();
      camera.calls.clear();

      link.emit(
        LinkWelcome(
          pcName: 'PC',
          activeTake: 't-depth-live',
          configure: resumeCfg,
        ),
      );
      await _settle();
      expect(camera.calls, <String>['configure', 'startRecording', 'keyFrame']);
      expect(camera.lastAutoLock, isFalse);
    }
  });

  test('refused linked configure and failed offline configure reconcile LiveState and surface cameraError', () async {
    // Linked refused configure keeps the active back-wide state instead of stale back-tele.
    {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      await vm.start();
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1920,
            height: 1080,
            fps: 30,
            mbps: 16,
            keyIntervalS: 1,
            depth: false,
          ),
          cmdId: 1,
        ),
      );
      await _settle();
      expect(vm.state.lensId, 'back-wide');
      expect(vm.state.fps, 30);

      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-tele',
            width: 3840,
            height: 2160,
            fps: 60,
            mbps: 80,
            keyIntervalS: 1,
            depth: true,
            depthFps: 30,
          ),
          cmdId: 2,
        ),
      );
      await _settle();
      expect(
        vm.state.lensId,
        'back-wide',
        reason: 'refused configure reconciles lensId back to active stream',
      );
      expect(vm.state.width, 1920);
      expect(vm.state.height, 1080);
      expect(vm.state.fps, 30);
      expect(vm.state.depthEnabled, isFalse);
      expect(vm.state.depthFps, 0);
    }

    // Offline Err configure restores prior mode and surfaces cameraError.
    {
      final dir = Directory.systemTemp.createTempSync('aimcam_off_err_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
        takeStore: takeStore,
      );
      addTearDown(vm.dispose);

      await vm.startOffline();
      expect(vm.state.fps, 60);
      expect(vm.state.depthEnabled, isFalse);

      camera.configureError = const pl.Err<pl.SettingsMessage>(
        id: 'camera.configure',
        message: 'LiDAR session unavailable.',
        fix: 'Retry without depth.',
      );
      await vm.setOfflineDepth(true);
      await _settle();

      expect(vm.state.depthEnabled, isFalse);
      expect(vm.state.fps, 60);
      expect(vm.state.cameraError?.message, 'LiDAR session unavailable.');
    }
  });

  testWidgets(
    'disabling depth clears pending depth telemetry so subsequent RGB flushes do not restore stale Hz/dims',
    (WidgetTester tester) async {
      final camera = _ManualDepthCamera();
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
        telemetryInterval: const Duration(milliseconds: 250),
      );
      addTearDown(vm.dispose);

      await vm.start();
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1920,
            height: 1080,
            fps: 30,
            mbps: 16,
            keyIntervalS: 1,
            depth: true,
            depthFps: 30,
          ),
          cmdId: 1,
        ),
      );
      await tester.pump();
      expect(vm.state.depthEnabled, isTrue);

      // Emit depth frames before the 250 ms flush tick, then turn depth OFF.
      camera.emitDepth(frameIndex: 1);
      camera.emitDepth(frameIndex: 2);
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1920,
            height: 1080,
            fps: 60,
            mbps: 24,
            keyIntervalS: 1,
            depth: false,
          ),
          cmdId: 2,
        ),
      );
      await tester.pump();
      expect(vm.state.depthEnabled, isFalse);

      // Emit an RGB frame and a late in-flight depth frame, then fire the flush timer.
      camera.emitRgb(frameIndex: 3);
      camera.emitDepth(frameIndex: 3);
      await tester.pump(const Duration(milliseconds: 260));

      expect(vm.state.depthRateHz, 0);
      expect(vm.state.depthWidth, 0);
      expect(vm.state.depthHeight, 0);
      await vm.disconnect();
    },
  );
}

final class _ManualDepthCamera implements CameraBackend {
  final FakeCameraBackend _inner = FakeCameraBackend(
    frameInterval: const Duration(hours: 1),
  );
  final StreamController<pl.Result<EncodedFrame>> _frames =
      StreamController<pl.Result<EncodedFrame>>.broadcast();
  final _aimd = buildFakeAimdPayload();

  void emitRgb({required int frameIndex}) {
    _frames.add(
      pl.Ok<EncodedFrame>(
        EncodedFrame(
          stream: 0,
          kind: 1,
          flags: 0x3E,
          frameIndex: frameIndex,
          captureTimeNs: frameIndex * 33000000,
          exposureNs: 4000000,
          iso: 100.0,
          lensPosition: 0.5,
          fx: 1400.0,
          fy: 1400.0,
          cx: 960.0,
          cy: 540.0,
          zoom: 1.0,
          width: 1920,
          height: 1080,
          gravityX: 0.0,
          gravityY: -1.0,
          gravityZ: 0.0,
          rotationRateX: 0.0,
          rotationRateY: 0.0,
          rotationRateZ: 0.0,
          bytes: _aimd,
        ),
      ),
    );
  }

  void emitDepth({required int frameIndex}) {
    _frames.add(
      pl.Ok<EncodedFrame>(
        buildFakeDepthFrame(
          config: _inner.lastConfig,
          frameIndex: frameIndex,
          captureTimeNs: frameIndex * 33000000,
          isRecording: false,
          aimdPayload: _aimd,
        ),
      ),
    );
  }

  @override
  Stream<pl.Result<EncodedFrame>> get frames => _frames.stream;
  @override
  Future<pl.Result<CapabilityReport>> scan() => _inner.scan();
  @override
  Future<pl.Result<List<LensInfo>>> listLenses() => _inner.listLenses();
  @override
  Future<pl.Result<pl.SettingsMessage>> configure(CameraConfig config) =>
      _inner.configure(config);
  @override
  Future<pl.Result<pl.SettingsMessage>> set(CameraControls controls) =>
      _inner.set(controls);
  @override
  Future<pl.Result<void>> start() => _inner.start();
  @override
  Future<pl.Result<void>> stop() => _inner.stop();
  @override
  Future<pl.Result<void>> startRecording({required bool autoLock}) =>
      _inner.startRecording(autoLock: autoLock);
  @override
  Future<pl.Result<void>> stopRecording() => _inner.stopRecording();
  @override
  Future<pl.Result<void>> setStreamingPaused(bool paused) =>
      _inner.setStreamingPaused(paused);
  @override
  Future<pl.Result<void>> setCalibrationGyro(bool enabled) =>
      _inner.setCalibrationGyro(enabled);
  @override
  Future<pl.Result<void>> excludeFromBackup(String path) =>
      _inner.excludeFromBackup(path);
  @override
  Stream<CalibrationGyroBatch> get calibrationGyro => _inner.calibrationGyro;
  @override
  Stream<String> get logs => _inner.logs;
  @override
  Future<pl.Result<void>> startClapListener() => _inner.startClapListener();
  @override
  Future<pl.Result<void>> stopClapListener() => _inner.stopClapListener();
  @override
  Stream<ClapDetectorEvent> get clapEvents => _inner.clapEvents;
  @override
  Future<pl.Result<void>> requestKeyFrame() => _inner.requestKeyFrame();
  @override
  Future<pl.Result<int?>> aimTextureId() => _inner.aimTextureId();
  @override
  Future<pl.Result<int>> hostTimeNs() => _inner.hostTimeNs();
  @override
  Future<pl.Result<DeviceStatus>> deviceStatus() => _inner.deviceStatus();
  @override
  Future<pl.Result<int?>> expiresDays() => _inner.expiresDays();

  Future<void> dispose() async {
    await _frames.close();
    await _inner.dispose();
  }
}
