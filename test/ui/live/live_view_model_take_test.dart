import 'dart:async';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/link_events.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

final _config = CameraConfig(
  lens: 'back-wide',
  width: 3840,
  height: 2160,
  fps: 60,
  mbps: 80,
  keyIntervalS: 1,
);

final _cap = CameraControls(shutterMode: 'cap', shutterCapS: 0.004);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  late FakeCameraBackend camera;
  late FakeLinkClient link;
  late LiveViewModel vm;

  setUp(() {
    camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    link = FakeLinkClient();
    vm = LiveViewModel(camera: camera, link: link, store: MemoryPairingStore());
  });

  tearDown(() async {
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test('a record from AImation asks the camera for a key frame', () async {
    await vm.start();
    link.emit(const LinkRecord('take-1'));
    await _settle();
    expect(
      camera.calls.last,
      'keyFrame',
      reason: 'a take starts at a key frame made at once',
    );
    expect(
      vm.state.isRecording,
      isTrue,
      reason: 'Live shows the take recording',
    );
  });

  test(
    'a welcome naming an active take asks the camera for a key frame',
    () async {
      await vm.start();
      link.emit(const LinkWelcome(pcName: 'PC', activeTake: 'take-1'));
      await _settle();
      expect(
        camera.calls.last,
        'keyFrame',
        reason: 'a resumed take starts at a key frame',
      );
    },
  );

  test('a welcome with no take asks for no key frame', () async {
    await vm.start();
    link.emit(const LinkWelcome(pcName: 'PC'));
    await _settle();
    expect(
      camera.calls,
      isNot(contains('keyFrame')),
      reason: 'no take, no key frame',
    );
  });

  test('a set during a configure runs after it, in order of arrival', () async {
    await vm.start();
    camera.calls.clear();
    final gate = Completer<void>();
    camera.configureGate = gate;
    link.emit(LinkConfigure(_config));
    link.emit(LinkSet(_cap));
    await _settle();
    expect(camera.calls, <String>[
      'configure',
    ], reason: 'the set waits for the configure');
    gate.complete();
    await _settle();
    expect(camera.calls, <String>[
      'configure',
      'set',
    ], reason: 'the set runs once the configure ends');
    expect(link.sentSettings, hasLength(2), reason: 'both answer settings');
  });

  test('a set during the first configure runs after the camera starts, so the cap is applied last', () async {
    link.emit(LinkConfigure(_config));
    final gate = Completer<void>();
    camera.configureGate = gate;
    final started = vm.start();
    await _settle();
    link.emit(LinkSet(_cap));
    await _settle();
    gate.complete();
    await started;
    await _settle();
    expect(camera.calls, <String>[
      'configure',
      'start',
      'set',
    ], reason: 'the cap is set after the format change and the session start');
  });

  test(
    'a set AImation sent before Live listened is applied after the configure',
    () async {
      link.emit(LinkConfigure(_config));
      link.emit(LinkSet(_cap));
      await vm.start();
      await _settle();
      expect(
        camera.calls,
        <String>['configure', 'start', 'set'],
        reason: 'the cached set runs behind the cached configure and the start',
      );
      expect(link.sentSettings, hasLength(2), reason: 'both answer settings');
    },
  );

  test(
    'a set cached with no configure runs after the capture starts',
    () async {
      link.emit(LinkSet(_cap));
      await vm.start();
      await _settle();
      expect(camera.calls, <String>[
        'start',
        'set',
      ], reason: 'the cached set is not lost');
    },
  );
}
