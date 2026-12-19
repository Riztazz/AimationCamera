part of 'live_view_model.dart';

/// The Live screen's answers to AImation's link events. Every camera call
/// runs through one queue, in the order the events arrive.
extension _LiveLinkEvents on LiveViewModel {
  void _onLinkEvent(LinkEvent event) {
    if (_disposed || _stopped) return;
    switch (event) {
      case LinkWelcome(:final pcName, :final activeTake):
        if (activeTake != null) unawaited(_askKeyFrame());
        _setState(
          _state.copyWith(pcName: pcName, isRecording: activeTake != null),
        );
      case LinkConfigure(:final config):
        _setState(
          _state.copyWith(
            width: config.width,
            height: config.height,
            fps: config.fps,
          ),
        );
        final session = _session;
        unawaited(_queueCamera(() => _applyConfigure(config, session)));
      case LinkSet(:final controls):
        unawaited(
          _queueCamera(
            () async => _reportSettings('set', await _camera.set(controls)),
          ),
        );
      case LinkRecord(:final take):
        _link.logInfo('take: record $take');
        unawaited(_askKeyFrame());
        _startRecTimer();
        _setState(_state.copyWith(isRecording: true, recordingSeconds: 0));
      case LinkStop(:final take):
        _link.logInfo('take: stop $take');
        _recTimer?.cancel();
        _setState(_state.copyWith(isRecording: false));
      case LinkCue(:final cue):
        _setState(_state.copyWith(activeCue: cue));
      case LinkError(:final message, :final fix):
        _setState(_state.copyWith(linkError: (message: message, fix: fix)));
      case LinkStatus(
        :final batteryPercent,
        :final charging,
        :final thermalState,
        :final spoolSeconds,
        :final isReconnecting,
      ):
        _setState(
          _state.copyWith(
            waitingSeconds: spoolSeconds,
            batteryPercent: batteryPercent,
            clearBattery: batteryPercent == null,
            charging: charging,
            heatState: thermalState,
            wifiState: isReconnecting ? 'reconnecting' : 'good',
          ),
        );
      case LinkDisconnected(:final reason):
        _stopped = true;
        _session++;
        _recTimer?.cancel();
        _stopFrames();
        unawaited(_camera.stop());
        _setState(
          _state.copyWith(
            isRecording: false,
            wifiState: 'lost',
            disconnectedReason: reason,
          ),
        );
    }
  }

  /// Runs [work] after every camera call queued before it, so a set never
  /// overtakes a configure or the capture start that follows it: both reset
  /// the device's shutter cap.
  Future<void> _queueCamera(Future<void> Function() work) {
    final prior = _cameraWork;
    final next = prior == null ? work() : prior.then((_) => work());
    _cameraWork = next;
    return next;
  }

  /// Asks the encoder for a key frame, where a take starts, and tells
  /// AImation when the camera refuses.
  Future<void> _askKeyFrame() async {
    if (await _camera.requestKeyFrame() case Err(
      :final id,
      :final message,
      :final fix,
    )) {
      _link.logWarn('camera: keyframe refused ($id): $message');
      await _link.sendError(id: id, message: message, fix: fix);
    }
  }
}
