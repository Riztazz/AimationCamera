import 'dart:async';

import 'package:flutter/services.dart';

import '../core/result.dart';
import 'camera_api.g.dart';
import 'camera_backend.dart';
import 'camera_models.dart';

/// Fake camera backend for Windows desktop preview and unit tests.
final class FakeCameraBackend implements CameraBackend {
  /// Creates a fake camera backend with optional [frameInterval].
  FakeCameraBackend({this.frameInterval = const Duration(milliseconds: 33)});

  /// Interval between emitted synthetic frames.
  final Duration frameInterval;
  final StreamController<EncodedFrame> _frames =
      StreamController<EncodedFrame>.broadcast();
  final Stopwatch _watch = Stopwatch()..start();

  Timer? _timer;
  int _frameIndex = 0;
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
      'expires_days': null,
      'lenses': <Object?>[
        <String, Object?>{
          'id': 'back-wide',
          'label': 'Wide 1x',
          'position': 'back',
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
              'fps': <int>[30, 60],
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
        },
      ],
      'encoders': <Object?>[
        <String, Object?>{
          'codec': 'h264',
          'profile': 'high',
          'max': <String, Object?>{
            'w': 3840,
            'h': 2160,
            'fps': 60,
            'mbps': 120,
          },
        },
      ],
      'notUsedYet': <String, Object?>{
        'encoders': <Object?>[
          <String, Object?>{'codec': 'hevc', 'profile': 'main'},
        ],
        'depth': <String, Object?>{
          'kind': 'lidar',
          'w': 320,
          'h': 240,
          'fps': 30,
        },
        'multiCamera': <Object?>[
          <String>['back-wide', 'back-tele'],
        ],
      },
      'imu': <String, Object?>{'gravity': true, 'gyro_hz': 100},
      'status': <String>['thermal', 'battery', 'storage'],
    };
    return Ok<CapabilityReport>(CapabilityReport.fromHelloJson(hello));
  }

  @override
  Future<Result<Map<String, Object?>>> configure(CameraConfig config) async {
    _config = config;
    return Ok<Map<String, Object?>>(_settings());
  }

  @override
  Future<Result<Map<String, Object?>>> set(CameraControls controls) async =>
      Ok<Map<String, Object?>>(_settings());

  @override
  Future<Result<void>> start() async {
    _timer?.cancel();
    _timer = Timer.periodic(frameInterval, (_) => _emitFrame());
    return const Ok<void>(null);
  }

  @override
  Future<Result<void>> stop() async {
    _timer?.cancel();
    _timer = null;
    return const Ok<void>(null);
  }

  @override
  Stream<EncodedFrame> get frames => _frames.stream;

  @override
  Future<Result<int?>> aimTextureId() async => const Ok<int?>(null);

  @override
  Future<Result<int>> hostTimeNs() async =>
      Ok<int>(_watch.elapsedMicroseconds * 1000);

  /// Ends the frame stream with [error], as native code does on an encoder
  /// failure.
  void failFrames(Object error) {
    if (!_frames.isClosed) _frames.addError(error);
  }

  /// Releases the internal timer and stream controller.
  Future<void> dispose() async {
    _timer?.cancel();
    await _frames.close();
  }

  void _emitFrame() {
    if (_frames.isClosed) return;
    final idx = _frameIndex++;
    final isKey = idx % _config.fps == 0;
    _frames.add(
      EncodedFrame(
        stream: 0,
        kind: isKey ? 1 : 2,
        flags: 0x3E,
        frameIndex: idx,
        captureTimeNs: _watch.elapsedMicroseconds * 1000,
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
    );
  }

  /// The settings reply in the shape of `shared/phone-link/control-settings.json`.
  Map<String, Object?> _settings() => <String, Object?>{
    'type': 'settings',
    'lens': _config.lens,
    'w': _config.width,
    'h': _config.height,
    'fps': _config.fps,
    'mbps': _config.mbps,
    'keyInterval_s': _config.keyIntervalS,
    'zoom': 1.0,
    'focus': <String, Object?>{'mode': 'auto'},
    'shutter': <String, Object?>{'mode': 'auto', 'now_s': 0.004},
    'iso': <String, Object?>{'mode': 'auto', 'now': 320},
    'whiteBalance': <String, Object?>{'mode': 'auto'},
    'stabilization': 'off',
    'torch': false,
    'refused': const <Object?>[],
  };
}
