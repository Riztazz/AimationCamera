part of 'live_view_model.dart';

/// Standalone offline capture ("in the wild") commands for [LiveViewModel].
extension LiveOfflineSession on LiveViewModel {
  /// Starts standalone offline capture ("in the wild") with Design 460 defaults.
  Future<void> startOffline() async {
    final session = ++_session;
    _resetSessionCounters();
    final prefs = await _store.loadPrefs();
    if (!_isLive(session)) return;
    _prefs = prefs;
    final caps = await _capture.scanCapabilities();
    if (!_isLive(session)) return;
    final hello = parseFilteredHello(caps.report, prefs);
    final lenses = hello?.lenses ?? const <pl.Lens>[];
    final maxEncMbps = hello?.encoders.firstOrNull?.max.mbps ?? maxOfflineMbps;
    final defaultLens = lenses.isNotEmpty
        ? selectDefaultOfflineLens(lenses)
        : null;
    final modes = defaultLens != null
        ? buildOfflineModes(defaultLens, maxEncoderMbps: maxEncMbps)
        : const <OfflineModeOption>[];
    final baseMode = selectDefaultOfflineMode(modes);
    final hasDepth = lensSupportsDepth(defaultLens);
    final plan = _planOfflineDepth(
      lens: defaultLens,
      modes: modes,
      baseMode: baseMode,
      wantDepth: prefs.offlineDepth && hasDepth,
    );
    final lensId = defaultLens?.id ?? 'back-wide';
    final orient = _capture.lensOrientation(lensId);
    final texId = switch (await _camera.aimTextureId()) {
      Ok(:final value) => value,
      Err() => null,
    };
    if (!_isLive(session)) return;
    _setState(
      LiveState(
        mode: CaptureMode.offline,
        pcName: 'Offline',
        aimTextureId: texId,
        lensId: lensId,
        lensFacing: defaultLens?.position ?? orient.facing,
        sensorOrientationDeg:
            defaultLens?.sensorOrientationDeg ?? orient.orientationDeg,
        width: plan.mode.width,
        height: plan.mode.height,
        fps: plan.mode.fps,
        targetMbps: plan.mode.mbps,
        wifiState: 'offline',
        allowTorch: prefs.allowTorch,
        lensHasTorch: defaultLens?.torch ?? false,
        lensHasDepth: hasDepth,
        depthEnabled: plan.depthEnabled,
        depthFps: plan.depthFps,
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
        handsFreeClap: prefs.handsFreeClap,
        offlineCountdownSeconds: prefs.offlineCountdownSeconds,
        offlineFlashTorch: prefs.offlineFlashTorch,
        offlineLenses: lenses,
        offlineModes: modes,
        selectedOfflineMode: plan.mode,
      ),
    );
    _startTelemetryTimer(session);
    unawaited(_syncClapListener());
    _lowStorageSub = _takeStore.lowStorageStops.listen((_) {
      if (_isLive(session) && _state.isRecording) {
        unawaited(
          stopOfflineRecording(reason: 'Stopped: storage below 512 MB.'),
        );
      }
    });
    _startOfflineStatusTimer(session);
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      await _applyOfflineConfigure(
        toOfflineCameraConfig(
          plan.mode,
          lensId,
          depth: plan.depthEnabled,
          depthFps: plan.depthEnabled ? plan.depthFps : null,
        ),
        session,
      );
      if (!_isLive(session)) return;
      await _capture.setControls(
        CameraControls(
          focusMode: 'auto',
          whiteBalanceMode: 'auto',
          shutterMode: 'auto',
          torch: false,
        ),
      );
      if (!_isLive(session)) return;
      await _startCapture(session);
    });
  }

  /// Selects a new [lensId] in offline mode (ignored while recording).
  Future<void> selectOfflineLens(String lensId) async {
    if (_state.mode != CaptureMode.offline || _state.isRecording) return;
    final lens = _state.offlineLenses.where((l) => l.id == lensId).firstOrNull;
    if (lens == null) return;
    final modes = buildOfflineModes(lens);
    final hasDepth = lensSupportsDepth(lens);
    final plan = _planOfflineDepth(
      lens: lens,
      modes: modes,
      baseMode: selectDefaultOfflineMode(modes),
      wantDepth: _prefs.offlineDepth && hasDepth,
    );
    if (!plan.depthEnabled) _clearDepthTelemetry();
    final session = _session;
    _setState(
      _state.copyWith(
        lensId: lens.id,
        lensFacing: lens.position,
        sensorOrientationDeg: lens.sensorOrientationDeg,
        lensHasTorch: lens.torch,
        lensHasDepth: hasDepth,
        depthEnabled: plan.depthEnabled,
        depthFps: plan.depthFps,
        depthRateHz: 0,
        depthWidth: 0,
        depthHeight: 0,
        offlineModes: modes,
        selectedOfflineMode: plan.mode,
        width: plan.mode.width,
        height: plan.mode.height,
        fps: plan.mode.fps,
        targetMbps: plan.mode.mbps,
        torchOn: false,
      ),
    );
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      await _applyOfflineConfigure(
        toOfflineCameraConfig(
          plan.mode,
          lens.id,
          depth: plan.depthEnabled,
          depthFps: plan.depthEnabled ? plan.depthFps : null,
        ),
        session,
      );
      if (!_isLive(session)) return;
      await _capture.setControls(
        CameraControls(
          focusMode: 'auto',
          whiteBalanceMode: 'auto',
          torch: false,
        ),
      );
    });
    _recomputeRemainingStorage();
  }

  /// Selects a new resolution/fps [option] in offline mode (ignored while recording).
  Future<void> selectOfflineMode(OfflineModeOption option) async {
    if (_state.mode != CaptureMode.offline || _state.isRecording) return;
    _preDepthOfflineMode = null;
    final lens = _state.offlineLenses
        .where((l) => l.id == _state.lensId)
        .firstOrNull;
    final matched = (_state.depthEnabled && lens != null)
        ? matchingDepthMode(lens, option)
        : null;
    final keepDepth = matched != null;
    final depthFps = keepDepth ? matched.maxDepthFps : 0;
    if (_state.depthEnabled && !keepDepth) {
      _prefs = _prefs.copyWith(offlineDepth: false);
      await _store.savePrefs(_prefs);
    }
    if (!keepDepth) _clearDepthTelemetry();
    final session = _session;
    _setState(
      _state.copyWith(
        selectedOfflineMode: option,
        width: option.width,
        height: option.height,
        fps: option.fps,
        targetMbps: option.mbps,
        depthEnabled: keepDepth,
        depthFps: depthFps,
        depthRateHz: keepDepth ? _state.depthRateHz : 0,
        depthWidth: keepDepth ? _state.depthWidth : 0,
        depthHeight: keepDepth ? _state.depthHeight : 0,
      ),
    );
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      await _applyOfflineConfigure(
        toOfflineCameraConfig(
          option,
          _state.lensId,
          depth: keepDepth,
          depthFps: keepDepth ? depthFps : null,
        ),
        session,
      );
    });
    _recomputeRemainingStorage();
  }

  /// Toggles offline LiDAR depth capture on `back-wide`.
  Future<void> toggleOfflineDepth() => setOfflineDepth(!_state.depthEnabled);

  /// Enables or disables offline LiDAR depth on `back-wide`, auto-switching
  /// `1080p60 -> 1080p30` when required and restoring the prior mode on OFF.
  Future<void> setOfflineDepth(bool enabled) async {
    if (_state.mode != CaptureMode.offline ||
        _state.isRecording ||
        !_state.lensHasDepth) {
      return;
    }
    final lens = _state.offlineLenses
        .where((l) => l.id == _state.lensId)
        .firstOrNull;
    if (lens == null) return;
    final current =
        _state.selectedOfflineMode ??
        selectDefaultOfflineMode(_state.offlineModes);
    final session = _session;
    late final OfflineModeOption nextMode;
    var nextDepthFps = 0;
    if (enabled) {
      final resolved = resolveOfflineModeForDepth(
        lens: lens,
        modes: _state.offlineModes,
        current: current,
      );
      if (resolved == null) return;
      if (resolved.fallbackFrom != null) {
        _preDepthOfflineMode = resolved.fallbackFrom;
      }
      nextMode = resolved.mode;
      nextDepthFps = resolved.depthMode.maxDepthFps;
    } else {
      final prior = _preDepthOfflineMode;
      _preDepthOfflineMode = null;
      nextMode = (prior != null && _state.offlineModes.contains(prior))
          ? prior
          : current;
      _clearDepthTelemetry();
    }
    _prefs = _prefs.copyWith(offlineDepth: enabled);
    await _store.savePrefs(_prefs);
    if (!_isLive(session)) return;
    _setState(
      _state.copyWith(
        selectedOfflineMode: nextMode,
        width: nextMode.width,
        height: nextMode.height,
        fps: nextMode.fps,
        targetMbps: nextMode.mbps,
        depthEnabled: enabled,
        depthFps: nextDepthFps,
        depthRateHz: enabled ? _state.depthRateHz : 0,
        depthWidth: enabled ? _state.depthWidth : 0,
        depthHeight: enabled ? _state.depthHeight : 0,
      ),
    );
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      await _applyOfflineConfigure(
        toOfflineCameraConfig(
          nextMode,
          lens.id,
          depth: enabled,
          depthFps: enabled ? nextDepthFps : null,
        ),
        session,
      );
    });
    _recomputeRemainingStorage();
  }

  /// Applies an offline shutter cap preset at [index].
  Future<void> selectOfflineShutter(int index) async {
    if (_state.mode != CaptureMode.offline) return;
    if (index < 0 || index >= offlineShutterPresets.length) return;
    final preset = offlineShutterPresets[index];
    final session = _session;
    _setState(_state.copyWith(selectedShutterIndex: index));
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      final res = await _capture.setControls(
        preset.capS == null
            ? CameraControls(shutterMode: 'auto')
            : CameraControls(shutterMode: 'cap', shutterCapS: preset.capS),
      );
      if (!_isLive(session)) return;
      switch (res) {
        case Ok(:final value):
          final refusedShutter = value.refused
              .where((r) => r.field == 'shutter')
              .firstOrNull;
          if (refusedShutter != null) {
            _setState(
              _state.copyWith(
                selectedShutterIndex: 0,
                cameraError: (
                  title: 'Shutter cap unavailable',
                  message: refusedShutter.reason,
                  fix: 'Using Auto shutter.',
                ),
              ),
            );
          } else if (_state.cameraError?.title == 'Shutter cap unavailable') {
            _setState(_state.copyWith(clearCameraError: true));
          }
        case Err(:final message, :final fix):
          _setState(
            _state.copyWith(
              selectedShutterIndex: 0,
              cameraError: (
                title: 'Shutter cap unavailable',
                message: message,
                fix: fix,
              ),
            ),
          );
      }
    });
  }

  /// Toggles the hardware torch in offline mode when allowed by Settings.
  Future<void> toggleOfflineTorch() async {
    if (_state.mode != CaptureMode.offline) return;
    if (!_state.allowTorch || !_state.lensHasTorch) return;
    _cancelOfflineTorchPulse();
    final next = !_state.torchOn;
    final session = _session;
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      final res = await _capture.setControls(CameraControls(torch: next));
      if (!_isLive(session)) return;
      if (res case Ok(:final value)) {
        _setState(_state.copyWith(torchOn: value.torch));
      }
    });
  }

  /// Selects the offline self-timer duration in seconds (`0`, `3`, `5`, `10`).
  Future<void> selectOfflineCountdown(int seconds) async {
    if (_state.mode != CaptureMode.offline ||
        _state.isRecording ||
        _state.offlineCountdownRemaining != null) {
      return;
    }
    final sanitized = sanitizeOfflineCountdownSeconds(seconds);
    if (sanitized == _state.offlineCountdownSeconds) return;
    _prefs = _prefs.copyWith(offlineCountdownSeconds: sanitized);
    _setState(_state.copyWith(offlineCountdownSeconds: sanitized));
    await _store.savePrefs(_prefs);
  }

  /// Cancels an active offline self-timer countdown without starting a take.
  void cancelOfflineCountdown() {
    if (_offlineCountdownTimer == null &&
        _state.offlineCountdownRemaining == null) {
      return;
    }
    _offlineCountdownTimer?.cancel();
    _offlineCountdownTimer = null;
    if (_state.activeCue is CueCountdown) {
      _cancelCueTimer();
      _setState(
        _state.copyWith(
          clearOfflineCountdownRemaining: true,
          activeCue: const CueNone(),
        ),
      );
      return;
    }
    _setState(_state.copyWith(clearOfflineCountdownRemaining: true));
  }

  /// Starts or stops standalone offline recording into `TakeStore`.
  ///
  /// When an offline self-timer preset is active, starts a countdown first;
  /// invoking again while counting down cancels the countdown.
  Future<void> toggleOfflineRecording() async {
    if (_state.mode != CaptureMode.offline || _state.isFinalizing) return;
    if (_state.isRecording) {
      await stopOfflineRecording();
    } else if (_offlineCountdownTimer != null ||
        _state.offlineCountdownRemaining != null) {
      cancelOfflineCountdown();
    } else if (_state.offlineCountdownSeconds > 0) {
      _startOfflineCountdown(_state.offlineCountdownSeconds);
    } else {
      await _startOfflineRecording();
    }
  }

  /// Stops an active offline recording, releases autoLock, and saves the take.
  Future<void> stopOfflineRecording({String? reason}) async {
    if (!_state.isRecording || _state.isFinalizing) return;
    final session = _session;
    _flushTelemetry(notify: false);
    _setState(_state.copyWith(isFinalizing: true));
    _cancelRecTimer();
    await _restorePendingOfflineTorchPulse();
    final savedTake = await _capture.stopOfflineRecording();
    _recordingTake = null;
    if (_disposed || _session != session) return;
    final notice =
        reason ?? (savedTake != null ? 'Saved $savedTake locally.' : null);
    _showCue(const CueStop(durationMs: 600));
    _setState(
      _state.copyWith(
        isRecording: false,
        isFinalizing: false,
        savedLocallyNotice: notice,
      ),
    );
  }

  void _startOfflineCountdown(int totalSeconds) {
    final session = _session;
    _offlineCountdownTimer?.cancel();
    var remaining = totalSeconds;
    _setState(
      _state.copyWith(
        offlineCountdownRemaining: remaining,
        clearSavedLocallyNotice: true,
      ),
    );
    if (remaining <= 3) {
      _showCue(CueCountdown(remaining, durationMs: 700));
    }
    _offlineCountdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!_isLive(session)) {
        t.cancel();
        if (_offlineCountdownTimer == t) _offlineCountdownTimer = null;
        return;
      }
      remaining -= 1;
      if (remaining > 0) {
        _setState(_state.copyWith(offlineCountdownRemaining: remaining));
        if (remaining <= 3) {
          _showCue(CueCountdown(remaining, durationMs: 700));
        }
        return;
      }
      t.cancel();
      if (_offlineCountdownTimer == t) _offlineCountdownTimer = null;
      _setState(_state.copyWith(clearOfflineCountdownRemaining: true));
      _showCue(const CueStart(durationMs: 600));
      unawaited(_startOfflineRecording());
    });
  }

  void _pulseOfflineStartTorch(int session) {
    if (!_prefs.offlineFlashTorch ||
        !_state.allowTorch ||
        !_state.lensHasTorch) {
      return;
    }
    _cancelOfflineTorchPulse();
    final priorTorch = _state.torchOn;
    _offlineTorchPulseRestore = priorTorch;
    unawaited(
      _capture.enqueue(() async {
        if (!_isLive(session) || _offlineTorchPulseRestore == null) return;
        await _capture.setControls(CameraControls(torch: !priorTorch));
      }),
    );
    _offlineTorchPulseTimer = Timer(_offlineTorchPulseDuration, () {
      _offlineTorchPulseTimer = null;
      if (!_isLive(session)) {
        _offlineTorchPulseRestore = null;
        return;
      }
      unawaited(_restorePendingOfflineTorchPulse());
    });
  }

  void _cancelOfflineTorchPulse() {
    _offlineTorchPulseTimer?.cancel();
    _offlineTorchPulseTimer = null;
    _offlineTorchPulseRestore = null;
  }

  Future<void> _restorePendingOfflineTorchPulse() async {
    _offlineTorchPulseTimer?.cancel();
    _offlineTorchPulseTimer = null;
    final restore = _offlineTorchPulseRestore;
    _offlineTorchPulseRestore = null;
    if (restore == null) return;
    await _capture.enqueue(() async {
      await _capture.setControls(CameraControls(torch: restore));
    });
  }

  ({OfflineModeOption mode, bool depthEnabled, int depthFps})
  _planOfflineDepth({
    required pl.Lens? lens,
    required List<OfflineModeOption> modes,
    required OfflineModeOption baseMode,
    required bool wantDepth,
  }) {
    _preDepthOfflineMode = null;
    if (!wantDepth || lens == null) {
      return (mode: baseMode, depthEnabled: false, depthFps: 0);
    }
    final resolved = resolveOfflineModeForDepth(
      lens: lens,
      modes: modes,
      current: baseMode,
    );
    if (resolved == null) {
      return (mode: baseMode, depthEnabled: false, depthFps: 0);
    }
    _preDepthOfflineMode = resolved.fallbackFrom;
    return (
      mode: resolved.mode,
      depthEnabled: true,
      depthFps: resolved.depthMode.maxDepthFps,
    );
  }

  Future<void> _applyOfflineConfigure(CameraConfig config, int session) async {
    final reply = await _capture.configure(config);
    if (!_isLive(session)) return;
    switch (reply) {
      case Ok(:final value):
        _reconcileStateFromSettings(value, clearError: value.refused.isEmpty);
        if (value.refused.isNotEmpty) {
          _setState(
            _state.copyWith(
              cameraError: (
                title: 'Mode refused',
                message: value.refused.first.reason,
                fix: 'Pick another lens or mode.',
              ),
            ),
          );
        }
      case Err(:final message, :final fix):
        _handleConfigureError(message, fix);
    }
  }

  Future<void> _startOfflineRecording() async {
    final session = _session;
    _setState(_state.copyWith(clearSavedLocallyNotice: true));
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      final res = await _capture.startOfflineRecording(
        prefs: _prefs,
        lensId: _state.lensId,
        width: _state.width,
        height: _state.height,
        fps: _state.fps,
      );
      if (!_isLive(session)) return;
      switch (res) {
        case Ok(:final value):
          _recordingTake = value;
          _startRecTimer();
          _setState(_state.copyWith(isRecording: true, recordingSeconds: 0));
          _pulseOfflineStartTorch(session);
        case Err(:final message, :final fix):
          _setState(
            _state.copyWith(
              cameraError: (
                title: 'Record refused',
                message: message,
                fix: fix,
              ),
            ),
          );
      }
    });
  }

  void _startOfflineStatusTimer(int session) {
    _offlineStatusTimer?.cancel();
    unawaited(_sampleOfflineDeviceStatus(session));
    _offlineStatusTimer = Timer.periodic(_offlineStatusInterval, (_) {
      if (_isLive(session)) {
        unawaited(_sampleOfflineDeviceStatus(session));
      }
    });
  }

  Future<void> _sampleOfflineDeviceStatus(int session) async {
    final res = await _camera.deviceStatus();
    if (!_isLive(session)) return;
    if (res case Ok(:final value)) {
      _takeStore.updateFreeStorageBytes(value.freeStorageMb * 1024 * 1024);
      _takeStore.store.checkStorage();
      final remSec = estimateRemainingRecordSeconds(
        freeStorageMb: value.freeStorageMb,
        mbps: _state.targetMbps,
      );
      _setState(
        _state.copyWith(
          batteryPercent: value.batteryPercent,
          clearBattery: value.batteryPercent == null,
          charging: value.charging,
          heatState: value.thermalState,
          freeStorageMb: value.freeStorageMb,
          remainingRecordSeconds: remSec,
        ),
      );
    }
  }

  void _recomputeRemainingStorage() {
    final freeMb = _state.freeStorageMb;
    if (freeMb == null) return;
    final remSec = estimateRemainingRecordSeconds(
      freeStorageMb: freeMb,
      mbps: _state.targetMbps,
    );
    _setState(_state.copyWith(remainingRecordSeconds: remSec));
  }
}
