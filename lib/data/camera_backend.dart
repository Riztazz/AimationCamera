import 'dart:async';

import 'package:flutter/services.dart';
import 'package:phone_link/phone_link.dart'
    show Err, Ok, Result, SettingsMessage;

import 'camera_api.g.dart';
import 'camera_models.dart';
import 'camera_native_json.dart';

export 'camera_backend_fake.dart';

/// Shared recovery advice for frame-stream and encoder failures, matching
/// `ios/Runner/Camera/Encoder.swift`.
const cameraFrameErrorFix =
    'Choose another mode or lens in AImation Record, '
    'or tap Disconnect then Reconnect.';

/// Platform-independent camera capture boundary.
abstract interface class CameraBackend {
  /// Scans lenses, encoders, and sensors on this device.
  Future<Result<CapabilityReport>> scan();

  /// Lists discovered camera lenses with physical sensor mounting orientation.
  Future<Result<List<LensInfo>>> listLenses();

  /// Applies lens, resolution, frame rate, and encoder settings.
  Future<Result<SettingsMessage>> configure(CameraConfig config);

  /// Applies live exposure, focus, white balance, zoom, or torch overrides.
  Future<Result<SettingsMessage>> set(CameraControls controls);

  /// Starts capture and encoded frame streaming.
  Future<Result<void>> start();

  /// Stops capture and encoded frame streaming.
  Future<Result<void>> stop();

  /// Marks recording start and optionally engages AE/AF/AWB [autoLock].
  Future<Result<void>> startRecording({required bool autoLock});

  /// Marks recording stop and releases any recording-scoped autoLock.
  Future<Result<void>> stopRecording();

  /// Pauses or resumes live camera encoding for exclusive offline upload mode.
  Future<Result<void>> setStreamingPaused(bool paused);

  /// Enables or disables 100 Hz gyroscope calibration sampling.
  Future<Result<void>> setCalibrationGyro(bool enabled);

  /// Excludes [path] from platform cloud backup (e.g. iOS iCloud).
  Future<Result<void>> excludeFromBackup(String path);

  /// Stream of encoded H.264 frames with per-frame metadata, or errors.
  Stream<Result<EncodedFrame>> get frames;

  /// Stream of batched 100 Hz calibration gyroscope samples.
  Stream<CalibrationGyroBatch> get calibrationGyro;

  /// Stream of native camera lifecycle log lines (`warn:...` or `info:...`).
  Stream<String> get logs;

  /// Starts foreground-only on-device double-clap listening.
  Future<Result<void>> startClapListener();

  /// Stops double-clap listening and releases the microphone.
  Future<Result<void>> stopClapListener();

  /// Stream of double-clap triggers and metered audio levels.
  Stream<ClapDetectorEvent> get clapEvents;

  /// Makes the encoder's next frame a key frame, so a take starts at once.
  Future<Result<void>> requestKeyFrame();

  /// Flutter texture ID for the aim preview, or null on the fake backend.
  Future<Result<int?>> aimTextureId();

  /// Native steady clock in nanoseconds.
  Future<Result<int>> hostTimeNs();

  /// Reads live battery, charging, thermal state, and free storage.
  Future<Result<DeviceStatus>> deviceStatus();

  /// Days until the provisioning profile expires, or null when absent.
  Future<Result<int?>> expiresDays();
}

