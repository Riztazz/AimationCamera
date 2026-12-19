part of 'link.dart';

extension _PhoneLinkSession on PhoneLinkClient {
  Future<void> _doClose() async {
    final sockets = _sockets;
    _sockets = null;
    if (sockets != null) {
      await closeSocketsBounded(
        sockets,
        mediaEnded: _mediaEnded.future,
        controlEnded: _controlEnded.future,
        timeout: _closeTimeout,
        onError: _emitError,
      );
    }
    _ownedSpool?.close();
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
    final reconnect = _reconnect;
    if (reconnect != null) {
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
        _handleControlMessage(value, t1);
        if (!_incoming.isClosed) _incoming.add(value);
      case final Err<ControlMessage> err:
        _emitError(err.retype());
        sendControl(
          ErrorMessage(id: err.id, message: err.message, fix: err.fix),
        );
    }
  }

  void _handleControlMessage(ControlMessage value, int t1) {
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
      case WelcomeMessage(:final ackSeq):
        final drained = _outbox.onWelcome(
          ackSeq,
          writeSocket: _writeMediaPacket,
        );
        if (drained case final Err<void> err) {
          _emitError(err.retype());
          final reconnect = _reconnect;
          if (reconnect != null) _beginReconnect(reconnect);
          return;
        }
        _log?.attach(sendControl);
        _setState(LinkConnectionState.connected);
      case _:
        break;
    }
  }
}
