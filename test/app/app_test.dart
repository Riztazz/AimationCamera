import 'package:aimation_camera/app/app.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
}
