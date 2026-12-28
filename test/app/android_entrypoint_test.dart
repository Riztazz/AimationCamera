import 'dart:io';

import 'package:aimation_camera/app/app.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/main.dart' as entry;
import 'package:aimation_camera/ui/live/live_aim_box.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('parseAppEntryArgs', () {
    test('returns defaults when no flags are passed', () {
      final parsed = entry.parseAppEntryArgs(const <String>[]);
      expect(parsed.takesDir, isNull);
      expect(parsed.aimHandlesRotation, isFalse);
    });

    test('parses --takes-dir and --aim-handles-rotation flags', () {
      final parsed = entry.parseAppEntryArgs(const <String>[
        '--takes-dir=/data/user/0/games.reika.aimation/no_backup/takes',
        '--aim-handles-rotation',
      ]);
      expect(
        parsed.takesDir?.path,
        '/data/user/0/games.reika.aimation/no_backup/takes',
      );
      expect(parsed.aimHandlesRotation, isTrue);
    });

    test('ignores empty --takes-dir= and unknown flags', () {
      final parsed = entry.parseAppEntryArgs(const <String>[
        '--takes-dir=',
        '--unknown-flag',
      ]);
      expect(parsed.takesDir, isNull);
      expect(parsed.aimHandlesRotation, isFalse);
    });
  });

  group('resolveTakesDirectory on Android', () {
    test('falls back to <systemTemp.parent>/no_backup/takes when no override is set', () {
      final sep = Platform.pathSeparator;
      final resolved = resolveTakesDirectory(
        isIosOverride: false,
        isAndroidOverride: true,
        envOverride: const <String, String>{'LOCALAPPDATA': 'C:/Ignored'},
      );
      expect(
        resolved.path,
        '${Directory.systemTemp.parent.path}${sep}no_backup${sep}takes',
      );
    });

    test('prefers explicit override on Android', () {
      final custom = Directory('/data/user/0/app/no_backup/custom_takes');
      final resolved = resolveTakesDirectory(
        override: custom,
        isIosOverride: false,
        isAndroidOverride: true,
      );
      expect(resolved.path, custom.path);
    });
  });

  testWidgets('AimationCameraApp threads aimHandlesRotation into LiveAimBox', (
    WidgetTester tester,
  ) async {
    final takesDir = Directory.systemTemp.createTempSync('aimcam_rot_');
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
        useQrScanner: false,
        aimHandlesRotation: true,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('pair.recordOffline')));
    await tester.pumpAndSettle();

    final aimBox = tester.widget<LiveAimBox>(find.byType(LiveAimBox));
    expect(aimBox.handlesCropAndRotation, isTrue);

    await tester.tap(find.byKey(const Key('live.disconnectButton')));
    await tester.pumpAndSettle();
  });
}
