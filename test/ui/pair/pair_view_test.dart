import 'dart:async';
import 'dart:io';

import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/data/take_store_repository.dart';
import 'package:aimation_camera/ui/pair/pair_view.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

void main() {
  testWidgets('PairView shows instruction, paste field, and Reconnect button', (
    WidgetTester tester,
  ) async {
    final saved = PairingRecord(
      address: 'https://192.168.1.20:47613/?key=abc&fp=${'a' * 64}&v=1',
      pcName: 'DESKTOP',
      host: '192.168.1.20',
      key: 'abc',
      fingerprint: 'a' * 64,
    );
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore(pairing: saved);
    final vm = PairViewModel(camera: camera, link: link, store: store);
    await vm.init();

    var pairedCalled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: PairView(
          viewModel: vm,
          useQrScanner: false,
          onPaired: () => pairedCalled = true,
          onOpenSettings: () {},
        ),
      ),
    );

    expect(
      find.text('Point at the QR code in AImation'),
      findsOneWidget,
      reason: 'Direction A Pair instruction text is shown',
    );
    expect(
      find.text('Studio -> Record -> Phone'),
      findsOneWidget,
      reason: 'Direction A Pair hint path is shown',
    );
    expect(
      find.text('Reconnect to DESKTOP'),
      findsOneWidget,
      reason: 'saved pairing shows Reconnect button',
    );
    expect(
      find.text('Last link: 192.168.1.20'),
      findsOneWidget,
      reason: 'saved pairing shows Last link IP',
    );
    expect(
      find.textContaining('expires in'),
      findsNothing,
      reason: 'expiry line is hidden while expiresDays is null',
    );

    await tester.tap(find.text('Reconnect to DESKTOP'));
    await tester.pumpAndSettle();
    expect(pairedCalled, isTrue, reason: 'Reconnect triggers onPaired');

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  testWidgets(
    'PairView shows expiry warning only when 3 days or fewer remain',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend()..expiresDaysValue = 6;
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = PairViewModel(camera: camera, link: link, store: store);
      await vm.init();

      await tester.pumpWidget(
        MaterialApp(
          home: PairView(
            viewModel: vm,
            useQrScanner: false,
            onPaired: () {},
            onOpenSettings: () {},
          ),
        ),
      );
      expect(
        find.textContaining('expires in'),
        findsNothing,
        reason: '6 days left does not warn on Pair',
      );

      camera.expiresDaysValue = 3;
      await vm.init();
      await tester.pump();
      expect(
        find.text('This app expires in 3 days'),
        findsOneWidget,
        reason: '3 days left warns on Pair',
      );

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  testWidgets(
    'PairView accepts a new QR scan after Disconnect resets pairing',
    (WidgetTester tester) async {
      final qr = 'https://192.168.1.20:47613/?key=abc&fp=${'a' * 64}&v=1';
      final camera = FakeCameraBackend();
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = PairViewModel(camera: camera, link: link, store: store);

      var pairedCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: PairView(
            viewModel: vm,
            useQrScanner: true,
            onPaired: () => pairedCount++,
            onOpenSettings: () {},
          ),
        ),
      );

      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      final capture = BarcodeCapture(
        barcodes: <Barcode>[Barcode(rawValue: qr)],
      );

      scanner.onDetect?.call(capture);
      await tester.pumpAndSettle();
      expect(pairedCount, 1, reason: 'first QR scan pairs and opens Live');
      expect(vm.state.isPaired, isTrue);

      vm.resetPaired();
      await tester.pump();

      final scannerAfter = tester.widget<MobileScanner>(
        find.byType(MobileScanner),
      );
      scannerAfter.onDetect?.call(capture);
      await tester.pumpAndSettle();
      expect(
        pairedCount,
        2,
        reason: 'after Disconnect resets pairing, a new QR scan pairs again',
      );

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );

  testWidgets(
    'PairView shows Record Offline button and live Saved Takes (N) badge count',
    (WidgetTester tester) async {
      final dir = Directory.systemTemp.createTempSync('aimcam_pair_takes_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final takeStore = TakeStoreRepository.open(takesDir: dir);
      addTearDown(takeStore.close);

      final camera = FakeCameraBackend();
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = PairViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
        takeStore: takeStore,
      );
      addTearDown(vm.dispose);
      await vm.init();

      var offlineTapped = false;
      var takesTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: PairView(
            viewModel: vm,
            useQrScanner: false,
            onPaired: () {},
            onOpenSettings: () {},
            onRecordOffline: () => offlineTapped = true,
            onOpenTakes: () => takesTapped = true,
          ),
        ),
      );

      expect(find.text('Record Offline'), findsOneWidget);
      expect(find.text('Saved Takes (0)'), findsOneWidget);

      takeStore.store.startTake('take-a', isLive: false);
      takeStore.store.finishTake('take-a', complete: true);
      await tester.pump();
      expect(
        find.text('Saved Takes (1)'),
        findsOneWidget,
        reason: 'Saved Takes badge updates live when a take finishes',
      );

      await tester.tap(find.byKey(const Key('pair.recordOffline')));
      await tester.pump();
      expect(offlineTapped, isTrue);

      await tester.tap(find.byKey(const Key('pair.savedTakes')));
      await tester.pump();
      expect(takesTapped, isTrue);
    },
  );

  testWidgets(
    'PairView unmounts MobileScanner when covered by another route and remounts on return',
    (WidgetTester tester) async {
      final observer = RouteObserver<ModalRoute<void>>();
      final camera = FakeCameraBackend();
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = PairViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: <NavigatorObserver>[observer],
          home: PairView(
            viewModel: vm,
            useQrScanner: true,
            routeObserver: observer,
            onPaired: () {},
            onOpenSettings: () {},
          ),
        ),
      );
      await tester.pump();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'MobileScanner is mounted while PairView is the top route',
      );

      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Covered')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner unmounts while another route covers PairView',
      );

      nav.pop();
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'MobileScanner remounts once PairView returns to the top route',
      );
    },
  );

  testWidgets(
    'PairView awaits MobileScannerController.stop before invoking onPaired and onRecordOffline',
    (WidgetTester tester) async {
      final qr = 'https://192.168.1.20:47613/?key=abc&fp=${'a' * 64}&v=1';
      final camera = FakeCameraBackend();
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = PairViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      final controller = _FakeScannerController();
      addTearDown(controller.dispose);
      final events = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          home: PairView(
            viewModel: vm,
            useQrScanner: true,
            scannerController: controller,
            onPaired: () => events.add('onPaired'),
            onRecordOffline: () => events.add('onRecordOffline'),
            onOpenSettings: () {},
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(MobileScanner), findsOneWidget);

      // Gate stop() behind a completer during QR pairing.
      final pairStop = Completer<void>();
      controller.pendingStop = pairStop;
      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      scanner.onDetect?.call(
        BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: qr)]),
      );
      await tester.pump();
      await tester.pump();
      expect(
        controller.stopCalls,
        1,
        reason: 'stop() is called after pairing succeeds',
      );
      expect(
        events,
        isEmpty,
        reason: 'onPaired waits until controller.stop() completes',
      );

      pairStop.complete();
      await tester.pumpAndSettle();
      expect(
        events,
        <String>['onPaired'],
        reason: 'onPaired fires immediately after controller.stop() completes',
      );

      vm.resetPaired();
      await tester.pump();

      // Gate stop() behind a completer during Record Offline tap.
      final offlineStop = Completer<void>();
      controller.pendingStop = offlineStop;
      await tester.tap(find.byKey(const Key('pair.recordOffline')));
      await tester.pump();
      expect(
        controller.stopCalls,
        2,
        reason: 'stop() is called when Record Offline is tapped',
      );
      expect(events, <String>[
        'onPaired',
      ], reason: 'onRecordOffline waits until controller.stop() completes');

      offlineStop.complete();
      await tester.pumpAndSettle();
      expect(events, <String>[
        'onPaired',
        'onRecordOffline',
      ], reason: 'onRecordOffline fires after controller.stop() completes');
    },
  );

  testWidgets(
    'PairView reparents MobileScanner on portrait <-> landscape rotation without calling stop() and shows exact appVersion',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final camera = FakeCameraBackend();
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final vm = PairViewModel(
        camera: camera,
        link: link,
        store: MemoryPairingStore(),
      );
      addTearDown(vm.dispose);

      final controller = _FakeScannerController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PairView(
            viewModel: vm,
            useQrScanner: true,
            scannerController: controller,
            onPaired: () {},
            onOpenSettings: () {},
          ),
        ),
      );
      await tester.pump();

      expect(
        find.text('v$appVersion - proto $protocolVersion'),
        findsOneWidget,
        reason: 'PairHeader displays appVersion directly without spoofing',
      );
      final portraitState = tester.state(find.byType(MobileScanner));
      expect(controller.stopCalls, 0);

      // Rotate to landscape (852x393).
      tester.view.physicalSize = const Size(852, 393);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        controller.stopCalls,
        0,
        reason: 'rotating to landscape reparents MobileScanner without stop()',
      );
      expect(
        identical(tester.state(find.byType(MobileScanner)), portraitState),
        isTrue,
        reason: 'MobileScannerState instance is preserved across rotation',
      );

      // Rotate back to portrait (393x852).
      tester.view.physicalSize = const Size(393, 852);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        controller.stopCalls,
        0,
        reason: 'rotating back to portrait keeps scanner alive without stop()',
      );
      expect(
        identical(tester.state(find.byType(MobileScanner)), portraitState),
        isTrue,
      );
    },
  );

  testWidgets('PairView enables MobileScanner by default on Android', (
    WidgetTester tester,
  ) async {
    final camera = FakeCameraBackend();
    addTearDown(camera.dispose);
    final link = FakeLinkClient();
    addTearDown(link.dispose);
    final vm = PairViewModel(
      camera: camera,
      link: link,
      store: MemoryPairingStore(),
    );
    addTearDown(vm.dispose);
    final controller = _FakeScannerController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: PairView(
          viewModel: vm,
          scannerController: controller,
          onPaired: () {},
          onOpenSettings: () {},
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byType(MobileScanner),
      findsOneWidget,
      reason: 'Android enables the QR scanner by default without override',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

final class _FakeScannerController extends MobileScannerController {
  _FakeScannerController() : super(autoStart: true);

  int startCalls = 0;
  int stopCalls = 0;
  Completer<void>? pendingStop;

  @override
  Future<void> start({
    CameraFacing? cameraDirection,
    CameraLensType? cameraLensType,
  }) async {
    startCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    final gate = pendingStop;
    pendingStop = null;
    if (gate != null) {
      await gate.future;
    }
  }
}
