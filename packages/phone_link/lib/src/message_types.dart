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

/// Phone-to-PC hands-free trigger action in `trigger.action`.
enum TriggerAction {
  toggle('toggle'),
  start('start'),
  stop('stop');

  /// Canonical JSON string value.
  final String wire;
  const TriggerAction(this.wire);

  /// Parses [wire], or returns null when invalid.
  static TriggerAction? fromWire(String value) => switch (value) {
    'toggle' => TriggerAction.toggle,
    'start' => TriggerAction.start,
    'stop' => TriggerAction.stop,
    _ => null,
  };
}

/// Source that emitted a hands-free trigger in `trigger.source`.
enum TriggerSource {
  clap('clap'),
  phone('phone');

  /// Canonical JSON string value.
  final String wire;
  const TriggerSource(this.wire);

  /// Parses [wire], or returns null when invalid.
  static TriggerSource? fromWire(String value) => switch (value) {
    'clap' => TriggerSource.clap,
    'phone' => TriggerSource.phone,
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
