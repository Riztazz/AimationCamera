import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aimation_camera/data/camera_api.g.dart';
import 'package:aimation_camera/data/camera_backend.dart';
import 'package:aimation_camera/data/camera_models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_link/phone_link.dart' show Err, Ok, SettingsMessage;

String _golden(String name) {
  final file = File('shared/phone-link/$name');
  if (!file.existsSync()) {
    fail(
      'shared/phone-link/$name is missing. '
      'Run: git submodule update --init shared',
    );
  }
  return file.readAsStringSync();
}

/// Answers each call with the golden bytes, or throws [scanError] on scan.
final class _GoldenCameraApi extends CameraApi {
  _GoldenCameraApi({
    this.scanError,
    this.frameStream,
    this.omitSettingsReplyTo = false,
  });

  final PlatformException? scanError;
  final Stream<EncodedFrame>? frameStream;
  final bool omitSettingsReplyTo;
  CameraConfig? lastConfig;
  CameraControls? lastControls;
  int startCalls = 0;
  int stopCalls = 0;
  bool? lastAutoLock;
  bool? lastPaused;
  bool? lastGyroEnabled;
  String? lastExcludedPath;

  @override
  Future<String> scan() async {
    final error = scanError;
    if (error != null) throw error;
    return _golden('hello-iphone.json');
  }

  @override
  Future<List<LensInfo>> listLenses() async => <LensInfo>[
    LensInfo(
      id: 'back-wide',
      label: 'Wide 1x',
      position: 'back',
      sensorOrientationDeg: 90,
    ),
  ];

  String _settingsJson() {
    final text = _golden('control-settings.json');
    if (!omitSettingsReplyTo) return text;
    final map = jsonDecode(text) as Map<String, Object?>;
    map.remove('replyTo');
    return jsonEncode(map);
  }

  @override
  Future<String> configure(CameraConfig config) async {
    lastConfig = config;
    return _settingsJson();
  }

  @override
  Future<String> set(CameraControls controls) async {
    lastControls = controls;
    return _settingsJson();
  }

  @override
  Future<void> start() async => startCalls++;

  @override
  Future<void> stop() async => stopCalls++;

  @override
  Future<void> startRecording(bool autoLock) async => lastAutoLock = autoLock;

  @override
  Future<void> stopRecording() async {}

  @override
  Future<void> setStreamingPaused(bool paused) async => lastPaused = paused;

  @override
  Future<void> setCalibrationGyro(bool enabled) async =>
      lastGyroEnabled = enabled;

  @override
  Future<void> excludeFromBackup(String path) async => lastExcludedPath = path;

  @override
  Future<int> hostTimeNs() async => 1234567890;

  @override
  Future<int?> aimTextureId() async => 42;

  @override
  Future<DeviceStatus> deviceStatus() async => DeviceStatus(
    batteryPercent: 73,
    charging: true,
    thermalState: 'fair',
    freeStorageMb: 24680,
  );

  @override
  Future<int?> expiresDays() async => 6;

  @override
  Stream<EncodedFrame> frames() =>
      frameStream ?? const Stream<EncodedFrame>.empty();

  @override
  Stream<CalibrationGyroBatch> calibrationGyro() =>
      const Stream<CalibrationGyroBatch>.empty();

  @override
  Stream<String> logs() => const Stream<String>.empty();
}

