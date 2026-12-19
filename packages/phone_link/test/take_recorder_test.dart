import 'dart:typed_data';

import 'package:phone_link/phone_link.dart';
import 'package:test/test.dart';

FrameHeader _frame(FrameKind kind, int frameIndex, {int flags = 0}) =>
    FrameHeader(
      kind: kind,
      flags: flags,
      seq: 0,
      frameIndex: frameIndex,
      captureTimeNs: 1000 + frameIndex * 16,
      exposureNs: 4000000,
      iso: 100,
      lensPosition: 0.5,
      fx: 1,
      fy: 1,
      cx: 1,
      cy: 1,
      zoom: 1,
      widthPx: 64,
      heightPx: 36,
      gravity: (0.0, -1.0, 0.0),
      rotationRateRadPerS: (0.0, 0.0, 0.0),
      payloadBytes: 3,
    );

bool _recorded(FrameHeader h) => (h.flags & FrameFlag.recorded) != 0;

final class _Wire {
  final List<FrameHeader> media = <FrameHeader>[];
  final List<ControlMessage> control = <ControlMessage>[];

  Result<void> sendMedia(FrameHeader header, Uint8List payload) {
    media.add(header);
    return const Ok(null);
  }

  Result<void> sendControl(ControlMessage message) {
    control.add(message);
    return const Ok(null);
  }

  void answer(TakeRecorder recorder, ControlMessage message) => recorder
      .onMessage(message, sendMedia: sendMedia, sendControl: sendControl);
}

