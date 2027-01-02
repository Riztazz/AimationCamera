part of 'live_view_model.dart';

/// Foreground-only on-device double-clap lifecycle and trigger routing for [LiveViewModel].
extension LiveClapSession on LiveViewModel {
  /// Updates foreground visibility from `WidgetsBindingObserver`.
  ///
  /// Leaving the foreground stops the microphone listener immediately so audio
  /// is never captured in the background.
  Future<void> setAppForeground(bool foreground) async {
    if (_appForeground == foreground) return;
    _appForeground = foreground;
    await _syncClapListener();
  }

  /// Synchronizes the native clap listener with Live session state, foreground
  /// visibility, and the opt-in `handsFreeClap` setting.
  Future<void> _syncClapListener() async {
    final shouldRun =
        !_disposed &&
        !_stopped &&
        _appForeground &&
        _prefs.handsFreeClap &&
        _state.clapError == null;
    if (!shouldRun) {
      _stopClapListenerNow();
      return;
    }
    if (_clapRunning || _clapStarting) return;
    final session = _session;
    _clapStarting = true;
    _clapSub ??= _camera.clapEvents.listen(_onClapEvent);
    final res = await _camera.startClapListener();
    _clapStarting = false;
    switch (res) {
      case Ok():
        final stillWanted =
            _isLive(session) &&
            _appForeground &&
            _prefs.handsFreeClap &&
            _state.clapError == null;
        if (!stillWanted) {
          _cancelClapSub();
          await _camera.stopClapListener();
          if (_isLive(session) &&
              _appForeground &&
              _prefs.handsFreeClap &&
              _state.clapError == null) {
            await _syncClapListener();
          }
          return;
        }
        _clapRunning = true;
        _setState(
          _state.copyWith(
            clapListening: true,
            clapAwaitingSecond: false,
            clearClapError: true,
          ),
        );
      case Err(:final id, :final message, :final fix):
        _cancelClapSub();
        _clapRunning = false;
        if (!_isLive(session) || !_prefs.handsFreeClap) return;
        if (_state.mode == CaptureMode.linked) {
          _link.logWarn('clap: start failed ($id): $message');
        }
        _setState(
          _state.copyWith(
            clapListening: false,
            clapAwaitingSecond: false,
            clapLevel01: 0.0,
            clapError: (message: message, fix: fix),
          ),
        );
    }
  }

  void _stopClapListenerNow() {
    if (_clapStarting) {
      // Let the in-flight startClapListener() check `stillWanted` on completion
      // so an OS permission dialog's `inactive` dip cannot race stop against start.
      return;
    }
    _cancelClapSub();
    final wasActive = _clapRunning;
    _clapRunning = false;
    if (wasActive) {
      unawaited(_camera.stopClapListener());
    }
    if (!_disposed &&
        (_state.clapListening ||
            _state.clapAwaitingSecond ||
            _state.clapLevel01 != 0.0)) {
      _setState(
        _state.copyWith(
          clapListening: false,
          clapAwaitingSecond: false,
          clapLevel01: 0.0,
        ),
      );
    }
  }

  void _cancelClapSub() {
    final oldSub = _clapSub;
    _clapSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _onClapEvent(ClapDetectorEvent event) {
    if (_disposed || _stopped || !_appForeground || !_clapRunning) return;
    final level = event.level01.clamp(0.0, 1.0);
    if (event.awaitingSecondClap != _state.clapAwaitingSecond ||
        (level - _state.clapLevel01).abs() >= 0.04) {
      _setState(
        _state.copyWith(
          clapAwaitingSecond: event.awaitingSecondClap,
          clapLevel01: level,
        ),
      );
    }
    if (!event.triggered) return;
    if (_state.mode == CaptureMode.linked) {
      if (!_state.isUploading && _state.disconnectedReason == null) {
        _link.logInfo('clap: double-clap trigger sent to PC');
        unawaited(
          _link.sendTrigger(pl.TriggerAction.toggle, pl.TriggerSource.clap),
        );
      }
      return;
    }
    unawaited(toggleOfflineRecording());
  }
}
