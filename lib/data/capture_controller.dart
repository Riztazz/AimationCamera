import 'dart:async';
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';
import 'camera_backend.dart';
import 'camera_models.dart';
import 'link_client.dart';
import 'link_control_map.dart';
import 'offline_capture_policy.dart';
import 'take_store_repository.dart';

/// Active capture session mode.
enum CaptureMode {
  /// Linked to AImation over TLS WebSocket.
  linked,

  /// Standalone offline recording directly into persistent [pl.TakeStore].
  offline,
}

/// Unified capture controller driving both linked live capture and standalone
/// offline recording into the same persistent [TakeStoreRepository].
final class CaptureController {
  /// Creates a capture controller over [camera], [link], and [takeStore].
  CaptureController({
    required this._camera,
    required this._link,
    required this._takeStore,
    DateTime Function()? nowUtc,
  }) : _nowUtc = nowUtc ?? (() => DateTime.now().toUtc());

  final CameraBackend _camera;
  final LinkClient _link;
  final TakeStoreRepository _takeStore;
  final DateTime Function() _nowUtc;

  final pl.TakeRecorder _offlineRecorder = pl.TakeRecorder();
  Future<void>? _cameraWork;
  StreamSubscription<Result<EncodedFrame>>? _frameSub;
  StreamSubscription<CalibrationGyroBatch>? _gyroSub;
  StreamSubscription<String>? _cameraLogSub;

  CameraConfig? _lastConfigure;
  pl.SettingsMessage? _lastSettings;
  CapabilityReport? _lastReport;
  List<LensInfo> _lenses = const <LensInfo>[];
  String? _activeOfflineTake;
  String? _disconnectedFallbackTake;
  int _fallbackSeq = 0;
  int _fallbackFrameIndex = 0;
  int _fallbackCaptureTimeNs = 0;
  bool _streamingPaused = false;
  bool _disposed = false;

  /// Most recently applied camera stream configuration, if any.
  CameraConfig? get lastConfigure => _lastConfigure;

  /// Most recently applied camera settings snapshot, if any.
  pl.SettingsMessage? get lastSettings => _lastSettings;

  /// Most recent capability scan report, if any.
  CapabilityReport? get lastReport => _lastReport;

  /// Discovered lenses with physical sensor orientation.
  List<LensInfo> get lenses => _lenses;

  /// Whether camera frame encoding is currently paused for exclusive upload.
  bool get isStreamingPaused => _streamingPaused;

  /// Whether a local offline recording is currently active.
  bool get isRecordingOffline => _activeOfflineTake != null;

  /// Active offline take ID, or null.
  String? get activeOfflineTake => _activeOfflineTake;

  /// Active linked take continuing locally after permanent Wi-Fi disconnect, or null.
  String? get disconnectedFallbackTake => _disconnectedFallbackTake;

  /// Runs [work] serially behind any prior camera call.
  Future<void> enqueue(Future<void> Function() work) {
    final prior = _cameraWork;
    final next = prior == null ? work() : prior.then((_) => work());
    _cameraWork = next;
    return next;
  }

  /// Scans capabilities and lens orientations once per session start.
  Future<({CapabilityReport? report, List<LensInfo> lenses})>
  scanCapabilities() async {
    final scanRes = await _camera.scan();
    if (scanRes case Ok(:final value)) {
      _lastReport = value;
    }
    final lensRes = await _camera.listLenses();
    if (lensRes case Ok(:final value)) {
      _lenses = value;
    }
    return (report: _lastReport, lenses: _lenses);
  }

  /// Looks up physical sensor orientation and facing for [lensId].
  ({int orientationDeg, String facing}) lensOrientation(String lensId) {
    for (final lens in _lenses) {
      if (lens.id == lensId) {
        return (
          orientationDeg: lens.sensorOrientationDeg,
          facing: lens.position,
        );
      }
    }
    return (orientationDeg: 90, facing: 'back');
  }

