import 'package:phone_link/src/sim/sim_args.dart';
import 'package:test/test.dart';

void main() {
  const required = <String>[
    '--link',
    'https://127.0.0.1:47613/?key=k',
    '--clip',
    'c.h264',
    '--report',
    'hello.json',
  ];

  test('parseSimArgs reads every flag and defaults fps to 60 without loop', () {
    final plain = parseSimArgs(required)!;
    expect(plain.fps, 60, reason: 'fps defaults to 60');
    expect(plain.loop, isFalse, reason: 'loop is off unless asked');
    expect(plain.port, isNull);

    final full = parseSimArgs(<String>[
      ...required,
      '--fps',
      '120',
      '--protocol',
      '2',
      '--shared',
      'abc1234',
      '--port',
      '9000',
      '--loop',
    ])!;
    expect(full.link, 'https://127.0.0.1:47613/?key=k');
    expect(full.clipPath, 'c.h264');
    expect(full.reportPath, 'hello.json');
    expect(full.fps, 120);
    expect(full.protocol, 2);
    expect(full.sharedPin, 'abc1234');
    expect(full.port, 9000);
    expect(full.loop, isTrue);
  });

  test('parseSimArgs refuses a missing required flag, an unknown flag, a flag without value, and fps <= 0', () {
    expect(parseSimArgs(required.sublist(2)), isNull, reason: 'no --link');
    expect(parseSimArgs(<String>[...required, '--bogus']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps', '0']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps', 'x']), isNull);
  });
}
