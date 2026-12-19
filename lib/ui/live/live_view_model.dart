import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart'
    show Err, Ok, Result, SettingsMessage;

import '../../data/camera_api.g.dart';
import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_repository.dart';
import '../../data/pairing_store.dart';
import 'live_frame_stats.dart';
import 'live_state.dart';

export 'live_state.dart';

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
  StreamSubscription<LinkEvent>? _linkSub;
  Timer? _recTimer;
  Future<void>? _cameraWork;
  int? _lastFrameIndex;
  int _session = 0;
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
    final prefs = await _store.loadPrefs();
    if (!_isLive(session)) return;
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
    _stopLink();
    _linkSub = _link.events.listen(_onLinkEvent);
    final welcome = _link.lastWelcome;
    final linkError = _link.lastError;
    final disconnected = _link.lastDisconnected;
    final configure = _link.lastConfigure;
    if (welcome != null) _onLinkEvent(welcome);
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
      await _queueCamera(() => _applyConfigure(configure.config, session));
      return;
    }
    await _startCapture(session);
  }

  /// Refreshes local display switches after returning from Settings.
  Future<void> reloadPrefs() async {
    final prefs = await _store.loadPrefs();
    if (_disposed) return;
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
    _recTimer?.cancel();
    _stopFrames();
    _stopLink();
    _setState(
      _state.copyWith(
        isRecording: false,
        disconnectedReason: 'Disconnected by user.',
      ),
    );
    await _camera.stop();
    await _link.disconnect();
  }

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
            () async => _reportSettings(await _camera.set(controls)),
          ),
        );
      case LinkRecord():
        unawaited(_askKeyFrame());
        _startRecTimer();
        _setState(_state.copyWith(isRecording: true, recordingSeconds: 0));
      case LinkStop():
        _recTimer?.cancel();
        _setState(_state.copyWith(isRecording: false));
      case LinkCue(:final cue):
        _setState(_state.copyWith(activeCue: cue));
      case LinkError(:final message, :final fix):
        _setState(_state.copyWith(linkError: (message: message, fix: fix)));
      case LinkDisconnected(:final reason):
        _stopped = true;
        _session++;
        _recTimer?.cancel();
        _stopFrames();
        unawaited(_camera.stop());
        _setState(
          _state.copyWith(isRecording: false, disconnectedReason: reason),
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
      await _link.sendError(id: id, message: message, fix: fix);
    }
  }

  /// Applies [config], sends the reply to AImation, shows any refusal on Live,
  /// and starts capture when frames are stopped and the session is still live.
  Future<void> _applyConfigure(CameraConfig config, int session) async {
    final reply = await _camera.configure(config);
    if (!_isLive(session)) return;
    await _reportSettings(reply);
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

  Future<void> _startCapture(int session) async {
    _frameSub = _camera.frames.listen((r) => _onFrameResult(r, session));
    final started = await _camera.start();
    if (!_isLive(session)) return;
    if (started case Err(:final id, :final message, :final fix)) {
      await _onFrameError(id: id, message: message, fix: fix, session: session);
    }
  }

  Future<void> _reportSettings(Result<SettingsMessage> reply) async {
    switch (reply) {
      case Ok(:final value):
        await _link.sendSettings(value);
      case Err(:final id, :final message, :final fix):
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
    await _link.sendError(id: id, message: message, fix: fix);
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
    unawaited(_link.sendFrame(frame));
    var dropped = _state.droppedFrames;
    if (_lastFrameIndex != null && frame.frameIndex > _lastFrameIndex! + 1) {
      dropped += frame.frameIndex - _lastFrameIndex! - 1;
    }
    _lastFrameIndex = frame.frameIndex;
    _setState(applyFrameStats(_state, frame, droppedFrames: dropped));
  }

  void _startRecTimer() {
    _recTimer?.cancel();
    _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _setState(_state.copyWith(recordingSeconds: _state.recordingSeconds + 1));
    });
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
    _recTimer?.cancel();
    _stopFrames();
    _stopLink();
    super.dispose();
  }
}
