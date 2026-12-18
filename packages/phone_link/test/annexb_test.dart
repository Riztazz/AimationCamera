import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

void main() {
  test('splitAnnexB splits clip_360p30.h264 into 60 access units and SPS decodes to 640x360', () {
    final bytes = File('test/fixtures/clip_360p30.h264').readAsBytesSync();
    final res = splitAnnexB(bytes);
    expect(res, isA<Ok<List<AnnexBAccessUnit>>>());
    final units = (res as Ok<List<AnnexBAccessUnit>>).value;
    expect(units.length, 60);

    final keyFrames = units.where((u) => u.isKeyFrame).toList();
    expect(keyFrames.length, 2);
    expect(units.first.isKeyFrame, isTrue);
    expect(units.first.hasSps, isTrue);
    expect(units.first.hasPps, isTrue);
    expect(units.first.parameterSetsBytes, isNotNull);
    expect(units.first.spsNal, isNotNull);

    final dims = parseSpsDimensions(units.first.spsNal!);
    expect(dims, isA<Ok<(int, int)>>());
    expect((dims as Ok<(int, int)>).value, (640, 360));
  });

  test('splitAnnexB refuses a clip with no AUD with annexb.no-aud', () {
    final noAud = Uint8List.fromList(<int>[0, 0, 0, 1, 0x65, 0x88, 0x84]);
    final res = splitAnnexB(noAud);
    expect(res, isA<Err<List<AnnexBAccessUnit>>>());
    expect((res as Err<List<AnnexBAccessUnit>>).id, 'annexb.no-aud');
  });

  test('splitAnnexB preserves SPS and PPS before the first AUD and handles 3- and 4-byte start codes at ends', () {
    final buf = Uint8List.fromList(<int>[
      // 3-byte start code at buffer start: SPS (7)
      0, 0, 1, 0x67, 0x42, 0x00, 0x1E,
      // 4-byte start code: PPS (8)
      0, 0, 0, 1, 0x68, 0xCE, 0x3C,
      // 3-byte start code: AUD (9)
      0, 0, 1, 0x09, 0x10,
      // 3-byte start code at buffer end: IDR (5) with 1 byte
      0, 0, 1, 0x65,
    ]);
    final res = splitAnnexB(buf);
    expect(res, isA<Ok<List<AnnexBAccessUnit>>>());
    final units = (res as Ok<List<AnnexBAccessUnit>>).value;
    expect(units.length, 1);
    expect(units.first.isKeyFrame, isTrue);
    expect(
      units.first.spsNal,
      orderedEquals(<int>[0, 0, 1, 0x67, 0x42, 0x00, 0x1E]),
    );
    expect(
      units.first.parameterSetsBytes,
      orderedEquals(<int>[
        0,
        0,
        1,
        0x67,
        0x42,
        0x00,
        0x1E,
        0,
        0,
        0,
        1,
        0x68,
        0xCE,
        0x3C,
      ]),
    );
  });
}
