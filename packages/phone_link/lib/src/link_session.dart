part of 'link.dart';

extension _PhoneLinkSession on PhoneLinkClient {
  Future<void> _doClose() async {
    final sockets = _sockets;
    final closeGen = _generation;
    final pendingWrite = sockets == null
        ? null
        : _flushBeforeClose(closeGen, sockets);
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
    _generation++;
    _sockets = null;
    _drainFuture = null;
    _mediaPumpFuture = null;
    _mediaWriteTail = Future<void>.value();
    _ownedStore?.close();
    await _incoming.close();
    await _errors.close();
    await _states.close();
  }

  Future<void> _flushBeforeClose(int gen, LinkSockets sockets) async {
    if (_drainFuture != null) {
      try {
        await _drainFuture;
      } on Object {
        // Best-effort wait before close.
      }
    }
    if (_mediaPumpFuture != null) {
      try {
        await _mediaPumpFuture;
      } on Object {
        // Best-effort wait before close.
      }
    }
    try {
      await _mediaWriteTail;
    } on Object {
      // Best-effort wait before close.
    }
    // Drain any packets enqueued synchronously right before close().
    if (!_outbox.isBuffering && _sockets == sockets && gen == _generation) {
      while (_outbox.hasPendingPackets &&
          _sockets == sockets &&
          gen == _generation) {
        final batch = _outbox.nextBatch(onStoreError: _onStoreError);
        if (batch.isEmpty) break;
        final res = await _writeMediaBatch(gen, batch);
        if (res is Err<void>) break;
      }
    }
  }

  void _scheduleMediaPump(int gen) {
    if (_closed ||
        _mediaPumpRunning ||
        gen != _generation ||
        _sockets == null ||
        _outbox.isBuffering ||
        isUploading) {
      return;
    }
    if (!_outbox.hasPendingPackets) return;
    _mediaPumpRunning = true;
    final future = _runMediaPump(gen);
    _mediaPumpFuture = future;
    unawaited(future);
  }

  Future<void> _runMediaPump(int gen) async {
    try {
      while (!_closed &&
          gen == _generation &&
          _sockets != null &&
          !_outbox.isBuffering &&
          !isUploading) {
        final batch = _outbox.nextBatch(onStoreError: _onStoreError);
        if (batch.isEmpty) break;
        final sent = await _writeMediaBatch(gen, batch);
        if (gen != _generation) return;
        if (sent case final Err<void> err) {
          _handleMediaWriteFailure(gen, err);
          return;
        }
      }
    } finally {
      _mediaPumpRunning = false;
      if (gen == _generation && _mediaPumpFuture != null) {
        _mediaPumpFuture = null;
      }
    }
  }

  Future<Result<void>> _writeUploadBatch(List<Uint8List> batch) async {
    final gen = _generation;
    final res = await _writeMediaBatch(gen, batch);
    if (res case final Err<void> err) {
      _handleMediaWriteFailure(gen, err);
    }
    return res;
  }

  /// Serializes every `/media` write on one per-generation Future chain so
  /// live sends, welcome drain, and `stream=1` uploads never overlap `addStream`.
  Future<Result<void>> _writeMediaBatch(int gen, List<Uint8List> batch) {
    final prev = _mediaWriteTail;
    final done = Completer<void>();
    _mediaWriteTail = done.future;
    return () async {
      try {
        await prev;
        final sockets = _sockets;
        if (gen != _generation || sockets == null) {
          return const Err<void>(
            id: 'link.reconnecting',
            message: 'Media socket is offline.',
            fix: 'Wait for reconnect to complete.',
          );
        }
        return await _writeBatchRaw(sockets, batch);
      } finally {
        if (!done.isCompleted) done.complete();
      }
    }();
  }

  Future<Result<void>> _writeBatchRaw(
    LinkSockets sockets,
    List<Uint8List> batch,
  ) async {
    final timeout = _liveness.mediaWriteTimeout;
    final override = _mediaWriterOverride;
    try {
      if (override != null) {
        final raw = override(batch);
        unawaited(raw.catchError((Object _) => const Ok<void>(null)));
        final res = await raw.timeout(timeout);
        if (res is Ok<void>) {
          final total = batch.fold<int>(0, (sum, pkt) => sum + pkt.length);
          _statusMeter.onSocketBytes(total);
        }
        return res;
      }
      final streamFuture = sockets.media.addStream(
        Stream<Uint8List>.fromIterable(batch),
      );
      unawaited(streamFuture.catchError((Object _) {}));
      await streamFuture.timeout(timeout);
      final total = batch.fold<int>(0, (sum, pkt) => sum + pkt.length);
      _statusMeter.onSocketBytes(total);
      return const Ok(null);
    } on TimeoutException {
      return Err(
        id: 'link.media.stall',
        message:
            'Media socket stalled for ${timeout.inMilliseconds} ms without accepting bytes.',
        fix: 'Reconnecting to AImation.',
      );
    } on Object catch (error) {
      return Err(
        id: 'link.send',
        message: 'Failed to write media batch: $error',
        fix: 'Reconnect to AImation.',
      );
    }
  }

