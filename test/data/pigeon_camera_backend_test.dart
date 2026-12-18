import 'dart:convert';

import 'package:aimation_camera/core/result.dart';
import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakePigeonCameraApi extends CameraApi {
  _FakePigeonCameraApi({this.throwOnScan = false});

  final bool throwOnScan;
  CameraConfig? lastConfig;
  CameraControls? lastControls;
  int startCalls = 0;
  int stopCalls = 0;

  @override
  Future<String> scan() async {
    if (throwOnScan) {
      throw PlatformException(code: 'camera.denied', message: 'Denied');
    }
    return jsonEncode(<String, Object?>{
      'type': 'hello',
      'app': '0.1.0',
      'protocol': 1,
      'shared': 'unknown',
      'phoneId': 'test-id',
      'device': <String, Object?>{
        'platform': 'ios',
        'model': 'iPhone14,2',
        'os': '18.7',
        'name': 'iPhone',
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
              'w': 3840,
              'h': 2160,
              'fps': <int>[60],
            },
          ],
          'focus': <String>['auto', 'locked'],
          'whiteBalance': <String>['auto', 'locked'],
          'stabilizationOff': true,
          'intrinsics': 'per-frame',
          'distortion': false,
          'torch': true,
        },
      ],
      'encoders': <Object?>[],
      'notUsedYet': <String, Object?>{
        'depth': <String, Object?>{
          'kind': 'lidar',
          'w': 320,
          'h': 240,
          'fps': 30,
        },
      },
      'imu': <String, Object?>{'gravity': true, 'gyro_hz': 100},
      'status': <String>['thermal'],
    });
  }

  @override
  Future<String> configure(CameraConfig config) async {
    lastConfig = config;
    return jsonEncode(<String, Object?>{
      'type': 'settings',
      'lens': config.lens,
      'w': config.width,
      'h': config.height,
      'fps': config.fps,
      'refused': <Object?>[],
    });
  }

  @override
  Future<String> set(CameraControls controls) async {
    lastControls = controls;
    return jsonEncode(<String, Object?>{
      'type': 'settings',
      'refused': <Object?>[],
    });
  }

  @override
  Future<void> start() async {
    startCalls++;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<int> hostTimeNs() async => 1234567890;

  @override
  Future<int?> aimTextureId() async => 42;

  @override
  Stream<EncodedFrame> frames() => const Stream<EncodedFrame>.empty();
}

void main() {
  test(
    'PigeonCameraBackend maps scan, configure, set, and clock cleanly',
    () async {
      final api = _FakePigeonCameraApi();
      final backend = PigeonCameraBackend(api: api);

      final scanRes = await backend.scan();
      expect(scanRes, isA<Ok<CapabilityReport>>(), reason: 'scan returns Ok');
      final report = (scanRes as Ok<CapabilityReport>).value;
      expect(
        report.hasCameraMatrix,
        isTrue,
        reason: 'parses per-frame intrinsics',
      );
      expect(report.hasImu, isTrue, reason: 'parses 100 Hz IMU');
      expect(report.notUsedYetLabels, contains('LiDAR depth'));

      final cfgRes = await backend.configure(
        CameraConfig(
          lens: 'back-wide',
          width: 3840,
          height: 2160,
          fps: 60,
          mbps: 80,
          keyIntervalS: 1,
        ),
      );
      expect(
        cfgRes,
        isA<Ok<Map<String, Object?>>>(),
        reason: 'configure returns Ok',
      );
      expect(api.lastConfig?.fps, 60, reason: 'config forwarded to Pigeon');

      final setRes = await backend.set(
        CameraControls(shutterMode: 'cap', shutterCapS: 0.004, torch: false),
      );
      expect(setRes, isA<Ok<Map<String, Object?>>>(), reason: 'set returns Ok');
      expect(
        api.lastControls?.shutterCapS,
        0.004,
        reason: 'controls forwarded',
      );

      expect((await backend.aimTextureId() as Ok<int?>).value, 42);
      expect((await backend.hostTimeNs() as Ok<int>).value, 1234567890);
      await backend.start();
      await backend.stop();
      expect(api.startCalls, 1);
      expect(api.stopCalls, 1);
    },
  );

  test('PigeonCameraBackend turns PlatformException into Err', () async {
    final backend = PigeonCameraBackend(
      api: _FakePigeonCameraApi(throwOnScan: true),
    );
    final scanRes = await backend.scan();
    expect(
      scanRes,
      isA<Err<CapabilityReport>>(),
      reason: 'exception becomes Err',
    );
    final err = scanRes as Err<CapabilityReport>;
    expect(err.id, 'camera.scan', reason: 'error carries stable dotted id');
    expect(err.message, 'Denied', reason: 'preserves platform error message');
  });
}
