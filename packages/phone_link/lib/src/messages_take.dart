part of 'messages.dart';

/// Phone terminal acknowledgement for a stateful PC command.
final class CmdAckMessage extends ControlMessage {
  final int? replyTo;
  final bool ok;
  final String? id;
  final String? message;
  final String? fix;

  const CmdAckMessage({
    required this.replyTo,
    required this.ok,
    this.id,
    this.message,
    this.fix,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'cmdAck',
    'replyTo': replyTo,
    'ok': ok,
    if (id != null) 'id': id,
    if (message != null) 'message': message,
    if (fix != null) 'fix': fix,
  };
}

/// PC command to start recording [take].
final class RecordMessage extends ControlMessage {
  final int cmdId;
  final String take;
  final bool autoLock;

  const RecordMessage({
    this.cmdId = 1,
    required this.take,
    this.autoLock = false,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'record',
    'cmdId': cmdId,
    'take': take,
    'autoLock': autoLock,
  };
}

/// PC command to stop recording [take].
final class StopMessage extends ControlMessage {
  final int cmdId;
  final String take;

  const StopMessage({this.cmdId = 1, required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stop',
    'cmdId': cmdId,
    'take': take,
  };
}

/// Phone confirmation that recording stopped at [lastSeq].
final class StoppedMessage extends ControlMessage {
  final int? replyTo;
  final String take;
  final int lastSeq;

  const StoppedMessage({
    this.replyTo,
    required this.take,
    required this.lastSeq,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stopped',
    'replyTo': replyTo,
    'take': take,
    'lastSeq': lastSeq,
  };
}

/// PC confirmation that [take] is saved to disk.
final class SavedMessage extends ControlMessage {
  final int cmdId;
  final String take;

  const SavedMessage({this.cmdId = 1, required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'saved',
    'cmdId': cmdId,
    'take': take,
  };
}
