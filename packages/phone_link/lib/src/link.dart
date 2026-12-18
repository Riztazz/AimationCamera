import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'clock.dart';
import 'frame_header.dart';
import 'link_sockets.dart';
import 'link_target.dart';
import 'messages.dart';
import 'protocol.dart';
import 'result.dart';

/// Dual-socket TLS WebSocket client for `/control` and `/media`.
final class PhoneLinkClient {
  final HttpClient _httpClient;
  final WebSocket _controlSocket;
  final WebSocket _mediaSocket;
  final Clock _clock;
  final StreamController<ControlMessage> _incoming =
      StreamController<ControlMessage>.broadcast();
  final StreamController<Err<Object?>> _errors =
      StreamController<Err<Object?>>.broadcast();
  final Completer<void> _done = Completer<void>();
  final Completer<void> _controlEnded = Completer<void>();
  final Completer<void> _mediaEnded = Completer<void>();
  Timer? _statusTimer;
  bool _closed = false;
  Future<void>? _closeFuture;

  PhoneLinkClient._(
    this._httpClient,
    this._controlSocket,
    this._mediaSocket,
    this._clock,
  ) {
    _controlSocket.listen(
      _onControlData,
      onDone: () => _onSocketEnded(_controlEnded),
      onError: (_) => _onSocketEnded(_controlEnded),
    );
    _mediaSocket.listen(
      (_) {},
      onDone: () => _onSocketEnded(_mediaEnded),
      onError: (_) => _onSocketEnded(_mediaEnded),
    );
  }

  /// Connects `/control` and `/media` to [target] with no trusted system roots so every cert goes through SHA-256 pinning.
  static Future<Result<PhoneLinkClient>> connect({
    required LinkTarget target,
    required HelloMessage hello,
    Clock? clock,
  }) async {
    final opened = await openPinnedSockets(target);
    if (opened case final Err<LinkSockets> err) return err.retype();
    final sockets = (opened as Ok<LinkSockets>).value;
    final client = PhoneLinkClient._(
      sockets.httpClient,
      sockets.control,
      sockets.media,
      clock ?? StopwatchClock(),
    );
    if (client.sendControl(hello) case final Err<void> err) {
      await client.close();
      return err.retype();
    }
    return Ok(client);
  }

  /// Broadcast stream of parsed incoming [ControlMessage]s from AImation.
  Stream<ControlMessage> get incoming => _incoming.stream;

  /// Broadcast stream of non-fatal link or protocol errors surfaced on this connection.
  Stream<Err<Object?>> get errors => _errors.stream;

  /// Completes when either socket closes or [close] is called.
  Future<void> get done => _done.future;

  /// Whether this link has been closed locally or by the remote peer.
  bool get isClosed => _closed;

  /// Sends one [ControlMessage] as exact compact JSON text on `/control`.
  Result<void> sendControl(ControlMessage message) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a control message on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    try {
      _controlSocket.add(message.toJsonString());
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send control message: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  /// Sends one binary media message (`96-byte header + payload`) on `/media`.
  Result<void> sendMediaFrame(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.closed',
        message: 'Cannot send a media frame on a closed link.',
        fix: 'Reconnect to AImation.',
      );
    }
    final packet = Uint8List(frameHeaderBytes + payload.length);
    packet.setRange(0, frameHeaderBytes, header.encode());
    if (payload.isNotEmpty) {
      packet.setRange(frameHeaderBytes, packet.length, payload);
    }
    try {
      _mediaSocket.add(packet);
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send media frame: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  /// Starts sending periodic `status` messages once per [interval].
  void startStatusTimer(
    StatusMessage Function() buildStatus, {
    Duration interval = statusEvery,
  }) {
    _statusTimer?.cancel();
    _statusTimer = Timer.periodic(interval, (_) {
      if (_closed) {
        return;
      }
      if (sendControl(buildStatus()) case Err(
        :final id,
        :final message,
        :final fix,
      )) {
        _emitError(Err<Object?>(id: id, message: message, fix: fix));
      }
    });
  }

  /// Closes both WebSockets, stops timers, and releases the underlying [HttpClient].
  ///
  /// `/media` closes first and its close is awaited with no timeout, so every
  /// frame queued before the call reaches the PC. The future completes once the
  /// PC answered both closes, or dart:io's own close timer ended a socket, so
  /// nothing of the link keeps the isolate alive afterwards.
  Future<void> close() {
    if (_closeFuture != null) {
      return _closeFuture!;
    }
    _closed = true;
    _statusTimer?.cancel();
    _statusTimer = null;
    if (!_done.isCompleted) {
      _done.complete();
    }
    _closeFuture = _doClose();
    return _closeFuture!;
  }

  Future<void> _doClose() async {
    await _closeSocket(_mediaSocket, '/media');
    await _closeSocket(_controlSocket, '/control');
    await Future.wait(<Future<void>>[_mediaEnded.future, _controlEnded.future]);
    _httpClient.close(force: true);
    await _incoming.close();
    await _errors.close();
  }

  Future<void> _closeSocket(WebSocket socket, String path) async {
    try {
      await socket.close();
    } on Object catch (error) {
      _emitError(
        Err<Object?>(
          id: 'link.close',
          message: 'Closing $path failed: $error',
          fix: 'Reconnect to AImation; frames queued on $path may be lost.',
        ),
      );
    }
  }

  void _onSocketEnded(Completer<void> ended) {
    if (!ended.isCompleted) {
      ended.complete();
    }
    unawaited(close());
  }

  void _emitError(Err<Object?> err) {
    if (!_errors.isClosed) {
      _errors.add(err);
    }
  }

  void _onControlData(Object? raw) {
    final t1 = _clock.nowNs();
    if (raw is! String) {
      const err = Err<Object?>(
        id: 'phone.message.json',
        message: 'Control socket received a non-text frame.',
        fix: 'Send compact UTF-8 JSON text messages on /control.',
      );
      _emitError(err);
      sendControl(ErrorMessage(id: err.id, message: err.message, fix: err.fix));
      return;
    }
    switch (ControlMessage.parse(raw)) {
      case Ok(:final value):
        if (value is SyncMessage) {
          final reply = SyncedMessage(
            t0Ns: value.t0Ns,
            t1Ns: t1,
            t2Ns: _clock.nowNs(),
          );
          if (sendControl(reply) case Err(
            :final id,
            :final message,
            :final fix,
          )) {
            _emitError(Err<Object?>(id: id, message: message, fix: fix));
          }
        }
        if (!_incoming.isClosed) {
          _incoming.add(value);
        }
      case Err(:final id, :final message, :final fix):
        _emitError(Err<Object?>(id: id, message: message, fix: fix));
        sendControl(ErrorMessage(id: id, message: message, fix: fix));
    }
  }
}
