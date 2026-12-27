import 'dart:io';
import 'dart:typed_data';

import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/takes/takes_view.dart';
import 'package:aimation_camera/ui/takes/takes_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

void _seedTake(
  TakeStoreRepository repo,
  String takeId, {
  required bool complete,
  bool withLidar = false,
}) {
  repo.store.startTake(
    takeId,
    lens: 'back-wide',
    facing: 'back',
    sensorOrientationDeg: 90,
    widthPx: 1920,
    heightPx: 1080,
    fps: 60,
    isLive: false,
  );
  repo.store.record(
    const pl.FrameHeader(
      kind: pl.FrameKind.key,
      flags: pl.FrameFlag.recorded,
      seq: 1,
      frameIndex: 0,
      captureTimeNs: 16666667,
      exposureNs: 4000000,
      iso: 320.0,
      lensPosition: 0.5,
      fx: 1400.0,
      fy: 1400.0,
      cx: 960.0,
      cy: 540.0,
      zoom: 1.0,
      widthPx: 1920,
      heightPx: 1080,
      gravity: (0.0, -1.0, 0.0),
      rotationRateRadPerS: (0.0, 0.0, 0.0),
      payloadBytes: 4096,
    ),
    Uint8List(4096),
  );
  if (withLidar) {
    final aimd = const pl.AimdHeader(
      format: pl.AimdFormat.uint16Mm,
      compression: pl.AimdCompression.raw,
      depthFlags: 0,
      sourceKind: pl.AimdSourceKind.lidar,
      widthPx: 4,
      heightPx: 4,
      uncompressedBytes: 32,
    ).encode();
    final payload = Uint8List(aimd.length + 32)..setAll(0, aimd);
    repo.store.record(
      pl.FrameHeader(
        kind: pl.FrameKind.depth,
        flags: pl.FrameFlag.recorded,
        seq: 2,
        frameIndex: 0,
        captureTimeNs: 16666667,
        exposureNs: 4000000,
        iso: 320.0,
        lensPosition: 0.5,
        fx: 1400.0,
        fy: 1400.0,
        cx: 960.0,
        cy: 540.0,
        zoom: 1.0,
        widthPx: 4,
        heightPx: 4,
        gravity: (0.0, -1.0, 0.0),
        rotationRateRadPerS: (0.0, 0.0, 0.0),
        payloadBytes: payload.length,
      ),
      payload,
    );
  }
  repo.store.finishTake(takeId, complete: complete);
}

Widget _wrap(Widget child, {TextScaler? textScaler}) {
  return MaterialApp(
    theme: StudioTheme.dark(),
    home: textScaler == null
        ? child
        : Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child,
            ),
          ),
  );
}

void main() {
  testWidgets(
    'TakesView renders header count, Linked/Offline pill, and LiDAR chip',
    (WidgetTester tester) async {
      final dir = Directory.systemTemp.createTempSync('aimcam_takes_hud_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final store = TakeStoreRepository.open(takesDir: dir);
      addTearDown(store.close);
      _seedTake(store, 'walk_lidar_01', complete: true, withLidar: true);
      _seedTake(store, 'drop_local_02', complete: false);

      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = TakesViewModel(takeStore: store, link: link, camera: camera);
      addTearDown(vm.dispose);

      await tester.pumpWidget(_wrap(TakesView(viewModel: vm)));

      expect(find.text('Saved Takes'), findsOneWidget);
      expect(find.textContaining('2 takes -'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('LiDAR'), findsOneWidget);
      expect(find.text('1080p60'), findsNWidgets(2));
      expect(find.text('back-wide'), findsNWidgets(2));

      await link.connect(
        PairingRecord(
          address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=3',
          pcName: 'PC',
          host: '192.168.1.20',
          key: 'k',
          fingerprint: 'a' * 64,
        ),
        const <String, Object?>{},
      );
      await tester.pump();
      expect(find.text('Linked'), findsOneWidget);
      expect(find.text('Offline'), findsNothing);
    },
  );

  final viewports = <(String, Size, double)>[
    ('Android Compact 360x780', const Size(360, 780), 1.0),
    ('iPhone 16 Pro 393x852', const Size(393, 852), 1.0),
    ('Android Compact 360x780 at 1.6x text scale', const Size(360, 780), 1.6),
    ('iPhone 16 Pro 393x852 at 1.6x text scale', const Size(393, 852), 1.6),
  ];

  for (final (name, size, scale) in viewports) {
    testWidgets('TakesView renders with zero overflow on $name', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final dir = Directory.systemTemp.createTempSync('aimcam_takes_vp_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final store = TakeStoreRepository.open(takesDir: dir);
      addTearDown(store.close);
      _seedTake(
        store,
        'walk_lidar_very_long_take_name_01',
        complete: true,
        withLidar: true,
      );
      _seedTake(store, 'drop_local_interrupted_02', complete: false);

      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      await link.connect(
        PairingRecord(
          address: 'https://192.168.1.20:47613/?key=k&fp=${'a' * 64}&v=3',
          pcName: 'PC',
          host: '192.168.1.20',
          key: 'k',
          fingerprint: 'a' * 64,
        ),
        const <String, Object?>{},
      );
      final vm = TakesViewModel(takeStore: store, link: link, camera: camera);
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        _wrap(TakesView(viewModel: vm), textScaler: TextScaler.linear(scale)),
      );
      link.emit(
        const LinkUploadStarted(
          take: 'walk_lidar_very_long_take_name_01',
          ackSeq: 3,
          totalSeq: 5,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('takes.uploadingCard')), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
    });
  }
}