void main() {
  test(
    'PigeonCameraBackend maps scan, configure, set, and clock cleanly',
    () async {
      final api = _GoldenCameraApi();
      final backend = PigeonCameraBackend(api: api);

      final scanRes = await backend.scan();
      expect(scanRes, isA<Ok<CapabilityReport>>(), reason: 'scan returns Ok');
      final report = (scanRes as Ok<CapabilityReport>).value;
      expect(report.hasCameraMatrix, isTrue, reason: 'per-frame intrinsics');
      expect(report.hasImu, isTrue, reason: 'parses 100 Hz IMU');
      expect(report.notUsedYetLabels, contains('LiDAR depth'));
      expect(report.expiresDays, 6, reason: 'scan fills expiresDays from API');
      expect(report.rawHello['expires_days'], 6);
      expect((await backend.expiresDays() as Ok<int?>).value, 6);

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
      expect(cfgRes, isA<Ok<SettingsMessage>>(), reason: 'configure Ok');
      expect(api.lastConfig?.fps, 60, reason: 'config forwarded to Pigeon');

      final setRes = await backend.set(
        CameraControls(shutterMode: 'cap', shutterCapS: 0.004, torch: false),
      );
      expect(setRes, isA<Ok<SettingsMessage>>(), reason: 'set returns Ok');
      expect(api.lastControls?.shutterCapS, 0.004, reason: 'controls sent');

      expect((await backend.aimTextureId() as Ok<int?>).value, 42);
      expect((await backend.hostTimeNs() as Ok<int>).value, 1234567890);
      final statusRes = await backend.deviceStatus();
      expect(statusRes, isA<Ok<DeviceStatus>>(), reason: 'deviceStatus Ok');
      final status = (statusRes as Ok<DeviceStatus>).value;
      expect(status.batteryPercent, 73);
      expect(status.charging, isTrue);
      expect(status.thermalState, 'fair');
      expect(status.freeStorageMb, 24680);
      await backend.start();
      await backend.stop();
      expect(api.startCalls, 1);
      expect(api.stopCalls, 1);

      final lensesRes = await backend.listLenses();
      expect(lensesRes, isA<Ok<List<LensInfo>>>());
      expect(
        (lensesRes as Ok<List<LensInfo>>).value.single.sensorOrientationDeg,
        90,
      );
      expect(await backend.startRecording(autoLock: true), isA<Ok<void>>());
      expect(api.lastAutoLock, isTrue);
      expect(await backend.stopRecording(), isA<Ok<void>>());
      expect(await backend.setStreamingPaused(true), isA<Ok<void>>());
      expect(api.lastPaused, isTrue);
      expect(await backend.setCalibrationGyro(true), isA<Ok<void>>());
      expect(api.lastGyroEnabled, isTrue);
      expect(
        await backend.excludeFromBackup('/app/support/takes'),
        isA<Ok<void>>(),
      );
      expect(api.lastExcludedPath, '/app/support/takes');
    },
  );

  test('a frame stream PlatformException becomes an Err data event', () async {
    final controller = StreamController<EncodedFrame>();
    final backend = PigeonCameraBackend(
      api: _GoldenCameraApi(frameStream: controller.stream),
    );
    final eventFuture = backend.frames.first;
    controller.addError(
      PlatformException(
        code: 'camera.encoder.encode',
        message: 'VideoToolbox refused frame 12.',
        details: cameraFrameErrorFix,
      ),
    );
    final event = await eventFuture;
    expect(
      event,
      isA<Err<EncodedFrame>>(),
      reason: 'platform errors stay inside the data layer as Err',
    );
    final err = event as Err<EncodedFrame>;
    expect(err.id, 'camera.encoder.encode');
    expect(err.message, 'VideoToolbox refused frame 12.');
    expect(err.fix, cameraFrameErrorFix);
    await controller.close();
  });

  test('a native camera error keeps its id and its fix', () async {
    final backend = PigeonCameraBackend(
      api: _GoldenCameraApi(
        scanError: PlatformException(
          code: 'camera.encoder.create',
          message: 'VideoToolbox refused the session.',
          details: 'Pick a smaller mode in AImation.',
        ),
      ),
    );
    final err = await backend.scan() as Err<CapabilityReport>;
    expect(err.id, 'camera.encoder.create', reason: 'native id is kept');
    expect(err.message, 'VideoToolbox refused the session.');
    expect(err.fix, 'Pick a smaller mode in AImation.', reason: 'details fix');
  });

  test('a platform error without a camera id takes the call id', () async {
    final backend = PigeonCameraBackend(
      api: _GoldenCameraApi(
        scanError: PlatformException(code: 'channel-error', message: 'Gone'),
      ),
    );
    final err = await backend.scan() as Err<CapabilityReport>;
    expect(err.id, 'camera.scan', reason: 'the call names the error');
    expect(err.message, 'Gone', reason: 'preserves platform error message');
    expect(err.fix, 'Grant camera permission and retry.');
  });

  test(
    'configure and set parse native settings JSON omitting replyTo',
    () async {
      final backend = PigeonCameraBackend(
        api: _GoldenCameraApi(omitSettingsReplyTo: true),
      );
      final cfgRes = await backend.configure(
        CameraConfig(
          lens: 'back-wide',
          width: 1920,
          height: 1080,
          fps: 60,
          mbps: 24,
          keyIntervalS: 1,
        ),
      );
      expect(cfgRes, isA<Ok<SettingsMessage>>());
      expect((cfgRes as Ok<SettingsMessage>).value.replyTo, isNull);

      final setRes = await backend.set(CameraControls(torch: false));
      expect(setRes, isA<Ok<SettingsMessage>>());
      expect((setRes as Ok<SettingsMessage>).value.replyTo, isNull);
    },
  );

  test(
    'configure forwards depth and depthFps through Pigeon CameraConfig',
    () async {
      final api = _GoldenCameraApi();
      final backend = PigeonCameraBackend(api: api);
      final res = await backend.configure(
        CameraConfig(
          lens: 'back-wide',
          width: 1920,
          height: 1080,
          fps: 30,
          mbps: 16,
          keyIntervalS: 1,
          depth: true,
          depthFps: 30,
        ),
      );
      expect(res, isA<Ok<SettingsMessage>>());
      expect(api.lastConfig?.depth, isTrue);
      expect(api.lastConfig?.depthFps, 30);
    },
  );
}
