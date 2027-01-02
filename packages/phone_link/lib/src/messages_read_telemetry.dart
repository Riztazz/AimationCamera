import 'camera_controls.dart';
import 'json_collections.dart';
import 'json_fields.dart';
import 'message_types.dart';
import 'messages.dart';
import 'result.dart';

/// Parses a `status` JSON object into [StatusMessage].
Result<ControlMessage> parseStatus(Map<String, Object?> obj) {
  final fps = requireNumber(obj, 'fps');
  if (fps case final Err<Object?> err) return err.retype();
  final mbps = requireNumber(obj, 'mbps');
  if (mbps case final Err<Object?> err) return err.retype();
  final spool = requireNumber(obj, 'spool_s');
  if (spool case final Err<Object?> err) return err.retype();
  final dropped = requireInt32(obj, 'dropped');
  if (dropped case final Err<Object?> err) return err.retype();
  final thermal = requireEnum(
    obj,
    'thermal',
    ThermalState.fromWire,
    "'nominal', 'fair', 'serious', or 'critical'",
  );
  if (thermal case final Err<Object?> err) return err.retype();
  final battery = requireNumber(obj, 'battery');
  if (battery case final Err<Object?> err) return err.retype();
  final charging = requireBool(obj, 'charging');
  if (charging case final Err<Object?> err) return err.retype();
  final freeStorage = requireInt64(obj, 'freeStorage_mb');
  if (freeStorage case final Err<Object?> err) return err.retype();
  final expires = requireNullableInt32(obj, 'expires_days');
  if (expires case final Err<Object?> err) return err.retype();
  return Ok(
    StatusMessage(
      fps: (fps as Ok<double>).value,
      mbps: (mbps as Ok<double>).value,
      spoolS: (spool as Ok<double>).value,
      dropped: (dropped as Ok<int>).value,
      thermal: (thermal as Ok<ThermalState>).value,
      battery: (battery as Ok<double>).value,
      charging: (charging as Ok<bool>).value,
      freeStorageMb: (freeStorage as Ok<int>).value,
      expiresDays: (expires as Ok<int?>).value,
    ),
  );
}

/// Parses a `cue` JSON object into [CueMessage].
Result<ControlMessage> parseCue(Map<String, Object?> obj) {
  final kind = requireEnum(
    obj,
    'kind',
    CueKind.fromWire,
    "'countdown', 'start', or 'stop'",
  );
  if (kind case final Err<Object?> err) return err.retype();
  final count = optionalInt32(obj, 'count');
  if (count case final Err<Object?> err) return err.retype();
  final dur = optionalInt32(obj, 'duration_ms');
  if (dur case final Err<Object?> err) return err.retype();
  return Ok(
    CueMessage(
      kind: (kind as Ok<CueKind>).value,
      count: (count as Ok<int?>).value,
      durationMs: (dur as Ok<int?>).value,
    ),
  );
}

/// Parses a `trigger` JSON object into [TriggerMessage].
Result<ControlMessage> parseTrigger(Map<String, Object?> obj) {
  final action = requireEnum(
    obj,
    'action',
    TriggerAction.fromWire,
    "'toggle', 'start', or 'stop'",
  );
  if (action case final Err<Object?> err) return err.retype();
  final source = requireEnum(
    obj,
    'source',
    TriggerSource.fromWire,
    "'clap' or 'phone'",
  );
  if (source case final Err<Object?> err) return err.retype();
  return Ok(
    TriggerMessage(
      action: (action as Ok<TriggerAction>).value,
      source: (source as Ok<TriggerSource>).value,
    ),
  );
}

/// Parses a `calibrate` JSON object into [CalibrateMessage].
Result<ControlMessage> parseCalibrate(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final active = requireBool(obj, 'active');
  if (active case final Err<Object?> err) return err.retype();
  return Ok(
    CalibrateMessage(
      cmdId: (cmdId as Ok<int>).value,
      active: (active as Ok<bool>).value,
    ),
  );
}

/// Parses a `gyro` JSON object into [GyroMessage].
Result<ControlMessage> parseGyro(Map<String, Object?> obj) {
  final raw = obj['samples'];
  if (raw is! List<Object?>) {
    return badField('samples', 'an array of [t_ns, x, y, z]');
  }
  final samples = <GyroSample>[];
  for (var i = 0; i < raw.length; i++) {
    final rowPath = 'samples[$i]';
    final row = raw[i];
    if (row is! List<Object?> || row.length != 4) {
      return badField(rowPath, 'a 4-element array [t_ns, x, y, z]');
    }
    final t = asInt64(row[0], rowPath);
    if (t case final Err<Object?> err) return err.retype();
    final x = asFiniteDouble(row[1], rowPath);
    if (x case final Err<Object?> err) return err.retype();
    final y = asFiniteDouble(row[2], rowPath);
    if (y case final Err<Object?> err) return err.retype();
    final z = asFiniteDouble(row[3], rowPath);
    if (z case final Err<Object?> err) return err.retype();
    samples.add(
      GyroSample(
        tNs: (t as Ok<int>).value,
        x: (x as Ok<double>).value,
        y: (y as Ok<double>).value,
        z: (z as Ok<double>).value,
      ),
    );
  }
  return Ok(GyroMessage(samples: samples));
}

/// Parses a `log` JSON object into [LogMessage].
Result<ControlMessage> parseLog(Map<String, Object?> obj) {
  final t = requireInt64(obj, 't_ns');
  if (t case final Err<Object?> err) return err.retype();
  final level = requireEnum(
    obj,
    'level',
    LogLevel.fromWire,
    "'debug', 'info', 'warn', or 'error'",
  );
  if (level case final Err<Object?> err) return err.retype();
  final line = requireString(obj, 'line');
  if (line case final Err<Object?> err) return err.retype();
  return Ok(
    LogMessage(
      tNs: (t as Ok<int>).value,
      level: (level as Ok<LogLevel>).value,
      line: (line as Ok<String>).value,
    ),
  );
}

/// Parses an `error` JSON object into [ErrorMessage].
Result<ControlMessage> parseError(Map<String, Object?> obj) {
  final replyTo = requireReplyTo(obj);
  if (replyTo case final Err<Object?> err) return err.retype();
  final id = requireString(obj, 'id');
  if (id case final Err<Object?> err) return err.retype();
  final msg = requireString(obj, 'message');
  if (msg case final Err<Object?> err) return err.retype();
  final fix = requireString(obj, 'fix');
  if (fix case final Err<Object?> err) return err.retype();
  return Ok(
    ErrorMessage(
      replyTo: (replyTo as Ok<int?>).value,
      id: (id as Ok<String>).value,
      message: (msg as Ok<String>).value,
      fix: (fix as Ok<String>).value,
    ),
  );
}
