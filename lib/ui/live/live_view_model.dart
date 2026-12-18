import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/result.dart';
import '../../data/camera_api.g.dart';
import '../../data/camera_backend.dart';
import '../../data/camera_models.dart';
import '../../data/link_repository.dart';
import '../../data/pairing_store.dart';

/// Immutable UI state of the Live screen.
final class LiveState {
  /// Creates a live screen state.
  const LiveState({
    this.pcName = 'DESKTOP',
    this.aimTextureId,
    this.isRecording = false,
    this.recordingSeconds = 0,
    this.width = 3840,
    this.height = 2160,
    this.fps = 60,
    this.mbps = 0.0,
    this.frameRateHz = 0,
    this.shutterLabel = '1/250',
    this.iso = 320,
    this.exposureLocked = true,
    this.sendCameraMatrix = true,
    this.sendImu = true,
    this.dimWhileRecording = false,
    this.flashOnCues = true,
    this.waitingSeconds = 0.0,
    this.droppedFrames = 0,
    this.batteryPercent = 81,
    this.heatState = 'normal',
    this.wifiState = 'good',
    this.frameCount = 0,
    this.activeCue = const CueNone(),
    this.disconnectedReason,
  });

  /// Display name of the paired PC.
  final String pcName;

  /// Flutter external texture ID on iOS, or null on the fake backend.
  final int? aimTextureId;

  /// Whether AImation is recording a take.
  final bool isRecording;

  /// Elapsed recording duration in whole seconds.
  final int recordingSeconds;

  /// Active video width in pixels.
  final int width;

  /// Active video height in pixels.
  final int height;

  /// Active video target frame rate.
  final int fps;

  /// Measured outbound video bitrate in Mbit/s.
  final double mbps;

  /// Measured frame rate in frames per second.
  final int frameRateHz;

  /// Formatted shutter label, such as `1/250`.
  final String shutterLabel;

  /// Current sensor ISO.
  final int iso;

  /// Whether exposure is locked.
  final bool exposureLocked;

  /// Whether camera matrix row is shown.
  final bool sendCameraMatrix;

  /// Whether gravity/gyro row is shown.
  final bool sendImu;

  /// Whether the screen dims while recording.
  final bool dimWhileRecording;

  /// Whether visual cues flash full screen.
  final bool flashOnCues;

  /// Seconds of encoded frames queued in spool waiting to send.
  final double waitingSeconds;

  /// Cumulative dropped camera frames (sequence gaps).
  final int droppedFrames;

  /// Battery level percent.
  final int batteryPercent;

  /// Thermal state label (`normal`, `fair`, `serious`, `critical`).
  final String heatState;

  /// Wi-Fi quality label (`good`, `weak`, `lost`).
  final String wifiState;

  /// Total frames received from [CameraBackend.frames].
  final int frameCount;

  /// Active full-screen cue flash.
  final CueEvent activeCue;

  /// Non-null once the link dropped or disconnected.
  final String? disconnectedReason;

  /// Formats [recordingSeconds] as `m:ss`.
  String get formattedRecordingTime {
    final mins = recordingSeconds ~/ 60;
    final secs = (recordingSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  /// Returns a copy with selected fields replaced.
  LiveState copyWith({
    String? pcName,
    int? aimTextureId,
    bool? isRecording,
    int? recordingSeconds,
    int? width,
    int? height,
    int? fps,
    double? mbps,
    int? frameRateHz,
    String? shutterLabel,
    int? iso,
    bool? exposureLocked,
    bool? sendCameraMatrix,
    bool? sendImu,
    bool? dimWhileRecording,
    bool? flashOnCues,
    double? waitingSeconds,
    int? droppedFrames,
    int? batteryPercent,
    String? heatState,
    String? wifiState,
    int? frameCount,
    CueEvent? activeCue,
    String? disconnectedReason,
    bool clearDisconnect = false,
  }) => LiveState(
    pcName: pcName ?? this.pcName,
    aimTextureId: aimTextureId ?? this.aimTextureId,
    isRecording: isRecording ?? this.isRecording,
    recordingSeconds: recordingSeconds ?? this.recordingSeconds,
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    mbps: mbps ?? this.mbps,
    frameRateHz: frameRateHz ?? this.frameRateHz,
    shutterLabel: shutterLabel ?? this.shutterLabel,
    iso: iso ?? this.iso,
    exposureLocked: exposureLocked ?? this.exposureLocked,
    sendCameraMatrix: sendCameraMatrix ?? this.sendCameraMatrix,
    sendImu: sendImu ?? this.sendImu,
    dimWhileRecording: dimWhileRecording ?? this.dimWhileRecording,
    flashOnCues: flashOnCues ?? this.flashOnCues,
    waitingSeconds: waitingSeconds ?? this.waitingSeconds,
    droppedFrames: droppedFrames ?? this.droppedFrames,
    batteryPercent: batteryPercent ?? this.batteryPercent,
    heatState: heatState ?? this.heatState,
    wifiState: wifiState ?? this.wifiState,
    frameCount: frameCount ?? this.frameCount,
    activeCue: activeCue ?? this.activeCue,
    disconnectedReason: clearDisconnect
        ? null
        : (disconnectedReason ?? this.disconnectedReason),
  );
}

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
      ),
    );
    await _frameSub?.cancel();
    await _linkSub?.cancel();
    _linkSub = _link.events.listen(_onLinkEvent);
    _frameSub = _camera.frames.listen(_onFrame);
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
        unawaited(_camera.configure(config));
        _setState(
          _state.copyWith(
            width: config.width,
            height: config.height,
            fps: config.fps,
          ),
        );
      case LinkSet(:final controls):
        unawaited(_camera.set(controls));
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
