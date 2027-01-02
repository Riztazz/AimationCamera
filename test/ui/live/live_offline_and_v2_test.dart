import 'dart:async';
import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/capture_controller.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_sections.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/takes/takes_view_model.dart';
import 'package:aimation_camera/ui/widgets/studio_buttons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  group('Offline local recording into TakeStore', () {
    test('records H.264 + AIMF v2 metadata with autoLock and respects Settings opt-outs', () async {
      final dir = Directory.systemTemp.createTempSync('aimcam_offline_rec_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      final camera = FakeCameraBackend(
        frameInterval: const Duration(milliseconds: 10),
      );
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final prefsStore = MemoryPairingStore(
        prefs: const PhoneSendPrefs(sendCameraMatrix: false, sendImu: false),
      );
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: prefsStore,
        takeStore: takeStore,
        nowUtc: () => DateTime.utc(2026, 4, 15, 12, 30, 0),
      );
      addTearDown(vm.dispose);

      await vm.startOffline();
      expect(vm.state.width, 1920);
      expect(vm.state.height, 1080);
      expect(vm.state.fps, 60);
      expect(vm.state.targetMbps, 24);
      expect(camera.lastControls?.focusMode, 'auto');
      expect(camera.lastControls?.whiteBalanceMode, 'auto');

      await vm.toggleOfflineRecording();
      expect(vm.state.isRecording, isTrue);
      expect(
        camera.lastAutoLock,
        isTrue,
        reason: 'offline Record engages atomic autoLock: true',
      );

      await Future<void>.delayed(const Duration(milliseconds: 80));
      await vm.toggleOfflineRecording();

      expect(vm.state.isRecording, isFalse);
      expect(
        camera.stopRecordingCalls,
        1,
        reason: 'offline Stop calls camera.stopRecording() to restore autoLock',
      );
      final takes = takeStore.listTakes();
      expect(takes, hasLength(1));
      final manifest = takes.single;
      expect(manifest.take, 'offline_20260415_123000');
      expect(manifest.complete, isTrue);
      expect(manifest.frames, greaterThan(0));
      expect(manifest.widthPx, 1920);
      expect(manifest.heightPx, 1080);
      expect(manifest.fps, 60);

      final packetsRes = takeStore.store.readUploadPackets(manifest.take);
      expect(packetsRes, isA<pl.Ok<List<pl.StoredUploadPacket>>>());
      final packets = (packetsRes as pl.Ok<List<pl.StoredUploadPacket>>).value;
      expect(packets, isNotEmpty);
      final firstVideo = packets.firstWhere(
        (p) => p.kind == pl.FrameKind.key || p.kind == pl.FrameKind.delta,
      );
      final header = (pl.FrameHeader.decode(
        firstVideo.packet,
      ) as pl.Ok<pl.FrameHeader>).value;
      expect(
        header.flags & pl.FrameFlag.intrinsicsValid,
        0,
        reason: 'offline take respects sendCameraMatrix=false opt-out',
      );
      expect(
        header.flags & pl.FrameFlag.imuValid,
        0,
        reason: 'offline take respects sendImu=false opt-out',
      );
      expect(header.fx, 0.0);
      expect(header.gravity, (0.0, 0.0, 0.0));
      expect(
        packets.last.kind,
        pl.FrameKind.endOfTake,
        reason: 'offline take ends cleanly with endOfTake marker',
      );
    });

    test('selectOfflineShutter reverts to Auto and surfaces refusal reason when shutter cap is refused', () async {
      final dir = Directory.systemTemp.createTempSync(
        'aimcam_offline_shutter_',
      );
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      final camera = _ShutterRefusingCamera(
        reason: 'Android Camera2 AE does not support shutter cap.',
      );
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
      expect(vm.state.selectedShutterIndex, 0);

      await vm.selectOfflineShutter(1);
      expect(
        vm.state.selectedShutterIndex,
        0,
        reason: 'refused shutter cap reverts selectedShutterIndex to Auto (0)',
      );
      expect(vm.state.cameraError?.title, 'Shutter cap unavailable');
      expect(
        vm.state.cameraError?.message,
        'Android Camera2 AE does not support shutter cap.',
      );

      await vm.selectOfflineShutter(0);
      expect(vm.state.selectedShutterIndex, 0);
      expect(
        vm.state.cameraError,
        isNull,
        reason: 'selecting Auto clears the shutter refusal banner',
      );
    });
  });

  group('4 Hz telemetry coalescing', () {
    testWidgets(
      'coalesces 60 Hz frame stats onto the 250 ms timer instead of notifying every frame',
      (WidgetTester tester) async {
        final camera = _BurstFrameCamera();
        final link = FakeLinkClient();
        final vm = LiveViewModel(
          camera: camera,
          link: link,
          store: MemoryPairingStore(),
        );
        await vm.start();

        var notifications = 0;
        vm.addListener(() => notifications++);

        for (var i = 0; i < 60; i++) {
          camera.emitFrame(_frame(i, flags: 0x36));
        }
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          notifications,
          0,
          reason: 'frames before 250 ms tick do not spam notifyListeners',
        );
        expect(vm.state.frameCount, 0);

        await tester.pump(const Duration(milliseconds: 50));
        expect(
          notifications,
          1,
          reason: 'all 60 frames coalesce into one 4 Hz notification at 250 ms',
        );
        expect(vm.state.frameCount, 60);
        expect(vm.state.activeFlags, 0x36);

        // No new frames -> next 250 ms tick fires 0 notifications.
        await tester.pump(const Duration(milliseconds: 250));
        expect(notifications, 1);

        vm.dispose();
        await camera.dispose();
        await link.dispose();
      },
    );
  });

  group('Protocol v2 commands, calibration gyro, and exclusive Uploading', () {
    test('CalibrateMessage toggles setCalibrationGyro, forwards gyro batches, and replies cmdAck', () async {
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

      await link.connect(_pairing, const <String, Object?>{});
      await vm.start();

      link.emit(const LinkCalibrate(cmdId: 42, active: true));
      await _settle();
      expect(camera.calibrationGyroEnabled, isTrue);
      expect(link.sentCmdAcks, hasLength(1));
      expect(link.sentCmdAcks.single.replyTo, 42);
      expect(link.sentCmdAcks.single.ok, isTrue);

      camera.emitCalibrationGyro(
        CalibrationGyroBatch(
          samples: <CalibrationGyroSample>[
            CalibrationGyroSample(timestampNs: 1000, x: 0.1, y: -0.2, z: 0.3),
          ],
        ),
      );
      await _settle();
      expect(link.sentGyros, hasLength(1));
      expect(link.sentGyros.single.single.tNs, 1000);
      expect(link.sentGyros.single.single.x, closeTo(0.1, 1e-6));

      link.emit(const LinkCalibrate(cmdId: 43, active: false));
      await _settle();
      expect(camera.calibrationGyroEnabled, isFalse);
      expect(link.sentCmdAcks, hasLength(2));
      expect(link.sentCmdAcks.last.replyTo, 43);
      expect(link.sentCmdAcks.last.ok, isTrue);
    });

    test('RecordMessage passes autoLock, reports cmdAck(ok: false) on failure, and StopMessage calls stopRecording', () async {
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

      link.emit(const LinkRecord('take-ok', cmdId: 7, autoLock: true));
      await _settle();
      expect(camera.lastAutoLock, isTrue);
      expect(link.begunTakes, <String>['take-ok']);

      link.emit(const LinkStop('take-ok', cmdId: 8));
      await _settle();
      expect(camera.stopRecordingCalls, 1);

      camera.startRecordingError = const pl.Err<void>(
        id: 'camera.record.failed',
        message: 'Sensor busy.',
        fix: 'Retry.',
      );
      link.emit(const LinkRecord('take-fail', cmdId: 9, autoLock: true));
      await _settle();
      expect(link.sentCmdAcks, hasLength(1));
      expect(link.sentCmdAcks.single.replyTo, 9);
      expect(link.sentCmdAcks.single.ok, isFalse);
      expect(link.sentCmdAcks.single.id, 'camera.record.failed');
      expect(vm.state.isRecording, isFalse);
    });

    test('LinkUploadStarted pauses streaming and disables Disconnect; LinkUploadEnded resumes streaming', () async {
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
      expect(vm.state.canDisconnect, isTrue);

      link.emit(
        const LinkUploadStarted(
          take: 'take-up',
          ackSeq: 0,
          totalSeq: 100,
          totalBytes: 1024,
        ),
      );
      await _settle();
      expect(camera.streamingPaused, isTrue);
      expect(vm.state.isUploading, isTrue);
      expect(vm.state.canDisconnect, isFalse);

      link.emit(
        const LinkUploadProgress(take: 'take-up', ackSeq: 50, totalSeq: 100),
      );
      await _settle();
      expect(vm.state.uploadFraction, closeTo(0.5, 1e-6));

      link.emit(const LinkUploadEnded(take: 'take-up', completed: true));
      await _settle();
      expect(camera.streamingPaused, isFalse);
      expect(vm.state.isUploading, isFalse);
      expect(vm.state.canDisconnect, isTrue);
    });

    test('shared CaptureController serializes setStreamingPaused across LiveViewModel and TakesViewModel with no duplicate native calls', () async {
      final dir = Directory.systemTemp.createTempSync('aimcam_shared_cap_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final capture = CaptureController(
        camera: camera,
        link: link,
        takeStore: takeStore,
      );
      addTearDown(capture.dispose);
      final liveVm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
        takeStore: takeStore,
        capture: capture,
      );
      addTearDown(liveVm.dispose);
      final takesVm = TakesViewModel(
        takeStore: takeStore,
        link: link,
        capture: capture,
      );
      addTearDown(takesVm.dispose);

      await liveVm.start();
      camera.calls.clear();
      camera.setStreamingPausedCalls = 0;

      // Hold an in-flight configure to verify upload pause waits behind it.
      final gate = Completer<void>();
      camera.configureGate = gate;
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1920,
            height: 1080,
            fps: 60,
            mbps: 24,
            keyIntervalS: 1,
          ),
          cmdId: 10,
        ),
      );
      link.emit(
        const LinkUploadStarted(take: 'take-s', ackSeq: 0, totalSeq: 10),
      );
      await _settle();
      expect(
        camera.setStreamingPausedCalls,
        0,
        reason: 'setStreamingPaused waits behind in-flight configure',
      );

      gate.complete();
      await _settle();
      expect(
        camera.setStreamingPausedCalls,
        1,
        reason:
            'shared CaptureController deduplicates pause across Live and Takes',
      );
      expect(camera.streamingPaused, isTrue);

      link.emit(const LinkUploadEnded(take: 'take-s', completed: true));
      await _settle();
      expect(
        camera.setStreamingPausedCalls,
        2,
        reason: 'resume runs exactly once across Live and Takes',
      );
      expect(camera.streamingPaused, isFalse);
    });

    test('CaptureController keeps _streamingPaused true when setStreamingPaused(false) fails so retry succeeds', () async {
      final dir = Directory.systemTemp.createTempSync('aimcam_retry_pause_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final capture = CaptureController(
        camera: camera,
        link: link,
        takeStore: takeStore,
      );
      addTearDown(capture.dispose);

      expect(await capture.setStreamingPaused(true), isA<pl.Ok<void>>());
      expect(capture.isStreamingPaused, isTrue);
      expect(camera.streamingPaused, isTrue);

      camera.streamingPausedError = const pl.Err<void>(
        id: 'camera.pause',
        message: 'Encoder reopen failed.',
        fix: 'Retry resume.',
      );
      expect(await capture.setStreamingPaused(false), isA<pl.Err<void>>());
      expect(
        capture.isStreamingPaused,
        isTrue,
        reason: 'failed resume keeps _streamingPaused true',
      );
      expect(camera.streamingPaused, isTrue);

      // Retry after clearing error must call native setStreamingPaused(false).
      camera.streamingPausedError = null;
      final callsBeforeRetry = camera.setStreamingPausedCalls;
      expect(await capture.setStreamingPaused(false), isA<pl.Ok<void>>());
      expect(camera.setStreamingPausedCalls, callsBeforeRetry + 1);
      expect(capture.isStreamingPaused, isFalse);
      expect(camera.streamingPaused, isFalse);
    });

    test('LinkWelcome applies welcome.configure on unconfigured reconnect (cached or live) and skips reconfigure once already configured', () async {
      final resumeCfg = CameraConfig(
        lens: 'back-wide',
        width: 1920,
        height: 1080,
        fps: 60,
        mbps: 24,
        keyIntervalS: 1,
      );

      // Case 1: welcome.configure cached before LiveViewModel.start().
      {
        final camera = FakeCameraBackend(
          frameInterval: const Duration(hours: 1),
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
            activeTake: 'take-resumed',
            configure: resumeCfg,
          ),
        );
        await vm.start();
        await _settle();

        expect(camera.configureCalls, 1);
        expect(camera.calls, <String>[
          'configure',
          'start',
          'startRecording',
          'keyFrame',
        ]);
        expect(camera.lastAutoLock, isFalse);
        expect(vm.state.isRecording, isTrue);
        expect(vm.state.width, 1920);
        expect(vm.state.height, 1080);
        expect(vm.state.fps, 60);
        expect(link.sentSettings, hasLength(1));
      }

      // Case 2: welcome.configure arrives after start() before any configure,
      // then a second welcome on auto-reconnect skips duplicate reconfigure.
      {
        final camera = FakeCameraBackend(
          frameInterval: const Duration(hours: 1),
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

        await vm.start();
        expect(camera.configureCalls, 0);

        link.emit(
          LinkWelcome(
            pcName: 'PC',
            activeTake: 'take-live-resume',
            configure: resumeCfg,
          ),
        );
        await _settle();
        expect(camera.configureCalls, 1);
        expect(vm.state.isRecording, isTrue);
        expect(vm.state.width, 1920);
        expect(vm.state.fps, 60);

        // Second welcome after camera is already configured must not reconfigure.
        link.emit(
          LinkWelcome(
            pcName: 'PC',
            activeTake: 'take-live-resume',
            configure: resumeCfg,
          ),
        );
        await _settle();
        expect(camera.configureCalls, 1);
      }
    });

    test('LinkWelcome ignores activeTake already finalized locally (complete: true) so Disconnect stays enabled and future Configure works', () async {
      final dir = Directory.systemTemp.createTempSync('aimcam_done_take_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);
      takeStore.store.startTake('take-saved-local', isLive: false);
      takeStore.store.finishTake('take-saved-local', complete: true);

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

      await vm.start();
      link.emit(
        const LinkWelcome(pcName: 'PC', activeTake: 'take-saved-local'),
      );
      await _settle();

      expect(vm.state.isRecording, isFalse);
      expect(vm.state.canDisconnect, isTrue);

      // Future Configure must succeed instead of failing with camera.configure.recording.
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1280,
            height: 720,
            fps: 30,
            mbps: 12,
            keyIntervalS: 1,
          ),
          cmdId: 55,
        ),
      );
      await _settle();
      expect(camera.configureCalls, 1);
      expect(link.sentErrors, isEmpty);
      expect(link.sentSettings, hasLength(1));
    });

    test('LinkWelcome with activeTake null after LinkRecord calls camera.stopRecording to release autoLock', () async {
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
      link.emit(const LinkRecord('take-locked', cmdId: 1, autoLock: true));
      await _settle();
      expect(vm.state.isRecording, isTrue);
      expect(camera.lastAutoLock, isTrue);
      expect(camera.stopRecordingCalls, 0);

      link.emit(const LinkWelcome(pcName: 'PC'));
      await _settle();
      expect(vm.state.isRecording, isFalse);
      expect(
        camera.stopRecordingCalls,
        1,
        reason:
            'welcome(activeTake: null) releases iOS autoLock via stopRecording',
      );
    });
  });

  group('Stop & Save Locally and Disconnect guard (#7950)', () {
    testWidgets(
      'Disconnect button is disabled while recording or uploading, and Stop & Save Locally saves mid-take drop into TakeStore',
      (WidgetTester tester) async {
        final dir = Directory.systemTemp.createTempSync('aimcam_drop_save_');
        addTearDown(() {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        });
        final takeStore = TakeStoreRepository.open(takesDir: dir);
        addTearDown(takeStore.close);
        final camera = _BurstFrameCamera();
        final link = FakeLinkClient();
        final vm = LiveViewModel(
          camera: camera,
          link: link,
          store: MemoryPairingStore(),
          takeStore: takeStore,
        );
        await vm.start();

        await tester.pumpWidget(
          MaterialApp(
            home: LiveView(
              viewModel: vm,
              onOpenSettings: () {},
              onDisconnected: () {},
            ),
          ),
        );

        StudioActionButton disconnectButton() =>
            tester.widget<StudioActionButton>(
              find.byKey(const Key('live.disconnectButton')),
            );
        expect(
          disconnectButton().onPressed,
          isNotNull,
          reason: 'Disconnect enabled while idle',
        );

        link.emit(const LinkRecord('take-drop', cmdId: 1));
        await tester.pump();
        expect(
          disconnectButton().onPressed,
          isNull,
          reason: 'Disconnect disabled while recording (#7950)',
        );

        // Permanent Wi-Fi drop mid-take: keep capturing locally and show Stop & Save Locally.
        link.emit(const LinkDisconnected('Wi-Fi lost permanently'));
        await tester.pump();
        camera.emitFrame(_frame(1, kind: 1));
        camera.emitFrame(_frame(2, kind: 2));
        await tester.pump();

        expect(
          find.byKey(const Key('live.stopAndSaveLocally')),
          findsOneWidget,
          reason: 'Stop & Save Locally appears on mid-take Wi-Fi drop',
        );
        expect(disconnectButton().onPressed, isNull);

        await tester.tap(find.byKey(const Key('live.stopAndSaveLocally')));
        await tester.pumpAndSettle();

        final savedTakes = takeStore.listTakes();
        expect(savedTakes, hasLength(1));
        expect(savedTakes.single.take, 'take-drop');
        expect(savedTakes.single.complete, isTrue);
        expect(savedTakes.single.frames, greaterThanOrEqualTo(2));
        expect(
          disconnectButton().onPressed,
          isNotNull,
          reason: 'Disconnect re-enables once local save completes',
        );

        vm.dispose();
        await camera.dispose();
        await link.dispose();
      },
    );
  });

  group('Upright aim preview orientation', () {
    test('aimPreviewQuarterTurns maps sensor orientation for portrait and landscape', () {
      expect(
        aimPreviewQuarterTurns(
          sensorOrientationDeg: 90,
          uiOrientation: Orientation.portrait,
        ),
        1,
      );
      expect(
        aimPreviewQuarterTurns(
          sensorOrientationDeg: 270,
          uiOrientation: Orientation.portrait,
        ),
        3,
      );
      expect(
        aimPreviewQuarterTurns(
          sensorOrientationDeg: 90,
          uiOrientation: Orientation.landscape,
        ),
        0,
      );
    });

    testWidgets(
      'LiveAimBox rotates portrait back (1 turn) and unmirrored front (3 turns + flipX)',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LiveAimBox(
                state: LiveState(
                  aimTextureId: 1,
                  lensFacing: 'back',
                  sensorOrientationDeg: 90,
                  width: 1920,
                  height: 1080,
                ),
              ),
            ),
          ),
        );
        final backRotated = tester.widget<RotatedBox>(find.byType(RotatedBox));
        expect(backRotated.quarterTurns, 1);
        expect(
          find.descendant(
            of: find.byType(LiveAimBox),
            matching: find.byType(Transform),
          ),
          findsNothing,
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: LiveAimBox(
                state: LiveState(
                  aimTextureId: 2,
                  lensFacing: 'front',
                  sensorOrientationDeg: 270,
                  width: 1920,
                  height: 1080,
                ),
              ),
            ),
          ),
        );
        final frontRotated = tester.widget<RotatedBox>(find.byType(RotatedBox));
        expect(frontRotated.quarterTurns, 3);
        expect(
          find.descendant(
            of: find.byType(LiveAimBox),
            matching: find.byType(Transform),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'LiveAimBox(handlesCropAndRotation: true) keeps upright portrait aspect while skipping RotatedBox and Transform',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        for (final (facing, sensorDeg) in const <(String, int)>[
          ('back', 90),
          ('front', 270),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: LiveAimBox(
                  handlesCropAndRotation: true,
                  state: LiveState(
                    aimTextureId: 7,
                    lensFacing: facing,
                    sensorOrientationDeg: sensorDeg,
                    width: 1920,
                    height: 1080,
                  ),
                ),
              ),
            ),
          );
          final aspect = tester.widget<AspectRatio>(find.byType(AspectRatio));
          expect(
            aspect.aspectRatio,
            closeTo(1080 / 1920, 1e-6),
            reason: '$facing keeps upright 9:16 portrait displayAspect',
          );
          expect(
            find.descendant(
              of: find.byType(LiveAimBox),
              matching: find.byType(RotatedBox),
            ),
            findsNothing,
            reason: '$facing skips RotatedBox when native handles rotation',
          );
          expect(
            find.descendant(
              of: find.byType(LiveAimBox),
              matching: find.byType(Transform),
            ),
            findsNothing,
            reason: '$facing skips Transform.flip when native handles mirror',
          );
          expect(
            find.descendant(
              of: find.byType(LiveAimBox),
              matching: find.byType(Texture),
            ),
            findsOneWidget,
          );
        }
      },
    );
  });
}

