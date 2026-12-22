import 'dart:convert';
import 'dart:io';

import 'messages.dart';
import 'result.dart';

/// File name of the per-take JSON manifest inside `<root>/<takeId>/`.
const String takeManifestFileName = 'manifest.json';

/// Temporary file name used for atomic manifest replacement.
const String takeManifestTempName = 'manifest.json.tmp';

/// Persistent metadata stored in `<root>/<takeId>/manifest.json`.
final class TakeManifest {
  final String take;
  final String createdUtc;
  final String lens;
  final String facing;
  final int sensorOrientationDeg;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int frames;
  final int depthFrames;
  final String? depthKind;
  final double durationS;
  final int bytes;
  final int lastSeq;
  final int ackSeq;
  final int prunedThroughSeq;
  final bool complete;
  final bool savedOnPc;
  final HelloMessage? hello;
  final SettingsMessage? settings;
  final List<String> segments;

  /// Creates a take manifest snapshot.
  const TakeManifest({
    required this.take,
    required this.createdUtc,
    required this.lens,
    required this.facing,
    required this.sensorOrientationDeg,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.frames,
    this.depthFrames = 0,
    this.depthKind,
    required this.durationS,
    required this.bytes,
    required this.lastSeq,
    required this.ackSeq,
    required this.prunedThroughSeq,
    required this.complete,
    required this.savedOnPc,
    required this.hello,
    required this.settings,
    required this.segments,
  });

  /// Returns a copy with selected fields replaced.
  TakeManifest copyWith({
    String? lens,
    String? facing,
    int? sensorOrientationDeg,
    int? widthPx,
    int? heightPx,
    int? fps,
    int? frames,
    int? depthFrames,
    String? depthKind,
    double? durationS,
    int? bytes,
    int? lastSeq,
    int? ackSeq,
    int? prunedThroughSeq,
    bool? complete,
    bool? savedOnPc,
    HelloMessage? hello,
    SettingsMessage? settings,
    List<String>? segments,
  }) => TakeManifest(
    take: take,
    createdUtc: createdUtc,
    lens: lens ?? this.lens,
    facing: facing ?? this.facing,
    sensorOrientationDeg: sensorOrientationDeg ?? this.sensorOrientationDeg,
    widthPx: widthPx ?? this.widthPx,
    heightPx: heightPx ?? this.heightPx,
    fps: fps ?? this.fps,
    frames: frames ?? this.frames,
    depthFrames: depthFrames ?? this.depthFrames,
    depthKind: depthKind ?? this.depthKind,
    durationS: durationS ?? this.durationS,
    bytes: bytes ?? this.bytes,
    lastSeq: lastSeq ?? this.lastSeq,
    ackSeq: ackSeq ?? this.ackSeq,
    prunedThroughSeq: prunedThroughSeq ?? this.prunedThroughSeq,
    complete: complete ?? this.complete,
    savedOnPc: savedOnPc ?? this.savedOnPc,
    hello: hello ?? this.hello,
    settings: settings ?? this.settings,
    segments: segments ?? this.segments,
  );

  /// Encodes this manifest as a JSON map matching the on-disk schema.
  Map<String, Object?> toJson() => <String, Object?>{
    'take': take,
    'createdUtc': createdUtc,
    'lens': lens,
    'facing': facing,
    'sensorOrientation_deg': sensorOrientationDeg,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'frames': frames,
    if (depthFrames > 0) 'depthFrames': depthFrames,
    if (depthKind != null) 'depthKind': depthKind,
    'duration_s': durationS,
    'bytes': bytes,
    'lastSeq': lastSeq,
    'ackSeq': ackSeq,
    'prunedThroughSeq': prunedThroughSeq,
    'complete': complete,
    'savedOnPc': savedOnPc,
    'hello': hello?.toJson(),
    'settings': settings?.toJson(),
    'segments': segments,
  };

  /// Builds a Protocol v2 [TakeSummary] entry for `takesList`.
  TakeSummary toSummary() => TakeSummary(
    take: take,
    createdUtc: createdUtc,
    lens: lens,
    widthPx: widthPx,
    heightPx: heightPx,
    fps: fps,
    frames: frames,
    durationS: durationS,
    bytes: bytes,
    lastSeq: lastSeq,
    complete: complete,
    depthFrames: depthFrames > 0 ? depthFrames : null,
    depthKind: depthFrames > 0 ? depthKind : null,
  );

