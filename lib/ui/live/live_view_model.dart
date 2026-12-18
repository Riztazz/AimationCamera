import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/result.dart';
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
  StreamSubscription<EncodedFrame>? _frameSub;
  StreamSubscription<LinkEvent>? _linkSub;
  Timer? _recTimer;
  int? _lastFrameIndex;

  /// Current immutable screen state.
  LiveState get state => _state;

  /// Starts camera capture and listens to frames and link events.
  Future<void> start() async {
    final prefs = await _store.loadPrefs();
    final texResult = await _camera.aimTextureId();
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
        clearCameraError: true,
      ),
    );
    await _frameSub?.cancel();
    await _linkSub?.cancel();
    _linkSub = _link.events.listen(_onLinkEvent);
    _frameSub = _camera.frames.listen(_onFrame, onError: _onFrameError);
    await _camera.start();
  }

  /// Refreshes local display switches after returning from Settings.
  Future<void> reloadPrefs() async {
    final prefs = await _store.loadPrefs();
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
    await _camera.stop();
    await _link.disconnect();
  }

  void _onLinkEvent(LinkEvent event) {
    switch (event) {
      case LinkWelcome(:final pcName, :final activeTake):
        _setState(
          _state.copyWith(pcName: pcName, isRecording: activeTake != null),
        );
      case LinkConfigure(:final config):
        unawaited(_camera.configure(config).then(_reportSettings));
        _setState(
          _state.copyWith(
            width: config.width,
            height: config.height,
            fps: config.fps,
          ),
        );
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
      case LinkDisconnected(:final reason):
        _recTimer?.cancel();
        _setState(
          _state.copyWith(isRecording: false, disconnectedReason: reason),
        );
    }
  }

  /// Sends the camera's settings reply to AImation, or its failure as an
  /// `error` message.
  Future<void> _reportSettings(Result<Map<String, Object?>> reply) async {
    switch (reply) {
      case Ok(:final value):
        await _link.sendSettings(value);
      case Err(:final id, :final message, :final fix):
        await _link.sendError(id: id, message: message, fix: fix);
    }
  }

  /// A frame stream error stops streaming, shows the failure and its fix on
  /// the Live screen, and tells AImation with an `error` message.
  Future<void> _onFrameError(Object error) async {
    final err = cameraErr<void>(
      error,
      id: 'camera.frames',
      fix: 'Stop and start the camera from AImation.',
    );
    await _frameSub?.cancel();
    _frameSub = null;
    await _camera.stop();
    _setState(
      _state.copyWith(cameraError: (message: err.message, fix: err.fix)),
    );
    await _link.sendError(id: err.id, message: err.message, fix: err.fix);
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
    _state = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _recTimer?.cancel();
    unawaited(_frameSub?.cancel());
    unawaited(_linkSub?.cancel());
    super.dispose();
  }
}
