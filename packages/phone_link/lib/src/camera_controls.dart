import 'message_types.dart';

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