  void _handleMediaWriteFailure(int gen, Err<void> err) {
    if (_closed || gen != _generation) return;
    _emitError(err.retype());
    final reconnect = _reconnect;
    if (reconnect != null && _welcomed) {
      _beginReconnect(reconnect);
    } else if (err.id == 'link.media.stall') {
      unawaited(close());
    }
  }

  void _attachSockets(LinkSockets sockets, int gen) {
    _sockets = sockets;
    _sessionId = sockets.sessionId;
    final controlEnded = Completer<void>();
    final mediaEnded = Completer<void>();
    _controlEnded = controlEnded;
    _mediaEnded = mediaEnded;
    _resetRxSilenceTimer(gen);
    sockets.control.listen(
      (raw) {
        _resetRxSilenceTimer(gen);
        _onControlData(gen, raw);
      },
      onDone: () => _onSocketEnded(gen, controlEnded),
      onError: (_) => _onSocketEnded(gen, controlEnded),
    );
    sockets.media.listen(
      (_) => _resetRxSilenceTimer(gen),
      onDone: () => _onSocketEnded(gen, mediaEnded),
      onError: (_) => _onSocketEnded(gen, mediaEnded),
    );
  }

  void _resetRxSilenceTimer(int gen) {
    _cancelRxSilenceTimer();
    final timeout = _liveness.rxSilenceTimeout;
    if (timeout == null || _closed || gen != _generation) return;
    _rxSilenceTimer = Timer(timeout, () {
      if (_closed || gen != _generation) return;
      _emitError(
        Err<Object?>(
          id: 'link.liveness.timeout',
          message:
              'No data received from AImation for ${timeout.inMilliseconds} ms.',
          fix: 'Check network connectivity and reconnect.',
        ),
      );
      final reconnect = _reconnect;
      if (reconnect != null && _welcomed) {
        _beginReconnect(reconnect);
      } else {
        unawaited(close());
      }
    });
  }

  void _cancelRxSilenceTimer() {
    _rxSilenceTimer?.cancel();
    _rxSilenceTimer = null;
  }

  void _onSocketEnded(int gen, Completer<void> ended) {
    if (!ended.isCompleted) ended.complete();
    if (_closed || gen != _generation) return;
    unawaited(
      _controlEnded.future
          .timeout(refusalReadWait, onTimeout: () {})
          .then((_) => _afterSocketEnded(gen)),
    );
  }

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
    _cancelRxSilenceTimer();
    _drainFuture = null;
    _mediaPumpFuture = null;
    _mediaWriteTail = Future<void>.value();
    _mediaPumpRunning = false;
    _commandFifo.reset();
    _uploadEngine?.cancel();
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

  void _handleLowStorageStop(String take) {
    _onLowStorageStop?.call(take);
  }

  void _onStoreError(Err<Object?> err) {
    _emitError(err);
    _log?.error('${err.id}: ${err.message}');
    final message = ErrorMessage(
      replyTo: null,
      id: err.id,
      message: err.message,
      fix: err.fix,
    );
    if (_sockets != null && !_outbox.isBuffering) {
      if (sendControl(message) is Err<void>) {
        _pendingStoreErrors.add(message);
      }
    } else {
      _pendingStoreErrors.add(message);
    }
  }

