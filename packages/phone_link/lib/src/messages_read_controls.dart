import 'camera_controls.dart';
import 'controls_read.dart';
import 'json_collections.dart';
import 'json_fields.dart';
import 'message_types.dart';
import 'messages.dart';
import 'result.dart';

/// Parses a `configure` JSON object into [ConfigureMessage].
Result<ControlMessage> parseConfigure(Map<String, Object?> obj) {
  final lens = requireString(obj, 'lens');
  if (lens case final Err<Object?> err) return err.retype();
  final w = requireInt32(obj, 'w');
  if (w case final Err<Object?> err) return err.retype();
  final h = requireInt32(obj, 'h');
  if (h case final Err<Object?> err) return err.retype();
  final fps = requireInt32(obj, 'fps');
  if (fps case final Err<Object?> err) return err.retype();
  final mbps = requireInt32(obj, 'mbps');
  if (mbps case final Err<Object?> err) return err.retype();
  final keyInt = requireInt32(obj, 'keyInterval_s');
  if (keyInt case final Err<Object?> err) return err.retype();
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

/// Parses a `set` JSON object into [SetMessage].
Result<ControlMessage> parseSetMessage(Map<String, Object?> obj) {
  final zoom = optionalNumber(obj, 'zoom');
  if (zoom case final Err<Object?> err) return err.retype();
  SetFocus? focus;
  if (obj.containsKey('focus')) {
    final res = parseSetFocus(obj['focus']);
    if (res case final Err<Object?> err) return err.retype();
    focus = (res as Ok<SetFocus>).value;
  }
  SetShutter? shutter;
  if (obj.containsKey('shutter')) {
    final res = parseSetShutter(obj['shutter']);
    if (res case final Err<Object?> err) return err.retype();
    shutter = (res as Ok<SetShutter>).value;
  }
  SetIso? iso;
  if (obj.containsKey('iso')) {
    final res = parseSetIso(obj['iso']);
    if (res case final Err<Object?> err) return err.retype();
    iso = (res as Ok<SetIso>).value;
  }
  WhiteBalanceMode? wb;
  if (obj.containsKey('whiteBalance')) {
    final res = parseWhiteBalance(obj['whiteBalance']);
    if (res case final Err<Object?> err) return err.retype();
    wb = (res as Ok<WhiteBalanceMode>).value;
  }
  final torch = optionalBool(obj, 'torch');
  if (torch case final Err<Object?> err) return err.retype();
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
  if (lens case final Err<Object?> err) return err.retype();
  final w = requireInt32(obj, 'w');
  if (w case final Err<Object?> err) return err.retype();
  final h = requireInt32(obj, 'h');
  if (h case final Err<Object?> err) return err.retype();
  final fps = requireInt32(obj, 'fps');
  if (fps case final Err<Object?> err) return err.retype();
  final mbps = requireInt32(obj, 'mbps');
  if (mbps case final Err<Object?> err) return err.retype();
  final keyInt = requireInt32(obj, 'keyInterval_s');
  if (keyInt case final Err<Object?> err) return err.retype();
  final zoom = requireNumber(obj, 'zoom');
  if (zoom case final Err<Object?> err) return err.retype();

  final fObjRes = requireObject(obj, 'focus');
  if (fObjRes case final Err<Object?> err) return err.retype();
  final fObj = (fObjRes as Ok<Map<String, Object?>>).value;
  final fMode = requireEnum(
    fObj,
    'mode',
    FocusMode.fromWire,
    "'auto', 'locked', or 'position'",
    'focus',
  );
  if (fMode case final Err<Object?> err) return err.retype();
  final fPos = optionalNumber(fObj, 'position', 'focus');
  if (fPos case final Err<Object?> err) return err.retype();

  final sObjRes = requireObject(obj, 'shutter');
  if (sObjRes case final Err<Object?> err) return err.retype();
  final sObj = (sObjRes as Ok<Map<String, Object?>>).value;
  final sMode = requireEnum(
    sObj,
    'mode',
    ShutterMode.fromWire,
    "'auto', 'cap', or 'fixed'",
    'shutter',
  );
  if (sMode case final Err<Object?> err) return err.retype();
  final sCap = optionalNumber(sObj, 'cap_s', 'shutter');
  if (sCap case final Err<Object?> err) return err.retype();
  final sFixed = optionalNumber(sObj, 'fixed_s', 'shutter');
  if (sFixed case final Err<Object?> err) return err.retype();
  final sNow = optionalNumber(sObj, 'now_s', 'shutter');
  if (sNow case final Err<Object?> err) return err.retype();

  final iObjRes = requireObject(obj, 'iso');
  if (iObjRes case final Err<Object?> err) return err.retype();
  final iObj = (iObjRes as Ok<Map<String, Object?>>).value;
  final iMode = requireEnum(
    iObj,
    'mode',
    IsoMode.fromWire,
    "'auto' or 'fixed'",
    'iso',
  );
  if (iMode case final Err<Object?> err) return err.retype();
  final iVal = optionalInt32(iObj, 'iso', 'iso');
  if (iVal case final Err<Object?> err) return err.retype();
  final iNow = optionalInt32(iObj, 'now', 'iso');
  if (iNow case final Err<Object?> err) return err.retype();

  final wb = parseWhiteBalance(obj['whiteBalance']);
  if (wb case final Err<Object?> err) return err.retype();
  final stab = requireString(obj, 'stabilization');
  if (stab case final Err<Object?> err) return err.retype();
  final torch = requireBool(obj, 'torch');
  if (torch case final Err<Object?> err) return err.retype();

  final rawRefused = obj['refused'];
  if (rawRefused is! List<Object?>) return badField('refused', 'an array');
  final refused = <RefusedSetting>[];
  for (var i = 0; i < rawRefused.length; i++) {
    final res = parseRefused(rawRefused[i], 'refused[$i]');
    if (res case final Err<Object?> err) return err.retype();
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
