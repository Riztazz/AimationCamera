import 'dart:io';

import 'frame_header.dart';
import 'result.dart';
import 'take_manifest.dart';
import 'take_segment.dart';

/// In-memory record of one take managed by [TakeStore].
final class StoredTake {
  final Directory directory;
  TakeManifest manifest;
  final List<TakeSegmentFile> segments;
  int nextSegmentIndex;
  bool isLive;
  int? firstCaptureTimeNs;
  int? lastCaptureTimeNs;

  StoredTake({
    required this.directory,
    required this.manifest,
    required this.segments,
    required this.nextSegmentIndex,
    required this.isLive,
    this.firstCaptureTimeNs,
    this.lastCaptureTimeNs,
  });

  /// Closes all open file handles for this take without deleting files.
  void closeHandles() {
    for (final seg in segments) {
      seg.flush();
      seg.close();
    }
  }
}

/// Scans [rootDir] on startup, deletes `savedOnPc` takes, truncates torn trailing packets,
/// and returns all recoverable takes indexed by take ID.
Map<String, StoredTake> recoverTakeStoreDirectory(Directory rootDir) {
  final recovered = <String, StoredTake>{};
  if (!rootDir.existsSync()) return recovered;
  List<FileSystemEntity> children;
  try {
    children = rootDir.listSync();
  } on Object {
    return recovered;
  }
  for (final entity in children) {
    if (entity is! Directory) continue;
    final take = _recoverOneTakeDir(entity);
    if (take != null) {
      recovered[take.manifest.take] = take;
    }
  }
  return recovered;
}

/// Deletes [dir] recursively on a best-effort basis.
void deleteTakeDirectoryBestEffort(Directory dir) {
  try {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  } on Object {
    // Best-effort cleanup; savedOnPc in manifest guarantees retry on next open().
  }
}

StoredTake? _recoverOneTakeDir(Directory dir) {
  final tmp = File('${dir.path}${Platform.pathSeparator}$takeManifestTempName');
  if (tmp.existsSync()) {
    try {
      tmp.deleteSync();
    } on Object {
      // Best-effort removal of interrupted atomic write temp file.
    }
  }

  final manifestRes = readManifestFile(dir);
  final manifest = switch (manifestRes) {
    Ok(:final value) => value,
    Err() => null,
  };
  if (manifest == null) return null;
  if (manifest.savedOnPc) {
    deleteTakeDirectoryBestEffort(dir);
    return null;
  }

  final segmentFiles = _discoverSegmentFiles(dir);
  final segments = <TakeSegmentFile>[];
  var totalBytes = 0;
  var videoFrames = 0;
  var depthFrames = 0;
  String? depthKind = manifest.depthKind;
  var lastSeq = manifest.prunedThroughSeq;
  var sawEndOfTake = false;
  int? firstCaptureNs;
  int? lastCaptureNs;
  var widthPx = manifest.widthPx;
  var heightPx = manifest.heightPx;
  var maxIndex = -1;

  for (final (:index, :file) in segmentFiles) {
    if (index > maxIndex) maxIndex = index;
    final scanned = scanTakeSegment(file, truncateTornTail: true);
    if (scanned case Err()) continue;
    final result = (scanned as Ok<SegmentScanResult>).value;
    if (result.validBytes == 0) {
      try {
        file.deleteSync();
      } on Object {
        // Ignore empty segment cleanup errors.
      }
      continue;
    }
    var segFirstSeq = 0;
    var segLastSeq = 0;
    for (final entry in result.entries) {
      if (segFirstSeq == 0 || entry.seq < segFirstSeq) segFirstSeq = entry.seq;
      if (entry.seq > segLastSeq) segLastSeq = entry.seq;
      if (entry.seq > lastSeq) lastSeq = entry.seq;
      if (entry.kind == FrameKind.key || entry.kind == FrameKind.delta) {
        videoFrames++;
        if (entry.widthPx > 0) widthPx = entry.widthPx;
        if (entry.heightPx > 0) heightPx = entry.heightPx;
        firstCaptureNs ??= entry.captureTimeNs;
        lastCaptureNs = entry.captureTimeNs;
      } else if (entry.kind == FrameKind.depth) {
        depthFrames++;
        depthKind ??= entry.depthKind;
      } else if (entry.kind == FrameKind.endOfTake) {
        sawEndOfTake = true;
      }
    }
    totalBytes += result.validBytes;
    final name = takeSegmentName(index);
    segments.add(
      TakeSegmentFile.existing(
        index: index,
        name: name,
        file: file,
        validBytes: result.validBytes,
        firstSeq: segFirstSeq,
        lastSeq: segLastSeq,
      ),
    );
  }

  final durationS = _computeDurationS(
    firstCaptureNs,
    lastCaptureNs,
    videoFrames,
    manifest.fps,
  );
  final complete = manifest.complete || sawEndOfTake;
  final repaired = manifest.copyWith(
    widthPx: widthPx,
    heightPx: heightPx,
    frames: videoFrames,
    depthFrames: depthFrames,
    depthKind: depthKind,
    durationS: durationS,
    bytes: totalBytes,
    lastSeq: lastSeq,
    complete: complete,
    segments: segments.map((s) => s.name).toList(growable: false),
  );
  writeManifestAtomic(dir, repaired);
  return StoredTake(
    directory: dir,
    manifest: repaired,
    segments: segments,
    nextSegmentIndex: maxIndex + 1,
    isLive: false,
    firstCaptureTimeNs: firstCaptureNs,
    lastCaptureTimeNs: lastCaptureNs,
  );
}

List<({int index, File file})> _discoverSegmentFiles(Directory dir) {
  final found = <({int index, File file})>[];
  try {
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? entity.path.split(Platform.pathSeparator).last
          : entity.uri.pathSegments.last;
      final index = parseTakeSegmentIndex(name);
      if (index != null) {
        found.add((index: index, file: entity));
      }
    }
  } on Object {
    return found;
  }
  found.sort((a, b) => a.index.compareTo(b.index));
  return found;
}

double _computeDurationS(int? firstNs, int? lastNs, int frames, int fps) {
  if (firstNs != null && lastNs != null && lastNs > firstNs) {
    return (lastNs - firstNs) / 1e9;
  }
  if (frames > 0 && fps > 0) {
    return frames / fps;
  }
  return 0.0;
}