  void _flushPendingStoreErrors() {
    while (_pendingStoreErrors.isNotEmpty) {
      if (sendControl(_pendingStoreErrors.first) is Err<void>) {
        break;
      }
      _pendingStoreErrors.removeAt(0);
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
      sendControl(
        ErrorMessage(
          replyTo: null,
          id: err.id,
          message: err.message,
          fix: err.fix,
        ),
      );
      return;
    }
    switch (ControlMessage.parse(raw)) {
      case Ok(:final value):
        _handleControlMessage(gen, value, t1);
        if (!_incoming.isClosed) _incoming.add(value);
      case final Err<ControlMessage> err:
        _emitError(err.retype());
        sendControl(
          ErrorMessage(
            replyTo: null,
            id: err.id,
            message: err.message,
            fix: err.fix,
          ),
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
      case AckMessage(:final stream, :final take, :final seq):
        if (stream == uploadMediaStream) {
          _uploadEngine?.onAck(take, seq);
        } else {
          _outbox.store?.ack(seq, take: take);
        }
      case WelcomeMessage(:final ackSeq, :final take, :final savedTakes):
        _welcomed = true;
        _attemptWelcomed = true;
        _outbox.store?.reconcileSavedTakes(savedTakes);
        _outbox.store?.reconcileActiveTake(take);
        _outbox.pruneLiveRecordedCache();
        if (take != null) {
          final existing = _outbox.store?.manifestFor(take);
          if (existing == null || !existing.complete) {
            _outbox.store?.startTake(take, hello: _hello, isLive: true);
          }
        }
        sendTakesList();
        _startWelcomeDrain(gen, ackSeq);
      case final ErrorMessage error when !_attemptWelcomed:
        _refusal = error;
      case final SavedMessage cmd:
        _enqueueStatefulCommand(gen, cmd.cmdId, () async {
          final res = _outbox.store?.markSaved(cmd.take);
          if (res case final Err<void> err) {
            _emitError(err.retype());
            sendControl(
              CmdAckMessage(
                replyTo: cmd.cmdId,
                ok: false,
                id: err.id,
                message: err.message,
                fix: err.fix,
              ),
            );
          } else {
            sendControl(CmdAckMessage(replyTo: cmd.cmdId, ok: true));
          }
        });
      case final UploadStartMessage cmd:
        _enqueueStatefulCommand(gen, cmd.cmdId, () async {
          final engine = _uploadEngine;
          if (engine == null) {
            sendControl(
              CmdAckMessage(
                replyTo: cmd.cmdId,
                ok: false,
                id: 'phone.upload.unsupported',
                message: 'No TakeStore is configured on this client.',
                fix: 'Open PhoneLinkClient with a TakeStore.',
              ),
            );
            return;
          }
          final reply = engine.handleStart(cmd);
          if (!UploadEngine.isAlreadyReplied(reply)) {
            sendControl(stampReplyTo(reply, cmd.cmdId));
          }
        });
      case final UploadAbortMessage cmd:
        _enqueueStatefulCommand(gen, cmd.cmdId, () async {
          final engine = _uploadEngine;
          final reply = engine == null
              ? CmdAckMessage(replyTo: cmd.cmdId, ok: true)
              : engine.handleAbort(cmd);
          sendControl(stampReplyTo(reply, cmd.cmdId));
        });
      case final ControlMessage cmd when isStatefulCommand(cmd):
        final cmdId = commandIdOf(cmd)!;
        final handler = _onCommand;
        if (handler != null) {
          _enqueueStatefulCommand(gen, cmdId, () async {
            final reply = await handler(cmd);
            if (_closed || gen != _generation) return;
            if (reply != null) {
              sendControl(stampReplyTo(reply, cmdId));
            }
          });
        } else if (cmd is RecordMessage && _autoStartStoreOnRecord) {
          _outbox.store?.startTake(cmd.take, hello: _hello, isLive: true);
        }
      case _:
        break;
    }
  }

  void _enqueueStatefulCommand(
    int gen,
    int cmdId,
    Future<void> Function() run,
  ) {
    _commandFifo.enqueue(cmdId, () async {
      if (_closed || gen != _generation) return;
      await run();
    });
  }

  void _startWelcomeDrain(int gen, int ackSeq) {
    if (!_outbox.isBuffering) {
      _outbox.store?.ack(ackSeq);
      _flushPendingStoreErrors();
      _log?.attach(sendControl);
      _setState(LinkConnectionState.connected);
      _scheduleMediaPump(gen);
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
      onStoreError: _onStoreError,
    );
    if (_closed || gen != _generation) return;
    _drainFuture = null;
    if (drained case final Err<void> err) {
      _emitError(err.retype());
      final reconnect = _reconnect;
      if (reconnect != null) _beginReconnect(reconnect);
      return;
    }
    _flushPendingStoreErrors();
    _log?.attach(sendControl);
    _setState(LinkConnectionState.connected);
    _scheduleMediaPump(gen);
  }
}
