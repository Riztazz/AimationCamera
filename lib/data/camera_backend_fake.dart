import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok, Result;

import 'camera_api.g.dart';
import 'camera_backend.dart';
import 'camera_models.dart';
import 'fake_camera_fixtures.dart';

/// Fake camera backend for Windows desktop preview and unit tests.
final class FakeCameraBackend implements CameraBackend {
  /// Creates a fake camera backend with optional [frameInterval].
  FakeCameraBackend({this.frameInterval = const Duration(milliseconds: 33)});

  /// Interval between emitted synthetic frames.
  final Duration frameInterval;
  final StreamController<Result<EncodedFrame>> _frames =
      StreamController<Result<EncodedFrame>>.broadcast();
  final StreamController<CalibrationGyroBatch> _calibrationGyro =
      StreamController<CalibrationGyroBatch>.broadcast();
  final StreamController<String> _logs = StreamController<String>.broadcast();
  final StreamController<ClapDetectorEvent> _clapEvents =
      StreamController<ClapDetectorEvent>.broadcast();
  final Stopwatch _watch = Stopwatch()..start();

  Timer? _timer;
  int _frameIndex = 0;
  bool _keyWanted = false;
  bool _isRecording = false;
  Uint8List? _cachedDepthPayload;

  /// Most recently applied [CameraConfig].
  CameraConfig get lastConfig => _config;

  /// Each configure, set, start and key frame request, oldest first.
  final List<String> calls = <String>[];

  /// Whether synthetic frame capture is currently running.
  bool get isRunning => _timer != null;

  /// Count of [scan] calls received.
  int scanCalls = 0;

  /// Count of [configure] calls received.
  int configureCalls = 0;

  /// Optional failure returned by [configure] in tests.
  Result<pl.SettingsMessage>? configureError;

  /// Optional failure returned by [startRecording] in tests.
  Result<void>? startRecordingError;

  /// Optional failure returned by [setCalibrationGyro] in tests.
  Result<void>? calibrationGyroError;

  /// Optional failure returned by [setStreamingPaused] in tests.
  Result<void>? streamingPausedError;

  /// Optional failure returned by [startClapListener] in tests.
  Result<void>? startClapListenerError;

  /// Optional gate awaited by [startClapListener] before returning.
  Completer<void>? startClapListenerGate;

  /// Whether the fake clap listener is currently active.
  bool clapListenerActive = false;

  /// Count of [startClapListener] calls received.
  int startClapListenerCalls = 0;

  /// Count of [stopClapListener] calls received.
  int stopClapListenerCalls = 0;

  /// Count of [setStreamingPaused] calls received.
  int setStreamingPausedCalls = 0;

  /// Optional gate awaited by [configure] before returning.
  Completer<void>? configureGate;

  /// Optional custom lenses returned by [scan] in tests.
  List<Object?>? customLenses;

  /// Optional refused settings attached to [configure] and [set] replies.
  List<pl.RefusedSetting> refusedSettings = const <pl.RefusedSetting>[];

  /// Most recent controls passed to [set], or null if none.
  CameraControls? lastControls;

  /// Whether synthetic torch is currently active.
  bool torchOn = false;

  /// Count of [stopRecording] calls received.
  int stopRecordingCalls = 0;

  /// Synthetic device telemetry returned by [deviceStatus].
  DeviceStatus status = DeviceStatus(
    batteryPercent: 81,
    charging: false,
    thermalState: 'nominal',
    freeStorageMb: 51234,
  );

  /// Synthetic provisioning expiry days returned by [expiresDays] and [scan].
  int? expiresDaysValue;
  CameraConfig _config = CameraConfig(
    lens: 'back-wide',
    width: 3840,
    height: 2160,
    fps: 60,
    mbps: 80,
    keyIntervalS: 1,
  );

  @override
  Future<Result<CapabilityReport>> scan() async {
    scanCalls++;
    final hello = buildFakeHelloJson(
      expiresDays: expiresDaysValue,
      customLenses: customLenses,
    );
    return Ok<CapabilityReport>(CapabilityReport.fromHelloJson(hello));
  }

  /// Whether synthetic streaming is paused for exclusive upload mode.
  bool streamingPaused = false;

