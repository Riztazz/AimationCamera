import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:aimation_camera/ui/settings/settings_view.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 15));

void main() {
  testWidgets(
    'LiveView shows LiDAR depth badge, streams idle preview depth, and preserves RGB stats',
    (WidgetTester tester) async {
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
        telemetryInterval: const Duration(milliseconds: 50),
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
          cmdId: 3,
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
      await tester.pump(const Duration(milliseconds: 120));

      expect(vm.state.depthEnabled, isTrue);
      expect(vm.state.depthFps, 30);
      expect(vm.state.depthFrameCount, greaterThan(0));
      expect(
        vm.state.width,
        1920,
        reason: 'depth frames must not overwrite RGB width',
      );
      expect(
        vm.state.height,
        1080,
        reason: 'depth frames must not overwrite RGB height',
      );
      expect(find.byKey(const Key('live.depthBadge')), findsOneWidget);
      expect(find.textContaining('LiDAR'), findsWidgets);
      expect(link.sentSettings.last.depth, isTrue);
      expect(link.sentSettings.last.depthFps, 30);
      expect(link.sentFrames, greaterThan(0));

      await vm.disconnect();
    },
  );

  test('offline depth toggle auto-switches 1080p60 -> 1080p30, saves depth to TakeStore for stream=1 upload, and restores 1080p60 on OFF', () async {
    final dir = Directory.systemTemp.createTempSync('aimcam_offline_depth_');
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
    final store = MemoryPairingStore();
    final settingsVm = SettingsViewModel(
      camera: camera,
      link: link,
      store: store,
    );
    addTearDown(settingsVm.dispose);
    final liveVm = LiveViewModel(
      camera: camera,
      link: link,
      store: store,
      takeStore: takeStore,
      nowUtc: () => DateTime.utc(2026, 5, 1, 10, 0, 0),
    );
    addTearDown(liveVm.dispose);

    await settingsVm.init();
    expect(settingsVm.state.hasDepth, isTrue);
    expect(settingsVm.state.prefs.offlineDepth, isFalse);

    await liveVm.startOffline();
    expect(liveVm.state.fps, 60);
    expect(liveVm.state.depthEnabled, isFalse);

    await settingsVm.setOfflineDepth(true);
    await liveVm.reloadPrefs();
    expect(liveVm.state.depthEnabled, isTrue);
    expect(
      liveVm.state.fps,
      30,
      reason: '1080p60 auto-switches to 1080p30 when depth max fps is 30',
    );
    expect(camera.lastConfig.depth, isTrue);
    expect(camera.lastConfig.fps, 30);

    await liveVm.toggleOfflineRecording();
    await Future<void>.delayed(const Duration(milliseconds: 90));
    await liveVm.toggleOfflineRecording();

    final manifest = takeStore.listTakes().single;
    expect(manifest.depthFrames, greaterThan(0));
    expect(manifest.depthKind, 'lidar');
    final packets = (takeStore.store.readUploadPackets(
      manifest.take,
    ) as pl.Ok<List<pl.StoredUploadPacket>>).value;
    final depthPackets = packets
        .where((p) => p.kind == pl.FrameKind.depth)
        .toList();
    expect(depthPackets, isNotEmpty);
    final hdr = (pl.FrameHeader.decode(
      depthPackets.first.packet,
    ) as pl.Ok<pl.FrameHeader>).value;
    expect(hdr.stream, pl.uploadMediaStream);
    expect(
      pl.AimdCodec.decode(
        depthPackets.first.packet.sublist(pl.frameHeaderBytes),
      ),
      isA<pl.Ok<pl.AimdFrame>>(),
    );

    await settingsVm.setOfflineDepth(false);
    await liveVm.reloadPrefs();
    await _settle();
    expect(liveVm.state.depthEnabled, isFalse);
    expect(
      liveVm.state.fps,
      60,
      reason: 'disabling offline depth restores 1080p60',
    );
    expect(camera.lastConfig.depth, isFalse);
    expect(camera.lastConfig.fps, 60);
  });

  testWidgets(
    'SettingsView hides offline LiDAR depth toggle when back-wide lacks depth capability',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend()
        ..customLenses = <Object?>[
          <String, Object?>{
            'id': 'back-wide',
            'label': 'Wide 1x',
            'position': 'back',
            'sensorOrientation_deg': 90,
            'focal35_mm': 26,
            'modes': <Object?>[
              <String, Object?>{
                'w': 1920,
                'h': 1080,
                'fps': <int>[30, 60],
              },
            ],
            'focus': <String>['auto', 'locked'],
            'whiteBalance': <String>['auto', 'locked'],
            'stabilizationOff': true,
            'intrinsics': 'per-frame',
            'distortion': false,
            'torch': true,
          },
        ];
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = SettingsViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);
      await vm.init();

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsView(viewModel: vm, onOpenProbe: () {}),
        ),
      );
      expect(vm.state.hasDepth, isFalse);
      expect(
        find.byKey(const Key('settings.offlineDepthToggle')),
        findsNothing,
      );
    },
  );
}
