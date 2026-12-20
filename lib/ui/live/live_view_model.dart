import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart'
    show Err, FrameFlag, Ok, RefusedSetting, Result, SettingsMessage;

import '../../data/camera_api.g.dart';
import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_client.dart';
import '../../data/pairing_store.dart';
import 'live_frame_stats.dart';
import 'live_state.dart';

export 'live_state.dart';

part 'live_link_events.dart';

const _defaultCueDuration = Duration(milliseconds: 600);
const _torchOptOutRefusal = RefusedSetting(
  field: 'torch',
  asked: true,
  reason: 'Torch control is turned off in Settings on the phone.',
);

/// ViewModel for the Live screen.
final class LiveViewModel extends ChangeNotifier {
  /// Creates a live ViewModel.
  LiveViewModel({
    required this._camera,
    required this._link,
    required this._store,
  });

  final CameraBackend _camera;
  final LinkClient _link;
  final PairingStore _store;

  LiveState _state = const LiveState();
  StreamSubscription<Result<EncodedFrame>>? _frameSub;
  StreamSubscription<String>? _cameraLogSub;
  StreamSubscription<LinkEvent>? _linkSub;
  Timer? _recTimer;
  Timer? _cueTimer;
  Future<void>? _cameraWork;
  String? _recordingTake;
  int? _lastFrameIndex;
  int _session = 0;
  bool _allowTorch = true;
  bool _stopped = true;
  bool _disposed = false;

  /// Current immutable screen state.
  LiveState get state => _state;

  bool _isLive(int session) => !_disposed && !_stopped && _session == session;

  /// Starts camera capture, listens to link events, and applies any session
  /// events that arrived before the Live screen subscribed.
  Future<void> start() async {
    final session = ++_session;
    _stopped = false;
    _recordingTake = null;
    _lastFrameIndex = null;
    _cancelRecTimer();
    _cancelCueTimer();
    final prefs = await _store.loadPrefs();
    if (!_isLive(session)) return;
    _allowTorch = prefs.allowTorch;
    final texResult = await _camera.aimTextureId();
    if (!_isLive(session)) return;
    final texId = switch (texResult) {
      Ok(:final value) => value,
      Err() => null,
    };
    _setState(
      _state.copyWith(
        pcName: _link.pcName,
        aimTextureId: texId,
        isRecording: false,
        recordingSeconds: 0,
        waitingSeconds: 0.0,
        droppedFrames: 0,
        frameCount: 0,
        wifiState: 'good',
        activeCue: const CueNone(),
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
        clearDisconnect: true,
        clearLinkError: true,
        clearCameraError: true,
      ),
    );
    _stopFrames();
    _stopCameraLogs();
    _stopLink();
    _cameraLogSub = _camera.logs.listen(_onCameraLog);
    _linkSub = _link.events.listen(_onLinkEvent);
    final welcome = _link.lastWelcome;
    final linkError = _link.lastError;
    final disconnected = _link.lastDisconnected;
    final status = _link.lastStatus;
    final configure = _link.lastConfigure;
    final set = _link.lastSet;
    final record = _link.lastRecord;
    if (welcome != null) _onLinkEvent(welcome);
    if (status != null) _onLinkEvent(status);
    if (linkError != null) _onLinkEvent(linkError);
    if (disconnected != null) {
      _onLinkEvent(disconnected);
      return;
    }
    if (configure != null) {
      _setState(
        _state.copyWith(
          width: configure.config.width,
          height: configure.config.height,
          fps: configure.config.fps,
        ),
      );
    }
    final opened = _queueCamera(
      () => configure != null
          ? _applyConfigure(configure.config, session)
          : _startCapture(session),
    );
    // The set and record AImation sent before Live listened run behind the configure.
    if (set != null) _onLinkEvent(set);
    if (record != null) _onLinkEvent(record);
    await opened;
  }

  /// Refreshes local display switches after returning from Settings.
  Future<void> reloadPrefs() async {
    final prefs = await _store.loadPrefs();
    if (_disposed) return;
    _allowTorch = prefs.allowTorch;
    _setState(
      _state.copyWith(
        sendCameraMatrix: prefs.sendCameraMatrix,
        sendImu: prefs.sendImu,
        dimWhileRecording: prefs.dimWhileRecording,
        flashOnCues: prefs.flashOnCues,
      ),
    );
  }

  /// Stops capture, unsubscribes from link events, and closes the link.
  Future<void> disconnect() async {
    _stopped = true;
    _session++;
    _recordingTake = null;
    _cancelRecTimer();
    _cancelCueTimer();
    _stopFrames();
    _stopCameraLogs();
    _stopLink();
    _setState(
      _state.copyWith(
        isRecording: false,
        activeCue: const CueNone(),
        disconnectedReason: 'Disconnected by user.',
      ),
    );
    await _camera.stop();
    await _link.disconnect();
  }

  /// Applies [config], sends the reply to AImation, shows any refusal on Live,
  /// and starts capture when frames are stopped and the session is still live.
  Future<void> _applyConfigure(CameraConfig config, int session) async {
    final reply = await _camera.configure(config);
    if (!_isLive(session)) return;
    await _reportSettings('configure', reply);
    if (!_isLive(session)) return;
    if (reply case Err(:final message, :final fix)) {
      _setState(
        _state.copyWith(
          cameraError: (title: 'Mode refused', message: message, fix: fix),
        ),
      );
    } else if (_state.cameraError != null) {
      _setState(_state.copyWith(clearCameraError: true));
    }
    if (_frameSub == null) {
      await _startCapture(session);
    }
  }

