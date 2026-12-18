import 'dart:convert';

import 'json_fields.dart';
import 'message_types.dart';
import 'messages.dart';
import 'messages_hello.dart';
import 'messages_read_controls.dart';
import 'result.dart';

/// Parses raw JSON [text] into a [ControlMessage].
Result<ControlMessage> parseControlMessageText(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return const Err(
      id: 'phone.message.json',
      message: 'Control message is not valid JSON.',
      fix: 'Check the JSON framing on the control WebSocket.',
    );
  }
  if (decoded is! Map<String, Object?>) {
    return const Err(
      id: 'phone.message.json',
      message: 'Control message is not a JSON object.',
      fix: 'Check the JSON framing on the control WebSocket.',
    );
  }
  final type = decoded['type'];
  if (type is! String) {
    return const Err(
      id: 'phone.message.type',
      message: "Control message is missing a string 'type' field.",
      fix: 'Include a valid type field as listed in AimationShared/phone-link/README.md.',
    );
  }
  return switch (type) {
    'hello' => parseHelloMessage(decoded),
    'welcome' => _parseWelcome(decoded),
    'configure' => _parseConfigure(decoded),
    'set' => parseSetMessage(decoded),
    'settings' => parseSettingsMessage(decoded),
    'record' => _parseTakeOnly(decoded, (t) => RecordMessage(take: t)),
    'stop' => _parseTakeOnly(decoded, (t) => StopMessage(take: t)),
    'stopped' => _parseStopped(decoded),
    'saved' => _parseTakeOnly(decoded, (t) => SavedMessage(take: t)),
    'sync' => _parseSync(decoded),
    'synced' => _parseSynced(decoded),
    'ack' => _parseAck(decoded),
    'status' => _parseStatus(decoded),
    'cue' => _parseCue(decoded),
    'calibrate' => _parseCalibrate(decoded),
    'gyro' => _parseGyro(decoded),
    'log' => _parseLog(decoded),
    'error' => _parseError(decoded),
    _ => Err(
      id: 'phone.message.type',
      message: "Unknown control message type '$type'.",
      fix: 'Update AImation or the phone app so both speak the same protocol.',
    ),
  };
}

