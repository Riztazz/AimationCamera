import 'dart:convert';

import 'capabilities.dart';
import 'messages_hello.dart';
import 'messages_read.dart';
import 'result.dart';

/// Focus mode used in `set` and `settings`.
enum FocusMode {
  /// Continuous auto focus.
  auto('auto'),

  /// Locked focus at current distance.
  locked('locked'),

  /// Manual lens position.
  position('position');

  /// Canonical JSON string value.
  final String wire;

  const FocusMode(this.wire);

  /// Parses [wire], or returns null when invalid.
  static FocusMode? fromWire(String value) => switch (value) {
    'auto' => FocusMode.auto,
    'locked' => FocusMode.locked,
    'position' => FocusMode.position,
    _ => null,
  };
}

/// Shutter mode used in `set` and `settings`.
enum ShutterMode {
  /// Auto exposure shutter.
  auto('auto'),

  /// Auto exposure with upper shutter cap.
  cap('cap'),

  /// Fixed manual shutter duration.
  fixed('fixed');

  /// Canonical JSON string value.
  final String wire;

  const ShutterMode(this.wire);

  /// Parses [wire], or returns null when invalid.
  static ShutterMode? fromWire(String value) => switch (value) {
    'auto' => ShutterMode.auto,
    'cap' => ShutterMode.cap,
    'fixed' => ShutterMode.fixed,
    _ => null,
  };
}

/// ISO mode used in `set` and `settings`.
enum IsoMode {
  /// Auto ISO.
  auto('auto'),

  /// Fixed manual ISO.
  fixed('fixed');

  /// Canonical JSON string value.
  final String wire;

  const IsoMode(this.wire);

  /// Parses [wire], or returns null when invalid.
  static IsoMode? fromWire(String value) => switch (value) {
    'auto' => IsoMode.auto,
    'fixed' => IsoMode.fixed,
    _ => null,
  };
}

/// White balance mode used in `set` and `settings`.
enum WhiteBalanceMode {
  /// Auto white balance.
  auto('auto'),

  /// Locked white balance.
  locked('locked');

  /// Canonical JSON string value.
  final String wire;

  const WhiteBalanceMode(this.wire);

  /// Parses [wire], or returns null when invalid.
  static WhiteBalanceMode? fromWire(String value) => switch (value) {
    'auto' => WhiteBalanceMode.auto,
    'locked' => WhiteBalanceMode.locked,
    _ => null,
  };
}

/// Thermal state reported in `status.thermal`.
enum ThermalState {
  /// Nominal temperature.
  nominal('nominal'),

  /// Slightly elevated temperature.
  fair('fair'),

  /// High temperature; throttling possible.
  serious('serious'),

  /// Critical temperature.
  critical('critical');

  /// Canonical JSON string value.
  final String wire;

  const ThermalState(this.wire);

  /// Parses [wire], or returns null when invalid.
  static ThermalState? fromWire(String value) => switch (value) {
    'nominal' => ThermalState.nominal,
    'fair' => ThermalState.fair,
    'serious' => ThermalState.serious,
    'critical' => ThermalState.critical,
    _ => null,
  };
}

/// On-screen cue kind sent in `cue.kind`.
enum CueKind {
  /// Countdown before recording.
  countdown('countdown'),

  /// Recording start cue.
  start('start'),

  /// Recording stop cue.
  stop('stop');

  /// Canonical JSON string value.
  final String wire;

  const CueKind(this.wire);

  /// Parses [wire], or returns null when invalid.
  static CueKind? fromWire(String value) => switch (value) {
    'countdown' => CueKind.countdown,
    'start' => CueKind.start,
    'stop' => CueKind.stop,
    _ => null,
  };
}

/// Severity level of a forwarded phone log line in `log.level`.
enum LogLevel {
  /// Diagnostic debug line.
  debug('debug'),

  /// Lifecycle info line.
  info('info'),

  /// Warning line.
  warn('warn'),

  /// Error line.
  error('error');

  /// Canonical JSON string value.
  final String wire;

  const LogLevel(this.wire);