  /// Whether synthetic 100 Hz calibration gyro is currently enabled.
  bool calibrationGyroEnabled = false;

  /// Paths passed to [excludeFromBackup].
  final List<String> excludedBackupPaths = <String>[];

  /// Most recent `autoLock` passed to [startRecording], or null.
  bool? lastAutoLock;

  @override
  Future<Result<List<LensInfo>>> listLenses() async =>
      Ok<List<LensInfo>>(<LensInfo>[
        LensInfo(
          id: 'back-wide',
          label: 'Wide 1x',
          position: 'back',
          sensorOrientationDeg: 90,
        ),
      ]);

  @override
  Future<Result<pl.SettingsMessage>> configure(CameraConfig config) async {
    configureCalls++;
    calls.add('configure');
    final gate = configureGate;
    if (gate != null) await gate.future;
    final err = configureError;
    if (err != null) return err;
    if (config.depth) {
      if (config.lens != 'back-wide') {
        return Ok<pl.SettingsMessage>(
          _settings(
            extraRefused: const <pl.RefusedSetting>[
              pl.RefusedSetting(
                field: 'depth',
                asked: true,
                reason:
                    'Depth capture is only available on the back-wide lens.',
              ),
            ],
          ),
        );
      }
      if (config.fps > 30) {
        return Ok<pl.SettingsMessage>(
          _settings(
            extraRefused: <pl.RefusedSetting>[
              pl.RefusedSetting(
                field: 'depth',
                asked: true,
                reason:
                    'No LiDAR depth format is available for ${config.width}x${config.height} at ${config.fps} fps.',
              ),
            ],
          ),
        );
      }
    }
    _config = config;
    return Ok<pl.SettingsMessage>(_settings());
  }

  @override
  Future<Result<pl.SettingsMessage>> set(CameraControls controls) async {
    calls.add('set');
    lastControls = controls;
    if (controls.torch != null) {
      torchOn = controls.torch!;
    }
    return Ok<pl.SettingsMessage>(_settings());
  }

