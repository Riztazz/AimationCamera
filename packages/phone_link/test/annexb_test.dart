import 'dart:io';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

void main() {
  test('splitAnnexB splits clip_360p30.h264 into 60 access units with 2 IDR key frames and SPS+PPS', () {
    final bytes = File('test/fixtures/clip_360p30.h264').readAsBytesSync();
    final units = splitAnnexB(bytes);
    expect(units.length, 60);

    final keyFrames = units.where((u) => u.isKeyFrame).toList();
    expect(keyFrames.length, 2);
    expect(units.first.isKeyFrame, isTrue);
    expect(units.first.hasSps, isTrue);
    expect(units.first.hasPps, isTrue);
    expect(units.first.parameterSetsBytes, isNotNull);
    expect(units.first.parameterSetsBytes!.isNotEmpty, isTrue);
  });
}
