import 'dart:io';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

import 'golden_support.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('phone_link_spolicy_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('continuous take with acks every 60 frames frees acked prefix and keeps at most two segments on disk', () {
    final payload = Uint8List(1024 - frameHeaderBytes);
    final spool = MediaSpool(
      tempDir,
      policy: const SpoolPolicy(segmentBytes: 60 * 1024),
    )..startTake('take-long');
    addTearDown(spool.close);

    var peakSegments = 0;
    for (var seq = 1; seq <= 360; seq++) {
      expect(
        spool.record(
          testFrameHeader(
            seq: seq,
            frameIndex: seq - 1,
            captureTimeNs: seq * 16_666_667,
            payloadBytes: payload.length,
          ),
          payload,
        ),
        isA<Ok<bool>>(),
      );
      if (seq > 60 && seq % 60 == 0) {
        spool.ack(seq - 60);
      }
      final onDisk = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.spool'))
          .length;
      if (onDisk > peakSegments) {
        peakSegments = onDisk;
      }
    }

    expect(
      peakSegments,
      lessThanOrEqualTo(2),
      reason: 'acked segments are deleted while recording so at most 2 segments stay on disk',
    );
    expect(spool.totalBytes, lessThanOrEqualTo(120 * 1024));
  });

  test('spool enforces byte cap and free-storage check, failing once and stopping spooling for that take', () {
    final payload = Uint8List(200);
    final lowSpace = MediaSpool(
      tempDir,
      policy: const SpoolPolicy(minFreeBytes: 1024 * 1024),
      readFreeStorageBytes: () => 512 * 1024,
    )..startTake('take-low');
    addTearDown(lowSpace.close);

    final spaceErr = lowSpace.record(
      testFrameHeader(
        seq: 1,
        frameIndex: 0,
        captureTimeNs: 1000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    expect((spaceErr as Err<bool>).id, 'link.spool.space');
    expect(lowSpace.isTakeStopped('take-low'), isTrue);
    expect(
      (lowSpace.record(
        testFrameHeader(
          seq: 2,
          frameIndex: 1,
          captureTimeNs: 2000,
          payloadBytes: payload.length,
        ),
        payload,
      ) as Ok<bool>).value,
      isFalse,
      reason: 'stopped take skips further writes without repeating the error',
    );

    final capped = MediaSpool(
      tempDir,
      policy: const SpoolPolicy(segmentBytes: 400, maxBytes: 600),
    )..startTake('take-cap');
    addTearDown(capped.close);

    for (var seq = 1; seq <= 2; seq++) {
      expect(
        (capped.record(
          testFrameHeader(
            seq: seq,
            frameIndex: seq - 1,
            captureTimeNs: seq * 1000,
            payloadBytes: payload.length,
          ),
          payload,
        ) as Ok<bool>).value,
        isTrue,
      );
    }
    final capErr = capped.record(
      testFrameHeader(
        seq: 3,
        frameIndex: 2,
        captureTimeNs: 3000,
        payloadBytes: payload.length,
      ),
      payload,
    );
    expect((capErr as Err<bool>).id, 'link.spool.cap');
    expect(capped.isTakeStopped('take-cap'), isTrue);
  });
}
