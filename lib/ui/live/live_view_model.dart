import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:phone_link/phone_link.dart'
    show Err, Ok, Result, SettingsMessage;

import '../../data/camera_api.g.dart';
import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_repository.dart';
import '../../data/pairing_store.dart';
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
  int? _lastFrameIndex;
  bool _disposed = false;

  /// Current immutable screen state.
  LiveState get state => _state;

  /// Starts camera capture, listens to link events, and applies any session
  /// events that arrived before the Live screen subscribed.
  Future<void> start() async {
    final prefs = await _store.loadPrefs();
    final texResult = await _camera.aimTextureId();
    if (_disposed) return;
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
    await _linkSub?.cancel();
    if (_disposed) return;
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
      await _applyConfigure(configure.config);
      return;
    }
    await _startCapture();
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

  /// Stops capture and closes the link.
  Future<void> disconnect() async {
    _recTimer?.cancel();
    _stopFrames();
    await _camera.stop();
    await _link.disconnect();
  }

  void _onLinkEvent(LinkEvent event) {
    if (_disposed) return;
    switch (event) {
      case LinkWelcome(:final pcName, :final activeTake):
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
        unawaited(_applyConfigure(config));
      case LinkSet(:final controls):
        unawaited(_camera.set(controls).then(_reportSettings));
      case LinkRecord():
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
        _recTimer?.cancel();
        _stopFrames();
        unawaited(_camera.stop());
        _setState(
          _state.copyWith(isRecording: false, disconnectedReason: reason),
        );
    }
  }

  /// Applies [config], sends the reply to AImation, and restarts capture when
  /// frames are stopped and the link is still open.
  Future<void> _applyConfigure(CameraConfig config) async {
    final reply = await _camera.configure(config);
    if (_disposed) return;
    await _reportSettings(reply);
    if (_disposed) return;
    if (reply is Ok && _frameSub == null && _state.disconnectedReason == null) {
      _setState(_state.copyWith(clearCameraError: true));
      await _startCapture();
    }
  }

  Future<void> _startCapture() async {
    _frameSub = _camera.frames.listen(_onFrameResult);
    final started = await _camera.start();
    if (_disposed) return;
    if (started case Err(:final id, :final message, :final fix)) {
      await _onFrameError(id: id, message: message, fix: fix);
    }
  }

  /// Sends the camera's settings reply to AImation, or its failure as an
  /// `error` message.
  Future<void> _reportSettings(Result<SettingsMessage> reply) async {
    switch (reply) {
      case Ok(:final value):
        await _link.sendSettings(value);
      case Err(:final id, :final message, :final fix):
        await _link.sendError(id: id, message: message, fix: fix);
    }
  }

  void _onFrameResult(Result<EncodedFrame> result) {
    if (_disposed) return;
    switch (result) {
      case Ok(:final value):
        _onFrame(value);
      case Err(:final id, :final message, :final fix):
        unawaited(_onFrameError(id: id, message: message, fix: fix));
    }
  }

  /// A frame stream error stops streaming, shows the failure and its fix on
  /// the Live screen, and tells AImation with an `error` message.
  Future<void> _onFrameError({
    required String id,
    required String message,
    required String fix,
  }) async {
    _stopFrames();
    await _camera.stop();
    if (_disposed) return;
    _setState(_state.copyWith(cameraError: (message: message, fix: fix)));
    await _link.sendError(id: id, message: message, fix: fix);
  }

  void _stopFrames() {
    final oldSub = _frameSub;
    _frameSub = null;
    if (oldSub != null) unawaited(oldSub.cancel());
  }

  void _onFrame(EncodedFrame frame) {
    unawaited(_link.sendFrame(frame));
    var dropped = _state.droppedFrames;
    if (_lastFrameIndex != null && frame.frameIndex > _lastFrameIndex! + 1) {
      dropped += frame.frameIndex - _lastFrameIndex! - 1;
    }
    _lastFrameIndex = frame.frameIndex;
    final shutterDen = frame.exposureNs > 0
        ? (1e9 / frame.exposureNs).round()
        : 0;
    final mbps = (frame.bytes.length * 8.0 * _state.fps) / 1e6;
    _setState(
      _state.copyWith(
        width: frame.width,
        height: frame.height,
        frameCount: _state.frameCount + 1,
        droppedFrames: dropped,
        frameRateHz: _state.fps,
        mbps: (mbps * 10.0).roundToDouble() / 10.0,
        shutterLabel: shutterDen > 0 ? '1/$shutterDen' : 'auto',
        iso: frame.iso.round(),
        exposureLocked: (frame.flags & 0x02) != 0,
      ),
    );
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
    _recTimer?.cancel();
    _stopFrames();
    unawaited(_linkSub?.cancel());
    super.dispose();
  }
}