  @override
  Future<Result<void>> start() async {
    calls.add('start');
    _timer?.cancel();
    _timer = Timer.periodic(frameInterval, (_) => _emitFrame());
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> stop() async {
    _timer?.cancel();
    _timer = null;
    _isRecording = false;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> startRecording({required bool autoLock}) async {
    calls.add('startRecording');
    lastAutoLock = autoLock;
    if (startRecordingError case final err?) return err;
    _isRecording = true;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> stopRecording() async {
    calls.add('stopRecording');
    stopRecordingCalls++;
    _isRecording = false;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> setStreamingPaused(bool paused) async {
    calls.add('setStreamingPaused');
    setStreamingPausedCalls++;
    if (streamingPausedError case final err?) return err;
    streamingPaused = paused;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> setCalibrationGyro(bool enabled) async {
    calls.add('setCalibrationGyro');
    if (calibrationGyroError case final err?) return err;
    calibrationGyroEnabled = enabled;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> excludeFromBackup(String path) async {
    calls.add('excludeFromBackup');
    excludedBackupPaths.add(path);
    return const Ok<void>(null);
  }

  @override
  Stream<Result<EncodedFrame>> get frames => _frames.stream;

  @override
  Stream<CalibrationGyroBatch> get calibrationGyro => _calibrationGyro.stream;

  @override
  Stream<String> get logs => _logs.stream;

  @override
  Future<Result<void>> startClapListener() async {
    calls.add('startClapListener');
    startClapListenerCalls++;
    final gate = startClapListenerGate;
    if (gate != null) await gate.future;
    if (startClapListenerError case final err?) return err;
    clapListenerActive = true;
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> stopClapListener() async {
    calls.add('stopClapListener');
    stopClapListenerCalls++;
    clapListenerActive = false;
    return const Ok<void>(null);
  }

  @override
  Stream<ClapDetectorEvent> get clapEvents => _clapEvents.stream;

  @override
  Future<Result<void>> requestKeyFrame() async {
    calls.add('keyFrame');
    _keyWanted = true;
    return const Ok<void>(null);
  }

  @override
  Future<Result<int?>> aimTextureId() async => const Ok<int?>(null);

  @override
  Future<Result<int>> hostTimeNs() async =>
      Ok<int>(_watch.elapsedMicroseconds * 1000);

  @override
  Future<Result<DeviceStatus>> deviceStatus() async => Ok<DeviceStatus>(status);

  @override
  Future<Result<int?>> expiresDays() async => Ok<int?>(expiresDaysValue);

  /// Emits [error] on the frame stream as an `Err`, as native failures do.
  void failFrames(Object error) {
    if (!_frames.isClosed) {
      _frames.add(
        cameraErr<EncodedFrame>(
          error,
          id: 'camera.frames',
          fix: cameraFrameErrorFix,
        ),
      );
    }
  }

  /// Whether a listener is currently attached to [logs].
  bool get hasLogListener => _logs.hasListener;

  /// Emits one synthetic native camera log line in tests.
  void emitLog(String line) {
    if (!_logs.isClosed) _logs.add(line);
  }

  /// Emits one synthetic calibration gyro batch in tests.
  void emitCalibrationGyro(CalibrationGyroBatch batch) {
    if (!_calibrationGyro.isClosed) _calibrationGyro.add(batch);
  }

  /// Emits one synthetic double-clap detector event in tests.
  void emitClapEvent(ClapDetectorEvent event) {
    if (!_clapEvents.isClosed) _clapEvents.add(event);
  }

  /// Releases the internal timer and stream controller.
  Future<void> dispose() async {
    _timer?.cancel();
    await _frames.close();
    await _calibrationGyro.close();
    await _logs.close();
    await _clapEvents.close();
  }

  void _emitFrame() {
    if (_frames.isClosed) return;
    final idx = _frameIndex++;
    final isKey = _keyWanted || idx % math.max(1, _config.fps) == 0;
    _keyWanted = false;
    final captureNs = _watch.elapsedMicroseconds * 1000;
    _frames.add(
      Ok<EncodedFrame>(
        EncodedFrame(
          stream: 0,
          kind: isKey ? 1 : 2,
          flags: 0x3E,
          frameIndex: idx,
          captureTimeNs: captureNs,
          exposureNs: 4000000,
          iso: 320.0,
          lensPosition: 0.62,
          fx: 2871.3,
          fy: 2871.3,
          cx: 1921.4,
          cy: 1079.2,
          zoom: 1.0,
          width: _config.width,
          height: _config.height,
          gravityX: 0.01,
          gravityY: -0.99,
          gravityZ: 0.05,
          rotationRateX: 0.001,
          rotationRateY: 0.0,
          rotationRateZ: -0.002,
          bytes: Uint8List(16000),
        ),
      ),
    );
    if (_config.depth && (_isRecording || idx.isEven)) {
      _frames.add(
        Ok<EncodedFrame>(
          buildFakeDepthFrame(
            config: _config,
            frameIndex: idx,
            captureTimeNs: captureNs,
            isRecording: _isRecording,
            aimdPayload: _cachedDepthPayload ??= buildFakeAimdPayload(),
          ),
        ),
      );
    }
  }

  pl.SettingsMessage _settings({
    List<pl.RefusedSetting> extraRefused = const <pl.RefusedSetting>[],
  }) {
    final activeDepthFps = _config.depth
        ? math.min(_config.depthFps ?? 30, 30)
        : 0;
    return pl.SettingsMessage(
      lens: _config.lens,
      widthPx: _config.width,
      heightPx: _config.height,
      fps: _config.fps,
      mbps: _config.mbps,
      keyIntervalS: _config.keyIntervalS,
      zoom: 1.0,
      focus: const pl.FocusControl(mode: pl.FocusMode.auto),
      shutter: const pl.ShutterControl(mode: pl.ShutterMode.auto, nowS: 0.004),
      iso: const pl.IsoControl(mode: pl.IsoMode.auto, now: 320),
      whiteBalance: pl.WhiteBalanceMode.auto,
      stabilization: 'off',
      torch: torchOn,
      depth: _config.depth,
      depthFps: activeDepthFps,
      refused: <pl.RefusedSetting>[...refusedSettings, ...extraRefused],
    );
  }
}
