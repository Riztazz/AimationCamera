import 'camera_controls.dart';
import 'json_collections.dart';
import 'json_fields.dart';
import 'message_types.dart';
import 'result.dart';

/// Parses `set.focus` into a [SetFocus] variant.
Result<SetFocus> parseSetFocus(Object? raw) {
  if (raw is! Map<String, Object?>) return badField('focus', 'an object');
  final mode = requireEnum(
    raw,
    'mode',
    FocusMode.fromWire,
    "'auto', 'locked', or 'position'",
    'focus',
  );
  if (mode case final Err<Object?> err) return err.retype();
  return switch ((mode as Ok<FocusMode>).value) {
    FocusMode.auto => const Ok(FocusAuto()),
    FocusMode.locked => const Ok(FocusLocked()),
    FocusMode.position => switch (requireNumber(raw, 'position', 'focus')) {
      Ok(:final value) => Ok(FocusPosition(value)),
      Err(:final id, :final message, :final fix) => Err(
        id: id,
        message: message,
        fix: fix,
      ),
    },
  };
}

/// Parses `set.shutter` into a [SetShutter] variant.
Result<SetShutter> parseSetShutter(Object? raw) {
  if (raw is! Map<String, Object?>) return badField('shutter', 'an object');
  final mode = requireEnum(
    raw,
    'mode',
    ShutterMode.fromWire,
    "'auto', 'cap', or 'fixed'",
    'shutter',
  );
  if (mode case final Err<Object?> err) return err.retype();
  return switch ((mode as Ok<ShutterMode>).value) {
    ShutterMode.auto => const Ok(ShutterAuto()),
    ShutterMode.cap => switch (requireNumber(raw, 'cap_s', 'shutter')) {
      Ok(:final value) => Ok(ShutterCap(value)),
      Err(:final id, :final message, :final fix) => Err(
        id: id,
        message: message,
        fix: fix,
      ),
    },
    ShutterMode.fixed => switch (requireNumber(raw, 'fixed_s', 'shutter')) {
      Ok(:final value) => Ok(ShutterFixed(value)),
      Err(:final id, :final message, :final fix) => Err(
        id: id,
        message: message,
        fix: fix,
      ),
    },
  };
}

/// Parses `set.iso` into a [SetIso] variant.
Result<SetIso> parseSetIso(Object? raw) {
  if (raw is! Map<String, Object?>) return badField('iso', 'an object');
  final mode = requireEnum(
    raw,
    'mode',
    IsoMode.fromWire,
    "'auto' or 'fixed'",
    'iso',
  );
  if (mode case final Err<Object?> err) return err.retype();
  return switch ((mode as Ok<IsoMode>).value) {
    IsoMode.auto => const Ok(IsoAuto()),
    IsoMode.fixed => switch (requireInt32(raw, 'iso', 'iso')) {
      Ok(:final value) => Ok(IsoFixed(value)),
      Err(:final id, :final message, :final fix) => Err(
        id: id,
        message: message,
        fix: fix,
      ),
    },
  };
}

/// Parses a `whiteBalance` object into its [WhiteBalanceMode].
Result<WhiteBalanceMode> parseWhiteBalance(Object? raw) {
  if (raw is! Map<String, Object?>) {
    return badField('whiteBalance', 'an object');
  }
  return requireEnum(
    raw,
    'mode',
    WhiteBalanceMode.fromWire,
    "'auto' or 'locked'",
    'whiteBalance',
  );
}

/// Parses one `settings.refused` entry at [path] into a [RefusedSetting].
Result<RefusedSetting> parseRefused(Object? entry, String path) {
  if (entry is! Map<String, Object?>) return badField(path, 'an object');
  final field = requireString(entry, 'field', path);
  if (field case final Err<Object?> err) return err.retype();
  final askedPath = joinPath(path, 'asked');
  final asked = entry['asked'];
  if (asked == null ||
      (asked is! int &&
          asked is! double &&
          asked is! String &&
          asked is! bool)) {
    return badField(askedPath, 'an integer, finite number, string, or boolean');
  }
  if (asked is double &&
      (!asked.isFinite ||
          asked == asked.truncateToDouble() &&
              asked.abs() >= 9223372036854775808.0)) {
    return badField(askedPath, 'a signed 64-bit integer or finite number');
  }
  final reason = requireString(entry, 'reason', path);
  if (reason case final Err<Object?> err) return err.retype();
  return Ok(
    RefusedSetting(
      field: (field as Ok<String>).value,
      asked: asked,
      reason: (reason as Ok<String>).value,
    ),
  );
}