  Future<void> _applySet(CameraControls controls, int session) async {
    final refuseTorch = controls.torch == true && !_allowTorch;
    final forward = refuseTorch ? _withoutTorch(controls) : controls;
    final reply = await _camera.set(forward);
    if (!_isLive(session)) return;
    final reported = switch (reply) {
      Ok(:final value) when refuseTorch => Ok<SettingsMessage>(
        _withRefusal(value, _torchOptOutRefusal),
      ),
      _ => reply,
    };
    await _reportSettings('set', reported);
  }

  Future<void> _startCapture(int session) async {
    _frameSub = _camera.frames.listen((r) => _onFrameResult(r, session));
    final started = await _camera.start();
    if (!_isLive(session)) return;
    if (started case Err(:final id, :final message, :final fix)) {
      await _onFrameError(id: id, message: message, fix: fix, session: session);
    }
  }

  Future<void> _reportSettings(
    String action,
    Result<SettingsMessage> reply,
  ) async {
    switch (reply) {
      case Ok(:final value):
        final nowText = value.shutter.nowS == null
            ? ''
            : ' now=${value.shutter.nowS!.toStringAsFixed(4)}s';
        _link.logInfo(
          'camera: $action ok '
          '(${value.lens} ${value.widthPx}x${value.heightPx} at ${value.fps} fps'
          ', torch=${value.torch ? 'on' : 'off'}$nowText)',
        );
        for (final refused in value.refused) {
          _link.logWarn(
            'camera: $action refused '
            '${refused.field}=${refused.asked}: ${refused.reason}',
          );
        }
        await _link.sendSettings(value);
      case Err(:final id, :final message, :final fix):
        _link.logWarn('camera: $action refused ($id): $message');
        await _link.sendError(id: id, message: message, fix: fix);
    }
  }

  void _onFrameResult(Result<EncodedFrame> result, int session) {
    if (!_isLive(session)) return;
    switch (result) {
      case Ok(:final value):
        _onFrame(value);
      case Err(:final id, :final message, :final fix):
        unawaited(
          _onFrameError(id: id, message: message, fix: fix, session: session),
        );
    }
  }

  Future<void> _onFrameError({
    required String id,
    required String message,
    required String fix,
    required int session,
  }) async {
    _stopFrames();
    await _camera.stop();
    if (!_isLive(session)) return;
    _setState(
      _state.copyWith(
        cameraError: (title: 'Camera stopped', message: message, fix: fix),
      ),
    );
    _link.logWarn('camera: error ($id): $message');
    await _link.sendError(id: id, message: message, fix: fix);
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

  void _stopCameraLogs() {
    final oldSub = _cameraLogSub;
    _cameraLogSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _stopFrames() {
    final oldSub = _frameSub;
    _frameSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _stopLink() {
    final oldSub = _linkSub;
    _linkSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _onFrame(EncodedFrame frame) {
    final outbound = _maskFrameOptOuts(
      frame,
      sendCameraMatrix: _state.sendCameraMatrix,
      sendImu: _state.sendImu,
    );
    unawaited(_link.sendFrame(outbound));
    var dropped = _state.droppedFrames;
    if (_lastFrameIndex != null && frame.frameIndex > _lastFrameIndex! + 1) {
      dropped += frame.frameIndex - _lastFrameIndex! - 1;
    }
    _lastFrameIndex = frame.frameIndex;
    _setState(applyFrameStats(_state, outbound, droppedFrames: dropped));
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
    _cancelRecTimer();
    _cancelCueTimer();
    _stopFrames();
    _stopCameraLogs();
    _stopLink();
    super.dispose();
  }
}

EncodedFrame _maskFrameOptOuts(
  EncodedFrame frame, {
  required bool sendCameraMatrix,
  required bool sendImu,
}) {
  if (sendCameraMatrix && sendImu) return frame;
  var flags = frame.flags;
  if (!sendCameraMatrix) flags &= ~FrameFlag.intrinsicsValid;
  if (!sendImu) flags &= ~FrameFlag.imuValid;
  return EncodedFrame(
    stream: frame.stream,
    kind: frame.kind,
    flags: flags,
    frameIndex: frame.frameIndex,
    captureTimeNs: frame.captureTimeNs,
    exposureNs: frame.exposureNs,
    iso: frame.iso,
    lensPosition: frame.lensPosition,
    fx: sendCameraMatrix ? frame.fx : 0.0,
    fy: sendCameraMatrix ? frame.fy : 0.0,
    cx: sendCameraMatrix ? frame.cx : 0.0,
    cy: sendCameraMatrix ? frame.cy : 0.0,
    zoom: frame.zoom,
    width: frame.width,
    height: frame.height,
    gravityX: sendImu ? frame.gravityX : 0.0,
    gravityY: sendImu ? frame.gravityY : 0.0,
    gravityZ: sendImu ? frame.gravityZ : 0.0,
    rotationRateX: sendImu ? frame.rotationRateX : 0.0,
    rotationRateY: sendImu ? frame.rotationRateY : 0.0,
    rotationRateZ: sendImu ? frame.rotationRateZ : 0.0,
    bytes: frame.bytes,
  );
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
      refused: <RefusedSetting>[...s.refused, refusal],
    );
