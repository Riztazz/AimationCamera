import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'messages.dart';
import 'result.dart';
import 'take_store.dart';

/// Writes one bounded batch of `stream=1` upload packets onto `/media`.
typedef UploadBatchWriter = Future<Result<void>> Function(
  List<Uint8List> batch,
);

/// Sends one control message on `/control` during upload lifecycle transitions.
typedef UploadControlSender = Result<void> Function(ControlMessage message);

/// Resumable `stream=1` upload engine paced by PC `window_bytes` and `ack { stream: 1 }`.
///
/// Validates take metadata and pruning bounds in [handleStart], sends
/// `cmdAck(ok: true)` + `uploadMeta`, and streams stored `.aimf` packets lazily
/// segment-by-segment inside [_runPump] so memory stays O(1 packet).
final class UploadEngine {
  final TakeStore _store;
  final HelloMessage Function() _currentHello;
  final SettingsMessage? Function()? _fallbackSettings;
  final UploadControlSender _sendControl;
  final UploadBatchWriter _writeBatch;
  final void Function(bool uploading)? _onUploadingChanged;
  final void Function(Err<Object?> err) _onError;

  final ListQueue<({int seq, int bytes})> _inFlight =
      ListQueue<({int seq, int bytes})>();
  String? _activeTake;
  TakeUploadReader? _activeReader;
  int _ackedSeq = 0;
  int _inFlightBytes = 0;
  int _generation = 0;
  Completer<void>? _windowWake;
  Future<void>? _pumpFuture;

  /// Creates an upload engine backed by [_store].
  UploadEngine({
    required this._store,
    required this._currentHello,
    this._fallbackSettings,
    required this._sendControl,
    required this._writeBatch,
    this._onUploadingChanged,
    required this._onError,
  });

  /// Whether a `stream=1` upload is currently active.
  bool get isUploading => _activeTake != null;

  /// Take ID currently uploading, or null.
  String? get activeTake => _activeTake;

  /// Highest acknowledged sequence number for the active upload.
  int get ackedSeq => _ackedSeq;

  /// Current bytes sent on `stream=1` awaiting `ack(stream=1)`.
  int get inFlightBytes => _inFlightBytes;