final class _BurstFrameCamera implements CameraBackend {
  final FakeCameraBackend _inner = FakeCameraBackend(
    frameInterval: const Duration(hours: 1),
  );
  final StreamController<pl.Result<EncodedFrame>> _frames =
      StreamController<pl.Result<EncodedFrame>>.broadcast();

  void emitFrame(EncodedFrame frame) => _frames.add(pl.Ok<EncodedFrame>(frame));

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

final class _ShutterRefusingCamera implements CameraBackend {
  _ShutterRefusingCamera({required this.reason});

  final String reason;
  final FakeCameraBackend _inner = FakeCameraBackend(
    frameInterval: const Duration(hours: 1),
  );

  @override
  Future<pl.Result<pl.SettingsMessage>> set(CameraControls controls) async {
    final res = await _inner.set(controls);
    if (controls.shutterMode != 'cap') return res;
    return switch (res) {
      pl.Ok(:final value) => pl.Ok<pl.SettingsMessage>(
        pl.SettingsMessage(
          replyTo: value.replyTo,
          lens: value.lens,
          widthPx: value.widthPx,
          heightPx: value.heightPx,
          fps: value.fps,
          mbps: value.mbps,
          keyIntervalS: value.keyIntervalS,
          zoom: value.zoom,
          focus: value.focus,
          shutter: value.shutter,
          iso: value.iso,
          whiteBalance: value.whiteBalance,
          stabilization: value.stabilization,
          torch: value.torch,
          depth: value.depth,
          depthFps: value.depthFps,
          refused: <pl.RefusedSetting>[
            ...value.refused,
            pl.RefusedSetting(field: 'shutter', asked: 'cap', reason: reason),
          ],
        ),
      ),
      pl.Err() => res,
    };
  }

  @override
  Stream<pl.Result<EncodedFrame>> get frames => _inner.frames;

  @override
  Future<pl.Result<CapabilityReport>> scan() => _inner.scan();

  @override
  Future<pl.Result<List<LensInfo>>> listLenses() => _inner.listLenses();

  @override
  Future<pl.Result<pl.SettingsMessage>> configure(CameraConfig config) =>
      _inner.configure(config);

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

  Future<void> dispose() => _inner.dispose();
}

final _pairing = PairingRecord(
  address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=2',
  pcName: 'PC',
  host: '192.168.1.20',
  key: 'k',
  fingerprint: 'a' * 64,
);

EncodedFrame _frame(int index, {int kind = 2, int flags = 0x36}) =>
    EncodedFrame(
      stream: 0,
      kind: kind,
      flags: flags,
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
      width: 1920,
      height: 1080,
      gravityX: 0.01,
      gravityY: -0.99,
      gravityZ: 0.05,
      rotationRateX: 0.001,
      rotationRateY: 0.02,
      rotationRateZ: -0.002,
      bytes: Uint8List.fromList(const <int>[0, 0, 0, 1, 0x65]),
    );
