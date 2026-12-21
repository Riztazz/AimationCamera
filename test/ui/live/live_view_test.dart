import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('LiveView shows sent rows, REC badge, and cue flash', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 50),
    );
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);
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

    expect(
      find.text('Sending to DESKTOP'),
      findsOneWidget,
      reason: 'Live header names the PC',
    );
    expect(
      find.text('H.264 High, 1 key frame a second'),
      findsOneWidget,
      reason: 'Live status box shows codec rule',
    );
    expect(find.text('Settings'), findsOneWidget, reason: 'Settings button');
    expect(
      find.text('Disconnect'),
      findsOneWidget,
      reason: 'Disconnect button',
    );

    link.emit(const LinkRecord('take-1'));
    link.emit(const LinkCue(CueCountdown(3)));
    await tester.pump();

    expect(
      find.text('REC 0:00'),
      findsOneWidget,
      reason: 'REC badge appears when recording starts',
    );
    expect(
      find.text('3'),
      findsOneWidget,
      reason: 'amber countdown cue displays the countdown number',
    );

    await vm.disconnect();
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets('LiveView shows link error message and fix when refused', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final vm = LiveViewModel(
      camera: camera,
      link: link,
      store: MemoryPairingStore(),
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

    link.emit(
      const LinkError(
        id: 'camera.app.busy',
        message: 'Another phone is linked.',
        fix: 'Close the other phone.',
      ),
    );
    link.emit(const LinkDisconnected('Link closed by AImation.'));
    await tester.pump();

    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Another phone is linked.'), findsOneWidget);
    expect(find.text('Close the other phone.'), findsOneWidget);

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets('LiveView shows disconnect reason when no link error arrived', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    final link = FakeLinkClient();
    final vm = LiveViewModel(
      camera: camera,
      link: link,
      store: MemoryPairingStore(),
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

    link.emit(const LinkDisconnected('Link closed by AImation.'));
    await tester.pump();

    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('Link closed by AImation.'), findsOneWidget);
    expect(
      find.text('Tap Disconnect, then Reconnect on the Pair screen.'),
      findsOneWidget,
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets(
    'LiveView wraps root in PopScope(canPop: false) so back/swipe pop cannot bypass Disconnect',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      final link = FakeLinkClient();
      final vm = LiveViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      await vm.start();

      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('Pair root')),
        ),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => LiveView(
            viewModel: vm,
            onOpenSettings: () {},
            onDisconnected: () => navKey.currentState!.pop(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final popScope = tester.widget<PopScope>(find.byType(PopScope));
      expect(popScope.canPop, isFalse);

      await navKey.currentState!.maybePop();
      await tester.pumpAndSettle();
      expect(
        navKey.currentState!.canPop(),
        isTrue,
        reason: 'LiveView route stays on the stack when maybePop is invoked',
      );
      expect(find.byType(LiveView), findsOneWidget);

      await vm.disconnect();
      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );
}