  /// Applies [config] on the camera and remembers the resulting settings.
  Future<Result<pl.SettingsMessage>> configure(CameraConfig config) async {
    final res = await _camera.configure(config);
    if (res case Ok(:final value)) {
      _lastConfigure = config;
      _lastSettings = value;
    }
    return res;
  }

  /// Applies [controls] on the camera and remembers the resulting settings.
  Future<Result<pl.SettingsMessage>> setControls(
    CameraControls controls,
  ) async {
    final res = await _camera.set(controls);
    if (res case Ok(:final value)) {
      _lastSettings = value;
    }
    return res;
  }

  /// Serializes a [setControls] call through this controller's camera queue.
  Future<Result<pl.SettingsMessage>> setControlsQueued(
    CameraControls controls,
  ) {
    final completer = Completer<Result<pl.SettingsMessage>>();
    unawaited(
      enqueue(() async {
        final res = await setControls(controls);
        if (!completer.isCompleted) completer.complete(res);
      }),
    );
    return completer.future;
  }

  /// Starts frame capture, delivering masked frames to [onFrame] and errors to [onError].
  Future<Result<void>> startFrames({
    required void Function(EncodedFrame frame) onFrame,
    required void Function(String id, String message, String fix) onError,
  }) async {
    stopFrames();
    _frameSub = _camera.frames.listen((result) {
      switch (result) {
        case Ok(:final value):
          onFrame(value);
        case Err(:final id, :final message, :final fix):
          onError(id, message, fix);
      }
    });
    return _camera.start();
  }

  /// Attaches native camera logs to [onLog].
  void startCameraLogs(void Function(String line) onLog) {
    stopCameraLogs();
    _cameraLogSub = _camera.logs.listen(onLog);
  }

