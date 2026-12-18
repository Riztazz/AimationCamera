import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/pair/pair_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

const _validQr =
    'https://192.168.1.20:47613/?key=secret123'
    '&fp=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef&v=1';

void main() {
  test('PairViewModel pairs with a valid QR URL and saves it', () async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = PairViewModel(camera: camera, link: link, store: store);

    final ok = await vm.pairWithUrl(_validQr);

    expect(ok, isTrue, reason: 'valid QR URL pairs successfully');
    expect(vm.state.isPaired, isTrue, reason: 'state marks paired');
    expect(
      vm.state.savedPairing?.host,
      '192.168.1.20',
      reason: 'saved pairing records host IP',
    );
    expect(
      link.lastHello?['shared'],
      sharedPin,
      reason: 'hello sends the SHARED_PIN define',
    );
    await camera.dispose();
    await link.dispose();
    vm.dispose();
  });

  test('PairViewModel refuses an invalid URL with a plain error', () async {
    final camera = FakeCameraBackend();
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = PairViewModel(camera: camera, link: link, store: store);

    final ok = await vm.pairWithUrl('http://not-https');

    expect(ok, isFalse, reason: 'non-https URL is refused');
    expect(
      vm.state.errorMessage,
      isNotNull,
      reason: 'refusal populates errorMessage',
    );
    expect(vm.state.isPaired, isFalse, reason: 'remains unpaired on refusal');
    await camera.dispose();
    await link.dispose();
    vm.dispose();
  });
}
