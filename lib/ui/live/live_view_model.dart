import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart'
    show Err, Ok, RefusedSetting, Result, SettingsMessage;

import '../../data/camera_api.g.dart';
import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import '../../data/link_client.dart';
import '../../data/offline_capture_policy.dart';
import '../../data/offline_depth_policy.dart';
import '../../data/pairing_store.dart';
import '../../data/take_store_repository.dart';
import 'live_frame_stats.dart';
import 'live_state.dart';

export 'live_state.dart';

part 'live_link_events.dart';

const _defaultCueDuration = Duration(milliseconds: 600);
const _defaultTelemetryInterval = Duration(milliseconds: 250);
const _offlineStatusInterval = Duration(seconds: 1);
const _torchOptOutRefusal = RefusedSetting(
  field: 'torch',
  asked: true,
  reason: 'Torch control is turned off in Settings on the phone.',
);

/// ViewModel for the Live screen, supporting both PC-linked streaming and
/// standalone offline local recording into the shared [TakeStoreRepository].
final class LiveViewModel extends ChangeNotifier {
  /// Creates a live ViewModel.
  LiveViewModel({
    required this._camera,
    required this._link,
    required this._store,
    TakeStoreRepository? takeStore,
    CaptureController? capture,
    DateTime Function()? nowUtc,
    this.telemetryInterval = _defaultTelemetryInterval,
  }) : _ownsTakeStore = takeStore == null,
       _ownsCapture = capture == null,
       _takeStore =
           takeStore ??
           TakeStoreRepository.open(
             takesDir: Directory.systemTemp.createTempSync('aimcam_live_'),
           ) {
    _capture =
        capture ??
        CaptureController(
          camera: _camera,
          link: _link,
          takeStore: _takeStore,
          nowUtc: nowUtc,
        );
  }

  /// Coalescing interval for high-rate frame telemetry (default 250 ms = 4 Hz).
  final Duration telemetryInterval;

  final CameraBackend _camera;
  final LinkClient _link;
  final PairingStore _store;
  final bool _ownsTakeStore;
  final bool _ownsCapture;
  final TakeStoreRepository _takeStore;
  late final CaptureController _capture;

  LiveState _state = const LiveState();
  PhoneSendPrefs _prefs = const PhoneSendPrefs();
  StreamSubscription<LinkEvent>? _linkSub;
  StreamSubscription<String>? _lowStorageSub;
  Timer? _recTimer;
  Timer? _cueTimer;
  Timer? _telemetryTimer;
  Timer? _offlineStatusTimer;

  String? _recordingTake;
  int? _lastFrameIndex;
  int _session = 0;
  bool _stopped = true;
  bool _disconnecting = false;
  bool _disposed = false;

  // 4 Hz telemetry coalescing accumulators.
  int _pendingFrameCount = 0;
  int _pendingDroppedFrames = 0;
  EncodedFrame? _pendingFrame;
  double? _pendingWaitingSeconds;
  int _pendingDepthFrameCount = 0;
  int _pendingDepthWindowFrames = 0;
  int _pendingDepthWidth = 0;
  int _pendingDepthHeight = 0;
  bool _telemetryDirty = false;
  OfflineModeOption? _preDepthOfflineMode;

  /// Current immutable screen state.
  LiveState get state => _state;

  bool _isLive(int session) => !_disposed && !_stopped && _session == session;

