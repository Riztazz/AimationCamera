part of 'messages.dart';

/// PC command to start recording [take].
final class RecordMessage extends ControlMessage {
  final String take;
  const RecordMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'record',
    'take': take,
  };
}

/// PC command to stop recording [take].
final class StopMessage extends ControlMessage {
  final String take;
  const StopMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stop',
    'take': take,
  };
}

/// Phone confirmation that recording stopped at [lastSeq].
final class StoppedMessage extends ControlMessage {
  final String take;
  final int lastSeq;
  const StoppedMessage({required this.take, required this.lastSeq});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stopped',
    'take': take,
    'lastSeq': lastSeq,
  };
}

/// PC confirmation that [take] is saved to disk.
final class SavedMessage extends ControlMessage {
  final String take;
  const SavedMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'saved',
    'take': take,
  };
}