  /// Parses [wire], or returns null when invalid.
  static LogLevel? fromWire(String value) => switch (value) {
    'debug' => LogLevel.debug,
    'info' => LogLevel.info,
    'warn' => LogLevel.warn,
    'error' => LogLevel.error,
    _ => null,
  };
}

/// Validated focus setting for [SetMessage]; each variant carries its required fields.
sealed class SetFocus {
  const SetFocus();

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson();
}

/// Auto focus request.
final class FocusAuto extends SetFocus {
  /// Creates an auto focus request.
  const FocusAuto();

  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Locked focus request.
final class FocusLocked extends SetFocus {
  /// Creates a locked focus request.
  const FocusLocked();

  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'locked'};
}

/// Manual lens position focus request.
final class FocusPosition extends SetFocus {
  /// Target lens position.
  final double position;

  /// Creates a manual position focus request.
  const FocusPosition(this.position);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'position',
    'position': position,
  };
}

/// Validated shutter setting for [SetMessage]; each variant carries its required fields.
sealed class SetShutter {
  const SetShutter();

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson();
}

/// Auto shutter request.
final class ShutterAuto extends SetShutter {
  /// Creates an auto shutter request.
  const ShutterAuto();

  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Capped auto shutter request.
final class ShutterCap extends SetShutter {
  /// Maximum shutter duration in seconds.
  final double capS;

  /// Creates a capped shutter request.
  const ShutterCap(this.capS);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'cap',
    'cap_s': capS,
  };
}

/// Fixed shutter duration request.
final class ShutterFixed extends SetShutter {
  /// Fixed shutter duration in seconds.
  final double fixedS;

  /// Creates a fixed shutter request.
  const ShutterFixed(this.fixedS);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'fixed',
    'fixed_s': fixedS,
  };
}

/// Validated ISO setting for [SetMessage]; each variant carries its required fields.
sealed class SetIso {
  const SetIso();

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson();
}

/// Auto ISO request.
final class IsoAuto extends SetIso {
  /// Creates an auto ISO request.
  const IsoAuto();

  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Fixed integer ISO request.
final class IsoFixed extends SetIso {
  /// Target integer ISO.
  final int iso;

  /// Creates a fixed ISO request.
  const IsoFixed(this.iso);

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'fixed',
    'iso': iso,
  };
}

/// Focus state reported in [SettingsMessage].
final class FocusControl {
  /// Applied focus mode.
  final FocusMode mode;

  /// Current lens position, when reported.
  final double? position;

  /// Creates a focus state.
  const FocusControl({required this.mode, this.position});

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (position != null) 'position': position,
  };
}

/// Shutter state reported in [SettingsMessage].
final class ShutterControl {
  /// Applied shutter mode.
  final ShutterMode mode;

  /// Active shutter cap in seconds.
  final double? capS;

  /// Active fixed shutter in seconds.
  final double? fixedS;

  /// Current measured shutter in seconds.
  final double? nowS;

  /// Creates a shutter state.
  const ShutterControl({required this.mode, this.capS, this.fixedS, this.nowS});

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (capS != null) 'cap_s': capS,
    if (fixedS != null) 'fixed_s': fixedS,
    if (nowS != null) 'now_s': nowS,
  };
}

/// ISO state reported in [SettingsMessage].
final class IsoControl {
  /// Applied ISO mode.
  final IsoMode mode;

  /// Fixed integer ISO value.
  final int? iso;

  /// Current measured integer ISO value.
  final int? now;

  /// Creates an ISO state.
  const IsoControl({required this.mode, this.iso, this.now});

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (iso != null) 'iso': iso,
    if (now != null) 'now': now,
  };
}

/// One refused field entry reported in [SettingsMessage].
final class RefusedSetting {
  /// Setting field name.
  final String field;

  /// Scalar value that was requested (`int`, `double`, `String`, or `bool`).
  final Object asked;

  /// Human-readable refusal reason.
  final String reason;

  /// Creates a refused setting entry.
  const RefusedSetting({
    required this.field,
    required this.asked,
    required this.reason,
  });

