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

  test('a configure before record finishes before the take begins and asks for a key frame', () async {
    await vm.start();
    camera.calls.clear();
    final gate = Completer<void>();
    camera.configureGate = gate;

    link.emit(LinkConfigure(_config));
    link.emit(const LinkRecord('take-mode'));
    await _settle();

    expect(camera.calls, <String>[
      'configure',
    ], reason: 'keyFrame waits until the pending configure finishes');
    expect(
      link.begunTakes,
      isEmpty,
      reason: 'take does not begin while configure is still running',
    );

    gate.complete();
    await _settle();

    expect(camera.calls, <String>[
      'configure',
      'startRecording',
      'keyFrame',
    ], reason: 'startRecording and keyFrame run after configure completes');
    expect(link.begunTakes, <String>[
      'take-mode',
    ], reason: 'take begins once configure completes');
  });

  test(
    'a configure during an active take is refused with a logged warn and error',
    () async {
      await vm.start();
      camera.calls.clear();
      link.emit(const LinkRecord('take-locked'));
      await _settle();
      camera.calls.clear();

      link.emit(LinkConfigure(_config));
      await _settle();

      expect(
        camera.calls,
        isNot(contains('configure')),
        reason: 'camera mode never changes mid-take',
      );
      expect(
        link.logs.any(
          (l) => l.line.contains('configure refused while recording'),
        ),
        isTrue,
        reason: 'mid-take configure refusal is logged as a warn',
      );
      expect(
        link.sentErrors.any((e) => e.id == 'camera.configure.recording'),
        isTrue,
        reason: 'AImation receives camera.configure.recording error',
      );
    },
  );

  test('a configure during a resumed take from welcome is refused with a logged warn', () async {
    await vm.start();
    link.emit(const LinkWelcome(pcName: 'PC', activeTake: 'take-resumed'));
    await _settle();
    camera.calls.clear();

    link.emit(LinkConfigure(_config));
    await _settle();

    expect(
      camera.calls,
      isNot(contains('configure')),
      reason: 'resumed take keeps its mode',
    );
    expect(
      link.sentErrors.any((e) => e.id == 'camera.configure.recording'),
      isTrue,
      reason: 'refusal reports camera.configure.recording',
    );
  });

  test(
    'a stop while record waits behind configure cancels the pending beginTake',
    () async {
      await vm.start();
      camera.calls.clear();
      final gate = Completer<void>();
      camera.configureGate = gate;

      link.emit(LinkConfigure(_config));
      link.emit(const LinkRecord('take-abort'));
      link.emit(const LinkStop('take-abort'));
      gate.complete();
      await _settle();

      expect(
        link.begunTakes,
        isEmpty,
        reason: 'stopped take does not arm after configure finishes',
      );
      expect(
        vm.state.isRecording,
        isFalse,
        reason: 'Live shows recording stopped',
      );
    },
  );

  test(
    'native camera logs forward warn and info lines to the link PhoneLog',
    () async {
      await vm.start();
      camera.emitLog('warn:camera: capture session interrupted (background)');
      camera.emitLog('info:camera: capture session resumed (didBecomeActive)');
      await _settle();

      expect(
        link.logs.map((l) => '${l.level.wire}:${l.line}').toList(),
        <String>[
          'warn:camera: capture session interrupted (background)',
          'info:camera: capture session resumed (didBecomeActive)',
        ],
        reason:
            'interruption and resume logs reach PhoneLog with matching level',
      );
    },
  );

  test('a record emitted before Live starts is replayed behind configure and arms beginTake', () async {
    link.emit(LinkConfigure(_config));
    link.emit(const LinkRecord('take-early'));
    await vm.start();
    await _settle();

    expect(camera.calls, <String>[
      'configure',
      'start',
      'startRecording',
      'keyFrame',
    ], reason: 'cached record waits behind cached configure and start');
    expect(link.begunTakes, <String>[
      'take-early',
    ], reason: 'deferred take is armed when Live replays the cached record');
    expect(
      vm.state.isRecording,
      isTrue,
      reason: 'Live enters recording state for the cached record',
    );
  });

  test('LinkDisconnected cancels the camera log subscription', () async {
    await vm.start();
    expect(
      camera.hasLogListener,
      isTrue,
      reason: 'Live listens to camera logs while connected',
    );

    link.emit(const LinkDisconnected('Link closed by AImation.'));
    await _settle();

    expect(
      camera.hasLogListener,
      isFalse,
      reason: 'LinkDisconnected cancels the native log subscription',
    );
    camera.emitLog('warn:camera: late line after disconnect');
    await _settle();
    expect(
      link.logs.any((l) => l.line.contains('late line after disconnect')),
      isFalse,
      reason: 'no native log forwards after LinkDisconnected',
    );
  });
}
