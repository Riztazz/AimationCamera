import 'dart:convert';

import 'json_fields.dart';
import 'messages.dart';
import 'messages_hello.dart';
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
    'set' => _parseSet(decoded),
    'settings' => _parseSettings(decoded),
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

Result<ControlMessage> _parseSet(Map<String, Object?> obj) {
  final zoom = optionalNumber(obj, 'zoom');
  if (zoom case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  SetFocus? focus;
  if (obj.containsKey('focus')) {
    final fRes = _parseSetFocus(obj['focus']);
    if (fRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    focus = (fRes as Ok<SetFocus>).value;
  }
  SetShutter? shutter;
  if (obj.containsKey('shutter')) {
    final sRes = _parseSetShutter(obj['shutter']);
    if (sRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    shutter = (sRes as Ok<SetShutter>).value;
  }
  SetIso? iso;
  if (obj.containsKey('iso')) {
    final iRes = _parseSetIso(obj['iso']);
    if (iRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    iso = (iRes as Ok<SetIso>).value;
  }
  WhiteBalanceMode? wb;
  if (obj.containsKey('whiteBalance')) {
    final wRes = _parseWhiteBalance(obj['whiteBalance']);
    if (wRes case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    wb = (wRes as Ok<WhiteBalanceMode>).value;
  }
  final torch = optionalBool(obj, 'torch');
  if (torch case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    SetMessage(
      zoom: (zoom as Ok<double?>).value,
      focus: focus,
      shutter: shutter,
      iso: iso,
      whiteBalance: wb,
      torch: (torch as Ok<bool?>).value,
    ),
  );
}

Result<SetFocus> _parseSetFocus(Object? raw) {
  if (raw is! Map<String, Object?>) {
    return badField('focus', 'an object');
  }
  final mode = requireEnum(
    raw,
    'mode',
    FocusMode.fromWire,
    "'auto', 'locked', or 'position'",
    'focus',
  );
  if (mode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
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

Result<SetShutter> _parseSetShutter(Object? raw) {
  if (raw is! Map<String, Object?>) {
    return badField('shutter', 'an object');
  }
  final mode = requireEnum(
    raw,
    'mode',
    ShutterMode.fromWire,
    "'auto', 'cap', or 'fixed'",
    'shutter',
  );
  if (mode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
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

Result<SetIso> _parseSetIso(Object? raw) {
  if (raw is! Map<String, Object?>) {
    return badField('iso', 'an object');
  }
  final mode = requireEnum(
    raw,
    'mode',
    IsoMode.fromWire,
    "'auto' or 'fixed'",
    'iso',
  );
  if (mode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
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

Result<WhiteBalanceMode> _parseWhiteBalance(Object? raw) {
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

Result<ControlMessage> _parseSettings(Map<String, Object?> obj) {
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
  final zoom = requireNumber(obj, 'zoom');
  if (zoom case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final fObjRes = requireObject(obj, 'focus');
  if (fObjRes case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final fObj = (fObjRes as Ok<Map<String, Object?>>).value;
  final fMode = requireEnum(
    fObj,
    'mode',
    FocusMode.fromWire,
    "'auto', 'locked', or 'position'",
    'focus',
  );
  if (fMode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final fPos = optionalNumber(fObj, 'position', 'focus');
  if (fPos case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final sObjRes = requireObject(obj, 'shutter');
  if (sObjRes case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final sObj = (sObjRes as Ok<Map<String, Object?>>).value;
  final sMode = requireEnum(
    sObj,
    'mode',
    ShutterMode.fromWire,
    "'auto', 'cap', or 'fixed'",
    'shutter',
  );
  if (sMode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final sCap = optionalNumber(sObj, 'cap_s', 'shutter');
  if (sCap case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final sFixed = optionalNumber(sObj, 'fixed_s', 'shutter');
  if (sFixed case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final sNow = optionalNumber(sObj, 'now_s', 'shutter');
  if (sNow case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final iObjRes = requireObject(obj, 'iso');
  if (iObjRes case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final iObj = (iObjRes as Ok<Map<String, Object?>>).value;
  final iMode = requireEnum(
    iObj,
    'mode',
    IsoMode.fromWire,
    "'auto' or 'fixed'",
    'iso',
  );
  if (iMode case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final iVal = optionalInt32(iObj, 'iso', 'iso');
  if (iVal case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final iNow = optionalInt32(iObj, 'now', 'iso');
  if (iNow case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final wb = _parseWhiteBalance(obj['whiteBalance']);
  if (wb case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final stab = requireString(obj, 'stabilization');
  if (stab case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final torch = requireBool(obj, 'torch');
  if (torch case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }

  final rawRefused = obj['refused'];
  if (rawRefused is! List<Object?>) {
    return badField('refused', 'an array');
  }
  final refused = <RefusedSetting>[];
  for (var i = 0; i < rawRefused.length; i++) {
    final rPath = 'refused[$i]';
    final entry = rawRefused[i];
    if (entry is! Map<String, Object?>) {
      return badField(rPath, 'an object');
    }
    final field = requireString(entry, 'field', rPath);
    if (field case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    final askedPath = joinPath(rPath, 'asked');
    final asked = entry['asked'];
    if (asked == null ||
        (asked is! int &&
            asked is! double &&
            asked is! String &&
            asked is! bool)) {
      return badField(
        askedPath,
        'an integer, finite number, string, or boolean',
      );
    }
    if (asked is double &&
        (!asked.isFinite ||
            asked == asked.truncateToDouble() &&
                asked.abs() >= 9223372036854775808.0)) {
      return badField(askedPath, 'a signed 64-bit integer or finite number');
    }
    final reason = requireString(entry, 'reason', rPath);
    if (reason case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    refused.add(
      RefusedSetting(
        field: (field as Ok<String>).value,
        asked: asked,
        reason: (reason as Ok<String>).value,
      ),
    );
  }

  return Ok(
    SettingsMessage(
      lens: (lens as Ok<String>).value,
      widthPx: (w as Ok<int>).value,
      heightPx: (h as Ok<int>).value,
      fps: (fps as Ok<int>).value,
      mbps: (mbps as Ok<int>).value,
      keyIntervalS: (keyInt as Ok<int>).value,
      zoom: (zoom as Ok<double>).value,
      focus: FocusControl(
        mode: (fMode as Ok<FocusMode>).value,
        position: (fPos as Ok<double?>).value,
      ),
      shutter: ShutterControl(
        mode: (sMode as Ok<ShutterMode>).value,
        capS: (sCap as Ok<double?>).value,
        fixedS: (sFixed as Ok<double?>).value,
        nowS: (sNow as Ok<double?>).value,
      ),
      iso: IsoControl(
        mode: (iMode as Ok<IsoMode>).value,
        iso: (iVal as Ok<int?>).value,
        now: (iNow as Ok<int?>).value,
      ),
      whiteBalance: (wb as Ok<WhiteBalanceMode>).value,
      stabilization: (stab as Ok<String>).value,
      torch: (torch as Ok<bool>).value,
      refused: refused,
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
