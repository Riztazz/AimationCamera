part of 'live_view_model.dart';

/// The Live screen's answers to AImation's Protocol v2 link events.
/// Every camera call runs through [CaptureController.enqueue] in arrival order.
extension _LiveLinkEvents on LiveViewModel {
  void _onLinkEvent(LinkEvent event) {
    if (_disposed || _stopped) return;
    switch (event) {
      case final LinkWelcome welcome:
        _handleWelcome(welcome, applyConfigure: true);
      case LinkConfigure(:final config, :final cmdId):
        if (_recordingTake != null) {
          _refuseConfigureWhileRecording(config, cmdId);
          return;
        }
        final orient = _capture.lensOrientation(config.lens);
        _setState(
          _state.copyWith(
            lensId: config.lens,
            lensFacing: orient.facing,
            sensorOrientationDeg: orient.orientationDeg,
            width: config.width,
            height: config.height,
            fps: config.fps,
            depthEnabled: config.depth,
            depthFps: config.depth ? (config.depthFps ?? 30) : 0,
          ),
        );
        final session = _session;
        unawaited(
          _capture.enqueue(() => _applyConfigure(config, cmdId, session)),
        );
      case LinkSet(:final controls, :final cmdId):
        final session = _session;
        unawaited(_capture.enqueue(() => _applySet(controls, cmdId, session)));
      case LinkRecord(:final take, :final cmdId, :final autoLock):
        _link.logInfo('take: record $take');
        _recordingTake = take;
        _startRecTimer();
        _setState(
          _state.copyWith(
            isRecording: true,
            recordingSeconds: 0,
            clearSavedLocallyNotice: true,
          ),
        );
        final session = _session;
        unawaited(
          _capture.enqueue(() async {
            if (!_isLive(session) || _recordingTake != take) return;
            final recStart = await _camera.startRecording(autoLock: autoLock);
            if (!_isLive(session) || _recordingTake != take) return;
            if (recStart case Err(:final id, :final message, :final fix)) {
              _recordingTake = null;
              _cancelRecTimer();
              _link.logWarn('camera: startRecording refused ($id): $message');
              await _link.sendCmdAck(
                replyTo: cmdId,
                ok: false,
                id: id,
                message: message,
                fix: fix,
              );
              _setState(
                _state.copyWith(
                  isRecording: false,
                  cameraError: (
                    title: 'Record refused',
                    message: message,
                    fix: fix,
                  ),
                ),
              );
              return;
            }
            _link.beginTake(take, settings: _capture.lastSettings);
            await _askKeyFrame();
          }),
        );
      case LinkStop(:final take):
        _link.logInfo('take: stop $take');
        final wasRecording = _recordingTake == take;
        if (wasRecording) _recordingTake = null;
        _cancelRecTimer();
        _setState(
          _state.copyWith(
            isRecording: false,
            isFinalizing: wasRecording,
            canStopAndSaveLocally: false,
          ),
        );
        if (wasRecording) {
          final session = _session;
          unawaited(
            _capture.enqueue(() async {
              await _camera.stopRecording();
              if (!_isLive(session)) return;
              _setState(_state.copyWith(isFinalizing: false));
            }),
          );
        }
      case LinkCalibrate(:final cmdId, :final active):
        final session = _session;
        unawaited(
          _capture.enqueue(() async {
            if (!_isLive(session)) return;
            await _capture.handleCalibrate(cmdId: cmdId, active: active);
          }),
        );
      case LinkUploadStarted(:final take, :final ackSeq, :final totalSeq):
        final session = _session;
        _setState(
          _state.copyWith(
            isUploading: true,
            uploadingTake: take,
            uploadAckSeq: ackSeq,
            uploadTotalSeq: totalSeq,
          ),
        );
        unawaited(
          _capture.enqueue(() async {
            if (!_isLive(session)) return;
            await _capture.setStreamingPaused(true);
          }),
        );
      case LinkUploadProgress(:final take, :final ackSeq, :final totalSeq):
        if (_state.isUploading && _state.uploadingTake == take) {
          _setState(
            _state.copyWith(uploadAckSeq: ackSeq, uploadTotalSeq: totalSeq),
          );
        }
      case LinkUploadEnded():
        final session = _session;
        _setState(
          _state.copyWith(
            isUploading: false,
            clearUploadingTake: true,
            uploadAckSeq: 0,
            uploadTotalSeq: 0,
          ),
        );
        unawaited(
          _capture.enqueue(() async {
            if (!_isLive(session)) return;
            await _capture.setStreamingPaused(false);
          }),
        );
      case LinkSaved():
        break;
      case LinkCue(:final cue):
        _showCue(cue);
      case LinkError(:final message, :final fix):
        _setState(_state.copyWith(linkError: (message: message, fix: fix)));
      case LinkStatus(
        :final batteryPercent,
        :final charging,
        :final thermalState,
        :final freeStorageMb,
        :final spoolSeconds,
        :final isReconnecting,
      ):
        _pendingWaitingSeconds = spoolSeconds;
        _setState(
          _state.copyWith(
            waitingSeconds: spoolSeconds,
            batteryPercent: batteryPercent,
            clearBattery: batteryPercent == null,
            charging: charging,
            heatState: thermalState,
            freeStorageMb: freeStorageMb,
            wifiState: isReconnecting ? 'reconnecting' : 'good',
            canStopAndSaveLocally: _recordingTake != null && isReconnecting,
          ),
        );
      case LinkDisconnected(:final reason):
        _flushTelemetry(notify: false);
        _cancelCueTimer();
        _capture.stopCameraLogs();
        _capture.stopCalibrationGyro();
        final activeTake = _recordingTake;
        if (activeTake != null) {
          // Permanent Wi-Fi drop mid-take: keep capturing locally into TakeStore
          // until the user taps "Stop & Save Locally".
          _capture.enterDisconnectedFallback(
            take: activeTake,
            prefs: _prefs,
            lensId: _state.lensId,
            width: _state.width,
            height: _state.height,
            fps: _state.fps,
          );
          _setState(
            _state.copyWith(
              isRecording: true,
              isUploading: false,
              clearUploadingTake: true,
              canStopAndSaveLocally: true,
              activeCue: const CueNone(),
              wifiState: 'lost',
              disconnectedReason: reason,
            ),
          );
          return;
        }
        _stopped = true;
        _session++;
        _cancelRecTimer();
        _stopClapListenerNow();
        _telemetryTimer?.cancel();
        _telemetryTimer = null;
        unawaited(_capture.stopSession());
        _setState(
          _state.copyWith(
            isRecording: false,
            isFinalizing: false,
            isUploading: false,
            clearUploadingTake: true,
            canStopAndSaveLocally: false,
            activeCue: const CueNone(),
            wifiState: 'lost',
            disconnectedReason: reason,
          ),
        );
    }
  }

