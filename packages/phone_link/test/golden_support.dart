import 'dart:io';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

/// Returns a file inside `../../shared/phone-link`, failing loudly when the submodule is empty.
File goldenFile(String name) {
  final dir = Directory('../../shared/phone-link');
  final protocol = File('${dir.path}/PROTOCOL');
  if (!protocol.existsSync()) {
    fail('shared is empty. Run git submodule update --init shared');
  }
  return File('${dir.path}/$name');
}

/// Parses `hello-iphone.json` from the shared golden folder.
HelloMessage goldenIphoneHello() =>
    (ControlMessage.parse(
          goldenFile('hello-iphone.json').readAsStringSync(),
        ) as Ok<ControlMessage>).value
        as HelloMessage;

/// Builds a deterministic [FrameHeader] for unit and loopback tests.
FrameHeader testFrameHeader({
  required int seq,
  required int frameIndex,
  required int captureTimeNs,
  int payloadBytes = 0,
  FrameKind kind = FrameKind.delta,
  int flags = FrameFlag.recorded,
  int widthPx = 1920,
  int heightPx = 1080,
}) => FrameHeader(
  kind: kind,
  flags: flags,
  seq: seq,
  frameIndex: frameIndex,
  captureTimeNs: captureTimeNs,
  exposureNs: 4000000,
  iso: 320.0,
  lensPosition: 0.5,
  fx: 1000.0,
  fy: 1000.0,
  cx: 960.0,
  cy: 540.0,
  zoom: 1.0,
  widthPx: widthPx,
  heightPx: heightPx,
  gravity: (0.0, -1.0, 0.0),
  rotationRateRadPerS: (0.0, 0.0, 0.0),
  payloadBytes: payloadBytes,
);
