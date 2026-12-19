import 'dart:typed_data';

import 'frame_header.dart';
import 'messages.dart';
import 'protocol.dart';
import 'result.dart';

/// How far past a welcome's `ackSeq` a recorder resumes a take it does not
/// hold, such as after the app restarted mid-take. The PC's `ackSeq` is the
/// last seq its take sink wrote, which trails the last seq it accepted by the
/// sink's queue (at most 256 frames) plus one 250 ms flush window, and it
/// drops every seq at or below the accepted one, so a resume at `ackSeq + 1` would lose the parameter
/// sets and key frame that restart the picture. The PC takes a seq gap in a
/// take without a refusal.
const int resumeSeqMargin = 1024;

/// Sends one media message on `/media`.
typedef MediaSend = Result<void> Function(
  FrameHeader header,
  Uint8List payload,
);

/// Sends one control message on `/control`.
typedef ControlSend = Result<void> Function(ControlMessage message);

/// The take rules of one phone link, which the app and the simulator share.
///
/// It numbers every media message, marks frames `recorded` while a take runs,
/// and answers `record`, `stop` and `welcome`. A take asked by `record` or a
/// `welcome` starts at the next parameter sets or key frame, or at the next
/// frame when [startsAtKeyFrame] is false. `stop` sends the end-of-take frame
/// after the last recorded frame, then `stopped` naming its seq. A take that
/// sent its end is never resumed by a later `welcome`: that `welcome` gets
/// `stopped` again, since the first may have been lost in a drop. Every
/// `welcome` raises the seq to at least its `ackSeq`, so a recorder that
/// outlives a link never numbers a frame the PC already took.
final class TakeRecorder {
  /// Whether a take waits for a parameter sets or key frame before its first recorded frame.
  final bool startsAtKeyFrame;

  String? _armed;
  String? _active;
  String? _ended;
  int _endSeq = 0;
  int _seq = 0;
  FrameHeader? _last;

  /// Creates a recorder with no take and seq 0.
  TakeRecorder({this.startsAtKeyFrame = true});

  /// The take recording or waiting for its first frame, or null.
  String? get take => _active ?? _armed;

  /// Gives [header] the next seq and, while a take records, the `recorded` flag.
  FrameHeader stamp(FrameHeader header) {
    final armed = _armed;
    if (armed != null && _startsTake(header.kind)) {
      _active = armed;
      _armed = null;
    }
    final flags = _active != null
        ? header.flags | FrameFlag.recorded
        : header.flags & ~FrameFlag.recorded;
    final stamped = _restamp(header, seq: ++_seq, flags: flags);
    _last = stamped;
    return stamped;
  }

  /// Answers a take message from the PC; every other message is left alone.
  void onMessage(
    ControlMessage message, {
    required MediaSend sendMedia,
    required ControlSend sendControl,
  }) {
    switch (message) {
      case RecordMessage(:final take):
        _begin(take);
      case StopMessage(:final take) when take == this.take:
        sendMedia(_endHeader(), Uint8List(0));
        sendControl(StoppedMessage(take: take, lastSeq: _seq));
        _ended = take;
        _endSeq = _seq;
        _active = null;
        _armed = null;
      case WelcomeMessage(:final ackSeq, :final take):
        if (ackSeq > _seq) _seq = ackSeq;
        _onWelcome(take, ackSeq, sendControl);
      case _:
        break;
    }
  }

  void _onWelcome(String? take, int ackSeq, ControlSend sendControl) {
    if (take == null) {
      _active = null;
      _armed = null;
    } else if (take == _ended) {
      sendControl(StoppedMessage(take: take, lastSeq: _endSeq));
    } else if (take != this.take) {
      if (ackSeq + resumeSeqMargin > _seq) _seq = ackSeq + resumeSeqMargin;
      _begin(take);
    }
  }

  void _begin(String take) {
    _active = null;
    _armed = take;
    _ended = null;
    if (!startsAtKeyFrame) {
      _active = take;
      _armed = null;
    }
  }

  static bool _startsTake(FrameKind kind) =>
      kind == FrameKind.parameterSets || kind == FrameKind.key;

  FrameHeader _endHeader() {
    final last = _last;
    return FrameHeader(
      version: last?.version ?? linkProtocol,
      stream: last?.stream ?? 0,
      kind: FrameKind.endOfTake,
      flags: FrameFlag.recorded,
      seq: ++_seq,
      frameIndex: last == null ? 0 : last.frameIndex + 1,
      captureTimeNs: last?.captureTimeNs ?? 0,
      exposureNs: 0,
      iso: 0.0,
      lensPosition: 0.0,
      fx: 0.0,
      fy: 0.0,
      cx: 0.0,
      cy: 0.0,
      zoom: 0.0,
      widthPx: 0,
      heightPx: 0,
      gravity: (0.0, 0.0, 0.0),
      rotationRateRadPerS: (0.0, 0.0, 0.0),
      payloadBytes: 0,
    );
  }
}

FrameHeader _restamp(FrameHeader h, {required int seq, required int flags}) =>
    FrameHeader(
      version: h.version,
      stream: h.stream,
      kind: h.kind,
      flags: flags,
      seq: seq,
      frameIndex: h.frameIndex,
      captureTimeNs: h.captureTimeNs,
      exposureNs: h.exposureNs,
      iso: h.iso,
      lensPosition: h.lensPosition,
      fx: h.fx,
      fy: h.fy,
      cx: h.cx,
      cy: h.cy,
      zoom: h.zoom,
      widthPx: h.widthPx,
      heightPx: h.heightPx,
      gravity: h.gravity,
      rotationRateRadPerS: h.rotationRateRadPerS,
      payloadBytes: h.payloadBytes,
    );
