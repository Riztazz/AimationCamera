import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_aim_box.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:aimation_camera/ui/widgets/studio_scaffold.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

void main() {
  final viewports = <(String, Size)>[
    ('Android Compact 360x780', const Size(360, 780)),
    ('iPhone 16 Pro 393x852', const Size(393, 852)),
    ('Landscape 852x393', const Size(852, 393)),
  ];

  for (final (label, size) in viewports) {
    testWidgets('LiveView (Linked idle) has zero overflow on $label', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onOpenTakes: () {},
            onDisconnected: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Sending to DESKTOP'), findsOneWidget);
      expect(find.byKey(const Key('live.metric.streams')), findsOneWidget);
      expect(find.byKey(const Key('live.takesButton')), findsOneWidget);
      expect(find.byKey(const Key('live.disconnectButton')), findsOneWidget);

      await vm.disconnect();
    });

    testWidgets('LiveView (Recording + LiDAR) has zero overflow on $label', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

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
            mbps: 18,
            keyIntervalS: 1,
            depth: true,
            depthFps: 30,
          ),
          cmdId: 1,
        ),
      );
      link.emit(const LinkRecord('take-lidar'));
      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onOpenTakes: () {},
            onDisconnected: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('Recording to DESKTOP'), findsOneWidget);
      expect(find.text('REC 0:00'), findsOneWidget);
      expect(find.byKey(const Key('live.depthBadge')), findsOneWidget);
      expect(find.text('K+IMU+D'), findsOneWidget);

      await vm.disconnect();
    });

    testWidgets('LiveView (Offline) has zero overflow on $label', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('aimcam_live_layout_');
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

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onOpenTakes: () {},
            onDisconnected: () {},
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('OFFLINE'), findsOneWidget);
      expect(find.byKey(const Key('live.offlineControls')), findsOneWidget);
      expect(find.byKey(const Key('offline.lensPicker')), findsOneWidget);
      expect(find.byKey(const Key('offline.modePicker')), findsOneWidget);
      expect(find.byKey(const Key('offline.shutterPicker')), findsOneWidget);
      expect(find.byKey(const Key('offline.torchToggle')), findsOneWidget);
      expect(find.byKey(const Key('offline.depthToggle')), findsOneWidget);
      expect(find.byKey(const Key('offline.recordButton')), findsOneWidget);
      expect(find.byKey(const Key('live.takesButton')), findsOneWidget);
      expect(find.byKey(const Key('live.disconnectButton')), findsOneWidget);
      final settingsSize = tester.getSize(
        find.byKey(const Key('offline.settingsButton')),
      );
      expect(settingsSize.width, greaterThanOrEqualTo(48));
      expect(settingsSize.height, greaterThanOrEqualTo(48));

      await vm.disconnect();
    });
  }

  testWidgets(
    'LiveView offline pills toggle shutter, torch, depth, and cinema shutter',
    (WidgetTester tester) async {
      final dir = Directory.systemTemp.createTempSync('aimcam_off_ui_');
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

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onOpenTakes: () {},
            onDisconnected: () {},
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(find.text('1/250'));
      await tester.tap(find.text('1/250'));
      await tester.pump();
      expect(vm.state.selectedShutterIndex, 2);

      await tester.ensureVisible(find.text('3s'));
      await tester.tap(find.text('3s'));
      await tester.pump();
      expect(vm.state.offlineCountdownSeconds, 3);
      await tester.tap(find.text('Off'));
      await tester.pump();
      expect(vm.state.offlineCountdownSeconds, 0);

      await tester.ensureVisible(find.byKey(const Key('offline.torchToggle')));
      await tester.tap(find.byKey(const Key('offline.torchToggle')));
      await tester.pump();
      expect(vm.state.torchOn, isTrue);

      await tester.ensureVisible(find.byKey(const Key('offline.depthToggle')));
      await tester.tap(find.byKey(const Key('offline.depthToggle')));
      await tester.pumpAndSettle();
      expect(vm.state.depthEnabled, isTrue);
      expect(find.byKey(const Key('live.depthBadge')), findsOneWidget);

      await tester.tap(find.byKey(const Key('offline.recordButton')));
      await tester.pump();
      expect(vm.state.isRecording, isTrue);

      await tester.tap(find.byKey(const Key('offline.recordButton')));
      await tester.pumpAndSettle();
      expect(vm.state.isRecording, isFalse);

      await vm.disconnect();
    },
  );

  testWidgets(
    'LiveAimBox shows full ISO and LOCK/AUTO exposure pill without 50/50 truncation',
    (WidgetTester tester) async {
      // Portrait phones: verify shortened HUD labels and zero overflow.
      for (final size in const <Size>[Size(360, 780), Size(393, 852)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        for (final locked in const <bool>[true, false]) {
          final expectedExposure =
              '1/250 - ISO 320 - ${locked ? 'LOCK' : 'AUTO'}';
          await tester.pumpWidget(
            MaterialApp(
              theme: StudioTheme.dark(),
              home: StudioScaffold(
                body: LiveAimBox(
                  state: LiveState(
                    width: 1920,
                    height: 1080,
                    fps: 60,
                    mbps: 24.0,
                    shutterLabel: '1/250',
                    iso: 320,
                    exposureLocked: locked,
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          expect(tester.takeException(), isNull);
          expect(find.text('1080p60 - 24.0M'), findsOneWidget);
          expect(find.text(expectedExposure), findsOneWidget);
        }
      }

      // In Flutter tests, Ahem glyphs are 1.0em square (10px vs ~6px in real
      // monospace). At 480px width (434px HUD row, 213px half), bottomRight
      // (~238px) exceeds 50% while bottomLeft (~168px) + gap + bottomRight
      // fits cleanly; ViewfinderHudRow must NOT clip bottomRight at 50/50.
      tester.view.physicalSize = const Size(480, 780);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: const StudioScaffold(
            body: LiveAimBox(
              state: LiveState(
                width: 1920,
                height: 1080,
                fps: 60,
                mbps: 24.0,
                shutterLabel: '1/250',
                iso: 320,
                exposureLocked: true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final exposureFinder = find.text('1/250 - ISO 320 - LOCK');
      expect(exposureFinder, findsOneWidget);
      final exposureRender = tester.renderObject<RenderParagraph>(
        exposureFinder,
      );
      expect(
        exposureRender.size.width,
        greaterThan(213),
        reason: 'exposure pill exceeds 50% width when left pill is narrower',
      );
      expect(
        exposureRender.didExceedMaxLines,
        isFalse,
        reason:
            'non-colliding exposure pill wider than 50% must not be clipped',
      );
      tester.view.reset();
    },
  );

  testWidgets(
    'LiveView offline with SafeArea (44/48) + cameraError + savedLocallyNotice has zero overflow on 360x780',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('aimcam_off_banners_');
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
      await vm.toggleOfflineRecording();
      await vm.toggleOfflineRecording();
      camera.configureError = const pl.Err<pl.SettingsMessage>(
        id: 'camera.configure',
        message: 'Encoder unavailable for this mode.',
        fix: 'Choose another lens or mode.',
      );
      await vm.selectOfflineMode(vm.state.offlineModes.first);

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(padding: const EdgeInsets.only(top: 44, bottom: 48)),
              child: LiveView(
                viewModel: vm,
                onOpenSettings: () {},
                onOpenTakes: () {},
                onDisconnected: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('live.cameraError')), findsOneWidget);
      expect(find.byKey(const Key('live.savedNotice')), findsOneWidget);

      await vm.disconnect();
    },
  );

  testWidgets(
    'LiveView linked with SafeArea (44/48) + disconnected + stopAndSaveLocally + cameraError has zero overflow on 360x780',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('aimcam_link_banners_');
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

      await vm.start();
      camera.configureError = const pl.Err<pl.SettingsMessage>(
        id: 'camera.configure',
        message: 'Encoder unavailable for this mode.',
        fix: 'Choose another mode in AImation.',
      );
      link.emit(
        LinkConfigure(
          CameraConfig(
            lens: 'back-wide',
            width: 1920,
            height: 1080,
            fps: 30,
            mbps: 18,
            keyIntervalS: 1,
          ),
          cmdId: 1,
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      camera.configureError = null;
      link.emit(const LinkRecord('take-drop', cmdId: 2));
      link.emit(const LinkDisconnected('Wi-Fi dropped mid-take.'));
      await tester.pump(const Duration(milliseconds: 20));

      await tester.pumpWidget(
        MaterialApp(
          theme: StudioTheme.dark(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(padding: const EdgeInsets.only(top: 44, bottom: 48)),
              child: LiveView(
                viewModel: vm,
                onOpenSettings: () {},
                onOpenTakes: () {},
                onDisconnected: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('live.disconnected')), findsOneWidget);
      expect(find.byKey(const Key('live.cameraError')), findsOneWidget);
      expect(find.byKey(const Key('live.stopAndSaveLocally')), findsOneWidget);

      await vm.disconnect();
    },
  );
}
