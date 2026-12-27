import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/pair/pair_view.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:aimation_camera/ui/theme/studio_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final viewports = <(String, Size)>[
    ('Android Compact 360x780', const Size(360, 780)),
    ('iPhone 16 Pro 393x852', const Size(393, 852)),
    ('Landscape 852x393', const Size(852, 393)),
  ];

  final saved = PairingRecord(
    address: 'https://192.168.1.20:47613/?key=abc&fp=${'a' * 64}&v=1',
    pcName: 'DESKTOP',
    host: '192.168.1.20',
    key: 'abc',
    fingerprint: 'a' * 64,
  );

  for (final (label, size) in viewports) {
    testWidgets(
      'PairView (scanner + saved + expiry) has zero overflow on $label',
      (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final camera = FakeCameraBackend()..expiresDaysValue = 2;
        addTearDown(camera.dispose);
        final link = FakeLinkClient();
        addTearDown(link.dispose);
        final vm = PairViewModel(
          camera: camera,
          link: link,
          store: MemoryPairingStore(pairing: saved),
        );
        addTearDown(vm.dispose);
        await vm.init();

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.dark(),
            home: PairView(
              viewModel: vm,
              useQrScanner: true,
              onPaired: () {},
              onOpenSettings: () {},
              onRecordOffline: () {},
              onOpenTakes: () {},
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('AImation Camera'), findsOneWidget);
        expect(find.text('Reconnect to DESKTOP'), findsOneWidget);
        expect(find.text('Last link: 192.168.1.20'), findsOneWidget);
        expect(find.byKey(const Key('pair.recordOffline')), findsOneWidget);
        expect(find.byKey(const Key('pair.savedTakes')), findsOneWidget);
        expect(find.text('This app expires in 2 days'), findsOneWidget);
      },
    );

    testWidgets(
      'PairView (paste fallback + error) has zero overflow on $label',
      (WidgetTester tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final camera = FakeCameraBackend();
        addTearDown(camera.dispose);
        final link = FakeLinkClient();
        addTearDown(link.dispose);
        final vm = PairViewModel(
          camera: camera,
          link: link,
          store: MemoryPairingStore(pairing: saved),
        );
        addTearDown(vm.dispose);
        await vm.init();
        await vm.pairWithUrl('not-a-valid-url');

        await tester.pumpWidget(
          MaterialApp(
            theme: StudioTheme.dark(),
            home: PairView(
              viewModel: vm,
              useQrScanner: false,
              onPaired: () {},
              onOpenSettings: () {},
              onRecordOffline: () {},
              onOpenTakes: () {},
            ),
          ),
        );
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(find.text('Pairing failed'), findsOneWidget);
        expect(find.text('Pair'), findsOneWidget);
        expect(find.text('Reconnect to DESKTOP'), findsOneWidget);
      },
    );
  }
}