  /// Encodes to JSON map in canonical key order.
  Map<String, Object?> toJson() => <String, Object?>{
    'field': field,
    'asked': asked,
    'reason': reason,
  };
}

/// One gyroscope calibration sample `[t_ns, x, y, z]` in rad/s.
final class GyroSample {
  /// Phone monotonic timestamp in nanoseconds.
  final int tNs;

  /// X angular velocity in rad/s.
  final double x;

  /// Y angular velocity in rad/s.
  final double y;

  /// Z angular velocity in rad/s.
  final double z;

  /// Creates a gyro sample.
  const GyroSample({
    required this.tNs,
    required this.x,
    required this.y,
    required this.z,
  });
}

/// Sealed root of all 18 control-socket JSON messages.
sealed class ControlMessage {
  const ControlMessage();

  /// Encodes this message as a canonical key-ordered JSON map.
  Map<String, Object?> toJson();

  /// Encodes this message as exact compact JSON text with no trailing newline.
  String toJsonString() => jsonEncode(toJson());

  /// Parses one control-socket JSON message.
  static Result<ControlMessage> parse(String text) =>
      parseControlMessageText(text);
}

/// Phone capability report sent first on `/control`.
final class HelloMessage extends ControlMessage {
  /// App version string.
  final String app;

  /// Link protocol version.
  final int protocol;

  /// 7-char short SHA of pinned AimationShared commit.
  final String shared;

  /// Stable UUID per phone install.
  final String phoneId;

  /// Device identity fields.
  final DeviceInfo device;

  /// Clock source quality.
  final ClockKind clock;

  /// Days until free Apple ID signature expires, or null.
  final int? expiresDays;

  /// Physical lenses on the phone.
  final List<Lens> lenses;

  /// Supported video encoders.
  final List<EncoderCapability> encoders;

  /// Capabilities reported by the phone that AImation does not use yet.
  final NotUsedYet? notUsedYet;

  /// IMU capabilities.
  final ImuCapability imu;

  /// Status groups reported by the phone.
  final List<String> status;

  /// Creates a `hello` message.
  const HelloMessage({
    required this.app,
    required this.protocol,
    required this.shared,
    required this.phoneId,
    required this.device,
    required this.clock,
    required this.expiresDays,
    required this.lenses,
    required this.encoders,
    this.notUsedYet,
    required this.imu,
    required this.status,
  });

  /// Returns a copy with overridden [protocol] and/or [shared] pin.
  HelloMessage copyWith({int? protocol, String? shared}) => HelloMessage(
    app: app,
    protocol: protocol ?? this.protocol,
    shared: shared ?? this.shared,
    phoneId: phoneId,
    device: device,
    clock: clock,
    expiresDays: expiresDays,
    lenses: lenses,
    encoders: encoders,
    notUsedYet: notUsedYet,
    imu: imu,
    status: status,
  );

  @override
  Map<String, Object?> toJson() => helloToJsonMap(this);
}

/// PC handshake reply to [HelloMessage].
final class WelcomeMessage extends ControlMessage {
  /// Link protocol version.
  final int protocol;

  /// 7-char short SHA of AImation's pinned AimationShared commit.
  final String shared;

  /// Last media `seq` acknowledged by the PC for this phone (`0` for none).
  final int ackSeq;

  /// Active take name, or null.
  final String? take;

  /// Creates a `welcome` message.
  const WelcomeMessage({
    required this.protocol,
    required this.shared,
    required this.ackSeq,
    required this.take,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'welcome',
    'protocol': protocol,
    'shared': shared,
    'ackSeq': ackSeq,
    'take': take,
  };
}

/// PC command selecting lens, resolution, frame rate, bitrate, and key interval.
final class ConfigureMessage extends ControlMessage {
  /// Target lens id.
  final String lens;

  /// Width in pixels.
  final int widthPx;

  /// Height in pixels.
  final int heightPx;

  /// Target frame rate.
  final int fps;

  /// Target bitrate in Mbps.
  final int mbps;

  /// Key-frame interval in seconds.
  final int keyIntervalS;