  /// Cancels the native camera log subscription.
  void stopCameraLogs() {
    final sub = _cameraLogSub;
    _cameraLogSub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  /// Cancels the frame stream subscription without stopping the camera hardware.
  void stopFrames() {
    final sub = _frameSub;
    _frameSub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  /// Whether frame capture is currently subscribed.
  bool get hasFrameSubscription => _frameSub != null;

  /// Pauses or resumes live camera streaming for exclusive `stream=1` upload.
  Future<Result<void>> setStreamingPaused(bool paused) async {
    if (_streamingPaused == paused) return const Ok<void>(null);
    final res = await _camera.setStreamingPaused(paused);
    if (res is Ok<void>) {
      _streamingPaused = paused;
    }
    return res;
  }

  /// Serializes a [setStreamingPaused] call through this controller's camera queue.
  Future<Result<void>> setStreamingPausedQueued(bool paused) {
    final completer = Completer<Result<void>>();
    unawaited(
      enqueue(() async {
        final res = await setStreamingPaused(paused);
        if (!completer.isCompleted) completer.complete(res);
      }),
    );
    return completer.future;
  }

  /// Handles Protocol v2 `calibrate`: toggles 100 Hz gyro sampling and forwards
  /// batches as `gyro` messages over the link, replying `cmdAck(replyTo: cmdId)`.
  Future<void> handleCalibrate({
    required int cmdId,
    required bool active,
  }) async {
    final res = await _camera.setCalibrationGyro(active);
    if (_disposed) return;
    if (res case Err(:final id, :final message, :final fix)) {
      _link.logWarn('camera: calibrate($active) refused ($id): $message');
      await _link.sendCmdAck(
        replyTo: cmdId,
        ok: false,
        id: id,
        message: message,
        fix: fix,
      );
      return;
    }
    if (active) {
      stopCalibrationGyro();
      _gyroSub = _camera.calibrationGyro.listen((batch) {
        if (_disposed || !_link.isConnected || batch.samples.isEmpty) return;
        unawaited(_link.sendGyro(mapGyroSamples(batch)));
      });
    } else {
      stopCalibrationGyro();
    }
    await _link.sendCmdAck(replyTo: cmdId, ok: true);
  }

  /// Stops calibration gyro subscription locally.
  void stopCalibrationGyro() {
    final sub = _gyroSub;
    _gyroSub = null;
    if (sub != null) unawaited(sub.cancel());
  }

  /// Routes one masked [frame] according to the active capture mode and recording state.
  void dispatchFrame(EncodedFrame frame, {required CaptureMode mode}) {
    if (mode == CaptureMode.offline) {
      if (_activeOfflineTake != null) {
        final stamped = _offlineRecorder.stamp(mapFrameHeader(frame));
        if ((stamped.flags & pl.FrameFlag.recorded) != 0 ||
            stamped.kind == pl.FrameKind.parameterSets) {
          _takeStore.store.record(stamped, frame.bytes);
        }
      }
      return;
    }
    if (_disconnectedFallbackTake != null) {
      final base = mapFrameHeader(frame);
      final stamped = _stampFallback(base, seq: ++_fallbackSeq);
      if (base.kind != pl.FrameKind.depth) {
        _fallbackFrameIndex = frame.frameIndex;
        _fallbackCaptureTimeNs = frame.captureTimeNs;
      }
      _takeStore.store.record(stamped, frame.bytes);
      return;
    }
    unawaited(_link.sendFrame(frame));
  }

  /// Starts an offline local take into [TakeStoreRepository] with atomic `autoLock: true`.
  Future<Result<String>> startOfflineRecording({
    required PhoneSendPrefs prefs,
    required String lensId,
    required int width,
    required int height,
    required int fps,
  }) async {
    if (_activeOfflineTake != null) {
      return const Err<String>(
        id: 'camera.record.busy',
        message: 'An offline recording is already active.',
        fix: 'Stop the current take before starting another.',
      );
    }
    final takeId = _uniqueOfflineTakeId();
    final orientation = lensOrientation(lensId);
    final hello = parseFilteredHello(_lastReport, prefs);
    final started = _takeStore.store.startTake(
      takeId,
      hello: hello,
      settings: _lastSettings,
      lens: lensId,
      facing: orientation.facing,
      sensorOrientationDeg: orientation.orientationDeg,
      widthPx: width,
      heightPx: height,
      fps: fps,
      isLive: false,
    );
    if (started case final Err<void> err) return err.retype();
    final recStart = await _camera.startRecording(autoLock: true);
    if (recStart case final Err<void> err) {
      _takeStore.deleteTake(takeId);
      return err.retype();
    }
    _activeOfflineTake = takeId;
    _offlineRecorder.onMessage(
      pl.RecordMessage(take: takeId, autoLock: true),
      sendMedia: _writeOfflinePacket,
      sendControl: (_) => const Ok<void>(null),
    );
    await _camera.requestKeyFrame();
    return Ok<String>(takeId);
  }

  /// Stops an active offline take cleanly, restoring autoLock and finalizing `manifest.json`.
  Future<String?> stopOfflineRecording() async {
    final takeId = _activeOfflineTake;
    if (takeId == null) return null;
    _activeOfflineTake = null;
    _offlineRecorder.stopLocal(sendMedia: _writeOfflinePacket);
    _takeStore.store.ack(_offlineRecorder.seq, take: takeId);
    _takeStore.store.finishTake(takeId, complete: true);
    await _camera.stopRecording();
    return takeId;
  }

  /// Switches a linked take that lost its connection mid-take into local fallback
  /// recording into [TakeStoreRepository] so no frames are lost until the user
  /// taps "Stop & Save Locally".
  void enterDisconnectedFallback({
    required String take,
    required PhoneSendPrefs prefs,
    required String lensId,
    required int width,
    required int height,
    required int fps,
  }) {
    final existing = _takeStore.manifestFor(take);
    if (existing == null) {
      final orientation = lensOrientation(lensId);
      _takeStore.store.startTake(
        take,
        hello: parseFilteredHello(_lastReport, prefs),
        settings: _lastSettings,
        lens: lensId,
        facing: orientation.facing,
        sensorOrientationDeg: orientation.orientationDeg,
        widthPx: width,
        heightPx: height,
        fps: fps,
        isLive: false,
      );
    }
    _disconnectedFallbackTake = take;
    _fallbackSeq = _takeStore.manifestFor(take)?.lastSeq ?? 0;
  }

  /// Finalizes an active linked or disconnected-fallback take locally into
  /// [TakeStoreRepository] (`complete: true`) so it appears in `TakesView`.
  Future<String?> stopAndSaveLocally(String? activeTake) async {
    final fallback = _disconnectedFallbackTake;
    _lastConfigure = null;
    _disconnectedFallbackTake = null;
    final take = fallback ?? activeTake;
    if (take == null) return null;
    if (fallback != null) {
      final endHeader = pl.FrameHeader(
        kind: pl.FrameKind.endOfTake,
        flags: pl.FrameFlag.recorded,
        seq: ++_fallbackSeq,
        frameIndex: _fallbackFrameIndex + 1,
        captureTimeNs: _fallbackCaptureTimeNs,
        exposureNs: 0,
        iso: 0.0,
        lensPosition: 0.0,
        fx: 0.0,
        fy: 0.0,
        cx: 0.0,
        cy: 0.0,
        zoom: 0.0,
        widthPx: 0,
        heightPx: 0,
        gravity: (0.0, 0.0, 0.0),
        rotationRateRadPerS: (0.0, 0.0, 0.0),
        payloadBytes: 0,
      );
      _takeStore.store.record(endHeader, Uint8List(0));
      _takeStore.store.ack(_fallbackSeq, take: take);
      _takeStore.store.finishTake(take, complete: true);
    } else {
      _link.stopLocalAndSave();
      _takeStore.store.finishTake(take, complete: true);
    }
    await _camera.stopRecording();
    return take;
  }

  /// Stops capture hardware and clears all active subscriptions.
  Future<void> stopSession() async {
    stopFrames();
    stopCameraLogs();
    stopCalibrationGyro();
    _lastConfigure = null;
    _disconnectedFallbackTake = null;
    _activeOfflineTake = null;
    if (_streamingPaused) {
      await setStreamingPaused(false);
    }
    await _camera.stop();
  }

  /// Releases subscriptions on dispose.
  void dispose() {
    _disposed = true;
    stopFrames();
    stopCameraLogs();
    stopCalibrationGyro();
  }

  String _uniqueOfflineTakeId() {
    final base = generateOfflineTakeId(_nowUtc());
    if (_takeStore.manifestFor(base) == null) return base;
    for (var i = 1; i < 1000; i++) {
      final candidate = '${base}_$i';
      if (_takeStore.manifestFor(candidate) == null) return candidate;
    }
    return '${base}_${_nowUtc().microsecondsSinceEpoch}';
  }

  Result<void> _writeOfflinePacket(pl.FrameHeader header, Uint8List payload) {
    final res = _takeStore.store.record(header, payload);
    return switch (res) {
      Ok() => const Ok<void>(null),
      final Err<bool> err => err.retype(),
    };
  }

  pl.FrameHeader _stampFallback(pl.FrameHeader h, {required int seq}) =>
      pl.FrameHeader(
        version: h.version,
        stream: h.stream,
        kind: h.kind,
        flags: h.flags | pl.FrameFlag.recorded,
        seq: seq,
        frameIndex: h.frameIndex,
        captureTimeNs: h.captureTimeNs,
        exposureNs: h.exposureNs,
        iso: h.iso,
        lensPosition: h.lensPosition,
        fx: h.fx,
        fy: h.fy,
        cx: h.cx,
        cy: h.cy,
        zoom: h.zoom,
        widthPx: h.widthPx,
        heightPx: h.heightPx,
        gravity: h.gravity,
        rotationRateRadPerS: h.rotationRateRadPerS,
        payloadBytes: h.payloadBytes,
      );
}
