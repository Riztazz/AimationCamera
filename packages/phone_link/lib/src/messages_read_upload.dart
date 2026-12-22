import 'json_collections.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'messages_hello.dart';
import 'messages_read_controls.dart';
import 'result.dart';

/// Parses a `takesList` JSON object into [TakesListMessage].
Result<ControlMessage> parseTakesList(Map<String, Object?> obj) {
  final rawTakes = obj['takes'];
  if (rawTakes is! List<Object?>) {
    return badField('takes', 'an array of take summaries');
  }
  final takes = <TakeSummary>[];
  for (var i = 0; i < rawTakes.length; i++) {
    final path = 'takes[$i]';
    final entry = rawTakes[i];
    if (entry is! Map<String, Object?>) return badField(path, 'an object');
    final take = requireString(entry, 'take', path);
    if (take case final Err<Object?> err) return err.retype();
    final createdUtc = requireString(entry, 'createdUtc', path);
    if (createdUtc case final Err<Object?> err) return err.retype();
    final lens = requireString(entry, 'lens', path);
    if (lens case final Err<Object?> err) return err.retype();
    final w = requireInt32(entry, 'w', path);
    if (w case final Err<Object?> err) return err.retype();
    final h = requireInt32(entry, 'h', path);
    if (h case final Err<Object?> err) return err.retype();
    final fps = requireInt32(entry, 'fps', path);
    if (fps case final Err<Object?> err) return err.retype();
    final frames = requireNonNegativeInt(entry, 'frames', path);
    if (frames case final Err<Object?> err) return err.retype();
    final duration = requireNumber(entry, 'duration_s', path);
    if (duration case final Err<Object?> err) return err.retype();
    final bytes = requireNonNegativeInt(entry, 'bytes', path);
    if (bytes case final Err<Object?> err) return err.retype();
    final lastSeq = requireNonNegativeInt(entry, 'lastSeq', path);
    if (lastSeq case final Err<Object?> err) return err.retype();
    final complete = requireBool(entry, 'complete', path);
    if (complete case final Err<Object?> err) return err.retype();
    final depthFrames = optionalNonNegativeInt(entry, 'depthFrames', path);
    if (depthFrames case final Err<Object?> err) return err.retype();
    final depthKind = optionalString(entry, 'depthKind', path);
    if (depthKind case final Err<Object?> err) return err.retype();
    takes.add(
      TakeSummary(
        take: (take as Ok<String>).value,
        createdUtc: (createdUtc as Ok<String>).value,
        lens: (lens as Ok<String>).value,
        widthPx: (w as Ok<int>).value,
        heightPx: (h as Ok<int>).value,
        fps: (fps as Ok<int>).value,
        frames: (frames as Ok<int>).value,
        durationS: (duration as Ok<double>).value,
        bytes: (bytes as Ok<int>).value,
        lastSeq: (lastSeq as Ok<int>).value,
        complete: (complete as Ok<bool>).value,
        depthFrames: (depthFrames as Ok<int?>).value,
        depthKind: (depthKind as Ok<String?>).value,
      ),
    );
  }
  return Ok(TakesListMessage(takes: takes));
}

/// Parses an `uploadRequest` JSON object into [UploadRequestMessage].
Result<ControlMessage> parseUploadRequest(Map<String, Object?> obj) {
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  return Ok(UploadRequestMessage(take: (take as Ok<String>).value));
}

/// Parses an `uploadStart` JSON object into [UploadStartMessage].
Result<ControlMessage> parseUploadStart(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  final ackSeq = requireNonNegativeInt(obj, 'ackSeq');
  if (ackSeq case final Err<Object?> err) return err.retype();
  final windowBytes = requireNonNegativeInt(obj, 'window_bytes');
  if (windowBytes case final Err<Object?> err) return err.retype();
  return Ok(
    UploadStartMessage(
      cmdId: (cmdId as Ok<int>).value,
      take: (take as Ok<String>).value,
      ackSeq: (ackSeq as Ok<int>).value,
      windowBytes: (windowBytes as Ok<int>).value,
    ),
  );
}

/// Parses an `uploadMeta` JSON object into [UploadMetaMessage].
Result<ControlMessage> parseUploadMeta(Map<String, Object?> obj) {
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  final createdUtc = requireString(obj, 'createdUtc');
  if (createdUtc case final Err<Object?> err) return err.retype();
  final lens = requireString(obj, 'lens');
  if (lens case final Err<Object?> err) return err.retype();
  final sensorOrientation = requireSensorOrientation(
    obj,
    'sensorOrientation_deg',
  );
  if (sensorOrientation case final Err<Object?> err) return err.retype();
  final facing = requireString(obj, 'facing');
  if (facing case final Err<Object?> err) return err.retype();
  final w = requireInt32(obj, 'w');
  if (w case final Err<Object?> err) return err.retype();
  final h = requireInt32(obj, 'h');
  if (h case final Err<Object?> err) return err.retype();
  final fps = requireInt32(obj, 'fps');
  if (fps case final Err<Object?> err) return err.retype();
  final frames = requireNonNegativeInt(obj, 'frames');
  if (frames case final Err<Object?> err) return err.retype();
  final lastSeq = requireNonNegativeInt(obj, 'lastSeq');
  if (lastSeq case final Err<Object?> err) return err.retype();
  final depthFrames = optionalNonNegativeInt(obj, 'depthFrames');
  if (depthFrames case final Err<Object?> err) return err.retype();
  final depthKind = optionalString(obj, 'depthKind');
  if (depthKind case final Err<Object?> err) return err.retype();

  final settingsObjRes = requireObject(obj, 'settings');
  if (settingsObjRes case final Err<Object?> err) return err.retype();
  final settingsRes = parseSettingsValue(
    (settingsObjRes as Ok<Map<String, Object?>>).value,
  );
  if (settingsRes case final Err<Object?> err) return err.retype();

  final helloObjRes = requireObject(obj, 'hello');
  if (helloObjRes case final Err<Object?> err) return err.retype();
  final helloRes = parseHelloMessage(
    (helloObjRes as Ok<Map<String, Object?>>).value,
  );
  if (helloRes case final Err<Object?> err) return err.retype();

  return Ok(
    UploadMetaMessage(
      take: (take as Ok<String>).value,
      createdUtc: (createdUtc as Ok<String>).value,
      lens: (lens as Ok<String>).value,
      sensorOrientationDeg: (sensorOrientation as Ok<int>).value,
      facing: (facing as Ok<String>).value,
      widthPx: (w as Ok<int>).value,
      heightPx: (h as Ok<int>).value,
      fps: (fps as Ok<int>).value,
      frames: (frames as Ok<int>).value,
      lastSeq: (lastSeq as Ok<int>).value,
      depthFrames: (depthFrames as Ok<int?>).value,
      depthKind: (depthKind as Ok<String?>).value,
      settings: (settingsRes as Ok<SettingsMessage>).value,
      hello: (helloRes as Ok<ControlMessage>).value as HelloMessage,
    ),
  );
}

/// Parses an `uploadAbort` JSON object into [UploadAbortMessage].
Result<ControlMessage> parseUploadAbort(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  return Ok(
    UploadAbortMessage(
      cmdId: (cmdId as Ok<int>).value,
      take: (take as Ok<String>).value,
    ),
  );
}
