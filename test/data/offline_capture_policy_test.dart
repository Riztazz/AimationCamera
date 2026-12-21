import 'dart:io';

import 'package:aimation_camera/app/app.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/offline_capture_policy.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

void main() {
  group('resolveTakesDirectory', () {
    test('uses Application Support/takes inside HOME on iOS', () {
      final dir = resolveTakesDirectory(
        isIosOverride: true,
        envOverride: const <String, String>{
          'HOME': '/var/mobile/Containers/Data/Application/ABC',
        },
      );
      expect(
        dir.path,
        '/var/mobile/Containers/Data/Application/ABC/Library/Application Support/takes',
      );
    });

    test('uses LOCALAPPDATA/AimationCamera/takes on non-iOS', () {
      final dir = resolveTakesDirectory(
        isIosOverride: false,
        envOverride: const <String, String>{
          'LOCALAPPDATA': r'C:\Users\demo\AppData\Local',
        },
      );
      expect(
        dir.path,
        contains('AimationCamera${Platform.pathSeparator}takes'),
      );
    });

    test('honours injectable override directory', () {
      final custom = Directory('${Directory.systemTemp.path}/custom_takes');
      expect(resolveTakesDirectory(override: custom).path, custom.path);
    });
  });

  group('offline lens and mode policy', () {
    test(
      'selectDefaultOfflineLens prefers back-wide then nearest 26 mm back lens',
      () {
        final lensesWithWide = <pl.Lens>[
          _lens(id: 'back-ultra', position: 'back', focal35Mm: 13),
          _lens(id: 'back-wide', position: 'back', focal35Mm: 24),
          _lens(id: 'back-tele', position: 'back', focal35Mm: 77),
        ];
        expect(selectDefaultOfflineLens(lensesWithWide).id, 'back-wide');

        final lensesWithoutWide = <pl.Lens>[
          _lens(id: 'front-wide', position: 'front', focal35Mm: 26),
          _lens(id: 'back-ultra', position: 'back', focal35Mm: 13),
          _lens(id: 'back-main', position: 'back', focal35Mm: 28),
          _lens(id: 'back-tele', position: 'back', focal35Mm: 77),
        ];
        expect(
          selectDefaultOfflineLens(lensesWithoutWide).id,
          'back-main',
          reason: 'falls back to back lens nearest 26 mm',
        );
      },
    );

    test(
      'buildOfflineModes excludes 2160p60 and caps bitrate at 50 Mbit/s',
      () {
        final lens = _lens(
          id: 'back-wide',
          position: 'back',
          focal35Mm: 26,
          modes: const <pl.VideoMode>[
            pl.VideoMode(
              widthPx: 1920,
              heightPx: 1080,
              fps: <int>[30, 60, 120],
            ),
            pl.VideoMode(widthPx: 3840, heightPx: 2160, fps: <int>[30, 60]),
          ],
        );
        final modes = buildOfflineModes(lens, maxEncoderMbps: 120);
        expect(
          modes.any((m) => m.height == 2160 && m.fps == 60),
          isFalse,
          reason: '2160p60 is excluded from offline recording',
        );
        expect(
          modes.every((m) => m.mbps <= maxOfflineMbps),
          isTrue,
          reason: 'offline bitrate ceiling is 50 Mbit/s',
        );
        final picked = selectDefaultOfflineMode(modes);
        expect(picked.width, 1920);
        expect(picked.height, 1080);
        expect(picked.fps, 60);
        expect(picked.mbps, 24);
      },
    );

    test('selectDefaultOfflineMode falls back 1080p30 then 2160p30', () {
      final only1080p30And4k30 = <OfflineModeOption>[
        const OfflineModeOption(width: 1920, height: 1080, fps: 30, mbps: 16),
        const OfflineModeOption(width: 3840, height: 2160, fps: 30, mbps: 50),
      ];
      expect(selectDefaultOfflineMode(only1080p30And4k30).label, '1080p30');

      final only4k30 = <OfflineModeOption>[
        const OfflineModeOption(width: 3840, height: 2160, fps: 30, mbps: 50),
      ];
      final picked4k = selectDefaultOfflineMode(only4k30);
      expect(picked4k.label, '2160p30');
      expect(picked4k.mbps, 50);
    });

    test(
      'estimateRemainingRecordSeconds accounts for 512 MB low-space floor',
      () {
        expect(
          estimateRemainingRecordSeconds(freeStorageMb: 512, mbps: 24),
          0,
          reason: '512 MB is reserved for auto-stop floor',
        );
        // 512 MB + 300 MB usable at 24 Mbit/s (3 MB/s) = 100 s.
        expect(
          estimateRemainingRecordSeconds(freeStorageMb: 812, mbps: 24),
          100,
        );
      },
    );
  });

  testWidgets(
    'AimationCameraApp excludes persistent TakeStore root from cloud backup on startup',
    (WidgetTester tester) async {
      final takesDir = Directory.systemTemp.createTempSync('aimcam_backup_');
      addTearDown(() {
        if (takesDir.existsSync()) takesDir.deleteSync(recursive: true);
      });
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);

      await tester.pumpWidget(
        AimationCameraApp(
          cameraBackend: camera,
          linkClient: link,
          pairingStore: MemoryPairingStore(),
          takesDir: takesDir,
        ),
      );
      await tester.pump();

      expect(
        camera.excludedBackupPaths,
        contains(takesDir.path),
        reason: 'app startup excludes TakeStore root from iCloud/cloud backup',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}

pl.Lens _lens({
  required String id,
  required String position,
  required int focal35Mm,
  List<pl.VideoMode> modes = const <pl.VideoMode>[
    pl.VideoMode(widthPx: 1920, heightPx: 1080, fps: <int>[30, 60]),
  ],
}) => pl.Lens(
  id: id,
  label: id,
  position: position,
  sensorOrientationDeg: position == 'front' ? 270 : 90,
  focal35Mm: focal35Mm,
  modes: modes,
  shutterNs: null,
  iso: null,
  focusModes: const <String>['auto', 'locked'],
  whiteBalanceModes: const <String>['auto', 'locked'],
  stabilizationOff: true,
  intrinsics: 'per-frame',
  distortion: false,
  torch: position == 'back',
);
