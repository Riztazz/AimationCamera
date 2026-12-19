import 'dart:io';
import 'dart:typed_data';

import 'link_config.dart';
import 'result.dart';

/// File extension used for every on-disk spool segment file.
const String spoolFileExtension = '.spool';

final RegExp _unsafeFileChars = RegExp(r'[^A-Za-z0-9._-]');

/// Returns the on-disk file for segment [segmentIndex] of [take] inside [directory].
File spoolSegmentFile(
  Directory directory,
  String take,
  int segmentIndex,
  String fallbackName,
) => File(
  '${directory.path}${Platform.pathSeparator}${_segmentFileName(take, segmentIndex, fallbackName)}',
);

/// Deletes every leftover `*`[spoolFileExtension] file in [directory], leaving unrelated files untouched.
void deleteStaleSpoolFiles(Directory directory) {
  if (!directory.existsSync()) {
    return;
  }
  try {
    for (final entity in directory.listSync()) {
      if (entity is File && entity.path.endsWith(spoolFileExtension)) {
        try {
          entity.deleteSync();
        } on Object {
          // Best-effort cleanup of stale segments from an earlier run.
        }
      }
    }
  } on Object {
    // Best-effort scan; callers still run even if the directory cannot be listed.
  }
}

/// One bounded append-only segment file of a take, deleted once all its entries are acked.
final class SpoolSegmentFile {
  /// Take name this segment belongs to.
  final String take;

  /// Zero-based monotonically increasing segment index within [take].
  final int segmentIndex;

  /// Backing file on disk.
  final File file;

  final RandomAccessFile _raf;
  int _writeOffset = 0;

  /// Number of unacknowledged entries still referencing this segment.
  int unackedCount = 0;

  SpoolSegmentFile._({
    required this.take,
    required this.segmentIndex,
    required this.file,
    required this._raf,
  });

  /// Bytes written to this segment file.
  int get writeOffset => _writeOffset;

  /// Opens segment [segmentIndex] for [take] under [directory].
  static SpoolSegmentFile open(
    Directory directory,
    String take,
    int segmentIndex,
    String fallbackName,
  ) {
    if (!directory.existsSync()) {
      directory.createSync(recursive: true);
    }
    final file = spoolSegmentFile(directory, take, segmentIndex, fallbackName);
    return SpoolSegmentFile._(
      take: take,
      segmentIndex: segmentIndex,
      file: file,
      raf: file.openSync(mode: FileMode.write),
    );
  }

  /// Appends [packet] at the end of this segment and returns its byte offset.
  int append(Uint8List packet) {
    final offset = _writeOffset;
    _raf.setPositionSync(offset);
    _raf.writeFromSync(packet);
    _writeOffset = offset + packet.length;
    return offset;
  }

  /// Reads [length] bytes starting at [offset], failing with `link.spool.read` on error.
  Result<Uint8List> readAt(int seq, int offset, int length) {
    try {
      _raf.setPositionSync(offset);
      final bytes = _raf.readSync(length);
      if (bytes.length != length) {
        return Err(
          id: 'link.spool.read',
          message:
              'Short read from spool for seq $seq: got ${bytes.length} of $length bytes.',
          fix: 'Check available storage space in the cache folder.',
        );
      }
      return Ok(bytes);
    } on Object catch (error) {
      return Err(
        id: 'link.spool.read',
        message: 'Failed to read seq $seq from spool: $error',
        fix: 'Check cache folder permissions and storage health.',
      );
    }
  }

  /// Closes the file handle without deleting the file.
  void close() {
    try {
      _raf.closeSync();
    } on Object {
      // Best-effort close on teardown.
    }
  }

  /// Closes the handle and deletes the segment file from disk.
  void closeAndDelete() {
    close();
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } on Object {
      // Best-effort delete on cleanup.
    }
  }
}

/// Returns an `Err(link.spool.space)` when [freeBytes] is below [policy.minFreeBytes], or null when ok.
Err<void>? checkSpoolFreeSpace(int freeBytes, SpoolPolicy policy, String take) {
  if (freeBytes >= policy.minFreeBytes) return null;
  final freeMb = (freeBytes / (1024 * 1024)).floor();
  final needMb = (policy.minFreeBytes / (1024 * 1024)).ceil();
  return Err(
    id: 'link.spool.space',
    message: 'Only $freeMb MB free; need at least $needMb MB to spool $take.',
    fix: 'Free storage on the phone before recording.',
  );
}

/// Returns an `Err(link.spool.cap)` when adding [nextBytes] would exceed [policy.maxBytes], or null when ok.
Err<void>? checkSpoolCap(
  int currentBytes,
  int nextBytes,
  SpoolPolicy policy,
  String take,
) {
  if (currentBytes + nextBytes <= policy.maxBytes) return null;
  return Err(
    id: 'link.spool.cap',
    message:
        'Spool reached its ${policy.maxBytes}-byte cap for $take; live frames continue without spooling.',
    fix: 'Keep the link connected or free storage on the phone.',
  );
}

/// Manages the ordered segment files belonging to one take.
final class TakeSegments {
  /// Ordered segment files for this take, oldest first.
  final List<SpoolSegmentFile> segments = <SpoolSegmentFile>[];
  int _nextIndex = 0;

  /// Whether free storage was already checked when this take started spooling.
  bool spaceChecked = false;

  /// Returns the current segment when [nextPacketLength] fits, or opens the next segment.
  SpoolSegmentFile segmentFor({
    required Directory directory,
    required String take,
    required String fallbackName,
    required int segmentBytes,
    required int nextPacketLength,
  }) {
    if (segments.isNotEmpty) {
      final current = segments.last;
      if (current.writeOffset == 0 ||
          current.writeOffset + nextPacketLength <= segmentBytes) {
        return current;
      }
    }
    final created = SpoolSegmentFile.open(
      directory,
      take,
      _nextIndex++,
      fallbackName,
    );
    segments.add(created);
    return created;
  }

  /// Removes and deletes [segment], returning the bytes freed.
  int remove(SpoolSegmentFile segment) {
    final removed = segments.remove(segment);
    segment.closeAndDelete();
    return removed ? segment.writeOffset : 0;
  }

  /// Closes all segments, deleting their files when [deleteFiles] is true, and returns freed bytes.
  int closeAll({required bool deleteFiles}) {
    var freed = 0;
    for (final segment in segments) {
      freed += segment.writeOffset;
      if (deleteFiles) {
        segment.closeAndDelete();
      } else {
        segment.close();
      }
    }
    segments.clear();
    return freed;
  }
}

String _segmentFileName(String take, int segmentIndex, String fallbackName) {
  final safe = take.replaceAll(_unsafeFileChars, '_');
  if (safe == take && safe.isNotEmpty) {
    return '$safe.seg$segmentIndex$spoolFileExtension';
  }
  final hash = take.codeUnits.fold<int>(
    0x811c9dc5,
    (h, c) => ((h ^ c) * 0x01000193) & 0xFFFFFFFF,
  );
  final prefix = safe.isEmpty ? fallbackName : safe;
  return '${prefix}_${hash.toRadixString(16)}.seg$segmentIndex$spoolFileExtension';
}
