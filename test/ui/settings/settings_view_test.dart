import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/settings/settings_view.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('SettingsView shows Design 451 sections and probe entry', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = SettingsViewModel(camera: camera, link: link, store: store);
    await vm.init();

    var probeOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsView(
          viewModel: vm,
          onOpenProbe: () => probeOpened = true,
        ),
      ),
    );

    expect(
      find.text('THIS PHONE SENDS'),
      findsOneWidget,
      reason: 'THIS PHONE SENDS section header shown',
    );
    expect(
      find.text('ON THIS PHONE'),
      findsOneWidget,
      reason: 'ON THIS PHONE section header shown',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings.handsFreeClapToggle')),
      100,
    );
    expect(
      find.byKey(const Key('settings.handsFreeClapToggle')),
      findsOneWidget,
      reason: 'opt-in hands-free double-clap toggle shown under ON THIS PHONE',
    );
    expect(
      find.byKey(const Key('settings.offlineFlashTorchToggle')),
      findsOneWidget,
      reason: 'offline torch flash toggle shown when device reports torch',
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('settings.offlineDepthToggle')),
      100,
    );
    expect(
      find.byKey(const Key('settings.offlineDepthToggle')),
      findsOneWidget,
      reason: 'offline LiDAR depth toggle shown when back-wide reports depth',
    );
    await tester.scrollUntilVisible(find.text('FOUND, NOT USED YET'), 100);
    expect(
      find.text('FOUND, NOT USED YET'),
      findsOneWidget,
      reason: 'FOUND, NOT USED YET section header shown',
    );
    await tester.scrollUntilVisible(find.text('HEVC encoder'), 100);
    expect(
      find.text('HEVC encoder'),
      findsOneWidget,
      reason: 'unused HEVC encoder shown as grey text',
    );
    await tester.scrollUntilVisible(find.text('SET FROM AIMATION'), 100);
    expect(
      find.text('SET FROM AIMATION'),
      findsOneWidget,
      reason: 'SET FROM AIMATION section header shown',
    );
    expect(
      find.text('Lens, mode, shutter, ISO, focus, colour.'),
      findsOneWidget,
      reason: 'SET FROM AIMATION description matches Design 451',
    );
    await tester.scrollUntilVisible(
      find.text('app $appVersion  protocol $protocolVersion'),
      100,
    );
    expect(
      find.text('app $appVersion  protocol $protocolVersion'),
      findsOneWidget,
      reason: 'footer shows app version and protocol version',
    );

    await tester.tap(find.text('Hardware probe (C1)'));
    await tester.pump();
    expect(
      probeOpened,
      isTrue,
      reason: 'Hardware probe button stays reachable from Settings',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets('SettingsView always shows expiry days in the footer when set', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend()..expiresDaysValue = 6;
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = SettingsViewModel(camera: camera, link: link, store: store);
    await vm.init();

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsView(viewModel: vm, onOpenProbe: () {}),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('This app expires in 6 days'),
      100,
    );
    expect(
      find.text('This app expires in 6 days'),
      findsOneWidget,
      reason: 'Settings footer always displays remaining expiry days',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });
}
