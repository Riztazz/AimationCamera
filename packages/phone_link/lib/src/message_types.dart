/// Focus mode used in `set` and `settings`.
enum FocusMode {
  auto('auto'),
  locked('locked'),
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
  auto('auto'),
  cap('cap'),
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
  auto('auto'),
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
  auto('auto'),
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
  nominal('nominal'),
  fair('fair'),
  serious('serious'),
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
  countdown('countdown'),
  start('start'),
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
  debug('debug'),
  info('info'),
  warn('warn'),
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

/// Validated focus setting for `set`; each variant carries its required fields.
sealed class SetFocus {
  const SetFocus();
  Map<String, Object?> toJson();
}

/// Auto focus request.
final class FocusAuto extends SetFocus {
  const FocusAuto();
  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Locked focus request.
final class FocusLocked extends SetFocus {
  const FocusLocked();
  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'locked'};
}

/// Manual lens position focus request.
final class FocusPosition extends SetFocus {
  final double position;
  const FocusPosition(this.position);
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'position',
    'position': position,
  };
}

/// Validated shutter setting for `set`; each variant carries its required fields.
sealed class SetShutter {
  const SetShutter();
  Map<String, Object?> toJson();
}

/// Auto shutter request.
final class ShutterAuto extends SetShutter {
  const ShutterAuto();
  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Capped auto shutter request.
final class ShutterCap extends SetShutter {
  final double capS;
  const ShutterCap(this.capS);
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'cap',
    'cap_s': capS,
  };
}

/// Fixed shutter duration request.
final class ShutterFixed extends SetShutter {
  final double fixedS;
  const ShutterFixed(this.fixedS);
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'fixed',
    'fixed_s': fixedS,
  };
}

/// Validated ISO setting for `set`; each variant carries its required fields.
sealed class SetIso {
  const SetIso();
  Map<String, Object?> toJson();
}

/// Auto ISO request.
final class IsoAuto extends SetIso {
  const IsoAuto();
  @override
  Map<String, Object?> toJson() => <String, Object?>{'mode': 'auto'};
}

/// Fixed integer ISO request.
final class IsoFixed extends SetIso {
  final int iso;
  const IsoFixed(this.iso);
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': 'fixed',
    'iso': iso,
  };
}

/// Focus state reported in `settings`.
final class FocusControl {
  final FocusMode mode;
  final double? position;
  const FocusControl({required this.mode, this.position});
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (position != null) 'position': position,
  };
}

/// Shutter state reported in `settings`.
final class ShutterControl {
  final ShutterMode mode;
  final double? capS;
  final double? fixedS;
  final double? nowS;
  const ShutterControl({required this.mode, this.capS, this.fixedS, this.nowS});
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (capS != null) 'cap_s': capS,
    if (fixedS != null) 'fixed_s': fixedS,
    if (nowS != null) 'now_s': nowS,
  };
}

/// ISO state reported in `settings`.
final class IsoControl {
  final IsoMode mode;
  final int? iso;
  final int? now;
  const IsoControl({required this.mode, this.iso, this.now});
  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode.wire,
    if (iso != null) 'iso': iso,
    if (now != null) 'now': now,
  };
}

/// One refused field entry reported in `settings`.
final class RefusedSetting {
  final String field;
  final Object asked;
  final String reason;
  const RefusedSetting({
    required this.field,
    required this.asked,
    required this.reason,
  });
  Map<String, Object?> toJson() => <String, Object?>{
    'field': field,
    'asked': asked,
    'reason': reason,
  };
}

/// One gyroscope calibration sample `[t_ns, x, y, z]` in rad/s.
final class GyroSample {
  final int tNs;
  final double x;
  final double y;
  final double z;
  const GyroSample({
    required this.tNs,
    required this.x,
    required this.y,
    required this.z,
  });
}
