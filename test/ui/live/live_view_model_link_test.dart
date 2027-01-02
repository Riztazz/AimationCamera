import 'dart:async';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

const _validQr =
    'https://192.168.1.20:47613/?key=secret123'
    '&fp=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef&v=1';

final _config = CameraConfig(
  lens: 'back-wide',
  width: 3840,
  height: 2160,
  fps: 60,
  mbps: 80,
  keyIntervalS: 1,
);

final _smallConfig = CameraConfig(
  lens: 'back-wide',
  width: 1920,
  height: 1080,
  fps: 30,
  mbps: 40,
  keyIntervalS: 1,
);

final _encoderFailure = PlatformException(
  code: 'camera.encoder.encode',
  message: 'VideoToolbox refused frame 12 with status -12902.',
  details: cameraFrameErrorFix,
);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  late FakeCameraBackend camera;
  late FakeLinkClient link;
  late MemoryPairingStore store;
  late LiveViewModel vm;

  setUp(() async {
    camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    link = FakeLinkClient();
    store = MemoryPairingStore();
    vm = LiveViewModel(camera: camera, link: link, store: store);
    await vm.start();
  });

  tearDown(() async {
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test('a configure from AImation sends the camera settings back', () async {
    link.emit(LinkConfigure(_config));
    await _settle();
    expect(link.sentSettings, hasLength(1), reason: 'one settings reply');
    expect(link.sentSettings.single.widthPx, 3840);
  });

  test('a set from AImation sends the camera settings back', () async {
    link.emit(LinkSet(CameraControls(shutterMode: 'auto')));
    await _settle();
    expect(link.sentSettings, hasLength(1), reason: 'set answers settings');
  });

  test('a frame stream error stops the camera and tells the PC', () async {
    expect(camera.isRunning, isTrue, reason: 'camera runs before failure');
    camera.failFrames(_encoderFailure);
    await _settle();
    expect(camera.isRunning, isFalse, reason: 'frame error stops the camera');
    expect(vm.state.cameraError, (
      title: 'Camera stopped',
      message: 'VideoToolbox refused frame 12 with status -12902.',
      fix: cameraFrameErrorFix,
    ), reason: 'the Live screen shows the failure and its fix');
    expect(link.sentErrors, hasLength(1), reason: 'one error to the PC');
    expect(link.sentErrors.single.id, 'camera.encoder.encode');
    expect(link.sentErrors.single.fix, cameraFrameErrorFix);
  });

  test(
    'a refused first configure shows its error and still starts capture',
    () async {
      final localCamera = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 5),
      );
      localCamera.configureError = const pl.Err<pl.SettingsMessage>(
        id: 'camera.encoder.create',
        message: 'VideoToolbox refused 3840x2160 at 60 fps.',
        fix: cameraFrameErrorFix,
      );
      final localLink = FakeLinkClient();
      final localStore = MemoryPairingStore();
      final pairVm = PairViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      expect(await pairVm.pairWithUrl(_validQr), isTrue);
      localLink.emit(LinkConfigure(_config));

      final localVm = LiveViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      await localVm.start();
      await Future<void>.delayed(const Duration(milliseconds: 280));

      expect(localVm.state.cameraError, (
        title: 'Mode refused',
        message: 'VideoToolbox refused 3840x2160 at 60 fps.',
        fix: cameraFrameErrorFix,
      ), reason: 'Live shows the refused configure error and fix');
      expect(
        localLink.sentErrors,
        hasLength(1),
        reason: 'PC also receives the refused configure error',
      );
      expect(localLink.sentErrors.single.id, 'camera.encoder.create');
      expect(
        localCamera.isRunning,
        isTrue,
        reason: 'capture still runs in the camera existing mode',
      );
      expect(localVm.state.frameCount, greaterThan(0));

      pairVm.dispose();
      localVm.dispose();
      await localCamera.dispose();
      await localLink.dispose();
    },
  );

  test(
    'a configure that finishes after disconnect starts no capture',
    () async {
      final localCamera = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 5),
      );
      final gate = Completer<void>();
      localCamera.configureGate = gate;
      final localLink = FakeLinkClient();
      final localStore = MemoryPairingStore();
      final pairVm = PairViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      expect(await pairVm.pairWithUrl(_validQr), isTrue);
      localLink.emit(LinkConfigure(_config));

      final localVm = LiveViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      final startFuture = localVm.start();
      await _settle();
      expect(localCamera.configureCalls, 1);

      await localVm.disconnect();
      gate.complete();
      await startFuture;
      await _settle();

      expect(
        localCamera.isRunning,
        isFalse,
        reason: 'disconnect cancels a pending configure before capture starts',
      );
      expect(localLink.sentSettings, isEmpty);
      expect(localVm.state.frameCount, 0);

      pairVm.dispose();
      localVm.dispose();
      await localCamera.dispose();
      await localLink.dispose();
    },
  );

  testWidgets('LiveView titles a refused configure Mode refused', (
    tester,
  ) async {
    final localCamera = FakeCameraBackend(
      frameInterval: const Duration(hours: 1),
    );
    localCamera.configureError = const pl.Err<pl.SettingsMessage>(
      id: 'camera.encoder.create',
      message: 'VideoToolbox refused 3840x2160 at 60 fps.',
      fix: cameraFrameErrorFix,
    );
    final localLink = FakeLinkClient();
    final localVm = LiveViewModel(
      camera: localCamera,
      link: localLink,
      store: MemoryPairingStore(),
    );
    await tester.runAsync(() async {
      await localVm.start();
      localLink.emit(LinkConfigure(_config));
      await _settle();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LiveView(
          viewModel: localVm,
          onOpenSettings: () {},
          onDisconnected: () {},
        ),
      ),
    );
    expect(find.text('Mode refused'), findsOneWidget);
    expect(find.text('Camera stopped'), findsNothing);
    expect(
      find.text('VideoToolbox refused 3840x2160 at 60 fps.'),
      findsOneWidget,
    );

    localVm.dispose();
    await localCamera.dispose();
    await localLink.dispose();
  });

  test('disconnect then reconnect configures the camera only once', () async {
    final localCamera = FakeCameraBackend(
      frameInterval: const Duration(hours: 1),
    );
    final localLink = FakeLinkClient();
    final localStore = MemoryPairingStore();
    final pairVm = PairViewModel(
      camera: localCamera,
      link: localLink,
      store: localStore,
    );
    final localVm = LiveViewModel(
      camera: localCamera,
      link: localLink,
      store: localStore,
    );

    expect(await pairVm.pairWithUrl(_validQr), isTrue);
    await localVm.start();
    localLink.emit(LinkConfigure(_config));
    await _settle();
    expect(localCamera.configureCalls, 1);
    expect(localLink.sentSettings, hasLength(1));

    await localVm.disconnect();
    expect(await pairVm.pairWithUrl(_validQr), isTrue);
    localLink.emit(LinkConfigure(_smallConfig));
    await localVm.start();
    await _settle();

    expect(
      localCamera.configureCalls,
      2,
      reason: 'reconnect applies the new configure once, not twice',
    );
    expect(localLink.sentSettings, hasLength(2));
    expect(
      localCamera.isRunning,
      isTrue,
      reason: 'camera runs again after reconnect',
    );

    pairVm.dispose();
    localVm.dispose();
    await localCamera.dispose();
    await localLink.dispose();
  });

  test(
    'a configure after a frame error clears the banner and restarts frames',
    () async {
      final fastCamera = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 5),
      );
      final localLink = FakeLinkClient();
      final localVm = LiveViewModel(
        camera: fastCamera,
        link: localLink,
        store: MemoryPairingStore(),
      );
      await localVm.start();
      fastCamera.failFrames(_encoderFailure);
      await _settle();
      expect(fastCamera.isRunning, isFalse);
      expect(localVm.state.cameraError, isNotNull);

      final countBefore = localVm.state.frameCount;
      localLink.emit(LinkConfigure(_config));
      await Future<void>.delayed(const Duration(milliseconds: 280));

      expect(
        localVm.state.cameraError,
        isNull,
        reason: 'configure clears the stopped-camera banner',
      );
      expect(
        fastCamera.isRunning,
        isTrue,
        reason: 'configure restarts the camera',
      );
      expect(
        localVm.state.frameCount,
        greaterThan(countBefore),
        reason: 'frames resume after configure',
      );
      expect(localLink.sentSettings, hasLength(1));

      localVm.dispose();
      await fastCamera.dispose();
      await localLink.dispose();
    },
  );

  test(
    'welcome and configure emitted before Live starts are both applied',
    () async {
      final localCamera = FakeCameraBackend(
        frameInterval: const Duration(hours: 1),
      );
      final localLink = FakeLinkClient();
      final localStore = MemoryPairingStore();
      final pairVm = PairViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      final paired = await pairVm.pairWithUrl(_validQr);
      expect(paired, isTrue);

      localLink.emit(
        const LinkWelcome(pcName: 'STUDIO-PC', activeTake: 'take-9'),
      );
      localLink.emit(LinkConfigure(_smallConfig));

      final localVm = LiveViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      await localVm.start();
      await _settle();

      expect(localVm.state.pcName, 'STUDIO-PC');
      expect(
        localVm.state.isRecording,
        isTrue,
        reason: 'welcome activeTake starts recording state',
      );
      expect(localVm.state.width, 1920);
      expect(localVm.state.height, 1080);
      expect(localVm.state.fps, 30);
      expect(
        localLink.sentSettings,
        hasLength(1),
        reason: 'replayed configure sends settings back',
      );

      pairVm.dispose();
      localVm.dispose();
      await localCamera.dispose();
      await localLink.dispose();
    },
  );

  test(
    'a link error and disconnect stop the camera and keep the error',
    () async {
      expect(camera.isRunning, isTrue);
      link.emit(
        const LinkError(
          id: 'camera.app.busy',
          message: 'Another phone is linked.',
          fix: 'Close the other phone.',
        ),
      );
      link.emit(const LinkDisconnected('Link closed by AImation.'));
      await _settle();

      expect(camera.isRunning, isFalse, reason: 'disconnect stops the camera');
      expect(vm.state.linkError, (
        message: 'Another phone is linked.',
        fix: 'Close the other phone.',
      ));
      expect(vm.state.disconnectedReason, 'Link closed by AImation.');
    },
  );

  test(
    'a link error and disconnect before Live starts keep the camera stopped',
    () async {
      final localCamera = FakeCameraBackend(
        frameInterval: const Duration(hours: 1),
      );
      final localLink = FakeLinkClient();
      final localStore = MemoryPairingStore();
      final pairVm = PairViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      expect(await pairVm.pairWithUrl(_validQr), isTrue);

      localLink.emit(
        const LinkError(
          id: 'camera.app.page-holds',
          message: 'The web page holds the camera.',
          fix: 'Close the phone web page.',
        ),
      );
      localLink.emit(const LinkDisconnected('Link closed by AImation.'));

      final localVm = LiveViewModel(
        camera: localCamera,
        link: localLink,
        store: localStore,
      );
      await localVm.start();
      await _settle();

      expect(localCamera.isRunning, isFalse);
      expect(localVm.state.linkError, (
        message: 'The web page holds the camera.',
        fix: 'Close the phone web page.',
      ));
      expect(localVm.state.disconnectedReason, 'Link closed by AImation.');

      pairVm.dispose();
      localVm.dispose();
      await localCamera.dispose();
      await localLink.dispose();
    },
  );

  testWidgets('the Live screen shows a camera failure with its fix', (
    tester,
  ) async {
    await tester.runAsync(() async {
      camera.failFrames(_encoderFailure);
      await _settle();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LiveView(
          viewModel: vm,
          onOpenSettings: () {},
          onDisconnected: () {},
        ),
      ),
    );
    expect(find.text('Camera stopped'), findsOneWidget);
    expect(
      find.text('VideoToolbox refused frame 12 with status -12902.'),
      findsOneWidget,
      reason: 'the message is on screen',
    );
    expect(
      find.text(cameraFrameErrorFix),
      findsOneWidget,
      reason: 'the fix is on screen',
    );
  });

  testWidgets(
    'LiveStatusBox shows battery, charging, thermal, and spool from the link',
    (tester) async {
      link.emit(
        const LinkStatus(
          batteryPercent: 64,
          charging: true,
          thermalState: 'serious',
          freeStorageMb: 9000,
          spoolSeconds: 1.5,
          isReconnecting: false,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onDisconnected: () {},
          ),
        ),
      );
      expect(find.text('0 | 1.5s'), findsOneWidget);
      expect(find.text('64%+'), findsOneWidget);
      expect(find.text('serious / good'), findsOneWidget);
    },
  );

  test(
    'configure, set, record, stop, and camera errors write app log lines',
    () async {
      link.emit(LinkConfigure(_config));
      link.emit(LinkSet(CameraControls(shutterMode: 'auto')));
      link.emit(const LinkRecord('take-7'));
      link.emit(const LinkStop('take-7'));
      await _settle();
      camera.failFrames(_encoderFailure);
      await _settle();

      final lines = link.logs.map((e) => e.line).toList();
      expect(lines, anyElement(contains('configure ok')));
      expect(lines, anyElement(contains('set ok')));
      expect(lines, anyElement(contains('take: record take-7')));
      expect(lines, anyElement(contains('take: stop take-7')));
      expect(
        link.logs.any(
          (e) =>
              e.level == pl.LogLevel.warn &&
              e.line.contains('camera.encoder.encode'),
        ),
        isTrue,
        reason: 'camera error logs at warning level',
      );
    },
  );

  test(
    'a settings reply with one refused entry writes one warn line',
    () async {
      camera.refusedSettings = const <pl.RefusedSetting>[
        pl.RefusedSetting(
          field: 'torch',
          asked: true,
          reason: 'No torch on this lens.',
        ),
      ];
      link.emit(LinkSet(CameraControls(torch: true)));
      await _settle();

      final warns = link.logs
          .where((e) => e.level == pl.LogLevel.warn)
          .toList();
      expect(
        warns,
        hasLength(1),
        reason: 'one warn line for the refused entry',
      );
      expect(warns.single.line, contains('torch'));
      expect(warns.single.line, contains('true'));
      expect(warns.single.line, contains('No torch on this lens.'));
      expect(
        link.logs.any(
          (e) => e.level == pl.LogLevel.info && e.line.contains('set ok'),
        ),
        isTrue,
        reason: 'ok line is still logged for the applied settings',
      );
    },
  );

  test('a set stays pending until the camera applies it, then answers in order with the applied values, and drops after disconnect', () async {
    final gated = _GatedSetCamera();
    final localLink = FakeLinkClient();
    final localVm = LiveViewModel(
      camera: gated,
      link: localLink,
      store: MemoryPairingStore(),
    );
    await localVm.start();

    // Ask 1: turn torch on and cap shutter at 1/250 s.
    final gate1 = Completer<void>();
    gated.nextGate = gate1;
    localLink.emit(
      LinkSet(
        CameraControls(shutterMode: 'cap', shutterCapS: 0.004, torch: true),
      ),
    );
    await _settle();
    expect(
      localLink.sentSettings,
      isEmpty,
      reason: 'no settings reply leaves the phone while set 1 is pending',
    );

    // Ask 2 arrives while Ask 1 is still pending: it queues behind Ask 1.
    final gate2 = Completer<void>();
    gated.nextGate = gate2;
    localLink.emit(LinkSet(CameraControls(torch: false)));
    await _settle();
    expect(
      gated.setCount,
      1,
      reason: 'set 2 waits in the camera queue until set 1 finishes',
    );
    expect(localLink.sentSettings, isEmpty);

    // Answer 1 lands with the applied torch and settled shutter.now_s.
    gate1.complete();
    await _settle();
    expect(localLink.sentSettings, hasLength(1));
    expect(localLink.sentSettings[0].torch, isTrue);
    expect(localLink.sentSettings[0].shutter.nowS, closeTo(0.004, 0.0004));
    expect(gated.setCount, 2, reason: 'set 2 starts once set 1 answered');

    // Answer 2 lands with torch off.
    gate2.complete();
    await _settle();
    expect(localLink.sentSettings, hasLength(2));
    expect(localLink.sentSettings[1].torch, isFalse);

    // Ask 3: a set that finishes after disconnect must not send stale settings.
    final gate3 = Completer<void>();
    gated.nextGate = gate3;
    localLink.emit(LinkSet(CameraControls(torch: true)));
    await _settle();
    await localVm.disconnect();
    gate3.complete();
    await _settle();
    expect(
      localLink.sentSettings,
      hasLength(2),
      reason: 'a set finishing after disconnect sends no settings',
    );

    localVm.dispose();
    await gated.dispose();
    await localLink.dispose();
  });
}

