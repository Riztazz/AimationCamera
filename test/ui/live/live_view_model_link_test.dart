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
  details: 'Stop and start the camera from AImation.',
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
      message: 'VideoToolbox refused frame 12 with status -12902.',
      fix: 'Stop and start the camera from AImation.',
    ), reason: 'the Live screen shows the failure and its fix');
    expect(link.sentErrors, hasLength(1), reason: 'one error to the PC');
    expect(link.sentErrors.single.id, 'camera.encoder.encode');
    expect(
      link.sentErrors.single.fix,
      'Stop and start the camera from AImation.',
    );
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
      await Future<void>.delayed(const Duration(milliseconds: 30));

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
      find.text('Stop and start the camera from AImation.'),
      findsOneWidget,
      reason: 'the fix is on screen',
    );
  });
}
