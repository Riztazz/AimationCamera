import 'dart:convert';

import 'package:phone_link/phone_link.dart' as pl;

import '../core/result.dart';
import 'camera_models.dart';

/// Reads the `hello` JSON the native scan returns into a [CapabilityReport].
///
/// The text goes through the link's own `hello` parser, so a report off the
/// golden `hello-iphone.json` shape is refused here and never sent, and the
/// report's map comes back in the golden key order and number spelling,
/// whatever order the native JSON writer used. Dart owns `app`, `protocol`
/// and `shared`, so they are set before the parse.
Result<CapabilityReport> helloFromNative(String text) {
  final decoded = _decodeObject(text, 'camera.scan');
  if (decoded case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  final hello = <String, Object?>{
    ...(decoded as Ok<Map<String, Object?>>).value,
    'app': appVersion,
    'protocol': protocolVersion,
    'shared': sharedPin,
  };
  return switch (pl.ControlMessage.parse(jsonEncode(hello))) {
    pl.Ok(value: final pl.HelloMessage message) => Ok(
      CapabilityReport.fromHelloJson(message.toJson()),
    ),
    pl.Ok() => const Err(
      id: 'camera.scan.shape',
      message: 'The native scan returned a message that is not a hello.',
      fix: 'Update the phone app: its scan and its link disagree.',
    ),
    pl.Err(:final message) => Err(
      id: 'camera.scan.shape',
      message: 'The native scan report is off the hello shape: $message',
      fix: 'Update the phone app: its scan and its link disagree.',
    ),
  };
}

/// Reads the `settings` JSON a native configure or set returns.
///
/// [callId] names the call, such as `camera.set`, and prefixes each error id.
/// The text goes through the link's own `settings` parser, then each mode
/// must carry its value: `position` for a focus at a position, `cap_s` for a
/// capped shutter, `fixed_s` for a fixed one, `iso` for a fixed ISO. The map
/// comes back in the golden `control-settings.json` key order.
Result<Map<String, Object?>> settingsFromNative(String text, String callId) {
  final decoded = _decodeObject(text, callId);
  if (decoded case Err(:final id, :final message, :final fix)) {
    return Err(id: id, message: message, fix: fix);
  }
  return switch (pl.ControlMessage.parse(text)) {
    pl.Ok(value: final pl.SettingsMessage settings) =>
      switch (_missingModeValue(settings)) {
        null => Ok(settings.toJson()),
        final problem => _offShape(callId, problem),
      },
    pl.Ok() => _offShape(callId, 'the message is not settings'),
    pl.Err(:final message) => _offShape(callId, message),
  };
}

Err<Map<String, Object?>> _offShape(String callId, String problem) => Err(
  id: '$callId.shape',
  message: 'The native settings are off the settings shape: $problem',
  fix: 'Update the phone app: its camera and its link disagree.',
);

String? _missingModeValue(pl.SettingsMessage s) => switch (s) {
  pl.SettingsMessage(focus: pl.FocusControl(mode: pl.FocusMode.position))
      when s.focus.position == null =>
    'focus mode position carries no position',
  pl.SettingsMessage(shutter: pl.ShutterControl(mode: pl.ShutterMode.cap))
      when s.shutter.capS == null =>
    'shutter mode cap carries no cap_s',
  pl.SettingsMessage(shutter: pl.ShutterControl(mode: pl.ShutterMode.fixed))
      when s.shutter.fixedS == null =>
    'shutter mode fixed carries no fixed_s',
  pl.SettingsMessage(iso: pl.IsoControl(mode: pl.IsoMode.fixed))
      when s.iso.iso == null =>
    'iso mode fixed carries no iso',
  _ => null,
};

Result<Map<String, Object?>> _decodeObject(String text, String callId) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is Map<String, Object?>) {
      return Ok(decoded);
    }
    return Err(
      id: '$callId.json',
      message: 'The native reply is JSON but not an object.',
      fix: 'Update the phone app: its native code and Dart disagree.',
    );
  } on FormatException catch (e) {
    return Err(
      id: '$callId.json',
      message: 'The native reply is not JSON: ${e.message}',
      fix: 'Update the phone app: its native code and Dart disagree.',
    );
  }
}
