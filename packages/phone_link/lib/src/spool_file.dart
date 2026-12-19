import 'dart:io';
import 'dart:typed_data';

import 'result.dart';

final RegExp _unsafeFileChars = RegExp(r'[^A-Za-z0-9._-]');

/// Returns the on-disk spool file for [take] inside [directory].
File spoolFileForTake(
  Directory directory,
  String take,
  String fallbackName,
) => File(
  '${directory.path}${Platform.pathSeparator}${_takeFileName(take, fallbackName)}',
);

/// One open per-take append file backed by a [RandomAccessFile].
final class SpoolTakeFile {
  final File file;
  final RandomAccessFile _raf;
  int _writeOffset = 0;
  int unackedCount = 0;

  SpoolTakeFile._({required this.file, required this._raf});

  /// Opens (and truncates any stale file for) [take] under [directory].
  static SpoolTakeFile open(
    Directory directory,
    String take,
    String fallbackName,
  ) {
    if (!directory.existsSync()) {
      directory.createSync(recursive: true);
    }
    final file = spoolFileForTake(directory, take, fallbackName);
    return SpoolTakeFile._(
      file: file,
      raf: file.openSync(mode: FileMode.write),
    );
  }

  /// Appends [packet] at the end of the take file and returns its byte offset.
  int append(Uint8List packet) {
    final offset = _writeOffset;
    _raf.setPositionSync(offset);
    _raf.writeFromSync(packet);
    _writeOffset = offset + packet.length;
    return offset;
  }

  /// Reads [length] bytes starting at [offset], failing with `spool.read` on short read or I/O error.
  Result<Uint8List> readAt(int seq, int offset, int length) {
    try {
      _raf.setPositionSync(offset);
      final bytes = _raf.readSync(length);
      if (bytes.length != length) {
        return Err(
          id: 'spool.read',
          message:
              'Short read from spool for seq $seq: got ${bytes.length} of $length bytes.',
          fix: 'Check available storage space in the cache folder.',
        );
      }
      return Ok(bytes);
    } on Object catch (error) {
      return Err(
        id: 'spool.read',
        message: 'Failed to read seq $seq from spool: $error',
        fix: 'Check cache folder permissions and storage health.',
      );
    }
  }

  /// Truncates the file to zero bytes when no unacknowledged entries remain.
  void truncateIfEmpty() {
    if (unackedCount > 0) {
      return;
    }
    unackedCount = 0;
    if (_writeOffset > 0) {
      _raf.truncateSync(0);
      _raf.setPositionSync(0);
      _writeOffset = 0;
    }
  }

  /// Closes the underlying file handle.
  void close() {
    try {
      _raf.closeSync();
    } on Object {
      // Best-effort close on teardown.
    }
  }
}

String _takeFileName(String take, String fallbackName) {
  final safe = take.replaceAll(_unsafeFileChars, '_');
  if (safe == take && safe.isNotEmpty) {
    return '$safe.spool';
  }
  final hash = take.codeUnits.fold<int>(
    0x811c9dc5,
    (h, c) => ((h ^ c) * 0x01000193) & 0xFFFFFFFF,
  );
  final prefix = safe.isEmpty ? fallbackName : safe;
  return '${prefix}_${hash.toRadixString(16)}.spool';
}
