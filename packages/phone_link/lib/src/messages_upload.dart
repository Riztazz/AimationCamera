part of 'messages.dart';

/// Summary of one offline take stored on the phone, listed in [TakesListMessage].
final class TakeSummary {
  final String take;
  final String createdUtc;
  final String lens;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int frames;
  final double durationS;
  final int bytes;
  final int lastSeq;
  final bool complete;
  final int? depthFrames;
  final String? depthKind;

  const TakeSummary({
    required this.take,
    required this.createdUtc,
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.frames,
    required this.durationS,
    required this.bytes,
    required this.lastSeq,
    required this.complete,
    this.depthFrames,
    this.depthKind,
  });

  Map<String, Object?> toJson() => <String, Object?>{
    'take': take,
    'createdUtc': createdUtc,
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'frames': frames,
    'duration_s': durationS,
    'bytes': bytes,
    'lastSeq': lastSeq,
    'complete': complete,
    if (depthFrames != null) 'depthFrames': depthFrames,
    if (depthKind != null) 'depthKind': depthKind,
  };
}

/// Phone list of offline takes available for upload.
final class TakesListMessage extends ControlMessage {
  final List<TakeSummary> takes;

  const TakesListMessage({required this.takes});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'takesList',
    'takes': takes.map((t) => t.toJson()).toList(),
  };
}

/// Phone request to begin uploading a stored offline take.
final class UploadRequestMessage extends ControlMessage {
  final String take;

  const UploadRequestMessage({required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'uploadRequest',
    'take': take,
  };
}

/// PC command starting or resuming an offline take upload with a flow-control window.
final class UploadStartMessage extends ControlMessage {
  final int cmdId;
  final String take;
  final int ackSeq;
  final int windowBytes;

  const UploadStartMessage({
    this.cmdId = 1,
    required this.take,
    required this.ackSeq,
    required this.windowBytes,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'uploadStart',
    'cmdId': cmdId,
    'take': take,
    'ackSeq': ackSeq,
    'window_bytes': windowBytes,
  };
}

/// Phone metadata snapshot sent for an offline take upload.
final class UploadMetaMessage extends ControlMessage {
  final String take;
  final String createdUtc;
  final String lens;
  final int sensorOrientationDeg;
  final String facing;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int frames;
  final int lastSeq;
  final int? depthFrames;
  final String? depthKind;
  final SettingsMessage settings;
  final HelloMessage hello;

  const UploadMetaMessage({
    required this.take,
    required this.createdUtc,
    required this.lens,
    required this.sensorOrientationDeg,
    required this.facing,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.frames,
    required this.lastSeq,
    this.depthFrames,
    this.depthKind,
    required this.settings,
    required this.hello,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'uploadMeta',
    'take': take,
    'createdUtc': createdUtc,
    'lens': lens,
    'sensorOrientation_deg': sensorOrientationDeg,
    'facing': facing,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'frames': frames,
    'lastSeq': lastSeq,
    if (depthFrames != null) 'depthFrames': depthFrames,
    if (depthKind != null) 'depthKind': depthKind,
    'settings': settings.toJson(),
    'hello': hello.toJson(),
  };
}

/// PC command aborting an active offline take upload.
final class UploadAbortMessage extends ControlMessage {
  final int cmdId;
  final String take;

  const UploadAbortMessage({this.cmdId = 1, required this.take});

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'uploadAbort',
    'cmdId': cmdId,
    'take': take,
  };
}
