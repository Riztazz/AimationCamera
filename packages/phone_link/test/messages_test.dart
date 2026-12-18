import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  test('hello-iphone.json parses capabilities, maps notUsedYet names, and writes exact golden text', () {
    final text = goldenFile('hello-iphone.json').readAsStringSync();
    final res = ControlMessage.parse(text);
    expect(res, isA<Ok<ControlMessage>>());
    final hello = (res as Ok<ControlMessage>).value as HelloMessage;

    expect(hello.device.platform, 'ios');
    expect(hello.clock, ClockKind.sensor);
    expect(hello.expiresDays, 6);
    expect(hello.lenses.length, 3);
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
      'control-configure.json',
      'control-set.json',
      'control-settings.json',
      'control-record.json',
      'control-stop.json',
      'control-stopped.json',
      'control-saved.json',
      'control-sync.json',
      'control-synced.json',
      'control-ack.json',
      'control-status.json',
      'control-cue.json',
      'control-calibrate.json',
      'control-gyro.json',
      'control-log.json',
      'control-error.json',
    ];
    for (final name in files) {
      final text = goldenFile(name).readAsStringSync();
      final res = ControlMessage.parse(text);
      expect(res, isA<Ok<ControlMessage>>(), reason: '$name failed: $res');
      final msg = (res as Ok<ControlMessage>).value;
      expect(msg.toJsonString(), text, reason: '$name text mismatch');
    }
  });

  test('ControlMessage.parse refuses the 25+ hostile inputs with exact error id and field path', () {
    const cases = <(String, String, String, String)>[
      ('malformed JSON', '{not json', 'phone.message.json', ''),
      ('unknown type', '{"type":"unknown-kind"}', 'phone.message.type', ''),
      (
        'string for integer seq',
        '{"type":"ack","seq":"1"}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'negative seq',
        '{"type":"ack","seq":-1}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'seq above INT64_MAX',
        '{"type":"ack","seq":9223372036854775808}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'integral double >= 2^63 in refused.asked',
        '{"type":"settings","lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"refused":[{"field":"fps","asked":1e19,"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'float for integer seq',
        '{"type":"ack","seq":1.0}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'w above INT32_MAX',
        '{"type":"configure","lens":"back-wide","w":2147483648,"h":1080,"fps":60,"mbps":80,"keyInterval_s":1}',
        'phone.message.field',
        "'w'",
      ),
      (
        'uint64 above INT64_MAX in gyro t_ns',
        '{"type":"gyro","samples":[[18446744073709551615,0.0,0.0,0.0]]}',
        'phone.message.field',
        "'samples[0]'",
      ),
      (
        'bad gyro row length',
        '{"type":"gyro","samples":[[100,0.1,0.2]]}',
        'phone.message.field',
        "'samples[0]'",
      ),
      (
        'uint64 above INT64_MAX in hello fps',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","focal35_mm":26,"modes":[{"w":1920,"h":1080,"fps":[18446744073709551615]}],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[0].modes[0].fps'",
      ),
      (
        'uint64 above INT64_MAX in hello shutter_ns',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","focal35_mm":26,"modes":[],"shutter_ns":[20000,18446744073709551615],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[0].shutter_ns'",
      ),
      (
        'missing nested lenses[1].id',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","focal35_mm":26,"modes":[],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false},{"label":"L2"}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[1].id'",
      ),
      (
        'missing nested encoders[0].max.w',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[],"encoders":[{"codec":"h264","profile":"high","max":{"h":1080,"fps":60,"mbps":40}}],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'encoders[0].max.w'",
      ),
      (
        'bad hello missing device.platform',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'device.platform'",
      ),
      (
        'invalid closed set hello.clock',
        '{"type":"hello","app":"0.1.0","protocol":1,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"wall","expires_days":6,"lenses":[],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'clock'",
      ),
      (
        'uint64 above INT64_MAX in refused.asked',
        '{"type":"settings","lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"refused":[{"field":"fps","asked":18446744073709551615,"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'bad refused.asked object',
        '{"type":"settings","lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"refused":[{"field":"fps","asked":{},"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'invalid nested shutter.mode',
        '{"type":"set","shutter":{"mode":"manual"}}',
        'phone.message.field',
        "'shutter.mode'",
      ),
      (
        'invalid closed set focus.mode',
        '{"type":"set","focus":{"mode":"manual"}}',
        'phone.message.field',
        "'focus.mode'",
      ),
      (
        'invalid closed set iso.mode',
        '{"type":"set","iso":{"mode":"manual"}}',
        'phone.message.field',
        "'iso.mode'",
      ),
      (
        'invalid closed set whiteBalance.mode',
        '{"type":"set","whiteBalance":{"mode":"daylight"}}',
        'phone.message.field',
        "'whiteBalance.mode'",
      ),
      (
        'invalid closed set status.thermal',
        '{"type":"status","fps":60.0,"mbps":40.0,"spool_s":0.0,"dropped":0,"thermal":"hot","battery":0.5,"charging":false,"freeStorage_mb":1000,"expires_days":6}',
        'phone.message.field',
        "'thermal'",
      ),
      (
        'invalid closed set cue.kind',
        '{"type":"cue","kind":"beep"}',
        'phone.message.field',
        "'kind'",
      ),
      (
        'invalid closed set log.level',
        '{"type":"log","t_ns":1,"level":"trace","line":"hi"}',
        'phone.message.field',
        "'level'",
      ),
      (
        'conditional focus.position missing',
        '{"type":"set","focus":{"mode":"position"}}',
        'phone.message.field',
        "'focus.position'",
      ),
      (
        'conditional shutter.cap_s missing',
        '{"type":"set","shutter":{"mode":"cap"}}',
        'phone.message.field',
        "'shutter.cap_s'",
      ),
      (
        'conditional shutter.fixed_s missing',
        '{"type":"set","shutter":{"mode":"fixed"}}',
        'phone.message.field',
        "'shutter.fixed_s'",
      ),
      (
        'conditional iso.iso missing',
        '{"type":"set","iso":{"mode":"fixed"}}',
        'phone.message.field',
        "'iso.iso'",
      ),
    ];

    for (final (name, input, expectedId, expectedPath) in cases) {
      final res = ControlMessage.parse(input);
      expect(res, isA<Err<ControlMessage>>(), reason: '$name should fail');
      final err = res as Err<ControlMessage>;
      expect(err.id, expectedId, reason: name);
      if (expectedPath.isNotEmpty) {
        expect(
          err.message,
          contains(expectedPath),
          reason: '$name: ${err.message}',
        );
      }
    }
  });
}
