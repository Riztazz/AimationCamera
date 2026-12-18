import 'json_fields.dart';
import 'message_types.dart';
import 'messages.dart';
import 'result.dart';

/// Parses a `set` JSON object into [SetMessage].
Result<ControlMessage> parseSetMessage(Map<String, Object?> obj) {
  final zoom = optionalNumber(obj, 'zoom');
  if (zoom case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  SetFocus? focus;
  if (obj.containsKey('focus')) {
    final res = _parseSetFocus(obj['focus']);
    if (res case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    focus = (res as Ok<SetFocus>).value;
  }
  SetShutter? shutter;
  if (obj.containsKey('shutter')) {
    final res = _parseSetShutter(obj['shutter']);
    if (res case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    shutter = (res as Ok<SetShutter>).value;
  }
  SetIso? iso;
  if (obj.containsKey('iso')) {
    final res = _parseSetIso(obj['iso']);
    if (res case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    iso = (res as Ok<SetIso>).value;
  }
  WhiteBalanceMode? wb;
  if (obj.containsKey('whiteBalance')) {
    final res = _parseWhiteBalance(obj['whiteBalance']);
    if (res case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    wb = (res as Ok<WhiteBalanceMode>).value;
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

/// Parses a `settings` JSON object into [SettingsMessage].
Result<ControlMessage> parseSettingsMessage(Map<String, Object?> obj) {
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
  if (rawRefused is! List<Object?>) return badField('refused', 'an array');
  final refused = <RefusedSetting>[];
  for (var i = 0; i < rawRefused.length; i++) {
    final res = _parseRefused(rawRefused[i], 'refused[$i]');
    if (res case Err(:final id, :final message, :final fix)) {
      return Err(id: id, message: message, fix: fix);
    }
    refused.add((res as Ok<RefusedSetting>).value);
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

Result<SetFocus> _parseSetFocus(Object? raw) {
  if (raw is! Map<String, Object?>) return badField('focus', 'an object');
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
  if (raw is! Map<String, Object?>) return badField('shutter', 'an object');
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
  if (raw is! Map<String, Object?>) return badField('iso', 'an object');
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

Result<RefusedSetting> _parseRefused(Object? entry, String path) {
  if (entry is! Map<String, Object?>) return badField(path, 'an object');
  final field = requireString(entry, 'field', path);
  if (field case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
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
  if (reason case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return Ok(
    RefusedSetting(
      field: (field as Ok<String>).value,
      asked: asked,
      reason: (reason as Ok<String>).value,
    ),
  );
}
