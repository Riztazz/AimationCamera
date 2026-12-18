import 'dart:async';
import 'dart:typed_data';

import '../annexb.dart';
import '../clock.dart';
import '../frame_header.dart';
import '../link.dart';
import '../message_types.dart';
import '../messages.dart';
import '../result.dart';
import 'sim_frames.dart';

/// Streams a clip over an open link at a fixed rate, as a phone would, and answers `record` and `stop`.
///
/// Capture times are `t0 + frameIndex * period` from the clock at start, so a
/// parameter-sets frame and the key frame after it share one time.
final class SimSession {
  final PhoneLinkClient _client;
  final HelloMessage _hello;
  final SimVideo _video;
  final int _fps;
  final int _t0Ns;
  int _seq = 0;
  int _frameIndex = 0;
  String _activeTake = '';
  Completer<void>? _pacing;
  Timer? _pacingTimer;

  /// Starts the clip's clock at [clock]'s current time.
  SimSession({
    required this._client,
    required this._hello,
    required this._video,
    required this._fps,
    required Clock clock,
  }) : _t0Ns = clock.nowNs();

  /// Sends [units] once, or again and again with [loop], then closes the link.
  ///
  /// Returns once the link is closed: after the last frame, or as soon as the
  /// PC closes it. No timer, socket or subscription of the session stays open.
  Future<void> run(List<AnnexBAccessUnit> units, {required bool loop}) async {
    final sub = _client.incoming.listen(_onMessage);
    unawaited(_client.done.then((_) => _endWait()));
    _client.startStatusTimer(_status);
    final pacer = Stopwatch()..start();
    final periodUs = 1000000 / _fps;
    var streaming = true;
    while (streaming) {
      for (final unit in units) {
        if (!_sendUnit(unit)) {
          streaming = false;
          break;
        }
        final waitUs =
            (_frameIndex * periodUs).round() - pacer.elapsedMicroseconds;
        await _waitOrClosed(Duration(microseconds: waitUs > 0 ? waitUs : 0));
        if (_client.isClosed) {
          streaming = false;
          break;
        }
      }
      streaming = streaming && loop;
    }
    await sub.cancel();
    await _client.close();
  }

  int get _captureTimeNs => _t0Ns + (_frameIndex * 1000000000 / _fps).round();

  bool _sendUnit(AnnexBAccessUnit unit) {
    final flags = simFrameFlags(recording: _activeTake.isNotEmpty);
    final parameterSets = unit.parameterSetsBytes;
    if (unit.isKeyFrame && parameterSets != null) {
      if (!_send(FrameKind.parameterSets, flags, parameterSets)) {
        return false;
      }
    }
    final kind = unit.isKeyFrame ? FrameKind.key : FrameKind.delta;
    if (!_send(kind, flags, unit.bytes)) {
      return false;
    }
    _frameIndex++;
    return true;
  }

  bool _send(FrameKind kind, int flags, Uint8List payload) {
    _seq++;
    final header = simVideoHeader(
      protocol: _hello.protocol,
      kind: kind,
      flags: flags,
      seq: _seq,
      frameIndex: _frameIndex,
      captureTimeNs: _captureTimeNs,
      video: _video,
      payloadBytes: payload.length,
    );
    return _client.sendMediaFrame(header, payload) is Ok;
  }

  void _onMessage(ControlMessage message) {
    switch (message) {
      case RecordMessage(:final take):
        _activeTake = take;
      case StopMessage(:final take) when take == _activeTake:
        _seq++;
        final end = simEndOfTakeHeader(
          protocol: _hello.protocol,
          seq: _seq,
          frameIndex: _frameIndex,
          captureTimeNs: _captureTimeNs,
        );
        _client.sendMediaFrame(end, Uint8List(0));
        _client.sendControl(StoppedMessage(take: take, lastSeq: _seq));
        _activeTake = '';
      case _:
        break;
    }
  }

  StatusMessage _status() => StatusMessage(
    fps: _fps.toDouble(),
    mbps: 1.0,
    spoolS: 0.0,
    dropped: 0,
    thermal: ThermalState.nominal,
    battery: 1.0,
    charging: true,
    freeStorageMb: 50000,
    expiresDays: _hello.expiresDays,
  );

  /// Waits [wait], or less when the link closes first; the timer never outlives the wait.
  Future<void> _waitOrClosed(Duration wait) {
    final waited = Completer<void>();
    _pacing = waited;
    _pacingTimer = Timer(wait, _endWait);
    return waited.future;
  }

  void _endWait() {
    _pacingTimer?.cancel();
    _pacingTimer = null;
    final waited = _pacing;
    if (waited != null && !waited.isCompleted) {
      waited.complete();
    }
  }
}
