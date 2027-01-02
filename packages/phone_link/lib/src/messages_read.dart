import 'dart:convert';

import 'messages.dart';
import 'messages_hello.dart';
import 'messages_read_controls.dart';
import 'messages_read_session.dart';
import 'messages_read_telemetry.dart';
import 'messages_read_upload.dart';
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
    'welcome' => parseWelcome(decoded),
    'configure' => parseConfigure(decoded),
    'set' => parseSetMessage(decoded),
    'settings' => parseSettingsMessage(decoded),
    'cmdAck' => parseCmdAck(decoded),
    'record' => parseRecord(decoded),
    'stop' => parseStop(decoded),
    'stopped' => parseStopped(decoded),
    'saved' => parseSaved(decoded),
    'sync' => parseSync(decoded),
    'synced' => parseSynced(decoded),
    'ack' => parseAck(decoded),
    'status' => parseStatus(decoded),
    'cue' => parseCue(decoded),
    'trigger' => parseTrigger(decoded),
    'calibrate' => parseCalibrate(decoded),
    'gyro' => parseGyro(decoded),
    'log' => parseLog(decoded),
    'error' => parseError(decoded),
    'takesList' => parseTakesList(decoded),
    'uploadRequest' => parseUploadRequest(decoded),
    'uploadStart' => parseUploadStart(decoded),
    'uploadMeta' => parseUploadMeta(decoded),
    'uploadAbort' => parseUploadAbort(decoded),
    _ => Err(
      id: 'phone.message.type',
      message: "Unknown control message type '$type'.",
      fix: 'Update AImation or the phone app so both speak the same protocol.',
    ),
  };
}
