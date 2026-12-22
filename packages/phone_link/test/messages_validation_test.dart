import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

void main() {
  test('ControlMessage.parse refuses the 25+ hostile inputs with exact error id and field path', () {
    const cases = <(String, String, String, String)>[
      ('malformed JSON', '{not json', 'phone.message.json', ''),
      ('unknown type', '{"type":"unknown-kind"}', 'phone.message.type', ''),
      (
        'string for integer seq',
        '{"type":"ack","stream":0,"take":"t","seq":"1"}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'negative seq',
        '{"type":"ack","stream":0,"take":"t","seq":-1}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'seq above INT64_MAX',
        '{"type":"ack","stream":0,"take":"t","seq":9223372036854775808}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'invalid ack stream',
        '{"type":"ack","stream":2,"take":"t","seq":1}',
        'phone.message.field',
        "'stream'",
      ),
      (
        'cmdId zero',
        '{"type":"record","cmdId":0,"take":"t","autoLock":true}',
        'phone.message.field',
        "'cmdId'",
      ),
      (
        'replyTo zero',
        '{"type":"cmdAck","replyTo":0,"ok":true}',
        'phone.message.field',
        "'replyTo'",
      ),
      (
        'cmdAck error missing id',
        '{"type":"cmdAck","replyTo":1,"ok":false,"message":"m","fix":"f"}',
        'phone.message.field',
        "'id'",
      ),
      (
        'invalid sensorOrientation_deg',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","sensorOrientation_deg":45,"focal35_mm":26,"modes":[],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[0].sensorOrientation_deg'",
      ),
      (
        'missing autoLock on record',
        '{"type":"record","cmdId":1,"take":"t"}',
        'phone.message.field',
        "'autoLock'",
      ),
      (
        'missing welcome session',
        '{"type":"welcome","protocol":2,"shared":"a1b2c3d","ackSeq":0,"take":null,"savedTakes":[]}',
        'phone.message.field',
        "'session'",
      ),
      (
        'missing welcome savedTakes',
        '{"type":"welcome","protocol":2,"shared":"a1b2c3d","session":"0123456789abcdef0123456789abcdef","ackSeq":0,"take":null}',
        'phone.message.field',
        "'savedTakes'",
      ),
      (
        'integral double >= 2^63 in refused.asked',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"depth":false,"depthFps":0,"refused":[{"field":"fps","asked":1e19,"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'float for integer seq',
        '{"type":"ack","stream":0,"take":"t","seq":1.0}',
        'phone.message.field',
        "'seq'",
      ),
      (
        'w above INT32_MAX',
        '{"type":"configure","cmdId":1,"lens":"back-wide","w":2147483648,"h":1080,"fps":60,"mbps":80,"keyInterval_s":1}',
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
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","sensorOrientation_deg":90,"focal35_mm":26,"modes":[{"w":1920,"h":1080,"fps":[18446744073709551615]}],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[0].modes[0].fps'",
      ),
      (
        'uint64 above INT64_MAX in hello shutter_ns',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","sensorOrientation_deg":90,"focal35_mm":26,"modes":[],"shutter_ns":[20000,18446744073709551615],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[0].shutter_ns'",
      ),
      (
        'missing nested lenses[1].id',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[{"id":"0","label":"L","position":"back","sensorOrientation_deg":90,"focal35_mm":26,"modes":[],"focus":["auto"],"whiteBalance":["auto"],"stabilizationOff":true,"intrinsics":"none","distortion":false,"torch":false},{"label":"L2"}],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'lenses[1].id'",
      ),
      (
        'missing nested encoders[0].max.w',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[],"encoders":[{"codec":"h264","profile":"high","max":{"h":1080,"fps":60,"mbps":40}}],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'encoders[0].max.w'",
      ),
      (
        'bad hello missing device.platform',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"model":"m","os":"1","name":"n"},"clock":"sensor","expires_days":6,"lenses":[],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'device.platform'",
      ),
      (
        'invalid closed set hello.clock',
        '{"type":"hello","app":"0.2.0","protocol":2,"shared":"a1b2c3d","phoneId":"p","device":{"platform":"ios","model":"m","os":"1","name":"n"},"clock":"wall","expires_days":6,"lenses":[],"encoders":[],"imu":{"gravity":true,"gyro_hz":100},"status":[]}',
        'phone.message.field',
        "'clock'",
      ),
      (
        'uint64 above INT64_MAX in refused.asked',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"depth":false,"depthFps":0,"refused":[{"field":"fps","asked":18446744073709551615,"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'bad refused.asked object',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"depth":false,"depthFps":0,"refused":[{"field":"fps","asked":{},"reason":"no"}]}',
        'phone.message.field',
        "'refused[0].asked'",
      ),
      (
        'configure depthFps zero',
        '{"type":"configure","cmdId":1,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1,"depth":true,"depthFps":0}',
        'phone.message.field',
        "'depthFps'",
      ),
      (
        'configure depthFps while depth false',
        '{"type":"configure","cmdId":1,"lens":"back-wide","w":1920,"h":1080,"fps":30,"mbps":40,"keyInterval_s":1,"depth":false,"depthFps":30}',
        'phone.message.field',
        "'depthFps'",
      ),
      (
        'settings missing depth',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"refused":[]}',
        'phone.message.field',
        "'depth'",
      ),
      (
        'settings negative depthFps',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"depth":true,"depthFps":-1,"refused":[]}',
        'phone.message.field',
        "'depthFps'",
      ),
      (
        'settings nonzero depthFps when depth false',
        '{"type":"settings","replyTo":null,"lens":"w","w":1920,"h":1080,"fps":60,"mbps":40,"keyInterval_s":1,"zoom":1.0,"focus":{"mode":"auto"},"shutter":{"mode":"auto"},"iso":{"mode":"auto"},"whiteBalance":{"mode":"auto"},"stabilization":"off","torch":false,"depth":false,"depthFps":15,"refused":[]}',
        'phone.message.field',
        "'depthFps'",
      ),
      (
        'takesList negative depthFrames',
        '{"type":"takesList","takes":[{"take":"t1","createdUtc":"2026-12-18T10:15:00Z","lens":"w","w":1920,"h":1080,"fps":30,"frames":10,"duration_s":1.0,"bytes":100,"lastSeq":10,"complete":true,"depthFrames":-1}]}',
        'phone.message.field',
        "'takes[0].depthFrames'",
      ),
      (
        'invalid nested shutter.mode',
        '{"type":"set","cmdId":1,"shutter":{"mode":"manual"}}',
        'phone.message.field',
        "'shutter.mode'",
      ),
      (
        'invalid closed set focus.mode',
        '{"type":"set","cmdId":1,"focus":{"mode":"manual"}}',
        'phone.message.field',
        "'focus.mode'",
      ),
      (
        'invalid closed set iso.mode',
        '{"type":"set","cmdId":1,"iso":{"mode":"manual"}}',
        'phone.message.field',
        "'iso.mode'",
      ),
      (
        'invalid closed set whiteBalance.mode',
        '{"type":"set","cmdId":1,"whiteBalance":{"mode":"daylight"}}',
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
        '{"type":"set","cmdId":1,"focus":{"mode":"position"}}',
        'phone.message.field',
        "'focus.position'",
      ),
      (
        'conditional shutter.cap_s missing',
        '{"type":"set","cmdId":1,"shutter":{"mode":"cap"}}',
        'phone.message.field',
        "'shutter.cap_s'",
      ),
      (
        'conditional shutter.fixed_s missing',
        '{"type":"set","cmdId":1,"shutter":{"mode":"fixed"}}',
        'phone.message.field',
        "'shutter.fixed_s'",
      ),
      (
        'conditional iso.iso missing',
        '{"type":"set","cmdId":1,"iso":{"mode":"fixed"}}',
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
