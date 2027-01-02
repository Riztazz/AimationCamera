import 'dart:async';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_control_map.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart'
    show FrameFlag, Ok, Result, SettingsMessage;

void main() {
  test('LiveViewModel tracks frames, record, cue, and link drop', () async {
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 5),
    );
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    await Future<void>.delayed(const Duration(milliseconds: 280));

    expect(
      vm.state.frameCount,
      greaterThan(0),
      reason: 'fake camera emits frames into LiveViewModel at 4 Hz flush',
    );
    expect(
      link.sentFrames,
      greaterThan(0),
      reason: 'LiveViewModel forwards frames to LinkClient',
    );

    link.emit(const LinkRecord('take-1'));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.isRecording,
      isTrue,
      reason: 'LinkRecord sets isRecording true',
    );

    link.emit(const LinkCue(CueCountdown(3)));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.activeCue,
      isA<CueCountdown>(),
      reason: 'LinkCue activates full-screen cue state',
    );

    link.emit(const LinkDisconnected('Socket closed'));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.isRecording,
      isTrue,
      reason: 'mid-take disconnect keeps recording locally until saved',
    );
    expect(
      vm.state.canStopAndSaveLocally,
      isTrue,
      reason: 'mid-take disconnect exposes Stop & Save Locally',
    );
    expect(
      vm.state.disconnectedReason,
      'Socket closed',
      reason: 'disconnect reason is preserved',
    );

    await vm.stopAndSaveLocally();
    expect(
      vm.state.isRecording,
      isFalse,
      reason: 'Stop & Save Locally clears isRecording cleanly',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets(
    'a cue clears back to CueNone when its duration ends and on dispose',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = LiveViewModel(camera: camera, link: link, store: store);

      await vm.start();

      link.emit(const LinkCue(CueCountdown(3, durationMs: 250)));
      await tester.pump();
      expect(vm.state.activeCue, isA<CueCountdown>());

      await tester.pump(const Duration(milliseconds: 249));
      expect(
        vm.state.activeCue,
        isA<CueCountdown>(),
        reason: 'cue stays active until durationMs elapses',
      );

      await tester.pump(const Duration(milliseconds: 1));
      expect(
        vm.state.activeCue,
        isA<CueNone>(),
        reason: 'cue clears back to CueNone once durationMs elapses',
      );

      link.emit(const LinkCue(CueStart(durationMs: 300)));
      await tester.pump();
      expect(vm.state.activeCue, isA<CueStart>());

      vm.dispose();
      await tester.pump(const Duration(milliseconds: 400));

      await camera.dispose();
      await link.dispose();
    },
  );

  test('a cue clears back to CueNone on disconnect and on start', () async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    link.emit(const LinkCue(CueCountdown(3)));
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.activeCue, isA<CueCountdown>());

    await vm.disconnect();
    expect(
      vm.state.activeCue,
      isA<CueNone>(),
      reason: 'disconnect clears any active cue',
    );

    await link.connect(_pairing, const <String, Object?>{});
    await vm.start();
    link.emit(const LinkCue(CueStart()));
    await Future<void>.delayed(Duration.zero);
    expect(vm.state.activeCue, isA<CueStart>());

    await vm.start();
    expect(
      vm.state.activeCue,
      isA<CueNone>(),
      reason: 'starting a new Live session clears any prior cue',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets('a Welcome with no active take cancels the recording timer', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    link.emit(const LinkRecord('take-1'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(vm.state.isRecording, isTrue);
    expect(vm.state.recordingSeconds, 2);

    link.emit(const LinkWelcome(pcName: 'PC'));
    await tester.pump();
    expect(vm.state.isRecording, isFalse);

    var notifications = 0;
    vm.addListener(() => notifications++);
    await tester.pump(const Duration(seconds: 3));
    expect(
      notifications,
      0,
      reason: 'Welcome with no active take cancels _recTimer',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test('start resets frameCount, droppedFrames, waitingSeconds, wifiState, and lastFrameIndex', () async {
    final camera = _ManualFrameCamera();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    camera.emitFrame(_frame(10));
    camera.emitFrame(_frame(15));
    link.emit(
      const LinkStatus(
        batteryPercent: 80,
        charging: false,
        thermalState: 'nominal',
        freeStorageMb: 4000,
        spoolSeconds: 2.5,
        isReconnecting: false,
      ),
    );
    link.emit(const LinkDisconnected('Link dropped'));
    await Future<void>.delayed(Duration.zero);

    expect(vm.state.frameCount, 2);
    expect(vm.state.droppedFrames, 4);
    expect(vm.state.waitingSeconds, 2.5);
    expect(vm.state.wifiState, 'lost');

    await link.connect(_pairing, const <String, Object?>{});
    await vm.start();
    expect(vm.state.frameCount, 0, reason: 'new session resets frameCount');
    expect(
      vm.state.droppedFrames,
      0,
      reason: 'new session resets droppedFrames',
    );
    expect(
      vm.state.waitingSeconds,
      0.0,
      reason: 'new session resets waitingSeconds',
    );
    expect(vm.state.wifiState, 'good', reason: 'new session resets wifiState');

    camera.emitFrame(_frame(100));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.droppedFrames,
      0,
      reason: 'new session resets _lastFrameIndex so first frame is not a gap',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test(
    'sendCameraMatrix off clears fx, fy, cx, cy and FrameFlag.intrinsicsValid',
    () async {
      final camera = _ManualFrameCamera();
      final link = FakeLinkClient();
      final store = MemoryPairingStore(
        prefs: const PhoneSendPrefs(sendCameraMatrix: false),
      );
      final vm = LiveViewModel(camera: camera, link: link, store: store);

      await vm.start();
      camera.emitFrame(_frame(0));
      await Future<void>.delayed(Duration.zero);

      final sent = link.lastFrame;
      expect(sent, isNotNull, reason: 'frame was forwarded to link');
      final header = mapFrameHeader(sent!);
      expect(
        header.flags & FrameFlag.intrinsicsValid,
        0,
        reason: 'intrinsicsValid flag bit 0x10 is cleared when matrix is off',
      );
      expect(
        header.flags & FrameFlag.imuValid,
        FrameFlag.imuValid,
        reason: 'imuValid flag bit 0x20 stays set when IMU is on',
      );
      expect(header.fx, 0.0, reason: 'fx is zeroed when matrix is off');
      expect(header.fy, 0.0, reason: 'fy is zeroed when matrix is off');
      expect(header.cx, 0.0, reason: 'cx is zeroed when matrix is off');
      expect(header.cy, 0.0, reason: 'cy is zeroed when matrix is off');
      expect(header.gravity, (
        0.01,
        -0.99,
        0.05,
      ), reason: 'gravity stays intact when IMU is on');

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test(
    'sendImu off clears gravity, rotationRate and FrameFlag.imuValid',
    () async {
      final camera = _ManualFrameCamera();
      final link = FakeLinkClient();
      final store = MemoryPairingStore(
        prefs: const PhoneSendPrefs(sendImu: false),
      );
      final vm = LiveViewModel(camera: camera, link: link, store: store);

      await vm.start();
      camera.emitFrame(_frame(0));
      await Future<void>.delayed(Duration.zero);

      final sent = link.lastFrame;
      expect(sent, isNotNull, reason: 'frame was forwarded to link');
      final header = mapFrameHeader(sent!);
      expect(
        header.flags & FrameFlag.imuValid,
        0,
        reason: 'imuValid flag bit 0x20 is cleared when IMU is off',
      );
      expect(
        header.flags & FrameFlag.intrinsicsValid,
        FrameFlag.intrinsicsValid,
        reason: 'intrinsicsValid flag bit 0x10 stays set when matrix is on',
      );
      expect(header.gravity, (
        0.0,
        0.0,
        0.0,
      ), reason: 'gravity is zeroed when IMU is off');
      expect(header.rotationRateRadPerS, (
        0.0,
        0.0,
        0.0,
      ), reason: 'rotationRate is zeroed when IMU is off');
      expect(header.fx, 2800.0, reason: 'fx stays intact when matrix is on');

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  test('allowTorch off strips torch true from camera.set and sends a torch refusal', () async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final store = MemoryPairingStore(
      prefs: const PhoneSendPrefs(allowTorch: false),
    );
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    link.emit(
      LinkSet(
        CameraControls(shutterMode: 'cap', shutterCapS: 0.004, torch: true),
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(
      camera.lastControls?.torch,
      isNull,
      reason:
          'torch true is never forwarded to the camera while allowTorch is off',
    );
    expect(
      camera.lastControls?.shutterCapS,
      0.004,
      reason: 'other controls in the same set command are still forwarded',
    );
    expect(link.sentSettings, hasLength(1));
    final refused = link.sentSettings.single.refused;
    expect(
      refused.any((r) => r.field == 'torch' && r.asked == true),
      isTrue,
      reason: 'settings reply includes a torch refusal when allowTorch is off',
    );

    // Turning torch off stays allowed even when allowTorch is off.
    link.emit(LinkSet(CameraControls(torch: false)));
    await Future<void>.delayed(Duration.zero);
    expect(
      camera.lastControls?.torch,
      isFalse,
      reason: 'torch false is still forwarded when allowTorch is off',
    );
    expect(
      link.sentSettings.last.refused,
      isEmpty,
      reason: 'torch false is not refused',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });
}

final class _ManualFrameCamera implements CameraBackend {
  final FakeCameraBackend _inner = FakeCameraBackend(
    frameInterval: const Duration(hours: 1),
  );
  final StreamController<Result<EncodedFrame>> _frames =
      StreamController<Result<EncodedFrame>>.broadcast();

  void emitFrame(EncodedFrame frame) => _frames.add(Ok<EncodedFrame>(frame));

  @override
  Stream<Result<EncodedFrame>> get frames => _frames.stream;

  @override
  Future<Result<CapabilityReport>> scan() => _inner.scan();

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

  Future<void> dispose() async {
    await _frames.close();
    await _inner.dispose();
  }
}

final _pairing = PairingRecord(
  address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=1',
  pcName: 'PC',
  host: '192.168.1.20',
  key: 'k',
  fingerprint: 'a' * 64,
);

EncodedFrame _frame(int index) => EncodedFrame(
  stream: 0,
  kind: 2,
  flags: 0x36,
  frameIndex: index,
  captureTimeNs: index * 16666667,
  exposureNs: 4000000,
  iso: 320,
  lensPosition: 0.5,
  fx: 2800,
  fy: 2800,
  cx: 1920,
  cy: 1080,
  zoom: 1.0,
  width: 3840,
  height: 2160,
  gravityX: 0.01,
  gravityY: -0.99,
  gravityZ: 0.05,
  rotationRateX: 0.001,
  rotationRateY: 0.02,
  rotationRateZ: -0.002,
  bytes: Uint8List.fromList(const <int>[0, 0, 0, 1, 0x41]),
);
