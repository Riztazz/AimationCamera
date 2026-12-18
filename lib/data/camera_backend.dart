import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/result.dart';
import 'camera_api.g.dart';
import 'camera_models.dart';

/// Platform-independent camera capture boundary.
abstract interface class CameraBackend {
  /// Scans lenses, encoders, and sensors on this device.
  Future<Result<CapabilityReport>> scan();

  /// Applies lens, resolution, frame rate, and encoder settings.
  Future<Result<Map<String, Object?>>> configure(CameraConfig config);

  /// Applies live exposure, focus, white balance, zoom, or torch overrides.
  Future<Result<Map<String, Object?>>> set(CameraControls controls);

  /// Starts capture and encoded frame streaming.
  Future<Result<void>> start();

  /// Stops capture and encoded frame streaming.
  Future<Result<void>> stop();

  /// Stream of encoded H.264 frames with per-frame metadata.
  Stream<EncodedFrame> get frames;

  /// Flutter texture ID for the aim preview, or null on the fake backend.
  Future<Result<int?>> aimTextureId();

  /// Native steady clock in nanoseconds.
  Future<Result<int>> hostTimeNs();
}

/// Pigeon-backed camera backend used on iOS (wired to C4 Swift).
final class PigeonCameraBackend implements CameraBackend {
  /// Creates a Pigeon camera backend over [api].
  PigeonCameraBackend({CameraApi? api}) : _api = api ?? CameraApi();

  final CameraApi _api;

  @override
  Future<Result<CapabilityReport>> scan() async {
    final raw = await _guard(
      id: 'camera.scan',
      fix: 'Grant camera permission and retry.',
      call: _api.scan,
    );
    return switch (raw) {
      Err(:final id, :final message, :final fix) => Err<CapabilityReport>(
        id: id,
        message: message,
        fix: fix,
      ),
      Ok(:final value) => _parseCapability(value),
    };
  }

  @override
  Future<Result<Map<String, Object?>>> configure(CameraConfig config) async {
    final raw = await _guard(
      id: 'camera.configure',
      fix: 'Pick a supported lens and resolution in AImation.',
      call: () => _api.configure(config),
    );
    return _parseMapResult(raw, 'camera.configure');
  }

  @override
  Future<Result<Map<String, Object?>>> set(CameraControls controls) async {
    final raw = await _guard(
      id: 'camera.set',
      fix: 'Check camera control ranges on this lens.',
      call: () => _api.set(controls),
    );
    return _parseMapResult(raw, 'camera.set');
  }

  @override
  Future<Result<void>> start() => _guard(
    id: 'camera.start',
    fix: 'Ensure no other app holds the camera.',
    call: _api.start,
  );

  @override
  Future<Result<void>> stop() => _guard(
    id: 'camera.stop',
    fix: 'Restart the capture session.',
    call: _api.stop,
  );

  @override
  Stream<EncodedFrame> get frames => _api.frames();

  @override
  Future<Result<int?>> aimTextureId() => _guard(
    id: 'camera.texture',
    fix: 'Start the camera before requesting its aim texture.',
    call: _api.aimTextureId,
  );

  @override
  Future<Result<int>> hostTimeNs() => _guard(
    id: 'camera.clock',
    fix: 'Check the Pigeon camera channel registration.',
    call: _api.hostTimeNs,
  );

  Result<CapabilityReport> _parseCapability(String raw) {
    try {
      final decoded = jsonDecode(raw) as Map<String, Object?>;
      return Ok<CapabilityReport>(CapabilityReport.fromHelloJson(decoded));
    } on FormatException catch (e) {
      return Err<CapabilityReport>(
        id: 'camera.scan.json',
        message: e.message,
        fix: 'Check native scan JSON formatting.',
      );
    }
  }

  Result<Map<String, Object?>> _parseMapResult(Result<String> raw, String id) {
    return switch (raw) {
      Err(:final id, :final message, :final fix) => Err<Map<String, Object?>>(
        id: id,
        message: message,
        fix: fix,
      ),
      Ok(:final value) => () {
        try {
          return Ok<Map<String, Object?>>(
            jsonDecode(value) as Map<String, Object?>,
          );
        } on FormatException catch (e) {
          return Err<Map<String, Object?>>(
            id: '$id.json',
            message: e.message,
            fix: 'Check native settings JSON formatting.',
          );
        }
      }(),
    };
  }

  Future<Result<T>> _guard<T>({
    required String id,
    required String fix,
    required Future<T> Function() call,
  }) async {
    try {
      return Ok<T>(await call());
    } on PlatformException catch (e) {
      return Err<T>(id: id, message: e.message ?? e.code, fix: fix);
    } on Exception catch (e) {
      return Err<T>(id: id, message: e.toString(), fix: fix);
    }
  }
}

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
    return Ok<Map<String, Object?>>(<String, Object?>{
      'type': 'settings',
      'lens': config.lens,
      'w': config.width,
      'h': config.height,
      'fps': config.fps,
      'mbps': config.mbps,
      'keyInterval_s': config.keyIntervalS,
      'refused': const <Object?>[],
    });
  }

  @override
  Future<Result<Map<String, Object?>>> set(CameraControls controls) async =>
      const Ok<Map<String, Object?>>(<String, Object?>{
        'type': 'settings',
        'refused': <Object?>[],
      });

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
}
