import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/settings/settings_view.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:aimation_camera/ui/theme/studio_tokens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' show Ok, Result, SettingsMessage;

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
    'SettingsView omits THIS PHONE SENDS when all three capabilities are false and omits expiry when null',
    (WidgetTester tester) async {
      final camera = _ReportCamera(
        const CapabilityReport(
          platform: 'android',
          model: 'Pixel 9',
          os: '15',
          name: 'Pixel',
          expiresDays: null,
          hasCameraMatrix: false,
          hasImu: false,
          hasTorch: false,
          hasDepth: false,
          notUsedYetLabels: <String>[],
          rawHello: <String, Object?>{},
        ),
      );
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
        _wrap(SettingsView(viewModel: vm, onOpenProbe: () {})),
      );

      expect(find.text('THIS PHONE SENDS'), findsNothing);
      expect(find.text('ON THIS PHONE'), findsOneWidget);
      expect(find.text('FOUND, NOT USED YET'), findsOneWidget);
      expect(find.text('None'), findsOneWidget);
      expect(find.byKey(const Key('settings.expiryFooter')), findsNothing);
    },
  );

  testWidgets(
    'SettingsView styles expiry footer in warning amber at <= 3 days',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend()..expiresDaysValue = 2;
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
        _wrap(SettingsView(viewModel: vm, onOpenProbe: () {})),
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('settings.expiryFooter')),
        120,
      );
      final expiryText = tester.widget<Text>(
        find.text('This app expires in 2 days'),
      );
      expect(expiryText.style?.color, StudioTokens.dark.warning);
    },
  );

  final viewports = <(String, Size, double)>[
    ('Android Compact 360x780', const Size(360, 780), 1.0),
    ('iPhone 16 Pro 393x852', const Size(393, 852), 1.0),
    ('Android Compact 360x780 at 1.6x text scale', const Size(360, 780), 1.6),
    ('iPhone 16 Pro 393x852 at 1.6x text scale', const Size(393, 852), 1.6),
  ];

  for (final (name, size, scale) in viewports) {
    testWidgets('SettingsView renders with zero overflow on $name', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final camera = FakeCameraBackend()..expiresDaysValue = 3;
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
        _wrap(
          SettingsView(viewModel: vm, onOpenProbe: () {}),
          textScaler: TextScaler.linear(scale),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.scrollUntilVisible(
        find.byKey(const Key('settings.expiryFooter')),
        120,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Hardware probe (C1)'), findsOneWidget);
      expect(find.text('This app expires in 3 days'), findsOneWidget);
    });
  }
}

final class _ReportCamera implements CameraBackend {
  _ReportCamera(this._report);

  final CapabilityReport _report;
  final FakeCameraBackend _inner = FakeCameraBackend();

  @override
  Future<Result<CapabilityReport>> scan() async => Ok(_report);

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
  Stream<Result<EncodedFrame>> get frames => _inner.frames;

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
  Future<Result<int?>> expiresDays() async => Ok(_report.expiresDays);

  Future<void> dispose() => _inner.dispose();
}
