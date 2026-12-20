import 'dart:async';

import 'package:phone_link/phone_link.dart' as pl;
import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';
import 'camera_models.dart';

/// Polls native [DeviceStatus] on a fixed interval, feeds [pl.TakeLink]'s
/// `StatusMeter` to send `status` messages, and emits [LinkStatus] for the UI.
final class LinkStatusPoller {
  /// Creates a poller backed by [readDeviceStatus] at [interval].
  LinkStatusPoller({this._readDeviceStatus, this.interval = pl.statusEvery});

  /// Interval between status samples.
  final Duration interval;
  final Future<Result<DeviceStatus>> Function()? _readDeviceStatus;

  DeviceStatus _last = DeviceStatus(
    batteryPercent: null,
    charging: false,
    thermalState: 'nominal',
    freeStorageMb: 0,
  );
  int? _freeStorageMb;
  Timer? _timer;
  bool _polling = false;
  bool _warnedReadError = false;
  int _videoFrames = 0;
  int? _fpsWindowStartNs;

  /// Last known free storage in bytes, or null until a device read succeeds.
  int? get freeStorageBytes =>
      _freeStorageMb == null ? null : _freeStorageMb! * 1024 * 1024;

  /// Reads [DeviceStatus] once before connect so initial spool checks use real
  /// storage figures, logging any read failure via [onWarn].
  Future<void> prime({void Function(String line)? onWarn}) async {
    final read = _readDeviceStatus;
    if (read == null) return;
    switch (await read()) {
      case Ok(:final value):
        _last = value;
        _freeStorageMb = value.freeStorageMb;
      case Err(:final id, :final message):
        onWarn?.call('status: device read failed ($id): $message');
    }
  }

  /// Counts one outgoing video frame for the status `fps` sample.
  void onVideoFrame() {
    _videoFrames++;
  }

  /// Starts periodic polling for [link] and emits [LinkStatus] via [onStatus].
  void start({
    required pl.TakeLink link,
    required pl.Clock clock,
    required int? expiresDays,
    required void Function(LinkStatus status) onStatus,
    required void Function(String line) onWarn,
  }) {
    stop();
    _videoFrames = 0;
    _fpsWindowStartNs = clock.nowNs();
    _warnedReadError = false;
    _timer = Timer.periodic(interval, (_) {
      unawaited(
        _sample(
          link: link,
          clock: clock,
          expiresDays: expiresDays,
          onStatus: onStatus,
          onWarn: onWarn,
        ),
      );
    });
    unawaited(
      _sample(
        link: link,
        clock: clock,
        expiresDays: expiresDays,
        onStatus: onStatus,
        onWarn: onWarn,
      ),
    );
  }

  /// Stops periodic polling.
  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _sample({
    required pl.TakeLink link,
    required pl.Clock clock,
    required int? expiresDays,
    required void Function(LinkStatus status) onStatus,
    required void Function(String line) onWarn,
  }) async {
    if (_polling || _timer == null || link.client.isClosed) return;
    _polling = true;
    try {
      final read = _readDeviceStatus;
      if (read != null) {
        switch (await read()) {
          case Ok(:final value):
            _last = value;
            _freeStorageMb = value.freeStorageMb;
            _warnedReadError = false;
          case Err(:final id, :final message):
            if (!_warnedReadError) {
              _warnedReadError = true;
              onWarn('status: device read failed ($id): $message');
            }
        }
      }
      if (_timer == null || link.client.isClosed) return;
      final fps = _sampleFps(clock);
      final thermal =
          pl.ThermalState.fromWire(_last.thermalState) ??
          pl.ThermalState.nominal;
      final battery = _last.batteryPercent == null
          ? 0.0
          : _last.batteryPercent!.clamp(0, 100) / 100.0;
      final msg = link.client.buildStatus(
        pl.StatusInputs(
          fps: fps,
          thermal: thermal,
          battery: battery,
          charging: _last.charging,
          freeStorageMb: _last.freeStorageMb,
          expiresDays: expiresDays,
        ),
      );
      if (!link.client.isClosed &&
          !link.client.isReconnecting &&
          link.client.isWelcomed) {
        link.client.sendControl(msg);
      }
      onStatus(
        LinkStatus(
          batteryPercent: _last.batteryPercent,
          charging: _last.charging,
          thermalState: thermal.wire,
          freeStorageMb: _last.freeStorageMb,
          spoolSeconds: msg.spoolS,
          isReconnecting: link.client.isReconnecting,
        ),
      );
    } finally {
      _polling = false;
    }
  }

  double _sampleFps(pl.Clock clock) {
    final nowNs = clock.nowNs();
    final startNs = _fpsWindowStartNs;
    final frames = _videoFrames;
    _fpsWindowStartNs = nowNs;
    _videoFrames = 0;
    if (startNs == null || frames <= 0) return 0.0;
    final elapsedNs = nowNs - startNs;
    if (elapsedNs <= 0) return 0.0;
    return (frames * 1000000000.0) / elapsedNs;
  }
}