  /// Builds a Protocol v2 [UploadMetaMessage] using captured or fallback `hello` and `settings`.
  Result<UploadMetaMessage> toUploadMeta({
    HelloMessage? fallbackHello,
    SettingsMessage? fallbackSettings,
  }) {
    final resolvedHello = hello ?? fallbackHello;
    final resolvedSettings = settings ?? fallbackSettings;
    if (resolvedHello == null || resolvedSettings == null) {
      return Err(
        id: 'phone.store.meta',
        message: 'Take $take is missing captured hello or settings metadata.',
        fix: 'Ensure hello and settings are captured when recording starts.',
      );
    }
    return Ok(
      UploadMetaMessage(
        take: take,
        createdUtc: createdUtc,
        lens: lens,
        sensorOrientationDeg: sensorOrientationDeg,
        facing: facing,
        widthPx: widthPx,
        heightPx: heightPx,
        fps: fps,
        frames: frames,
        lastSeq: lastSeq,
        depthFrames: depthFrames > 0 ? depthFrames : null,
        depthKind: depthFrames > 0 ? depthKind : null,
        settings: resolvedSettings,
        hello: resolvedHello,
      ),
    );
  }

  /// Parses a manifest JSON map into a [TakeManifest].
  static Result<TakeManifest> fromJson(Map<String, Object?> json) {
    final take = json['take'];
    final createdUtc = json['createdUtc'];
    final lens = json['lens'];
    final facing = json['facing'];
    final orientation = json['sensorOrientation_deg'];
    final w = json['w'];
    final h = json['h'];
    final fps = json['fps'];
    final frames = json['frames'];
    final rawDepthFrames = json['depthFrames'];
    final rawDepthKind = json['depthKind'];
    final duration = json['duration_s'];
    final bytes = json['bytes'];
    final lastSeq = json['lastSeq'];
    final ackSeq = json['ackSeq'];
    final pruned = json['prunedThroughSeq'];
    final complete = json['complete'];
    final savedOnPc = json['savedOnPc'];
    final rawSegments = json['segments'];
    if (take is! String ||
        take.isEmpty ||
        createdUtc is! String ||
        lens is! String ||
        facing is! String ||
        orientation is! int ||
        w is! int ||
        h is! int ||
        fps is! int ||
        frames is! int ||
        duration is! num ||
        bytes is! int ||
        lastSeq is! int ||
        ackSeq is! int ||
        pruned is! int ||
        complete is! bool ||
        savedOnPc is! bool ||
        rawSegments is! List<Object?>) {
      return const Err(
        id: 'phone.store.manifest',
        message: 'Take manifest has missing or invalid fields.',
        fix: 'Remove or recover the corrupted take folder.',
      );
    }
    final segments = <String>[];
    for (final item in rawSegments) {
      if (item is! String || item.isEmpty) {
        return const Err(
          id: 'phone.store.manifest',
          message: 'Take manifest segment list contains a non-string entry.',
          fix: 'Remove or recover the corrupted take folder.',
        );
      }
      segments.add(item);
    }
    final hello = _parseEmbeddedHello(json['hello']);
    if (hello case final Err<HelloMessage?> err) return err.retype();
    final settings = _parseEmbeddedSettings(json['settings']);
    if (settings case final Err<SettingsMessage?> err) return err.retype();
    if (rawDepthFrames != null &&
        (rawDepthFrames is! int || rawDepthFrames < 0)) {
      return const Err(
        id: 'phone.store.manifest',
        message: 'Take manifest depthFrames field is invalid.',
        fix: 'Remove or recover the corrupted take folder.',
      );
    }
    if (rawDepthKind != null && rawDepthKind is! String) {
      return const Err(
        id: 'phone.store.manifest',
        message: 'Take manifest depthKind field is invalid.',
        fix: 'Remove or recover the corrupted take folder.',
      );
    }
    return Ok(
      TakeManifest(
        take: take,
        createdUtc: createdUtc,
        lens: lens,
        facing: facing,
        sensorOrientationDeg: orientation,
        widthPx: w,
        heightPx: h,
        fps: fps,
        frames: frames,
        depthFrames: (rawDepthFrames as int?) ?? 0,
        depthKind: rawDepthKind as String?,
        durationS: duration.toDouble(),
        bytes: bytes,
        lastSeq: lastSeq,
        ackSeq: ackSeq,
        prunedThroughSeq: pruned,
        complete: complete,
        savedOnPc: savedOnPc,
        hello: (hello as Ok<HelloMessage?>).value,
        settings: (settings as Ok<SettingsMessage?>).value,
        segments: segments,
      ),
    );
  }
}