  /// Applies a [LinkWelcome] event: skips resuming a take already finalized
  /// locally (`complete: true`), and applies `welcome.configure` when the
  /// camera has not yet been configured for this session.
  void _handleWelcome(LinkWelcome event, {required bool applyConfigure}) {
    final activeTake = event.activeTake;
    final completedLocally =
        activeTake != null &&
        (_takeStore.manifestFor(activeTake)?.complete ?? false);
    final effectiveTake = completedLocally ? null : activeTake;
    final wasRecording = _recordingTake != null;
    _recordingTake = effectiveTake;
    if (effectiveTake != null) {
      if (_recTimer == null || !_recTimer!.isActive) {
        _startRecTimer();
      }
    } else {
      _cancelRecTimer();
    }
    final resumeConfig =
        applyConfigure &&
            event.configure != null &&
            _capture.lastConfigure == null &&
            _link.lastConfigure == null
        ? event.configure
        : null;
    final orient = resumeConfig == null
        ? null
        : _capture.lensOrientation(resumeConfig.lens);
    _setState(
      _state.copyWith(
        pcName: event.pcName,
        isRecording: effectiveTake != null,
        canStopAndSaveLocally: false,
        recordingSeconds: effectiveTake == null ? 0 : _state.recordingSeconds,
        lensId: resumeConfig?.lens,
        lensFacing: orient?.facing,
        sensorOrientationDeg: orient?.orientationDeg,
        width: resumeConfig?.width,
        height: resumeConfig?.height,
        fps: resumeConfig?.fps,
        depthEnabled: resumeConfig?.depth,
        depthFps: resumeConfig == null
            ? null
            : (resumeConfig.depth ? (resumeConfig.depthFps ?? 30) : 0),
      ),
    );
    final session = _session;
    if (wasRecording && effectiveTake == null) {
      unawaited(
        _capture.enqueue(() async {
          if (!_isLive(session)) return;
          await _camera.stopRecording();
        }),
      );
    }
    if (resumeConfig != null) {
      unawaited(
        _capture.enqueue(() async {
          if (!_isLive(session)) return;
          await _applyConfigure(resumeConfig, null, session);
          if (!_isLive(session) ||
              effectiveTake == null ||
              _recordingTake != effectiveTake) {
            return;
          }
          await _resumeNativeRecording();
          if (!_isLive(session) || _recordingTake != effectiveTake) return;
          await _askKeyFrame();
        }),
      );
    } else if (applyConfigure && effectiveTake != null) {
      unawaited(
        _capture.enqueue(() async {
          if (!_isLive(session) || _recordingTake != effectiveTake) return;
          await _resumeNativeRecording();
          if (!_isLive(session) || _recordingTake != effectiveTake) return;
          await _askKeyFrame();
        }),
      );
    }
  }

  /// Notifies the native capture session that a resumed welcome take is recording
  /// (with `autoLock: false` so manual controls stay untouched) so depth runs at
  /// its recording rate instead of staying throttled at 15 Hz idle preview.
  Future<void> _resumeNativeRecording() async {
    if (await _camera.startRecording(autoLock: false) case Err(
      :final id,
      :final message,
    )) {
      _link.logWarn('camera: resume startRecording refused ($id): $message');
    }
  }

  /// Refuses a camera mode change while a take is active, logging a warn and
  /// reporting `camera.configure.recording` with correlated `replyTo`.
  void _refuseConfigureWhileRecording(CameraConfig config, int cmdId) {
    final take = _recordingTake ?? '';
    _link.logWarn(
      'camera: configure refused while recording $take '
      '(${config.lens} ${config.width}x${config.height} at ${config.fps} fps)',
    );
    unawaited(
      _link.sendError(
        replyTo: cmdId,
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
