import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

      await tester.tap(find.text('1/250'));
      await tester.pump();
      expect(vm.state.selectedShutterIndex, 2);

      await tester.tap(find.byKey(const Key('offline.torchToggle')));
      await tester.pump();
      expect(vm.state.torchOn, isTrue);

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
}
