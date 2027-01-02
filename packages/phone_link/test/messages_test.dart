import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  test('hello-iphone.json parses capabilities, maps notUsedYet names, and writes exact golden text', () {
    final text = goldenFile('hello-iphone.json').readAsStringSync();
    final res = ControlMessage.parse(text);
    expect(res, isA<Ok<ControlMessage>>());
    final hello = (res as Ok<ControlMessage>).value as HelloMessage;

    expect(hello.protocol, 3);
    expect(hello.device.platform, 'ios');
    expect(hello.clock, ClockKind.sensor);
    expect(hello.expiresDays, 6);
    expect(hello.lenses.length, 3);
    expect(hello.lenses.first.sensorOrientationDeg, 90);
    expect(supportsLensFeature(hello.lenses.first, LensFeature.depth), isTrue);
    expect(hello.lenses.first.depth?.kind, 'lidar');
    expect(hello.lenses.first.depth?.modes.length, 2);
    expect(hello.lenses.first.depth?.modes.first.depthWidthPx, 320);
    expect(hello.lenses.first.depth?.modes.first.depthHeightPx, 180);
    expect(hello.lenses.first.depth?.modes.first.maxDepthFps, 30);
    expect(supportsLensFeature(hello.lenses[1], LensFeature.depth), isFalse);
    expect(supportsLensFeature(hello.lenses[2], LensFeature.depth), isFalse);
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.manualShutter),
      isTrue,
    );
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.manualIso),
      isTrue,
    );
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.perFrameIntrinsics),
      isTrue,
    );
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.distortion),
      isFalse,
    );
    expect(notUsedYetNames(hello.notUsedYet!), <String>[
      'HEVC',
      'LiDAR depth',
      'second camera',
      'lens pose',
      '10-bit HDR',
    ]);
    expect(hello.toJsonString(), text);
  });

  test('hello-android.json parses absent shutter and iso and writes exact golden text', () {
    final text = goldenFile('hello-android.json').readAsStringSync();
    final hello =
        (ControlMessage.parse(text) as Ok<ControlMessage>).value
            as HelloMessage;

    expect(hello.device.platform, 'android');
    expect(hello.clock, ClockKind.unknown);
    expect(hello.expiresDays, isNull);
    expect(hello.lenses.length, 1);
    expect(hello.lenses.first.sensorOrientationDeg, 90);
    expect(hello.lenses.first.shutterNs, isNull);
    expect(hello.lenses.first.iso, isNull);
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.manualShutter),
      isFalse,
    );
    expect(
      supportsLensFeature(hello.lenses.first, LensFeature.manualIso),
      isFalse,
    );
    expect(notUsedYetNames(hello.notUsedYet!), <String>['HEVC']);
    expect(hello.toJsonString(), text);
  });

  test('every golden control-*.json parses and writes back exact golden text byte for byte', () {
    const files = <String>[
      'control-welcome.json',
      'control-welcome-resume.json',
      'control-configure.json',
      'control-set.json',
      'control-settings.json',
      'control-settings-unsolicited.json',
      'control-cmdAck.json',
      'control-cmdAck-error.json',
      'control-record.json',
      'control-stop.json',
      'control-stopped.json',
      'control-saved.json',
      'control-sync.json',
      'control-synced.json',
      'control-ack.json',
      'control-status.json',
      'control-cue.json',
      'control-trigger.json',
      'control-calibrate.json',
      'control-gyro.json',
      'control-log.json',
      'control-error.json',
      'control-takesList.json',
      'control-uploadRequest.json',
      'control-uploadStart.json',
      'control-uploadMeta.json',
      'control-uploadAbort.json',
    ];
    for (final name in files) {
      final text = goldenFile(name).readAsStringSync();
      final res = ControlMessage.parse(text);
      expect(res, isA<Ok<ControlMessage>>(), reason: '$name failed: $res');
      final msg = (res as Ok<ControlMessage>).value;
      expect(msg.toJsonString(), text, reason: '$name text mismatch');
    }
  });

  test('configure depth defaults to false when omitted and omits depthFps when false', () {
    final omitted =
        (ControlMessage.parse(
              '{"type":"configure","cmdId":2,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1}',
            ) as Ok<ControlMessage>).value
            as ConfigureMessage;
    expect(omitted.depth, isFalse);
    expect(omitted.depthFps, isNull);
    expect(
      omitted.toJsonString(),
      '{"type":"configure","cmdId":2,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1,"depth":false}',
    );

    final enabled =
        (ControlMessage.parse(
              '{"type":"configure","cmdId":3,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1,"depth":true,"depthFps":30}',
            ) as Ok<ControlMessage>).value
            as ConfigureMessage;
    expect(enabled.depth, isTrue);
    expect(enabled.depthFps, 30);
    expect(
      enabled.toJsonString(),
      '{"type":"configure","cmdId":3,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1,"depth":true,"depthFps":30}',
    );
  });
}
