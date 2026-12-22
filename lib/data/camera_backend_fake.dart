import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Ok, Result;

import 'camera_api.g.dart';
import 'camera_backend.dart';
import 'camera_models.dart';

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
    final hello = <String, Object?>{
      'type': 'hello',
      'app': appVersion,
      'protocol': protocolVersion,
      'shared': sharedPin,
      'phoneId': '6f1c2a4e-8b3d-4f6a-9c2e-1d7b5a3e9f10',
      'device': <String, Object?>{
        'platform': 'ios',
        'model': 'Fake-iPhone14,2',
        'os': '26.1',
        'name': 'Fake iPhone',
      },
      'clock': 'sensor',
      'expires_days': expiresDaysValue,
      'lenses':
          customLenses ??
          <Object?>[
            <String, Object?>{
              'id': 'back-wide',
              'label': 'Wide 1x',
              'position': 'back',
              'sensorOrientation_deg': 90,
              'focal35_mm': 26,
              'modes': <Object?>[
                <String, Object?>{
                  'w': 1920,
                  'h': 1080,
                  'fps': <int>[30, 60, 120],
                },
                <String, Object?>{
                  'w': 3840,
                  'h': 2160,
                  'fps': <int>[30],
                },
              ],
              'shutter_ns': <int>[20000, 333333333],
              'iso': <int>[32, 3072],
              'focus': <String>['auto', 'locked', 'position'],
              'whiteBalance': <String>['auto', 'locked'],
              'stabilizationOff': true,
              'intrinsics': 'per-frame',
              'distortion': false,
              'torch': true,
              'depth': <String, Object?>{
                'kind': 'lidar',
                'modes': <Object?>[
                  <String, Object?>{
                    'w': 1920,
                    'h': 1080,
                    'fps': <int>[30],
                    'depthW': 320,
                    'depthH': 180,
                    'maxDepthFps': 30,
                  },
                  <String, Object?>{
                    'w': 3840,
                    'h': 2160,
                    'fps': <int>[30],
                    'depthW': 320,
                    'depthH': 180,
                    'maxDepthFps': 30,
                  },
                ],
              },
            },
          ],
      'encoders': <Object?>[
        <String, Object?>{
          'codec': 'h264',
          'profile': 'high',
          'max': <String, Object?>{
            'w': 3840,
            'h': 2160,
            'fps': 30,
            'mbps': 120,
          },
        },
      ],
      'notUsedYet': <String, Object?>{
        'encoders': <Object?>[
          <String, Object?>{'codec': 'hevc', 'profile': 'main'},
        ],
        'multiCamera': <Object?>[
          <String>['back-wide', 'back-tele'],
        ],
      },
      'imu': <String, Object?>{'gravity': true, 'gyro_hz': 100},
      'status': <String>['thermal', 'battery', 'storage'],
    };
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

  /// Releases the internal timer and stream controller.
  Future<void> dispose() async {
    _timer?.cancel();
    await _frames.close();
    await _calibrationGyro.close();
    await _logs.close();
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
      const depthW = 320;
      const depthH = 180;
      final sx = _config.width > 0 ? depthW / _config.width : 1.0;
      final sy = _config.height > 0 ? depthH / _config.height : 1.0;
      _frames.add(
        Ok<EncodedFrame>(
          EncodedFrame(
            stream: 0,
            kind: pl.FrameKind.depth.wire,
            flags: (_isRecording ? pl.FrameFlag.recorded : 0) | 0x3E,
            frameIndex: idx,
            captureTimeNs: captureNs,
            exposureNs: 0,
            iso: 0.0,
            lensPosition: 0.0,
            fx: 2871.3 * sx,
            fy: 2871.3 * sy,
            cx: 1921.4 * sx,
            cy: 1079.2 * sy,
            zoom: 1.0,
            width: depthW,
            height: depthH,
            gravityX: 0.01,
            gravityY: -0.99,
            gravityZ: 0.05,
            rotationRateX: 0.001,
            rotationRateY: 0.0,
            rotationRateZ: -0.002,
            bytes: _syntheticDepthPayload(depthW, depthH),
          ),
        ),
      );
    }
  }

  Uint8List _syntheticDepthPayload(int width, int height) {
    final cached = _cachedDepthPayload;
    if (cached != null) return cached;
    final raw = Uint8List(width * height * 2);
    final view = ByteData.sublistView(raw);
    for (var y = 0; y < height; y++) {
      final mm = 1500 + (y * 1000 ~/ height);
      for (var x = 0; x < width; x++) {
        view.setUint16((y * width + x) * 2, mm, Endian.little);
      }
    }
    final header = pl.AimdHeader(
      format: pl.AimdFormat.uint16Mm,
      compression: pl.AimdCompression.zlib,
      depthFlags: pl.AimdDepthFlag.alignedToRgb,
      sourceKind: pl.AimdSourceKind.lidar,
      widthPx: width,
      heightPx: height,
      uncompressedBytes: raw.length,
    );
    final encoded =
        (pl.AimdCodec.encode(header, raw, zlibLevel: 1) as Ok<Uint8List>).value;
    _cachedDepthPayload = encoded;
    return encoded;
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