/// Atomically writes [manifest] to `<takeDir>/manifest.json` via `.tmp` + rename.
Result<void> writeManifestAtomic(Directory takeDir, TakeManifest manifest) {
  try {
    if (!takeDir.existsSync()) {
      takeDir.createSync(recursive: true);
    }
    final tmp = File(
      '${takeDir.path}${Platform.pathSeparator}$takeManifestTempName',
    );
    final dst = File(
      '${takeDir.path}${Platform.pathSeparator}$takeManifestFileName',
    );
    final raf = tmp.openSync(mode: FileMode.write);
    try {
      raf.writeStringSync(jsonEncode(manifest.toJson()));
      raf.flushSync();
    } finally {
      raf.closeSync();
    }
    tmp.renameSync(dst.path);
    return const Ok(null);
  } on Object catch (error) {
    return Err(
      id: 'link.spool.write',
      message: 'Failed to write manifest for ${manifest.take}: $error',
      fix: 'Check available storage space on the phone.',
    );
  }
}

/// Reads and parses `<takeDir>/manifest.json`.
Result<TakeManifest> readManifestFile(Directory takeDir) {
  final file = File(
    '${takeDir.path}${Platform.pathSeparator}$takeManifestFileName',
  );
  if (!file.existsSync()) {
    return Err(
      id: 'phone.store.manifest',
      message: 'Missing $takeManifestFileName in ${takeDir.path}.',
      fix: 'Clean up the incomplete take folder.',
    );
  }
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, Object?>) {
      return const Err(
        id: 'phone.store.manifest',
        message: 'Manifest JSON is not an object.',
        fix: 'Remove or recover the corrupted take folder.',
      );
    }
    return TakeManifest.fromJson(decoded);
  } on Object catch (error) {
    return Err(
      id: 'phone.store.manifest',
      message: 'Failed to read manifest: $error',
      fix: 'Remove or recover the corrupted take folder.',
    );
  }
}

/// Formats [utc] as an ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`).
String formatUtcIso(DateTime utc) {
  final t = utc.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year.toString().padLeft(4, '0')}-${two(t.month)}-${two(t.day)}'
      'T${two(t.hour)}:${two(t.minute)}:${two(t.second)}Z';
}

Result<HelloMessage?> _parseEmbeddedHello(Object? raw) {
  if (raw == null) return const Ok<HelloMessage?>(null);
  if (raw is! Map<String, Object?>) {
    return const Err(
      id: 'phone.store.manifest',
      message: 'Manifest hello field is not an object.',
      fix: 'Remove or recover the corrupted take folder.',
    );
  }
  return switch (ControlMessage.parse(jsonEncode(raw))) {
    Ok(value: final HelloMessage hello) => Ok<HelloMessage?>(hello),
    Ok() => const Err(
      id: 'phone.store.manifest',
      message: 'Manifest hello field did not parse as hello.',
      fix: 'Remove or recover the corrupted take folder.',
    ),
    final Err<ControlMessage> err => err.retype(),
  };
}

Result<SettingsMessage?> _parseEmbeddedSettings(Object? raw) {
  if (raw == null) return const Ok<SettingsMessage?>(null);
  if (raw is! Map<String, Object?>) {
    return const Err(
      id: 'phone.store.manifest',
      message: 'Manifest settings field is not an object.',
      fix: 'Remove or recover the corrupted take folder.',
    );
  }
  return switch (ControlMessage.parse(jsonEncode(raw))) {
    Ok(value: final SettingsMessage settings) => Ok<SettingsMessage?>(settings),
    Ok() => const Err(
      id: 'phone.store.manifest',
      message: 'Manifest settings field did not parse as settings.',
      fix: 'Remove or recover the corrupted take folder.',
    ),
    final Err<ControlMessage> err => err.retype(),
  };
}