/// Pigeon-backed camera backend used on iOS.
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
    if (raw case final Err<String> err) return err.retype();
    final report = helloFromNative((raw as Ok<String>).value);
    if (report case final Err<CapabilityReport> err) return err;
    final days = switch (await expiresDays()) {
      Ok(:final value) => value,
      Err() => null,
    };
    return Ok<CapabilityReport>(
      (report as Ok<CapabilityReport>).value.withExpiresDays(days),
    );
  }

  @override
  Future<Result<List<LensInfo>>> listLenses() => _guard(
    id: 'camera.lenses',
    fix: 'Grant camera permission and retry.',
    call: _api.listLenses,
  );

  @override
  Future<Result<SettingsMessage>> configure(CameraConfig config) async =>
      _settings(
        'camera.configure',
        await _guard(
          id: 'camera.configure',
          fix: 'Pick a supported lens and resolution in AImation.',
          call: () => _api.configure(config),
        ),
      );

  @override
  Future<Result<SettingsMessage>> set(CameraControls controls) async =>
      _settings(
        'camera.set',
        await _guard(
          id: 'camera.set',
          fix: 'Check camera control ranges on this lens.',
          call: () => _api.set(controls),
        ),
      );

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
  Future<Result<void>> startRecording({required bool autoLock}) => _guard(
    id: 'camera.record.start',
    fix: 'Check camera state and retry recording.',
    call: () => _api.startRecording(autoLock),
  );

  @override
  Future<Result<void>> stopRecording() => _guard(
    id: 'camera.record.stop',
    fix: 'Check camera state and retry.',
    call: _api.stopRecording,
  );

  @override
  Future<Result<void>> setStreamingPaused(bool paused) => _guard(
    id: 'camera.pause',
    fix: 'Restart the capture session.',
    call: () => _api.setStreamingPaused(paused),
  );

  @override
  Future<Result<void>> setCalibrationGyro(bool enabled) => _guard(
    id: 'camera.gyro',
    fix: 'Check motion sensor permissions on the phone.',
    call: () => _api.setCalibrationGyro(enabled),
  );

  @override
  Future<Result<void>> excludeFromBackup(String path) => _guard(
    id: 'camera.storage.backup',
    fix: 'Check local app storage permissions.',
    call: () => _api.excludeFromBackup(path),
  );

  @override
  Stream<Result<EncodedFrame>> get frames => _api.frames().transform(
    StreamTransformer<EncodedFrame, Result<EncodedFrame>>.fromHandlers(
      handleData: (frame, sink) => sink.add(Ok<EncodedFrame>(frame)),
      handleError: (error, _, sink) => sink.add(
        cameraErr<EncodedFrame>(
          error,
          id: 'camera.frames',
          fix: cameraFrameErrorFix,
        ),
      ),
    ),
  );

  @override
  Stream<CalibrationGyroBatch> get calibrationGyro =>
      _api.calibrationGyro().handleError((Object _) {});

  @override
  Stream<String> get logs => _api.logs().handleError((Object _) {});

  @override
  Future<Result<void>> startClapListener() => _guard(
    id: 'camera.mic.start',
    fix: 'Allow microphone access in device Settings and retry.',
    call: _api.startClapListener,
  );

  @override
  Future<Result<void>> stopClapListener() => _guard(
    id: 'camera.mic.stop',
    fix: 'Retry stopping hands-free double-clap.',
    call: _api.stopClapListener,
  );

  @override
  Stream<ClapDetectorEvent> get clapEvents =>
      _api.clapEvents().handleError((Object _) {});

  @override
  Future<Result<void>> requestKeyFrame() => _guard(
    id: 'camera.keyframe',
    fix: 'Check the Pigeon camera channel registration.',
    call: _api.requestKeyFrame,
  );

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

  @override
  Future<Result<DeviceStatus>> deviceStatus() => _guard(
    id: 'camera.status',
    fix: 'Check the Pigeon camera channel registration.',
    call: _api.deviceStatus,
  );

  @override
  Future<Result<int?>> expiresDays() => _guard(
    id: 'camera.expiry',
    fix: 'Check the Pigeon camera channel registration.',
    call: _api.expiresDays,
  );

  Result<SettingsMessage> _settings(String callId, Result<String> raw) =>
      switch (raw) {
        Ok(:final value) => settingsFromNative(value, callId),
        final Err<String> err => err.retype(),
      };

  /// Runs [call] and turns an error it raises into an [Err] by [cameraErr].
  Future<Result<T>> _guard<T>({
    required String id,
    required String fix,
    required Future<T> Function() call,
  }) async {
    try {
      return Ok<T>(await call());
    } on Exception catch (e) {
      return cameraErr<T>(e, id: id, fix: fix);
    }
  }
}

/// Turns an error native camera code raised, on a call or on the frame
/// stream, into an [Err]. A platform error whose code is a `camera.` id keeps
/// that id, and its details, when text, are the fix; any other error takes
/// [id] and [fix].
Err<T> cameraErr<T>(Object error, {required String id, required String fix}) =>
    switch (error) {
      PlatformException(:final code, :final message, :final details)
          when code.startsWith('camera.') =>
        Err<T>(
          id: code,
          message: message ?? code,
          fix: details is String ? details : fix,
        ),
      PlatformException(:final code, :final message) => Err<T>(
        id: id,
        message: message ?? code,
        fix: fix,
      ),
      _ => Err<T>(id: id, message: error.toString(), fix: fix),
    };