  /// Creates a `configure` message.
  const ConfigureMessage({
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'configure',
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
  };
}

/// PC command updating live camera controls.
final class SetMessage extends ControlMessage {
  /// Optional zoom factor.
  final double? zoom;

  /// Optional focus setting.
  final SetFocus? focus;

  /// Optional shutter setting.
  final SetShutter? shutter;

  /// Optional ISO setting.
  final SetIso? iso;

  /// Optional white balance mode.
  final WhiteBalanceMode? whiteBalance;

  /// Optional torch toggle.
  final bool? torch;

  /// Creates a `set` message.
  const SetMessage({
    this.zoom,
    this.focus,
    this.shutter,
    this.iso,
    this.whiteBalance,
    this.torch,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'set',
    if (zoom != null) 'zoom': zoom,
    if (focus != null) 'focus': focus!.toJson(),
    if (shutter != null) 'shutter': shutter!.toJson(),
    if (iso != null) 'iso': iso!.toJson(),
    if (whiteBalance != null)
      'whiteBalance': <String, Object?>{'mode': whiteBalance!.wire},
    if (torch != null) 'torch': torch,
  };
}

/// Phone report of applied settings and any refused fields.
final class SettingsMessage extends ControlMessage {
  /// Active lens id.
  final String lens;

  /// Active width in pixels.
  final int widthPx;

  /// Active height in pixels.
  final int heightPx;

  /// Active frame rate.
  final int fps;

  /// Active bitrate in Mbps.
  final int mbps;

  /// Active key-frame interval in seconds.
  final int keyIntervalS;

  /// Active zoom factor.
  final double zoom;

  /// Active focus state.
  final FocusControl focus;

  /// Active shutter state.
  final ShutterControl shutter;

  /// Active ISO state.
  final IsoControl iso;

  /// Active white balance mode.
  final WhiteBalanceMode whiteBalance;

  /// Stabilization status string (`off`, etc.).
  final String stabilization;

  /// Torch state.
  final bool torch;

  /// Any refused fields.
  final List<RefusedSetting> refused;

  /// Creates a `settings` message.
  const SettingsMessage({
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
    required this.zoom,
    required this.focus,
    required this.shutter,
    required this.iso,
    required this.whiteBalance,
    required this.stabilization,
    required this.torch,
    required this.refused,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'settings',
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
    'zoom': zoom,
    'focus': focus.toJson(),
    'shutter': shutter.toJson(),
    'iso': iso.toJson(),
    'whiteBalance': <String, Object?>{'mode': whiteBalance.wire},
    'stabilization': stabilization,
    'torch': torch,
    'refused': refused.map((r) => r.toJson()).toList(),
  };
}

/// PC command to start recording [take].
final class RecordMessage extends ControlMessage {
  /// Take name.
  final String take;

  /// Creates a `record` message.
  const RecordMessage({required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'record',
    'take': take,
  };
}

/// PC command to stop recording [take].
final class StopMessage extends ControlMessage {
  /// Take name.
  final String take;

  /// Creates a `stop` message.
  const StopMessage({required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stop',
    'take': take,
  };
}

/// Phone confirmation that recording stopped at [lastSeq].
final class StoppedMessage extends ControlMessage {
  /// Take name.
  final String take;

  /// Sequence number of the `endOfTake` media message.
  final int lastSeq;

  /// Creates a `stopped` message.
  const StoppedMessage({required this.take, required this.lastSeq});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stopped',
    'take': take,
    'lastSeq': lastSeq,
  };
}

/// PC confirmation that [take] is saved to disk.
final class SavedMessage extends ControlMessage {
  /// Take name.
  final String take;

  /// Creates a `saved` message.
  const SavedMessage({required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'saved',
    'take': take,
  };
}

/// PC clock sync probe carrying [t0Ns].
final class SyncMessage extends ControlMessage {
  /// PC monotonic send timestamp in nanoseconds.
  final int t0Ns;

  /// Creates a `sync` message.
  const SyncMessage({required this.t0Ns});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'sync',
    't0_ns': t0Ns,
  };
}

/// Phone clock sync reply echoing [t0Ns] with [t1Ns] and [t2Ns].
final class SyncedMessage extends ControlMessage {
  /// Echoed PC send timestamp in nanoseconds.
  final int t0Ns;