Result<ControlMessage> _parseWelcome(Map<String, Object?> obj) {
  final protocol = requireInt32(obj, 'protocol');
  if (protocol case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final shared = requireString(obj, 'shared');
  if (shared case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final ackSeq = requireNonNegativeInt(obj, 'ackSeq');
  if (ackSeq case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final take = requireNullableString(obj, 'take');
  if (take case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    WelcomeMessage(
      protocol: (protocol as Ok<int>).value,
      shared: (shared as Ok<String>).value,
      ackSeq: (ackSeq as Ok<int>).value,
      take: (take as Ok<String?>).value,
    ),
  );
}

Result<ControlMessage> _parseConfigure(Map<String, Object?> obj) {
  final lens = requireString(obj, 'lens');
  if (lens case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final w = requireInt32(obj, 'w');
  if (w case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final h = requireInt32(obj, 'h');
  if (h case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final fps = requireInt32(obj, 'fps');
  if (fps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final mbps = requireInt32(obj, 'mbps');
  if (mbps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final keyInt = requireInt32(obj, 'keyInterval_s');
  if (keyInt case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    ConfigureMessage(
      lens: (lens as Ok<String>).value,
      widthPx: (w as Ok<int>).value,
      heightPx: (h as Ok<int>).value,
      fps: (fps as Ok<int>).value,
      mbps: (mbps as Ok<int>).value,
      keyIntervalS: (keyInt as Ok<int>).value,
    ),
  );
}

Result<ControlMessage> _parseTakeOnly(
  Map<String, Object?> obj,
  ControlMessage Function(String) make,
) {
  final take = requireString(obj, 'take');
  if (take case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(make((take as Ok<String>).value));
}

Result<ControlMessage> _parseStopped(Map<String, Object?> obj) {
  final take = requireString(obj, 'take');
  if (take case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final lastSeq = requireNonNegativeInt(obj, 'lastSeq');
  if (lastSeq case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    StoppedMessage(
      take: (take as Ok<String>).value,
      lastSeq: (lastSeq as Ok<int>).value,
    ),
  );
}

Result<ControlMessage> _parseSync(Map<String, Object?> obj) {
  final t0 = requireInt64(obj, 't0_ns');
  if (t0 case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(SyncMessage(t0Ns: (t0 as Ok<int>).value));
}

Result<ControlMessage> _parseSynced(Map<String, Object?> obj) {
  final t0 = requireInt64(obj, 't0_ns');
  if (t0 case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final t1 = requireInt64(obj, 't1_ns');
  if (t1 case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final t2 = requireInt64(obj, 't2_ns');
  if (t2 case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    SyncedMessage(
      t0Ns: (t0 as Ok<int>).value,
      t1Ns: (t1 as Ok<int>).value,
      t2Ns: (t2 as Ok<int>).value,
    ),
  );
}

Result<ControlMessage> _parseAck(Map<String, Object?> obj) {
  final seq = requireNonNegativeInt(obj, 'seq');
  if (seq case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(AckMessage(seq: (seq as Ok<int>).value));
}

Result<ControlMessage> _parseStatus(Map<String, Object?> obj) {
  final fps = requireNumber(obj, 'fps');
  if (fps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final mbps = requireNumber(obj, 'mbps');
  if (mbps case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final spool = requireNumber(obj, 'spool_s');
  if (spool case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final dropped = requireInt32(obj, 'dropped');
  if (dropped case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final thermal = requireEnum(
    obj,
    'thermal',
    ThermalState.fromWire,
    "'nominal', 'fair', 'serious', or 'critical'",
  );
  if (thermal case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final battery = requireNumber(obj, 'battery');
  if (battery case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final charging = requireBool(obj, 'charging');
  if (charging case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final freeStorage = requireInt64(obj, 'freeStorage_mb');
  if (freeStorage case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final expires = requireNullableInt32(obj, 'expires_days');
  if (expires case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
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

Result<ControlMessage> _parseCue(Map<String, Object?> obj) {
  final kind = requireEnum(
    obj,
    'kind',
    CueKind.fromWire,
    "'countdown', 'start', or 'stop'",
  );
  if (kind case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final count = optionalInt32(obj, 'count');
  if (count case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final dur = optionalInt32(obj, 'duration_ms');
  if (dur case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    CueMessage(
      kind: (kind as Ok<CueKind>).value,
      count: (count as Ok<int?>).value,
      durationMs: (dur as Ok<int?>).value,
    ),
  );
}

Result<ControlMessage> _parseCalibrate(Map<String, Object?> obj) {
  final active = requireBool(obj, 'active');
  if (active case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(CalibrateMessage(active: (active as Ok<bool>).value));
}

Result<ControlMessage> _parseGyro(Map<String, Object?> obj) {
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
    if (t case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final x = asFiniteDouble(row[1], rowPath);
    if (x case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final y = asFiniteDouble(row[2], rowPath);
    if (y case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final z = asFiniteDouble(row[3], rowPath);
    if (z case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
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

Result<ControlMessage> _parseLog(Map<String, Object?> obj) {
  final t = requireInt64(obj, 't_ns');
  if (t case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final level = requireEnum(
    obj,
    'level',
    LogLevel.fromWire,
    "'debug', 'info', 'warn', or 'error'",
  );
  if (level case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final line = requireString(obj, 'line');
  if (line case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    LogMessage(
      tNs: (t as Ok<int>).value,
      level: (level as Ok<LogLevel>).value,
      line: (line as Ok<String>).value,
    ),
  );
}

Result<ControlMessage> _parseError(Map<String, Object?> obj) {
  final id = requireString(obj, 'id');
  if (id case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final msg = requireString(obj, 'message');
  if (msg case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final fix = requireString(obj, 'fix');
  if (fix case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    ErrorMessage(
      id: (id as Ok<String>).value,
      message: (msg as Ok<String>).value,
      fix: (fix as Ok<String>).value,
    ),
  );
}
