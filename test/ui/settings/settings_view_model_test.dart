import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/settings/settings_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'SettingsViewModel removes disabled capability from the next hello',
    () async {
      final camera = FakeCameraBackend();
      final link = FakeLinkClient();
      final store = MemoryPairingStore();
      final vm = SettingsViewModel(camera: camera, link: link, store: store);

      await vm.init();
      expect(
        vm.state.notUsedYetLabels,
        containsAll(<String>[
          'LiDAR depth',
          'HEVC encoder',
          'Second camera at once',
        ]),
        reason: 'notUsedYet labels match fake iPhone scan',
      );

      final pairing = PairingRecord(
        address: 'https://192.168.1.20:47613/?key=k&fp=${'0' * 64}&v=1',
        pcName: 'DESKTOP',
        host: '192.168.1.20',
        key: 'k',
        fingerprint: '0' * 64,
      );
      await link.connect(pairing, const <String, Object?>{});

      await vm.setSendCameraMatrix(false);
      await vm.setSendImu(false);

      final lenses = link.lastHello!['lenses']! as List<Object?>;
      final firstLens = lenses.first! as Map<String, Object?>;
      expect(
        firstLens['intrinsics'],
        'none',
        reason: 'turning off Camera matrix removes intrinsics from hello',
      );
      final imu = link.lastHello!['imu']! as Map<String, Object?>;
      expect(
        imu['gravity'],
        isFalse,
        reason: 'turning off Gravity and gyroscope disables gravity in hello',
      );
      expect(
        imu['gyro_hz'],
        0,
        reason: 'turning off Gravity and gyroscope sets gyro_hz to 0',
      );

      vm.dispose();
      await camera.dispose();
      await link.dispose();
    },
  );
}
