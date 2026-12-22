import 'dart:async';
import 'dart:io';

import 'package:aimation_camera/app/app.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

void main() {
  testWidgets(
    'AimationCameraApp disposes its owned LinkRepository on unmount',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final store = MemoryPairingStore();
      final repo = LinkRepository(
        readDeviceStatus: camera.deviceStatus,
        readHostTimeNs: camera.hostTimeNs,
      );
      var streamClosed = false;
      final sub = repo.events.listen(null, onDone: () => streamClosed = true);
      addTearDown(sub.cancel);

      await tester.pumpWidget(
        AimationCameraApp(
          cameraBackend: camera,
          pairingStore: store,
          createLink: () => repo,
        ),
      );
      await tester.pump();
      expect(
        streamClosed,
        isFalse,
        reason: 'repository stays open while mounted',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        streamClosed,
        isTrue,
        reason:
            'unmounting AimationCameraApp disposes the owned LinkRepository',
      );
    },
  );

  testWidgets(
    'AimationCameraApp does not dispose an injected linkClient on unmount',
    (WidgetTester tester) async {
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final store = MemoryPairingStore();
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      var streamClosed = false;
      final sub = link.events.listen(null, onDone: () => streamClosed = true);
      addTearDown(sub.cancel);

      await tester.pumpWidget(
        AimationCameraApp(
          cameraBackend: camera,
          linkClient: link,
          pairingStore: store,
        ),
      );
      await tester.pump();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(
        streamClosed,
        isFalse,
        reason: 'caller-owned linkClient is not disposed by AimationCameraApp',
      );
    },
  );

  testWidgets(
    'AimationCameraApp unmounts MobileScanner on Live, Offline, Takes, Settings, and Probe and restarts it on Pair',
    (WidgetTester tester) async {
      final takesDir = Directory.systemTemp.createTempSync('aimcam_app_nav_');
      addTearDown(() {
        if (takesDir.existsSync()) takesDir.deleteSync(recursive: true);
      });
      final camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
      addTearDown(camera.dispose);
      final link = FakeLinkClient();
      addTearDown(link.dispose);
      final store = MemoryPairingStore();
      final scannerController = _FakeScannerController();
      addTearDown(scannerController.dispose);

      await tester.pumpWidget(
        AimationCameraApp(
          cameraBackend: camera,
          linkClient: link,
          pairingStore: store,
          takesDir: takesDir,
          useQrScanner: true,
          scannerController: scannerController,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'PairView mounts MobileScanner when visible on top',
      );

      // 1. Pair -> Live (QR scan) -> Disconnect -> Pair
      final qr = 'https://192.168.1.20:47613/?key=abc&fp=${'a' * 64}&v=1';
      final liveStop = Completer<void>();
      scannerController.pendingStop = liveStop;
      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      scanner.onDetect?.call(
        BarcodeCapture(barcodes: <Barcode>[Barcode(rawValue: qr)]),
      );
      await tester.pump();
      await tester.pump();
      expect(
        find.byKey(const Key('live.disconnectButton')),
        findsNothing,
        reason:
            'LiveView does not open before scannerController.stop() completes',
      );

      liveStop.complete();
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('live.disconnectButton')),
        findsOneWidget,
        reason: 'QR scan navigates to LiveView once scanner stop completes',
      );
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner unmounts while LiveView is on top',
      );

      await tester.tap(find.byKey(const Key('live.disconnectButton')));
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'MobileScanner remounts after disconnecting back to PairView',
      );

      // 2. Pair -> Offline Live -> Done -> Pair
      await tester.tap(find.byKey(const Key('pair.recordOffline')));
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner unmounts while Offline LiveView is on top',
      );

      await tester.tap(find.byKey(const Key('live.disconnectButton')));
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'MobileScanner remounts after exiting Offline LiveView',
      );

      // 3. Pair -> Saved Takes -> Pop -> Pair
      await tester.tap(find.byKey(const Key('pair.savedTakes')));
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner unmounts while TakesView is on top',
      );

      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason: 'MobileScanner remounts after popping TakesView',
      );

      // 4. Pair -> Settings -> Probe -> Settings -> Pair
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner unmounts while SettingsView is on top',
      );

      final probeButton = find.text('Hardware probe (C1)');
      await tester.scrollUntilVisible(
        probeButton,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(probeButton);
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner stays unmounted while ProbeView is on top',
      );

      nav.pop();
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsNothing,
        reason: 'MobileScanner stays unmounted when Probe pops to SettingsView',
      );

      nav.pop();
      await tester.pumpAndSettle();
      expect(
        find.byType(MobileScanner),
        findsOneWidget,
        reason:
            'MobileScanner remounts when SettingsView pops back to PairView',
      );
    },
  );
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
