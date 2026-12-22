import 'dart:async';
import 'dart:typed_data';

import '../annexb.dart';
import '../camera_controls.dart';
import '../clock.dart';
import '../frame_header.dart';
import '../link.dart';
import '../link_config.dart';
import '../message_types.dart';
import '../messages.dart';
import '../result.dart';
import '../status_meter.dart';
import '../take_recorder.dart';
import '../take_store.dart';
import 'sim_depth.dart';
import 'sim_frames.dart';
import 'sim_settings.dart';

/// Period between 100 Hz calibration gyro batches (10 samples every 100 ms).
const Duration _gyroBatchInterval = Duration(milliseconds: 100);
const int _gyroSamplesPerBatch = 10;
const int _gyroStepNs = 10 * 1000 * 1000; // 10 ms = 100 Hz

/// Seeds a complete offline take named [takeId] into [store] from [units] for upload testing.
Result<void> seedOfflineTake({
  required TakeStore store,
  required String takeId,
  required HelloMessage hello,
  required SimSettingsState settings,
  required SimVideo video,
  required int fps,
  required int startTimeNs,
  required List<AnnexBAccessUnit> units,
  SimImuConfig imu = const SimImuConfig(),
  bool enableDepth = false,
}) {
  final started = store.startTake(
    takeId,
    hello: hello,
    settings: settings.snapshot(),
    lens: settings.activeLens.id,
    facing: settings.facing,
    sensorOrientationDeg: settings.sensorOrientationDeg,
    widthPx: video.widthPx,
    heightPx: video.heightPx,
    fps: fps,
    isLive: false,
  );
  if (started case final Err<void> err) return err;

  var seq = 0;
  var frameIndex = 0;
  var depthFrameIndex = 0;
  var nextDepthNs = startTimeNs;
  final recordDepthStepNs = 1000000000 ~/ simRecordDepthFps;
  for (final unit in units) {
    final captureNs = startTimeNs + (frameIndex * 1000000000 / fps).round();
    final ps = unit.parameterSetsBytes;
    if (unit.isKeyFrame && ps != null) {
      final psHeader = simVideoHeader(
        protocol: hello.protocol,
        kind: FrameKind.parameterSets,
        flags: simFrameFlags | FrameFlag.recorded,
        seq: ++seq,
        frameIndex: frameIndex,
        captureTimeNs: captureNs,
        video: video,
        payloadBytes: ps.length,
        gravity: imu.gravity,
        rotationRateRadPerS: imu.rotationRate,
      );
      if (store.record(psHeader, ps) case final Err<bool> err) {
        return err.retype();
      }
    }
    final kind = unit.isKeyFrame ? FrameKind.key : FrameKind.delta;
    final header = simVideoHeader(
      protocol: hello.protocol,
      kind: kind,
      flags: simFrameFlags | FrameFlag.recorded,
      seq: ++seq,
      frameIndex: frameIndex,
      captureTimeNs: captureNs,
      video: video,
      payloadBytes: unit.bytes.length,
      gravity: imu.gravity,
      rotationRateRadPerS: imu.rotationRate,
    );
    if (store.record(header, unit.bytes) case final Err<bool> err) {
      return err.retype();
    }
    if (enableDepth && captureNs >= nextDepthNs) {
      final depthPayload = generateSyntheticDepthPayload(
        depthFrameIndex: depthFrameIndex++,
      );
      final depthHeader = simDepthHeader(
        protocol: hello.protocol,
        flags:
            FrameFlag.recorded | FrameFlag.intrinsicsValid | FrameFlag.imuValid,
        seq: ++seq,
        nearestRgbFrameIndex: frameIndex,
        captureTimeNs: captureNs,
        payloadBytes: depthPayload.length,
        gravity: imu.gravity,
        rotationRateRadPerS: imu.rotationRate,
      );
      if (store.record(depthHeader, depthPayload) case final Err<bool> err) {
        return err.retype();
      }
      nextDepthNs = captureNs + recordDepthStepNs;
    }
    frameIndex++;
  }
  final endHeader = FrameHeader(
    version: hello.protocol,
    kind: FrameKind.endOfTake,
    flags: FrameFlag.recorded,
    seq: ++seq,
    frameIndex: frameIndex,
    captureTimeNs: startTimeNs + (frameIndex * 1000000000 / fps).round(),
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
  if (store.record(endHeader, Uint8List(0)) case final Err<bool> err) {
    return err.retype();
  }
  store.ack(seq, take: takeId);
  return store.finishTake(takeId, complete: true);
}

/// Protocol v2 simulator session: streams a clip at a fixed rate with IMU vectors,
/// answers all stateful commands through `CommandFifo`, emits 100 Hz `gyro` during
/// `calibrate`, supports `autoLock`, persistent [TakeStore], `takesList`, and `stream=1` uploads.
final class SimSession {
  final PhoneLinkClient _client;
  final HelloMessage _hello;
  final SimVideo _video;
  final int _fps;
  final Clock _clock;
  final int _t0Ns;
  final Duration? _dropAfter;
  final Duration? _dropFor;
  final SimImuConfig _imu;
  final int _freeStorageMb;
  final bool _enableDepth;
  final SimSettingsState _settings;
  final TakeRecorder _takes = TakeRecorder(startsAtKeyFrame: false);
  int _frameIndex = 0;
  int _depthFrameIndex = 0;
  int? _nextDepthEmitNs;
  bool _uploading = false;
  Completer<void>? _pacing;
  Timer? _pacingTimer;
  Timer? _dropTimer;
  Timer? _gyroTimer;

  /// Creates a Protocol v2 simulator session using [clock] and [settings].
  SimSession({
    required this._client,
    required this._hello,
    required this._video,
    required this._fps,
    required this._clock,
    SimSettingsState? settings,
    this._dropAfter,
    this._dropFor,
    this._imu = const SimImuConfig(),
    this._freeStorageMb = 50000,
    bool enableDepth = false,
  }) : _t0Ns = _clock.nowNs(),
       _enableDepth = enableDepth,
       _settings =
           settings ??
           SimSettingsState.fromHello(
             _hello,
             initialFps: _fps,
             clipWidthPx: _video.widthPx,
             clipHeightPx: _video.heightPx,
             clipFps: _fps,
             initialDepth: enableDepth,
           );

  /// Updates whether live camera emission is paused for exclusive `stream=1` upload.
  void setUploading(bool uploading) {
    _uploading = uploading;
  }

  /// Handles one stateful Protocol v2 PC command through the client's serial FIFO.
  ControlMessage? handleCommand(ControlMessage command) => switch (command) {
    final ConfigureMessage cfg => _handleConfigure(cfg),
    final SetMessage set => _settings.applySet(set),
    final RecordMessage rec => _handleRecord(rec),
    final StopMessage stop => _handleStop(stop),
    final CalibrateMessage cal => _handleCalibrate(cal),
    _ => null,
  };

  /// Cleanly stops any active recording locally on `< 512 MB` storage low.
  void handleLowStorageStop(String take) {
    if (_takes.take != take) return;
    _takes.stopLocal(
      sendMedia: _client.sendMediaFrame,
      sendControl: _client.sendControl,
    );
    _settings.setAutoLock(false);
    _client.takeStore?.finishTake(take, complete: true);
    _client.sendTakesList();
  }

  /// Sends [units] once, or repeatedly with [loop], then closes the link.
  Future<void> run(List<AnnexBAccessUnit> units, {required bool loop}) async {
    final sub = _client.incoming.listen(_onStatelessMessage);
    unawaited(_client.done.then((_) => _endWait()));
    _client.startStatus(_statusInputs);
    if (_dropAfter != null && _dropFor != null) {
      _dropTimer = Timer(_dropAfter, () {
        if (!_client.isClosed) {
          unawaited(_client.dropFor(_dropFor));
        }
      });
    }
    final pacer = Stopwatch()..start();
    final periodUs = 1000000 / _fps;
    var streaming = true;
    while (streaming) {
      for (final unit in units) {
        if (!_uploading) {
          if (!_sendUnit(unit)) {
            streaming = false;
            break;
          }
        }
        final waitUs = _uploading
            ? periodUs.round()
            : ((_frameIndex * periodUs).round() - pacer.elapsedMicroseconds);
        await _waitOrClosed(Duration(microseconds: waitUs > 0 ? waitUs : 0));
        if (_client.isClosed) {
          streaming = false;
          break;
        }
      }
      streaming = streaming && loop;
    }
    _stopGyro();
    _dropTimer?.cancel();
    _dropTimer = null;
    if (!_client.isClosed && _client.isReconnecting) {
      await _client.connectionStates.firstWhere(
        (state) => state != LinkConnectionState.reconnecting,
      );
    }
    await sub.cancel();
    await _client.close();
  }

  int get _captureTimeNs => _t0Ns + (_frameIndex * 1000000000 / _fps).round();

  bool _sendUnit(AnnexBAccessUnit unit) {
    final flags = _settings.frameFlags();
    final parameterSets = unit.parameterSetsBytes;
    if (unit.isKeyFrame && parameterSets != null) {
      if (!_send(FrameKind.parameterSets, flags, parameterSets)) {
        return false;
      }
    }
    final kind = unit.isKeyFrame ? FrameKind.key : FrameKind.delta;
    if (!_send(kind, flags, unit.bytes)) {
      return false;
    }
    final rgbIndex = _frameIndex;
    final rgbCaptureNs = _captureTimeNs;
    _frameIndex++;
    if (_enableDepth || _settings.depthEnabled) {
      if (!_maybeSendDepth(rgbIndex, rgbCaptureNs)) {
        return false;
      }
    }
    return true;
  }

  bool _maybeSendDepth(int nearestRgbFrameIndex, int captureNs) {
    final isRecording = _takes.take != null;
    final targetFps = isRecording
        ? (_settings.depthFps > 0 ? _settings.depthFps : simRecordDepthFps)
        : simIdleDepthFps;
    final periodNs = 1000000000 ~/ targetFps;
    final nextNs = _nextDepthEmitNs;
    if (nextNs != null && captureNs < nextNs) {
      return true;
    }
    _nextDepthEmitNs = captureNs + periodNs;
    final payload = generateSyntheticDepthPayload(
      depthFrameIndex: _depthFrameIndex++,
    );
    final header = simDepthHeader(
      protocol: _hello.protocol,
      flags: FrameFlag.intrinsicsValid | FrameFlag.imuValid,
      seq: 0,
      nearestRgbFrameIndex: nearestRgbFrameIndex,
      captureTimeNs: captureNs,
      payloadBytes: payload.length,
      gravity: _imu.gravity,
      rotationRateRadPerS: _imu.rotationRate,
    );
    return _client.sendMediaFrame(_takes.stamp(header), payload) is Ok;
  }

  bool _send(FrameKind kind, int flags, Uint8List payload) {
    final header = simVideoHeader(
      protocol: _hello.protocol,
      kind: kind,
      flags: flags,
      seq: 0,
      frameIndex: _frameIndex,
      captureTimeNs: _captureTimeNs,
      video: _video,
      payloadBytes: payload.length,
      gravity: _imu.gravity,
      rotationRateRadPerS: _imu.rotationRate,
    );
    return _client.sendMediaFrame(_takes.stamp(header), payload) is Ok;
  }

  void _onStatelessMessage(ControlMessage message) {
    if (message is WelcomeMessage) {
      _takes.onMessage(
        message,
        sendMedia: _client.sendMediaFrame,
        sendControl: _client.sendControl,
      );
    }
  }

  ControlMessage _handleConfigure(ConfigureMessage cfg) {
    if (_takes.take != null) {
      return ErrorMessage(
        replyTo: cfg.cmdId,
        id: 'camera.configure.recording',
        message: 'Cannot change camera mode while recording ${_takes.take}.',
        fix: 'Stop the current take before changing resolution, lens, or fps.',
      );
    }
    return _settings.applyConfigure(cfg);
  }

  ControlMessage _handleRecord(RecordMessage rec) {
    if (_takes.take != null && _takes.take != rec.take) {
      return CmdAckMessage(
        replyTo: rec.cmdId,
        ok: false,
        id: 'camera.record.busy',
        message: 'A recording is already active on the phone.',
        fix: 'Stop the current recording before starting a new one.',
      );
    }
    final started = _client.takeStore?.startTake(
      rec.take,
      hello: _hello,
      settings: _settings.snapshot(),
      lens: _settings.activeLens.id,
      facing: _settings.facing,
      sensorOrientationDeg: _settings.sensorOrientationDeg,
      widthPx: _video.widthPx,
      heightPx: _video.heightPx,
      fps: _fps,
      isLive: true,
    );
    if (started case final Err<void> err) {
      return CmdAckMessage(
        replyTo: rec.cmdId,
        ok: false,
        id: err.id,
        message: err.message,
        fix: err.fix,
      );
    }
    _settings.setAutoLock(rec.autoLock);
    _takes.onMessage(
      rec,
      sendMedia: _client.sendMediaFrame,
      sendControl: _client.sendControl,
    );
    return CmdAckMessage(replyTo: rec.cmdId, ok: true);
  }

  ControlMessage? _handleStop(StopMessage stop) {
    if (_takes.take != stop.take) {
      return CmdAckMessage(
        replyTo: stop.cmdId,
        ok: false,
        id: 'camera.stop.idle',
        message: 'No active recording named ${stop.take}.',
        fix: 'Start a recording before stopping it.',
      );
    }
    _takes.onMessage(
      stop,
      sendMedia: _client.sendMediaFrame,
      sendControl: _client.sendControl,
    );
    _settings.setAutoLock(false);
    _client.takeStore?.finishTake(stop.take, complete: true);
    // TakeRecorder already sent StoppedMessage(replyTo: stop.cmdId, ...).
    return null;
  }

  ControlMessage _handleCalibrate(CalibrateMessage cal) {
    if (cal.active) {
      _startGyro();
    } else {
      _stopGyro();
    }
    return CmdAckMessage(replyTo: cal.cmdId, ok: true);
  }

  void _startGyro() {
    _stopGyro();
    _emitGyroBatch();
    _gyroTimer = Timer.periodic(_gyroBatchInterval, (_) => _emitGyroBatch());
  }

  void _emitGyroBatch() {
    if (_client.isClosed || !_client.isWelcomed) return;
    final baseNs = _clock.nowNs();
    final (rx, ry, rz) = _imu.rotationRate;
    final samples = List<GyroSample>.generate(
      _gyroSamplesPerBatch,
      (i) => GyroSample(tNs: baseNs + i * _gyroStepNs, x: rx, y: ry, z: rz),
      growable: false,
    );
    _client.sendControl(GyroMessage(samples: samples));
  }

  void _stopGyro() {
    _gyroTimer?.cancel();
    _gyroTimer = null;
  }

  StatusInputs _statusInputs() => StatusInputs(
    fps: _uploading ? 0.0 : _fps.toDouble(),
    thermal: ThermalState.nominal,
    battery: 1.0,
    charging: true,
    freeStorageMb: _freeStorageMb,
    expiresDays: _hello.expiresDays,
  );

  Future<void> _waitOrClosed(Duration wait) {
    final waited = Completer<void>();
    _pacing = waited;
    _pacingTimer = Timer(wait, _endWait);
    return waited.future;
  }

  void _endWait() {
    _pacingTimer?.cancel();
    _pacingTimer = null;
    final waited = _pacing;
    if (waited != null && !waited.isCompleted) {
      waited.complete();
    }
  }
}
