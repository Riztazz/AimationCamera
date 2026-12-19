part of 'link.dart';

extension _PhoneLinkSession on PhoneLinkClient {
  Future<void> _doClose() async {
    final sockets = _sockets;
    final pendingWrite = _drainFuture;
    _sockets = null;
    _drainFuture = null;
    if (sockets != null) {
      await closeSocketsBounded(
        sockets,
        mediaEnded: _mediaEnded.future,
        controlEnded: _controlEnded.future,
        timeout: _closeTimeout,
        onError: _emitError,
        pendingWrite: pendingWrite,
      );
    }
    _ownedSpool?.close(deleteFiles: true);
    await _incoming.close();
    await _errors.close();
    await _states.close();
  }

  Result<void> _writeMediaPacket(Uint8List packet) {
    final sockets = _sockets;
    if (sockets == null) {
      return const Err(
        id: 'link.reconnecting',
        message: 'Media socket is offline while reconnecting.',
        fix: 'Wait for reconnect to complete.',
      );
    }
    try {
      sockets.media.add(packet);
      _statusMeter.onSocketBytes(packet.length);
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to send media frame: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  Future<Result<void>> _writeMediaBatch(int gen, List<Uint8List> batch) async {
    final sockets = _sockets;
    if (_closed || gen != _generation || sockets == null) {
      return const Err(
        id: 'link.reconnecting',
        message: 'Media socket is offline while draining spool.',
        fix: 'Wait for reconnect to complete.',
      );
    }
    try {
      await sockets.media.addStream(Stream<Uint8List>.fromIterable(batch));
      final total = batch.fold<int>(0, (sum, packet) => sum + packet.length);
      _statusMeter.onSocketBytes(total);
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to flush spooled media batch: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  void _attachSockets(LinkSockets sockets, int gen) {
    _sockets = sockets;
    final controlEnded = Completer<void>();
    final mediaEnded = Completer<void>();
    _controlEnded = controlEnded;
    _mediaEnded = mediaEnded;
    sockets.control.listen(
      (raw) => _onControlData(gen, raw),
      onDone: () => _onSocketEnded(gen, controlEnded),
      onError: (_) => _onSocketEnded(gen, controlEnded),
    );
    sockets.media.listen(
      (_) {},
      onDone: () => _onSocketEnded(gen, mediaEnded),
      onError: (_) => _onSocketEnded(gen, mediaEnded),
    );
  }

  void _onSocketEnded(int gen, Completer<void> ended) {
    if (!ended.isCompleted) ended.complete();
    if (_closed || gen != _generation) return;
    // A PC that refuses a hello sends its error and closes both sockets. The
    // decision waits a moment for the control socket to end, so that error is
    // read even when the media socket ends first.
    unawaited(
      _controlEnded.future
          .timeout(refusalReadWait, onTimeout: () {})
          .then((_) => _afterSocketEnded(gen)),
    );
  }

  /// Reconnects a link the PC welcomed whose current attempt it did not
  /// refuse; closes any other, the refusal already on [incoming].
  void _afterSocketEnded(int gen) {
    if (_closed || gen != _generation) return;
    final reconnect = _reconnect;
    if (reconnect != null && _welcomed && _refusal == null) {
      _beginReconnect(reconnect);
    } else {
      unawaited(close());
    }
  }

  void _beginReconnect(
    ReconnectConfig config, {
    Duration initialPause = Duration.zero,
  }) {
    final gen = ++_generation;
    _drainFuture = null;
    _log?.detach();
    _outbox.onDisconnected();
    final old = _sockets;
    _sockets = null;
    if (old != null) destroySockets(old);
    if (!_controlEnded.isCompleted) _controlEnded.complete();
    if (!_mediaEnded.isCompleted) _mediaEnded.complete();
    _setState(LinkConnectionState.reconnecting);
    _reconnector.start(
      config: config,
      initialPause: initialPause,
      onAttemptOpened: (sockets) {
        if (_closed || gen != _generation) return false;
        _attemptWelcomed = false;
        _refusal = null;
        try {
          sockets.control.add(_hello.toJsonString());
        } on Object {
          return false;
        }
        _attachSockets(sockets, gen);
        return true;
      },
      onTimeout: (err) {
        _emitError(err);
        unawaited(close());
      },
    );
  }

  void _onSpoolError(Err<Object?> err) {
    _emitError(err);
    _log?.error('${err.id}: ${err.message}');
    final message = ErrorMessage(
      id: err.id,
      message: err.message,
      fix: err.fix,
    );
    if (_sockets != null && !_outbox.isBuffering) {
      if (sendControl(message) is Err<void>) {
        _pendingSpoolErrors.add(message);
      }
    } else {
      _pendingSpoolErrors.add(message);
    }
  }

  void _flushPendingSpoolErrors() {
    while (_pendingSpoolErrors.isNotEmpty) {
      if (sendControl(_pendingSpoolErrors.first) is Err<void>) {
        break;
      }
      _pendingSpoolErrors.removeAt(0);
    }
  }

  void _setState(LinkConnectionState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  void _emitError(Err<Object?> err) {
    if (!_errors.isClosed) _errors.add(err);
  }

  void _onControlData(int gen, Object? raw) {
    if (_closed || gen != _generation) return;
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
        _handleControlMessage(gen, value, t1);
        if (!_incoming.isClosed) _incoming.add(value);
      case final Err<ControlMessage> err:
        _emitError(err.retype());
        sendControl(
          ErrorMessage(id: err.id, message: err.message, fix: err.fix),
        );
    }
  }

  void _handleControlMessage(int gen, ControlMessage value, int t1) {
    switch (value) {
      case SyncMessage(:final t0Ns):
        final reply = SyncedMessage(t0Ns: t0Ns, t1Ns: t1, t2Ns: _clock.nowNs());
        if (sendControl(reply) case final Err<void> err) {
          _emitError(err.retype());
        }
      case RecordMessage(:final take):
        _outbox.spool?.startTake(take);
      case AckMessage(:final seq):
        _outbox.spool?.ack(seq);
      case SavedMessage(:final take):
        if (_outbox.spool?.markSaved(take) case final Err<void> err) {
          _emitError(err.retype());
        }
      case WelcomeMessage(:final ackSeq, :final take):
        _welcomed = true;
        _attemptWelcomed = true;
        if (take != null) _outbox.spool?.startTake(take);
        _startWelcomeDrain(gen, ackSeq);
      case final ErrorMessage error when !_attemptWelcomed:
        _refusal = error;
      case _:
        break;
    }
  }

  void _startWelcomeDrain(int gen, int ackSeq) {
    if (!_outbox.isBuffering) {
      _outbox.spool?.ack(ackSeq);
      _flushPendingSpoolErrors();
      _log?.attach(sendControl);
      _setState(LinkConnectionState.connected);
      return;
    }
    if (_drainFuture != null) return;
    final future = _finishWelcomeDrain(gen, ackSeq);
    _drainFuture = future;
    unawaited(future);
  }

  Future<void> _finishWelcomeDrain(int gen, int ackSeq) async {
    final drained = await _outbox.drainOnWelcome(
      ackSeq,
      writeBatch: (batch) => _writeMediaBatch(gen, batch),
      isCancelled: () => _closed || gen != _generation,
      onSpoolError: _onSpoolError,
    );
    if (_closed || gen != _generation) return;
    _drainFuture = null;
    if (drained case final Err<void> err) {
      _emitError(err.retype());
      final reconnect = _reconnect;
      if (reconnect != null) _beginReconnect(reconnect);
      return;
    }
    _flushPendingSpoolErrors();
    _log?.attach(sendControl);
    _setState(LinkConnectionState.connected);
  }
}