final class _GatedSetCamera implements CameraBackend {
  final FakeCameraBackend _inner = FakeCameraBackend(
    frameInterval: const Duration(hours: 1),
  );
  Completer<void>? nextGate;
  int setCount = 0;
  bool _torch = false;
  pl.ShutterControl _shutter = const pl.ShutterControl(
    mode: pl.ShutterMode.auto,
    nowS: 0.016,
  );

  @override
  Future<pl.Result<CapabilityReport>> scan() => _inner.scan();

  @override
  Future<pl.Result<List<LensInfo>>> listLenses() => _inner.listLenses();

  @override
  Future<pl.Result<pl.SettingsMessage>> configure(CameraConfig config) =>
      _inner.configure(config);

  @override
  Future<pl.Result<pl.SettingsMessage>> set(CameraControls controls) async {
    setCount++;
    final gate = nextGate;
    nextGate = null;
    if (gate != null) await gate.future;
    if (controls.torch != null) _torch = controls.torch!;
    if (controls.shutterMode == 'cap' && controls.shutterCapS != null) {
      _shutter = pl.ShutterControl(
        mode: pl.ShutterMode.cap,
        capS: controls.shutterCapS,
        nowS: controls.shutterCapS,
      );
    }
    return pl.Ok<pl.SettingsMessage>(
      pl.SettingsMessage(
        lens: 'back-wide',
        widthPx: 3840,
        heightPx: 2160,
        fps: 60,
        mbps: 80,
        keyIntervalS: 1,
        zoom: 1.0,
        focus: const pl.FocusControl(mode: pl.FocusMode.auto),
        shutter: _shutter,
        iso: const pl.IsoControl(mode: pl.IsoMode.auto, now: 320),
        whiteBalance: pl.WhiteBalanceMode.auto,
        stabilization: 'off',
        torch: _torch,
        refused: const <pl.RefusedSetting>[],
      ),
    );
  }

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
  Stream<pl.Result<EncodedFrame>> get frames => _inner.frames;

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

  Future<void> dispose() => _inner.dispose();
}
