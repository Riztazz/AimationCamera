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
    expect(plain.depth, isFalse, reason: 'depth is off unless asked');
    expect(plain.port, isNull);
    expect(plain.dropAfter, isNull);
    expect(plain.dropFor, isNull);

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
      '--drop-after',
      '5',
      '--drop-for',
      '10.5',
      '--gravity',
      '0.1,-0.98,0.15',
      '--panning',
      '0.45',
      '--seed-offline-take',
      'take-offline-1',
      '--store-dir',
      '/tmp/takes',
      '--free-mb',
      '1024',
      '--loop',
      '--depth',
    ])!;
    expect(full.link, 'https://127.0.0.1:47613/?key=k');
    expect(full.clipPath, 'c.h264');
    expect(full.reportPath, 'hello.json');
    expect(full.fps, 120);
    expect(full.protocol, 2);
    expect(full.sharedPin, 'abc1234');
    expect(full.port, 9000);
    expect(full.dropAfter, const Duration(seconds: 5));
    expect(full.dropFor, const Duration(milliseconds: 10500));
    expect(full.gravity, (0.1, -0.98, 0.15));
    expect(full.panningRadPerS, 0.45);
    expect(full.seedOfflineTake, 'take-offline-1');
    expect(full.storeDir, '/tmp/takes');
    expect(full.freeStorageMb, 1024);
    expect(full.loop, isTrue);
    expect(full.depth, isTrue);
  });

  test('parseSimArgs refuses missing required flags, unknown flags, invalid fps, and unpaired or non-positive drop flags', () {
    expect(parseSimArgs(required.sublist(2)), isNull, reason: 'no --link');
    expect(parseSimArgs(<String>[...required, '--bogus']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps', '0']), isNull);
    expect(parseSimArgs(<String>[...required, '--fps', 'x']), isNull);
    expect(
      parseSimArgs(<String>[...required, '--drop-after', '5']),
      isNull,
      reason: '--drop-after requires --drop-for',
    );
    expect(
      parseSimArgs(<String>[...required, '--drop-for', '10']),
      isNull,
      reason: '--drop-for requires --drop-after',
    );
    expect(
      parseSimArgs(<String>[
        ...required,
        '--drop-after',
        '0',
        '--drop-for',
        '10',
      ]),
      isNull,
    );
    expect(
      parseSimArgs(<String>[
        ...required,
        '--drop-after',
        '5',
        '--drop-for',
        '-1',
      ]),
      isNull,
    );
    expect(
      parseSimArgs(<String>[...required, '--gravity', '0,-1']),
      isNull,
      reason: '--gravity requires x,y,z',
    );
    expect(parseSimArgs(<String>[...required, '--panning', 'nan']), isNull);
    expect(parseSimArgs(<String>[...required, '--free-mb', '-5']), isNull);
  });
}