  /// Phone receive timestamp in nanoseconds.
  final int t1Ns;

  /// Phone send timestamp in nanoseconds.
  final int t2Ns;

  /// Creates a `synced` message.
  const SyncedMessage({
    required this.t0Ns,
    required this.t1Ns,
    required this.t2Ns,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'synced',
    't0_ns': t0Ns,
    't1_ns': t1Ns,
    't2_ns': t2Ns,
  };
}

/// PC acknowledgement of media [seq].
final class AckMessage extends ControlMessage {
  /// Highest contiguous media sequence number written.
  final int seq;

  /// Creates an `ack` message.
  const AckMessage({required this.seq});

  @override
  Map<String, Object?> toJson() => <String, Object?>{'type': 'ack', 'seq': seq};
}

/// Periodic phone telemetry message.
final class StatusMessage extends ControlMessage {
  /// Measured frame rate.
  final double fps;

  /// Measured bitrate in Mbps.
  final double mbps;

  /// Buffered spool duration in seconds.
  final double spoolS;

  /// Count of dropped frames.
  final int dropped;

  /// Thermal state.
  final ThermalState thermal;

  /// Battery level in `[0.0, 1.0]`.
  final double battery;

  /// Whether the phone is charging.
  final bool charging;

  /// Free storage in megabytes.
  final int freeStorageMb;

  /// Days until free Apple ID signature expires, or null.
  final int? expiresDays;

  /// Creates a `status` message.
  const StatusMessage({
    required this.fps,
    required this.mbps,
    required this.spoolS,
    required this.dropped,
    required this.thermal,
    required this.battery,
    required this.charging,
    required this.freeStorageMb,
    required this.expiresDays,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'status',
    'fps': fps,
    'mbps': mbps,
    'spool_s': spoolS,
    'dropped': dropped,
    'thermal': thermal.wire,
    'battery': battery,
    'charging': charging,
    'freeStorage_mb': freeStorageMb,
    'expires_days': expiresDays,
  };
}

/// PC on-screen cue message.
final class CueMessage extends ControlMessage {
  /// Cue kind.
  final CueKind kind;

  /// Optional countdown count.
  final int? count;

  /// Optional cue duration in milliseconds.
  final int? durationMs;

  /// Creates a `cue` message.
  const CueMessage({required this.kind, this.count, this.durationMs});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'cue',
    'kind': kind.wire,
    if (count != null) 'count': count,
    if (durationMs != null) 'duration_ms': durationMs,
  };
}

/// PC calibration toggle command.
final class CalibrateMessage extends ControlMessage {
  /// Whether calibration mode is active.
  final bool active;

  /// Creates a `calibrate` message.
  const CalibrateMessage({required this.active});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'calibrate',
    'active': active,
  };
}

/// Phone gyroscope calibration batch.
final class GyroMessage extends ControlMessage {
  /// Batch of gyroscope samples.
  final List<GyroSample> samples;

  /// Creates a `gyro` message.
  const GyroMessage({required this.samples});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'gyro',
    'samples': samples.map((s) => <num>[s.tNs, s.x, s.y, s.z]).toList(),
  };
}

/// Forwarded phone log line.
final class LogMessage extends ControlMessage {
  /// Phone monotonic timestamp in nanoseconds.
  final int tNs;

  /// Log severity level.
  final LogLevel level;

  /// Log message text.
  final String line;

  /// Creates a `log` message.
  const LogMessage({
    required this.tNs,
    required this.level,
    required this.line,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'log',
    't_ns': tNs,
    'level': level.wire,
    'line': line,
  };
}

/// Structured error message on `/control`.
final class ErrorMessage extends ControlMessage {
  /// Dotted error id.
  final String id;

  /// Error message.
  final String message;

  /// Plain fix advice.
  final String fix;

  /// Creates an `error` message.
  const ErrorMessage({
    required this.id,
    required this.message,
    required this.fix,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'error',
    'id': id,
    'message': message,
    'fix': fix,
  };
}