  /// Starts linked capture, listens to link events, and applies any session
  /// events that arrived before the Live screen subscribed.
  Future<void> start() async {
    final session = ++_session;
    _resetSessionCounters();
    final prefs = await _store.loadPrefs();
    if (!_isLive(session)) return;
    _prefs = prefs;
    await _capture.scanCapabilities();
    if (!_isLive(session)) return;
    final texId = switch (await _camera.aimTextureId()) {
      Ok(:final value) => value,
      Err() => null,
    };
    if (!_isLive(session)) return;
    final initialLens =
        _link.lastConfigure?.config.lens ??
        _link.lastWelcome?.configure?.lens ??
        'back-wide';
    final orient = _capture.lensOrientation(initialLens);
    _setState(
      LiveState(
        mode: CaptureMode.linked,
        pcName: _link.pcName,
        aimTextureId: texId,
        lensId: initialLens,
        lensFacing: orient.facing,
        sensorOrientationDeg: orient.orientationDeg,
        allowTorch: prefs.allowTorch,
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
      ),
    );
    _startTelemetryTimer(session);
    _capture.startCameraLogs(_onCameraLog);
    _linkSub = _link.events.listen(_onLinkEvent);

    final welcome = _link.lastWelcome;
    final linkError = _link.lastError;
    final disconnected = _link.lastDisconnected;
    final status = _link.lastStatus;
    final configure = _link.lastConfigure;
    final set = _link.lastSet;
    final record = _link.lastRecord;
    final calibrate = _link.lastCalibrate;
    final activeUpload = _link.activeUpload;
    if (welcome != null) _handleWelcome(welcome, applyConfigure: false);
    if (status != null) _onLinkEvent(status);
    if (linkError != null) _onLinkEvent(linkError);
    if (disconnected != null) {
      _onLinkEvent(disconnected);
      return;
    }
    final initialConfig = configure?.config ?? welcome?.configure;
    if (initialConfig != null) {
      final cfgOrient = _capture.lensOrientation(initialConfig.lens);
      _setState(
        _state.copyWith(
          lensId: initialConfig.lens,
          lensFacing: cfgOrient.facing,
          sensorOrientationDeg: cfgOrient.orientationDeg,
          width: initialConfig.width,
          height: initialConfig.height,
          fps: initialConfig.fps,
          depthEnabled: initialConfig.depth,
          depthFps: initialConfig.depth ? (initialConfig.depthFps ?? 30) : 0,
        ),
      );
    }
    final opened = _capture.enqueue(
      () => initialConfig != null
          ? _applyConfigure(initialConfig, configure?.cmdId, session)
          : _startCapture(session),
    );
    if (_recordingTake != null && record == null) {
      unawaited(
        _capture.enqueue(() async {
          if (!_isLive(session)) return;
          await _askKeyFrame();
        }),
      );
    }
    if (set != null) _onLinkEvent(set);
    if (record != null) _onLinkEvent(record);
    if (calibrate != null) _onLinkEvent(calibrate);
    if (activeUpload != null) _onLinkEvent(activeUpload);
    await opened;
  }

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
    var activeMode = baseMode;
    var depthEnabled = false;
    var depthFps = 0;
    _preDepthOfflineMode = null;
    if (prefs.offlineDepth && hasDepth) {
      final resolved = resolveOfflineModeForDepth(
        lens: defaultLens!,
        modes: modes,
        current: baseMode,
      );
      if (resolved != null) {
        activeMode = resolved.mode;
        _preDepthOfflineMode = resolved.fallbackFrom;
        depthEnabled = true;
        depthFps = resolved.depthMode.maxDepthFps;
      }
    }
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
        width: activeMode.width,
        height: activeMode.height,
        fps: activeMode.fps,
        targetMbps: activeMode.mbps,
        wifiState: 'offline',
        allowTorch: prefs.allowTorch,
        lensHasTorch: defaultLens?.torch ?? false,
        lensHasDepth: hasDepth,
        depthEnabled: depthEnabled,
        depthFps: depthFps,
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
        offlineLenses: lenses,
        offlineModes: modes,
        selectedOfflineMode: activeMode,
      ),
    );
    _startTelemetryTimer(session);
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
      final cfgReply = await _capture.configure(
        toOfflineCameraConfig(
          activeMode,
          lensId,
          depth: depthEnabled,
          depthFps: depthEnabled ? depthFps : null,
        ),
      );
      if (!_isLive(session)) return;
      if (cfgReply case Ok(:final value)) {
        _setState(
          _state.copyWith(depthEnabled: value.depth, depthFps: value.depthFps),
        );
      } else if (cfgReply case Err(:final message, :final fix)) {
        _setState(
          _state.copyWith(
            cameraError: (title: 'Mode refused', message: message, fix: fix),
          ),
        );
      }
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
    final baseMode = selectDefaultOfflineMode(modes);
    final hasDepth = lensSupportsDepth(lens);
    var mode = baseMode;
    var depthEnabled = false;
    var depthFps = 0;
    _preDepthOfflineMode = null;
    if (_prefs.offlineDepth && hasDepth) {
      final resolved = resolveOfflineModeForDepth(
        lens: lens,
        modes: modes,
        current: baseMode,
      );
      if (resolved != null) {
        mode = resolved.mode;
        _preDepthOfflineMode = resolved.fallbackFrom;
        depthEnabled = true;
        depthFps = resolved.depthMode.maxDepthFps;
      }
    }
    final session = _session;
    _setState(
      _state.copyWith(
        lensId: lens.id,
        lensFacing: lens.position,
        sensorOrientationDeg: lens.sensorOrientationDeg,
        lensHasTorch: lens.torch,
        lensHasDepth: hasDepth,
        depthEnabled: depthEnabled,
        depthFps: depthFps,
        depthRateHz: 0,
        depthWidth: 0,
        depthHeight: 0,
        offlineModes: modes,
        selectedOfflineMode: mode,
        width: mode.width,
        height: mode.height,
        fps: mode.fps,
        targetMbps: mode.mbps,
        torchOn: false,
      ),
    );
    await _capture.enqueue(() async {
      if (!_isLive(session)) return;
      final reply = await _capture.configure(
        toOfflineCameraConfig(
          mode,
          lens.id,
          depth: depthEnabled,
          depthFps: depthEnabled ? depthFps : null,
        ),
      );
      if (!_isLive(session)) return;
      if (reply case Ok(:final value)) {
        _setState(
          _state.copyWith(depthEnabled: value.depth, depthFps: value.depthFps),
        );
      }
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
    final matchedDepth = (_state.depthEnabled && lens != null)
        ? matchingDepthMode(lens, option)
        : null;
    final keepDepth = matchedDepth != null;
    final depthFps = keepDepth ? matchedDepth.maxDepthFps : 0;
    if (_state.depthEnabled && !keepDepth) {
      _prefs = _prefs.copyWith(offlineDepth: false);
      await _store.savePrefs(_prefs);
    }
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
      final reply = await _capture.configure(
        toOfflineCameraConfig(
          option,
          _state.lensId,
          depth: keepDepth,
          depthFps: keepDepth ? depthFps : null,
        ),
      );
      if (!_isLive(session)) return;
      if (reply case Ok(:final value)) {
        _setState(
          _state.copyWith(depthEnabled: value.depth, depthFps: value.depthFps),
        );
      }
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
      _prefs = _prefs.copyWith(offlineDepth: true);
      await _store.savePrefs(_prefs);
      if (!_isLive(session)) return;
      final nextMode = resolved.mode;
      final nextDepthFps = resolved.depthMode.maxDepthFps;
      _setState(
        _state.copyWith(
          selectedOfflineMode: nextMode,
          width: nextMode.width,
          height: nextMode.height,
          fps: nextMode.fps,
          targetMbps: nextMode.mbps,
          depthEnabled: true,
          depthFps: nextDepthFps,
        ),
      );
      await _capture.enqueue(() async {
        if (!_isLive(session)) return;
        final reply = await _capture.configure(
          toOfflineCameraConfig(
            nextMode,
            lens.id,
            depth: true,
            depthFps: nextDepthFps,
          ),
        );
        if (!_isLive(session)) return;
        if (reply case Ok(:final value)) {
          _setState(
            _state.copyWith(
              depthEnabled: value.depth,
              depthFps: value.depthFps,
            ),
          );
        }
      });
    } else {
      final prior = _preDepthOfflineMode;
      _preDepthOfflineMode = null;
      final nextMode = (prior != null && _state.offlineModes.contains(prior))
          ? prior
          : current;
      _prefs = _prefs.copyWith(offlineDepth: false);
      await _store.savePrefs(_prefs);
      if (!_isLive(session)) return;
      _setState(
        _state.copyWith(
          selectedOfflineMode: nextMode,
          width: nextMode.width,
          height: nextMode.height,
          fps: nextMode.fps,
          targetMbps: nextMode.mbps,
          depthEnabled: false,
          depthFps: 0,
          depthRateHz: 0,
          depthWidth: 0,
          depthHeight: 0,
        ),
      );
      await _capture.enqueue(() async {
        if (!_isLive(session)) return;
        await _capture.configure(
          toOfflineCameraConfig(nextMode, lens.id, depth: false),
        );
      });
    }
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
      await _capture.setControls(
        preset.capS == null
            ? CameraControls(shutterMode: 'auto')
            : CameraControls(shutterMode: 'cap', shutterCapS: preset.capS),
      );
    });
  }

  /// Toggles the hardware torch in offline mode when allowed by Settings.
  Future<void> toggleOfflineTorch() async {
    if (_state.mode != CaptureMode.offline) return;
    if (!_state.allowTorch || !_state.lensHasTorch) return;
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

  /// Starts or stops standalone offline recording into `TakeStore`.
  Future<void> toggleOfflineRecording() async {
    if (_state.mode != CaptureMode.offline || _state.isFinalizing) return;
    if (_state.isRecording) {
      await stopOfflineRecording();
    } else {
      await _startOfflineRecording();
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

  /// Stops an active offline recording, releases autoLock, and saves the take.
  Future<void> stopOfflineRecording({String? reason}) async {
    if (!_state.isRecording || _state.isFinalizing) return;
    final session = _session;
    _flushTelemetry(notify: false);
    _setState(_state.copyWith(isFinalizing: true));
    _cancelRecTimer();
    final savedTake = await _capture.stopOfflineRecording();
    _recordingTake = null;
    if (_disposed || _session != session) return;
    final notice =
        reason ?? (savedTake != null ? 'Saved $savedTake locally.' : null);
    _setState(
      _state.copyWith(
        isRecording: false,
        isFinalizing: false,
        savedLocallyNotice: notice,
      ),
    );
  }

  /// Stops an active linked/dropped take cleanly and saves it locally to `TakeStore`
  /// so it appears in `TakesView` for later LAN upload.
  Future<void> stopAndSaveLocally() async {
    if (_state.isFinalizing) return;
    final active = _recordingTake ?? _capture.disconnectedFallbackTake;
    if (active == null) return;
    final session = _session;
    _flushTelemetry(notify: false);
    _cancelRecTimer();
    _setState(_state.copyWith(isFinalizing: true));
    final saved = await _capture.stopAndSaveLocally(active);
    _recordingTake = null;
    if (_state.disconnectedReason != null) {
      await _capture.stopSession();
    }
    if (_disposed || _session != session) return;
    _setState(
      _state.copyWith(
        isRecording: false,
        isFinalizing: false,
        canStopAndSaveLocally: false,
        savedLocallyNotice: saved != null
            ? 'Saved $saved locally for later upload.'
            : null,
      ),
    );
  }

  /// Cancels an active exclusive `stream=1` upload from the Live screen.
  Future<void> cancelUpload() async {
    final take = _state.uploadingTake;
    if (take == null) return;
    await _link.sendUploadAbort(take);
  }

  /// Refreshes local display switches after returning from Settings.
  Future<void> reloadPrefs() async {
    final prefs = await _store.loadPrefs();
    if (_disposed) return;
    _prefs = prefs;
    _setState(
      _state.copyWith(
        allowTorch: prefs.allowTorch,
        torchOn: prefs.allowTorch ? _state.torchOn : false,
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
      ),
    );
    if (_state.mode == CaptureMode.offline &&
        !_state.isRecording &&
        _state.lensHasDepth &&
        prefs.offlineDepth != _state.depthEnabled) {
      await setOfflineDepth(prefs.offlineDepth);
    }
  }

  /// Stops capture, unsubscribes from link events, and closes the link (or exits offline mode).
  Future<void> disconnect() async {
    if (_disconnecting) return;
    _disconnecting = true;
    try {
      _flushTelemetry(notify: false);
      _stopped = true;
      _session++;
      _recordingTake = null;
      _cancelAllTimers();
      _stopLink();
      _stopLowStorage();
      final wasOffline = _state.mode == CaptureMode.offline;
      _setState(
        _state.copyWith(
          isRecording: false,
          isFinalizing: false,
          isUploading: false,
          clearUploadingTake: true,
          canStopAndSaveLocally: false,
          activeCue: const CueNone(),
          disconnectedReason: wasOffline ? null : 'Disconnected by user.',
        ),
      );
      await _capture.stopSession();
      if (!wasOffline) {
        await _link.disconnect();
      }
    } finally {
      _disconnecting = false;
    }
  }

  void _resetSessionCounters() {
    _stopped = false;
    _disconnecting = false;
    _recordingTake = null;
    _lastFrameIndex = null;
    _pendingFrameCount = 0;
    _pendingDroppedFrames = 0;
    _pendingFrame = null;
    _pendingWaitingSeconds = null;
    _pendingDepthFrameCount = 0;
    _pendingDepthWindowFrames = 0;
    _pendingDepthWidth = 0;
    _pendingDepthHeight = 0;
    _telemetryDirty = false;
    _preDepthOfflineMode = null;
    _cancelAllTimers();
    _stopLink();
    _stopLowStorage();
    _capture.stopFrames();
    _capture.stopCameraLogs();
    _capture.stopCalibrationGyro();
  }

  Future<void> _applyConfigure(
    CameraConfig config,
    int? cmdId,
    int session,
  ) async {
    final reply = await _capture.configure(config);
    if (!_isLive(session)) return;
    await _reportSettings('configure', reply, replyTo: cmdId);
    if (!_isLive(session)) return;
    if (reply case Ok(:final value)) {
      _setState(
        _state.copyWith(
          depthEnabled: value.depth,
          depthFps: value.depthFps,
          depthRateHz: value.depth ? _state.depthRateHz : 0,
          depthWidth: value.depth ? _state.depthWidth : 0,
          depthHeight: value.depth ? _state.depthHeight : 0,
          clearCameraError: _state.cameraError != null,
        ),
      );
    } else if (reply case Err(:final message, :final fix)) {
      _setState(
        _state.copyWith(
          cameraError: (title: 'Mode refused', message: message, fix: fix),
        ),
      );
    }
    if (!_capture.hasFrameSubscription) {
      await _startCapture(session);
    }
  }

  Future<void> _applySet(
    CameraControls controls,
    int cmdId,
    int session,
  ) async {
    final refuseTorch = controls.torch == true && !_prefs.allowTorch;
    final forward = refuseTorch ? _withoutTorch(controls) : controls;
    final reply = await _capture.setControls(forward);
    if (!_isLive(session)) return;
    final reported = switch (reply) {
      Ok(:final value) when refuseTorch => Ok<SettingsMessage>(
        _withRefusal(value, _torchOptOutRefusal),
      ),
      _ => reply,
    };
    if (reported case Ok(:final value)) {
      _setState(_state.copyWith(torchOn: value.torch));
    }
    await _reportSettings('set', reported, replyTo: cmdId);
  }

  Future<void> _startCapture(int session) async {
    final started = await _capture.startFrames(
      onFrame: (frame) {
        if (_isLive(session)) _onFrame(frame);
      },
      onError: (id, message, fix) {
        if (_isLive(session)) {
          unawaited(
            _onFrameError(id: id, message: message, fix: fix, session: session),
          );
        }
      },
    );
    if (!_isLive(session)) return;
    if (started case Err(:final id, :final message, :final fix)) {
      await _onFrameError(id: id, message: message, fix: fix, session: session);
    }
  }

  Future<void> _reportSettings(
    String action,
    Result<SettingsMessage> reply, {
    int? replyTo,
  }) async {
    switch (reply) {
      case Ok(:final value):
        final nowText = value.shutter.nowS == null
            ? ''
            : ' now=${value.shutter.nowS!.toStringAsFixed(4)}s';
        final depthText = value.depth ? ', depth=${value.depthFps}Hz' : '';
        _link.logInfo(
          'camera: $action ok '
          '(${value.lens} ${value.widthPx}x${value.heightPx} at ${value.fps} fps'
          '$depthText, torch=${value.torch ? 'on' : 'off'}$nowText)',
        );
        for (final refused in value.refused) {
          _link.logWarn(
            'camera: $action refused '
            '${refused.field}=${refused.asked}: ${refused.reason}',
          );
        }
        await _link.sendSettings(value, replyTo: replyTo);
      case Err(:final id, :final message, :final fix):
        _link.logWarn('camera: $action refused ($id): $message');
        await _link.sendError(
          replyTo: replyTo,
          id: id,
          message: message,
          fix: fix,
        );
    }
  }

  Future<void> _onFrameError({
    required String id,
    required String message,
    required String fix,
    required int session,
  }) async {
    _capture.stopFrames();
    await _camera.stop();
    if (!_isLive(session)) return;
    _setState(
      _state.copyWith(
        cameraError: (title: 'Camera stopped', message: message, fix: fix),
      ),
    );
    if (_state.mode == CaptureMode.linked) {
      _link.logWarn('camera: error ($id): $message');
      await _link.sendError(id: id, message: message, fix: fix);
    }
  }

  void _onCameraLog(String entry) {
    if (entry.startsWith('warn:')) {
      _link.logWarn(entry.substring(5));
    } else if (entry.startsWith('info:')) {
      _link.logInfo(entry.substring(5));
    } else {
      _link.logInfo(entry);
    }
  }

  void _onFrame(EncodedFrame frame) {
    final outbound = maskFrameOptOuts(
      frame,
      sendCameraMatrix: _state.sendCameraMatrix,
      sendImu: _state.sendImu,
    );
    _capture.dispatchFrame(outbound, mode: _state.mode);
    if (frame.kind == pl.FrameKind.depth.wire) {
      _pendingDepthFrameCount++;
      _pendingDepthWindowFrames++;
      _pendingDepthWidth = frame.width;
      _pendingDepthHeight = frame.height;
      _telemetryDirty = true;
      return;
    }
    _pendingFrameCount++;
    if (_lastFrameIndex != null && frame.frameIndex > _lastFrameIndex! + 1) {
      _pendingDroppedFrames += frame.frameIndex - _lastFrameIndex! - 1;
    }
    _lastFrameIndex = frame.frameIndex;
    _pendingFrame = outbound;
    _telemetryDirty = true;
  }

  void _startTelemetryTimer(int session) {
    _telemetryTimer?.cancel();
    _telemetryTimer = Timer.periodic(telemetryInterval, (_) {
      if (!_isLive(session)) return;
      _flushTelemetry(notify: true);
    });
  }

  void _flushTelemetry({required bool notify}) {
    if (!_telemetryDirty || _disposed) return;
    _telemetryDirty = false;
    final frame = _pendingFrame;
    final waiting = _pendingWaitingSeconds;
    _pendingWaitingSeconds = null;
    var next = _state;
    if (frame != null) {
      next = applyFrameStats(
        next,
        frame,
        frameCount: _pendingFrameCount,
        droppedFrames: _pendingDroppedFrames,
        waitingSeconds: waiting,
      );
    } else if (waiting != null) {
      next = next.copyWith(waitingSeconds: waiting);
    }
    if (_pendingDepthWindowFrames > 0 ||
        _pendingDepthFrameCount != next.depthFrameCount) {
      final intervalMs = telemetryInterval.inMilliseconds > 0
          ? telemetryInterval.inMilliseconds
          : 250;
      final measuredHz = _pendingDepthWindowFrames > 0
          ? (_pendingDepthWindowFrames * 1000 / intervalMs).round()
          : next.depthRateHz;
      _pendingDepthWindowFrames = 0;
      next = next.copyWith(
        depthFrameCount: _pendingDepthFrameCount,
        depthRateHz: measuredHz,
        depthWidth: _pendingDepthWidth,
        depthHeight: _pendingDepthHeight,
      );
    }
    _state = next;
    if (notify) {
      notifyListeners();
    }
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

  void _showCue(CueEvent cue) {
    _cancelCueTimer();
    _setState(_state.copyWith(activeCue: cue));
    if (cue is CueNone) return;
    final ms = cue.durationMs;
    final duration = (ms != null && ms > 0)
        ? Duration(milliseconds: ms)
        : _defaultCueDuration;
    final session = _session;
    _cueTimer = Timer(duration, () {
      _cueTimer = null;
      if (!_isLive(session)) return;
      _setState(_state.copyWith(activeCue: const CueNone()));
    });
  }

  void _startRecTimer() {
    _cancelRecTimer();
    _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _setState(_state.copyWith(recordingSeconds: _state.recordingSeconds + 1));
    });
  }

  void _cancelRecTimer() {
    _recTimer?.cancel();
    _recTimer = null;
  }

  void _cancelCueTimer() {
    _cueTimer?.cancel();
    _cueTimer = null;
  }

  void _cancelAllTimers() {
    _cancelRecTimer();
    _cancelCueTimer();
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    _offlineStatusTimer?.cancel();
    _offlineStatusTimer = null;
  }

  void _stopLink() {
    final oldSub = _linkSub;
    _linkSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _stopLowStorage() {
    final oldSub = _lowStorageSub;
    _lowStorageSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _setState(LiveState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopped = true;
    _session++;
    _recordingTake = null;
    _cancelAllTimers();
    _stopLink();
    _stopLowStorage();
    if (_ownsCapture) {
      _capture.dispose();
    }
    if (_ownsTakeStore) {
      final dir = _takeStore.rootDir;
      _takeStore.close();
      if (dir.existsSync()) {
        try {
          dir.deleteSync(recursive: true);
        } on Object {
          // Best-effort temp cleanup.
        }
      }
    }
    super.dispose();
  }
}

CameraControls _withoutTorch(CameraControls c) => CameraControls(
  zoom: c.zoom,
  focusMode: c.focusMode,
  focusPosition: c.focusPosition,
  shutterMode: c.shutterMode,
  shutterCapS: c.shutterCapS,
  shutterFixedS: c.shutterFixedS,
  isoMode: c.isoMode,
  isoValue: c.isoValue,
  whiteBalanceMode: c.whiteBalanceMode,
);

SettingsMessage _withRefusal(SettingsMessage s, RefusedSetting refusal) =>
    SettingsMessage(
      replyTo: s.replyTo,
      lens: s.lens,
      widthPx: s.widthPx,
      heightPx: s.heightPx,
      fps: s.fps,
      mbps: s.mbps,
      keyIntervalS: s.keyIntervalS,
      zoom: s.zoom,
      focus: s.focus,
      shutter: s.shutter,
      iso: s.iso,
      whiteBalance: s.whiteBalance,
      stabilization: s.stabilization,
      torch: s.torch,
      depth: s.depth,
      depthFps: s.depthFps,
      refused: <RefusedSetting>[...s.refused, refusal],
    );
