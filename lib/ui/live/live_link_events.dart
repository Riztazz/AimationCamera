part of 'live_view_model.dart';

/// The Live screen's answers to AImation's link events. Every camera call
/// runs through one queue, in the order the events arrive.
extension _LiveLinkEvents on LiveViewModel {
  void _onLinkEvent(LinkEvent event) {
    if (_disposed || _stopped) return;
    switch (event) {
      case LinkWelcome(:final pcName, :final activeTake):
        _recordingTake = activeTake;
        if (activeTake != null) {
          if (_recTimer == null || !_recTimer!.isActive) {
            _startRecTimer();
          }
          unawaited(_askKeyFrame());
        } else {
          _cancelRecTimer();
        }
        _setState(
          _state.copyWith(
            pcName: pcName,
            isRecording: activeTake != null,
            recordingSeconds: activeTake == null ? 0 : _state.recordingSeconds,
          ),
        );
      case LinkConfigure(:final config):
        if (_recordingTake != null) {
          _refuseConfigureWhileRecording(config);
          return;
        }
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
        final session = _session;
        unawaited(_queueCamera(() => _applySet(controls, session)));
      case LinkRecord(:final take):
        _link.logInfo('take: record $take');
        _recordingTake = take;
        _startRecTimer();
        _setState(_state.copyWith(isRecording: true, recordingSeconds: 0));
        final session = _session;
        unawaited(
          _queueCamera(() async {
            if (!_isLive(session) || _recordingTake != take) return;
            _link.beginTake(take);
            await _askKeyFrame();
          }),
        );
      case LinkStop(:final take):
        _link.logInfo('take: stop $take');
        if (_recordingTake == take) _recordingTake = null;
        _cancelRecTimer();
        _setState(_state.copyWith(isRecording: false));
      case LinkCue(:final cue):
        _showCue(cue);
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
        _recordingTake = null;
        _cancelRecTimer();
        _cancelCueTimer();
        _stopFrames();
        _stopCameraLogs();
        unawaited(_camera.stop());
        _setState(
          _state.copyWith(
            isRecording: false,
            activeCue: const CueNone(),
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

  /// Refuses a camera mode change while a take is active, logging a warn and
  /// reporting `camera.configure.recording` to AImation.
  void _refuseConfigureWhileRecording(CameraConfig config) {
    final take = _recordingTake ?? '';
    _link.logWarn(
      'camera: configure refused while recording $take '
      '(${config.lens} ${config.width}x${config.height} at ${config.fps} fps)',
    );
    unawaited(
      _link.sendError(
        id: 'camera.configure.recording',
        message: 'Cannot change camera mode while recording $take.',
        fix: 'Stop the take before changing resolution, lens, or frame rate.',
      ),
    );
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