  /// Handles `uploadStart`: validates metadata and pruning bounds, sends `cmdAck` + `uploadMeta`,
  /// and begins lazy segment-by-segment streaming.
  ControlMessage handleStart(UploadStartMessage cmd) {
    if (_activeTake != null) {
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: 'phone.upload.busy',
        message: 'Upload for $_activeTake is already in progress.',
        fix: 'Wait for or abort the active upload before starting another.',
      );
    }
    final metaRes = _store.buildUploadMeta(
      cmd.take,
      fallbackHello: _currentHello(),
      fallbackSettings: _fallbackSettings?.call(),
    );
    if (metaRes case final Err<UploadMetaMessage> err) {
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: err.id,
        message: err.message,
        fix: err.fix,
      );
    }
    final readerRes = _store.openUploadReader(cmd.take, ackSeq: cmd.ackSeq);
    if (readerRes case final Err<TakeUploadReader> err) {
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: err.id,
        message: err.message,
        fix: err.fix,
      );
    }
    final meta = (metaRes as Ok<UploadMetaMessage>).value;
    final reader = (readerRes as Ok<TakeUploadReader>).value;
    final gen = ++_generation;
    _activeTake = cmd.take;
    _activeReader = reader;
    _ackedSeq = cmd.ackSeq;
    _inFlight.clear();
    _inFlightBytes = 0;
    _onUploadingChanged?.call(true);

    final ackSent = _sendControl(CmdAckMessage(replyTo: cmd.cmdId, ok: true));
    if (ackSent case final Err<void> err) {
      _finishSession(gen);
      _onError(err.retype());
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: err.id,
        message: err.message,
        fix: err.fix,
      );
    }
    final metaSent = _sendControl(meta);
    if (metaSent case final Err<void> err) {
      _finishSession(gen);
      _onError(err.retype());
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: err.id,
        message: err.message,
        fix: err.fix,
      );
    }

    final windowBytes = cmd.windowBytes > 0 ? cmd.windowBytes : 1;
    _pumpFuture = _runPump(gen, reader, windowBytes);
    unawaited(_pumpFuture);
    return _alreadyRepliedSentinel;
  }

  /// Handles `uploadAbort`: cancels the active upload and returns `cmdAck`.
  ControlMessage handleAbort(UploadAbortMessage cmd) {
    final current = _activeTake;
    if (current != null && current != cmd.take) {
      return CmdAckMessage(
        replyTo: cmd.cmdId,
        ok: false,
        id: 'phone.upload.mismatch',
        message: 'Active upload is $current, not ${cmd.take}.',
        fix: 'Abort the currently active upload take.',
      );
    }
    cancel();
    return CmdAckMessage(replyTo: cmd.cmdId, ok: true);
  }

  /// Advances the flow-control window on `ack { stream: 1, take, seq }`.
  void onAck(String take, int seq) {
    final active = _activeTake;
    if (active == null) return;
    if (take.isNotEmpty && take != active) return;
    if (seq > _ackedSeq) {
      _ackedSeq = seq;
    }
    while (_inFlight.isNotEmpty && _inFlight.first.seq <= _ackedSeq) {
      final done = _inFlight.removeFirst();
      _inFlightBytes = (_inFlightBytes - done.bytes).clamp(0, _inFlightBytes);
    }
    _store.ack(seq, take: active);
    _wakeWindow();
  }

  /// Cancels any active upload (e.g. on disconnect, abort, or close).
  void cancel() {
    final wasUploading = _activeTake != null;
    _generation++;
    _activeTake = null;
    _activeReader?.close();
    _activeReader = null;
    _inFlight.clear();
    _inFlightBytes = 0;
    _wakeWindow();
    if (wasUploading) {
      _onUploadingChanged?.call(false);
    }
  }

  /// Sentinel returned by [handleStart] to indicate `cmdAck` was already transmitted before `uploadMeta`.
  static bool isAlreadyReplied(ControlMessage msg) =>
      identical(msg, _alreadyRepliedSentinel);

  static const ControlMessage _alreadyRepliedSentinel = CmdAckMessage(
    replyTo: null,
    ok: true,
  );

  Future<void> _runPump(
    int gen,
    TakeUploadReader reader,
    int windowBytes,
  ) async {
    try {
      while (gen == _generation) {
        final next = reader.nextPacket();
        if (next case final Err<StoredUploadPacket?> err) {
          _onError(err.retype());
          return;
        }
        final item = (next as Ok<StoredUploadPacket?>).value;
        if (item == null) return;
        final pktLen = item.packet.length;
        while (gen == _generation &&
            _inFlightBytes > 0 &&
            _inFlightBytes + pktLen > windowBytes) {
          await _waitForWindow();
        }
        if (gen != _generation) return;
        _inFlight.addLast((seq: item.seq, bytes: pktLen));
        _inFlightBytes += pktLen;
        final sent = await _writeBatch(<Uint8List>[item.packet]);
        if (gen != _generation) return;
        if (sent case final Err<void> err) {
          _onError(err.retype());
          return;
        }
      }
    } finally {
      reader.close();
      _finishSession(gen);
    }
  }

  Future<void> _waitForWindow() {
    final wake = _windowWake ?? Completer<void>();
    _windowWake = wake;
    return wake.future;
  }

  void _wakeWindow() {
    final wake = _windowWake;
    _windowWake = null;
    if (wake != null && !wake.isCompleted) {
      wake.complete();
    }
  }

  void _finishSession(int gen) {
    if (gen != _generation) return;
    final wasUploading = _activeTake != null;
    _activeTake = null;
    _activeReader?.close();
    _activeReader = null;
    _inFlight.clear();
    _inFlightBytes = 0;
    _pumpFuture = null;
    _wakeWindow();
    if (wasUploading) {
      _onUploadingChanged?.call(false);
    }
  }
}
