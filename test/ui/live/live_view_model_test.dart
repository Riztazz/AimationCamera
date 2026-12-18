import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('LiveViewModel tracks frames, record, cue, and link drop', () async {
    final camera = FakeCameraBackend(
      frameInterval: const Duration(milliseconds: 5),
    );
    final link = FakeLinkClient();
    final store = MemoryPairingStore();
    final vm = LiveViewModel(camera: camera, link: link, store: store);

    await vm.start();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(
      vm.state.frameCount,
      greaterThan(0),
      reason: 'fake camera emits frames into LiveViewModel',
    );
    expect(
      link.sentFrames,
      greaterThan(0),
      reason: 'LiveViewModel forwards frames to LinkClient',
    );

    link.emit(const LinkRecord('take-1'));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.isRecording,
      isTrue,
      reason: 'LinkRecord sets isRecording true',
    );

    link.emit(const LinkCue(CueCountdown(3)));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.activeCue,
      isA<CueCountdown>(),
      reason: 'LinkCue activates full-screen cue state',
    );

    link.emit(const LinkDisconnected('Socket closed'));
    await Future<void>.delayed(Duration.zero);
    expect(
      vm.state.isRecording,
      isFalse,
      reason: 'disconnect clears isRecording',
    );
    expect(
      vm.state.disconnectedReason,
      'Socket closed',
      reason: 'disconnect reason is preserved',
    );

    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });
}