void main() {
  test(
    'stamp numbers every media message from seq 1 and keeps its other fields',
    () {
      final recorder = TakeRecorder();
      final first = recorder.stamp(_frame(FrameKind.delta, 7, flags: 0x10));
      final second = recorder.stamp(_frame(FrameKind.delta, 8));
      expect(first.seq, 1, reason: 'the first media message is seq 1');
      expect(second.seq, 2, reason: 'each media message takes the next seq');
      expect(first.frameIndex, 7, reason: 'stamping keeps the frame index');
      expect(
        first.flags,
        0x10,
        reason: 'stamping keeps the flags outside recorded',
      );
      expect(
        _recorded(first),
        isFalse,
        reason: 'no take records before record',
      );
    },
  );

  test(
    'record marks frames recorded from the next parameter sets or key frame',
    () {
      final recorder = TakeRecorder();
      final wire = _Wire();
      wire.answer(recorder, const RecordMessage(take: 'take-1'));
      final waiting = recorder.stamp(_frame(FrameKind.delta, 0));
      final sets = recorder.stamp(_frame(FrameKind.parameterSets, 1));
      final key = recorder.stamp(_frame(FrameKind.key, 1));
      final delta = recorder.stamp(_frame(FrameKind.delta, 2));
      expect(
        _recorded(waiting),
        isFalse,
        reason: 'a delta before the key frame is preview only',
      );
      expect(
        _recorded(sets),
        isTrue,
        reason: 'the take starts at the parameter sets',
      );
      expect(_recorded(key), isTrue, reason: 'the key frame is recorded');
      expect(
        _recorded(delta),
        isTrue,
        reason: 'every frame after the key frame is recorded',
      );
      expect(recorder.take, 'take-1', reason: 'the recorder names its take');
    },
  );

  test(
    'a recorder that starts at any frame marks the very next frame recorded',
    () {
      final recorder = TakeRecorder(startsAtKeyFrame: false);
      final wire = _Wire();
      wire.answer(recorder, const RecordMessage(take: 'take-1'));
      final next = recorder.stamp(_frame(FrameKind.delta, 0));
      expect(
        _recorded(next),
        isTrue,
        reason: 'a clip that cannot make a key frame records at once',
      );
    },
  );

  test('stop sends the end-of-take frame after the last recorded frame, then stopped with its seq', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const RecordMessage(take: 'take-1'));
    recorder.stamp(_frame(FrameKind.key, 0));
    final last = recorder.stamp(_frame(FrameKind.delta, 1));
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    expect(wire.media, hasLength(1), reason: 'stop sends one media message');
    final end = wire.media.single;
    expect(
      end.kind,
      FrameKind.endOfTake,
      reason: 'the media message is the end of take',
    );
    expect(
      end.seq,
      last.seq + 1,
      reason: 'the end follows the last recorded frame',
    );
    expect(
      end.frameIndex,
      last.frameIndex + 1,
      reason: 'the end takes the next frame index',
    );
    expect(end.payloadBytes, 0, reason: 'the end carries no payload');
    expect(_recorded(end), isTrue, reason: 'the end is part of the take');
    final stopped = wire.control.single as StoppedMessage;
    expect(stopped.take, 'take-1', reason: 'stopped names the take');
    expect(stopped.lastSeq, end.seq, reason: 'stopped names the end frame seq');
    final after = recorder.stamp(_frame(FrameKind.delta, 2));
    expect(
      _recorded(after),
      isFalse,
      reason: 'frames after stop are preview only',
    );
    expect(after.seq, end.seq + 1, reason: 'seq keeps counting after the end');
    expect(recorder.take, isNull, reason: 'no take records after stop');
  });

  test('a stop of another take or with no take recording sends nothing', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    wire.answer(recorder, const RecordMessage(take: 'take-2'));
    recorder.stamp(_frame(FrameKind.key, 0));
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    expect(
      wire.media,
      isEmpty,
      reason: 'a stop not naming the recording take sends no end',
    );
    expect(
      wire.control,
      isEmpty,
      reason: 'a stop not naming the recording take sends no stopped',
    );
    expect(recorder.take, 'take-2', reason: 'take-2 keeps recording');
  });

  test('a stop before the first recorded frame still ends the take', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const RecordMessage(take: 'take-1'));
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    expect(
      wire.media.single.kind,
      FrameKind.endOfTake,
      reason: 'an armed take ends with an end frame',
    );
    expect(
      (wire.control.single as StoppedMessage).lastSeq,
      1,
      reason: 'stopped names seq 1',
    );
  });

  test('a welcome naming a take resumes it from the next key frame, and one naming none ends recording', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 0, take: 'take-9'),
    );
    expect(
      _recorded(recorder.stamp(_frame(FrameKind.delta, 0))),
      isFalse,
      reason: 'a resumed take waits for a key frame',
    );
    expect(
      _recorded(recorder.stamp(_frame(FrameKind.key, 1))),
      isTrue,
      reason: 'the resumed take records from the key frame',
    );
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 0, take: null),
    );
    expect(
      _recorded(recorder.stamp(_frame(FrameKind.key, 2))),
      isFalse,
      reason: 'a welcome with no take ends recording',
    );
    expect(wire.media, isEmpty, reason: 'a welcome sends no media');
  });

  test('a welcome naming a take this recorder already ended does not record it again', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const RecordMessage(take: 'take-1'));
    recorder.stamp(_frame(FrameKind.key, 0));
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 2, take: 'take-1'),
    );
    expect(
      _recorded(recorder.stamp(_frame(FrameKind.key, 1))),
      isFalse,
      reason: 'a take that sent its end stays ended while the PC saves it',
    );
    final again = wire.control.whereType<StoppedMessage>().toList();
    expect(
      again,
      hasLength(2),
      reason: 'the welcome gets stopped again, in case the first was lost',
    );
    expect(
      again.last.take,
      'take-1',
      reason: 'the repeated stopped names the ended take',
    );
    expect(
      again.last.lastSeq,
      wire.media.single.seq,
      reason: 'the repeated stopped names the end frame seq',
    );
    expect(wire.media, hasLength(1), reason: 'the end frame is not sent twice');
  });

  test('a fresh recorder resumed by a welcome naming a take starts at ackSeq + margin + 1 with parameter sets then a key frame', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(
      recorder,
      const WelcomeMessage(
        protocol: 1,
        shared: 'x',
        ackSeq: 1240,
        take: 'take-1',
      ),
    );
    final sets = recorder.stamp(_frame(FrameKind.parameterSets, 0));
    final key = recorder.stamp(_frame(FrameKind.key, 0));
    final delta = recorder.stamp(_frame(FrameKind.delta, 1));
    expect(
      sets.seq,
      1240 + resumeSeqMargin + 1,
      reason: 'the PC drops seqs a little past its ackSeq',
    );
    expect(
      _recorded(sets),
      isTrue,
      reason: 'the resumed take starts at the parameter sets',
    );
    expect(
      key.seq,
      sets.seq + 1,
      reason: 'the key frame follows the parameter sets',
    );
    expect(_recorded(key), isTrue, reason: 'the key frame is recorded');
    expect(delta.seq, key.seq + 1, reason: 'seq keeps counting from there');
    wire.answer(recorder, const StopMessage(take: 'take-1'));
    expect(
      wire.media.single.seq,
      delta.seq + 1,
      reason: 'the end frame follows',
    );
  });

  test('a welcome naming the take the recorder holds adds no margin', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const RecordMessage(take: 'take-1'));
    recorder.stamp(_frame(FrameKind.key, 0));
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 1, take: 'take-1'),
    );
    expect(
      recorder.stamp(_frame(FrameKind.delta, 1)).seq,
      2,
      reason: 'a reconnect of the same take keeps its seq run',
    );
  });

  test('a welcome with an ackSeq below the recorder seq never lowers it', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    recorder.stamp(_frame(FrameKind.key, 0));
    recorder.stamp(_frame(FrameKind.delta, 1));
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 1, take: null),
    );
    expect(
      recorder.stamp(_frame(FrameKind.delta, 2)).seq,
      3,
      reason: 'seq never goes back',
    );
  });

  test('a welcome naming the recording take keeps recording without a gap', () {
    final recorder = TakeRecorder();
    final wire = _Wire();
    wire.answer(recorder, const RecordMessage(take: 'take-1'));
    recorder.stamp(_frame(FrameKind.key, 0));
    wire.answer(
      recorder,
      const WelcomeMessage(protocol: 1, shared: 'x', ackSeq: 1, take: 'take-1'),
    );
    expect(
      _recorded(recorder.stamp(_frame(FrameKind.delta, 1))),
      isTrue,
      reason: 'a reconnect welcome of the same take records the next delta',
    );
  });
}
