import 'dart:convert';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:aimation_camera/data/link_repository.dart';
import 'package:aimation_camera/data/pairing_store.dart';
import 'package:aimation_camera/ui/live/live_view.dart';
import 'package:aimation_camera/ui/live/live_view_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_link/phone_link.dart' as pl;

final _config = CameraConfig(
  lens: 'back-wide',
  width: 3840,
  height: 2160,
  fps: 60,
  mbps: 80,
  keyIntervalS: 1,
);

final _encoderFailure = PlatformException(
  code: 'camera.encoder.encode',
  message: 'VideoToolbox refused frame 12 with status -12902.',
  details: 'Stop and start the camera from AImation.',
);

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  late FakeCameraBackend camera;
  late FakeLinkClient link;
  late LiveViewModel vm;

  setUp(() async {
    camera = FakeCameraBackend(frameInterval: const Duration(hours: 1));
    link = FakeLinkClient();
    vm = LiveViewModel(camera: camera, link: link, store: MemoryPairingStore());
    await vm.start();
  });

  tearDown(() async {
    vm.dispose();
    await camera.dispose();
    await link.dispose();
  });

  test('a configure from AImation sends the camera settings back', () async {
    link.emit(LinkConfigure(_config));
    await _settle();
    expect(link.sentSettings, hasLength(1), reason: 'one settings reply');
    final sent = pl.ControlMessage.parse(jsonEncode(link.sentSettings.single));
    expect(
      sent,
      isA<pl.Ok<pl.ControlMessage>>(),
      reason: 'the reply parses as a link message',
    );
    final settings = (sent as pl.Ok<pl.ControlMessage>).value;
    expect(settings, isA<pl.SettingsMessage>(), reason: 'it is settings');
    expect((settings as pl.SettingsMessage).widthPx, 3840);
  });

  test('a set from AImation sends the camera settings back', () async {
    link.emit(LinkSet(CameraControls(shutterMode: 'auto')));
    await _settle();
    expect(link.sentSettings, hasLength(1), reason: 'set answers settings');
  });

  test('a frame stream error stops the camera and tells the PC', () async {
    camera.failFrames(_encoderFailure);
    await _settle();
    expect(vm.state.cameraError, (
      message: 'VideoToolbox refused frame 12 with status -12902.',
      fix: 'Stop and start the camera from AImation.',
    ), reason: 'the Live screen shows the failure and its fix');
    expect(link.sentErrors, hasLength(1), reason: 'one error to the PC');
    expect(link.sentErrors.single.id, 'camera.encoder.encode');
    expect(
      link.sentErrors.single.fix,
      'Stop and start the camera from AImation.',
    );
  });

  testWidgets('the Live screen shows a camera failure with its fix', (
    tester,
  ) async {
    await tester.runAsync(() async {
      camera.failFrames(_encoderFailure);
      await _settle();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: LiveView(
          viewModel: vm,
          onOpenSettings: () {},
          onDisconnected: () {},
        ),
      ),
    );
    expect(find.text('Camera stopped'), findsOneWidget);
    expect(
      find.text('VideoToolbox refused frame 12 with status -12902.'),
      findsOneWidget,
      reason: 'the message is on screen',
    );
    expect(
      find.text('Stop and start the camera from AImation.'),
      findsOneWidget,
      reason: 'the fix is on screen',
    );
  });
}
