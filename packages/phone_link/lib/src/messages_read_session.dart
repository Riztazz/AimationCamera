import 'json_collections.dart';
import 'json_fields.dart';
import 'messages.dart';
import 'messages_read_controls.dart';
import 'result.dart';

/// Parses a `welcome` JSON object into [WelcomeMessage].
Result<ControlMessage> parseWelcome(Map<String, Object?> obj) {
  final protocol = requireInt32(obj, 'protocol');
  if (protocol case final Err<Object?> err) return err.retype();
  final shared = requireString(obj, 'shared');
  if (shared case final Err<Object?> err) return err.retype();
  final session = requireString(obj, 'session');
  if (session case final Err<Object?> err) return err.retype();
  final ackSeq = requireNonNegativeInt(obj, 'ackSeq');
  if (ackSeq case final Err<Object?> err) return err.retype();
  final take = requireNullableString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  ConfigureParams? configure;
  if (obj.containsKey('configure')) {
    final cfgObjRes = requireObject(obj, 'configure');
    if (cfgObjRes case final Err<Object?> err) return err.retype();
    final cfgRes = parseConfigureParams(
      (cfgObjRes as Ok<Map<String, Object?>>).value,
      'configure',
    );
    if (cfgRes case final Err<Object?> err) return err.retype();
    configure = (cfgRes as Ok<ConfigureParams>).value;
  }
  final savedTakes = requireStringList(obj, 'savedTakes');
  if (savedTakes case final Err<Object?> err) return err.retype();
  return Ok(
    WelcomeMessage(
      protocol: (protocol as Ok<int>).value,
      shared: (shared as Ok<String>).value,
      session: (session as Ok<String>).value,
      ackSeq: (ackSeq as Ok<int>).value,
      take: (take as Ok<String?>).value,
      configure: configure,
      savedTakes: (savedTakes as Ok<List<String>>).value,
    ),
  );
}

/// Parses a `cmdAck` JSON object into [CmdAckMessage].
Result<ControlMessage> parseCmdAck(Map<String, Object?> obj) {
  final replyTo = requireReplyTo(obj);
  if (replyTo case final Err<Object?> err) return err.retype();
  final ok = requireBool(obj, 'ok');
  if (ok case final Err<Object?> err) return err.retype();
  final okVal = (ok as Ok<bool>).value;
  final id = okVal ? optionalString(obj, 'id') : requireString(obj, 'id');
  if (id case final Err<Object?> err) return err.retype();
  final message = okVal
      ? optionalString(obj, 'message')
      : requireString(obj, 'message');
  if (message case final Err<Object?> err) return err.retype();
  final fix = okVal ? optionalString(obj, 'fix') : requireString(obj, 'fix');
  if (fix case final Err<Object?> err) return err.retype();
  return Ok(
    CmdAckMessage(
      replyTo: (replyTo as Ok<int?>).value,
      ok: okVal,
      id: (id as Ok<String?>).value,
      message: (message as Ok<String?>).value,
      fix: (fix as Ok<String?>).value,
    ),
  );
}

/// Parses a `record` JSON object into [RecordMessage].
Result<ControlMessage> parseRecord(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  final autoLock = requireBool(obj, 'autoLock');
  if (autoLock case final Err<Object?> err) return err.retype();
  return Ok(
    RecordMessage(
      cmdId: (cmdId as Ok<int>).value,
      take: (take as Ok<String>).value,
      autoLock: (autoLock as Ok<bool>).value,
    ),
  );
}

/// Parses a `stop` JSON object into [StopMessage].
Result<ControlMessage> parseStop(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  return Ok(
    StopMessage(
      cmdId: (cmdId as Ok<int>).value,
      take: (take as Ok<String>).value,
    ),
  );
}

/// Parses a `stopped` JSON object into [StoppedMessage].
Result<ControlMessage> parseStopped(Map<String, Object?> obj) {
  final replyTo = requireReplyTo(obj);
  if (replyTo case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  final lastSeq = requireNonNegativeInt(obj, 'lastSeq');
  if (lastSeq case final Err<Object?> err) return err.retype();
  return Ok(
    StoppedMessage(
      replyTo: (replyTo as Ok<int?>).value,
      take: (take as Ok<String>).value,
      lastSeq: (lastSeq as Ok<int>).value,
    ),
  );
}

/// Parses a `saved` JSON object into [SavedMessage].
Result<ControlMessage> parseSaved(Map<String, Object?> obj) {
  final cmdId = requireCmdId(obj);
  if (cmdId case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  return Ok(
    SavedMessage(
      cmdId: (cmdId as Ok<int>).value,
      take: (take as Ok<String>).value,
    ),
  );
}

/// Parses a `sync` JSON object into [SyncMessage].
Result<ControlMessage> parseSync(Map<String, Object?> obj) {
  final t0 = requireInt64(obj, 't0_ns');
  if (t0 case final Err<Object?> err) return err.retype();
  return Ok(SyncMessage(t0Ns: (t0 as Ok<int>).value));
}

/// Parses a `synced` JSON object into [SyncedMessage].
Result<ControlMessage> parseSynced(Map<String, Object?> obj) {
  final t0 = requireInt64(obj, 't0_ns');
  if (t0 case final Err<Object?> err) return err.retype();
  final t1 = requireInt64(obj, 't1_ns');
  if (t1 case final Err<Object?> err) return err.retype();
  final t2 = requireInt64(obj, 't2_ns');
  if (t2 case final Err<Object?> err) return err.retype();
  return Ok(
    SyncedMessage(
      t0Ns: (t0 as Ok<int>).value,
      t1Ns: (t1 as Ok<int>).value,
      t2Ns: (t2 as Ok<int>).value,
    ),
  );
}

/// Parses an `ack` JSON object into [AckMessage].
Result<ControlMessage> parseAck(Map<String, Object?> obj) {
  final stream = requireStream(obj, 'stream');
  if (stream case final Err<Object?> err) return err.retype();
  final take = requireString(obj, 'take');
  if (take case final Err<Object?> err) return err.retype();
  final seq = requireNonNegativeInt(obj, 'seq');
  if (seq case final Err<Object?> err) return err.retype();
  return Ok(
    AckMessage(
      stream: (stream as Ok<int>).value,
      take: (take as Ok<String>).value,
      seq: (seq as Ok<int>).value,
    ),
  );
}
