import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'frame_header.dart';
import 'result.dart';
import 'spool_file.dart';

final class _SpoolEntry {
  final int seq;
  final int offset;
  final int length;
  final int captureTimeNs;
  final String take;

  const _SpoolEntry({
    required this.seq,
    required this.offset,
    required this.length,
    required this.captureTimeNs,
    required this.take,
  });
}

/// Disk-backed per-take spool for recorded media messages with an in-memory `seq -> offset` index.
///
/// Messages with [FrameFlag.recorded] and [FrameKind.parameterSets] immediately
/// preceding a recorded key frame are appended to one file per take. Messages
/// without [FrameFlag.recorded] are never spooled. [ack] drops index entries up
/// to `seq` and truncates a take file lazily when none of its entries remain
/// unacknowledged; [markSaved] deletes the file.
final class MediaSpool {
  /// Fallback take name used when recorded frames arrive before [startTake].
  static const String defaultTake = 'take';

  /// Folder injected by the caller where per-take spool files are written.
  final Directory directory;

  final SplayTreeMap<int, _SpoolEntry> _entries =
      SplayTreeMap<int, _SpoolEntry>();
  final Map<String, SpoolTakeFile> _files = <String, SpoolTakeFile>{};
  String _activeTake = defaultTake;
  ({FrameHeader header, Uint8List payload})? _pendingParamSets;
  bool _closed = false;

  /// Creates a spool storing one file per take under [directory].
  MediaSpool(this.directory);

  /// Sets the active take name for subsequent recorded messages.
  void startTake(String take) {
    if (take.isNotEmpty) {
      _activeTake = take;
    }
  }

  /// Number of unacknowledged media messages currently indexed in the spool.
  int get length => _entries.length;

  /// Whether no unacknowledged media messages are held in the spool.
  bool get isEmpty => _entries.isEmpty;

  /// Capture time span in seconds between newest and oldest unacknowledged messages.
  double get spoolSeconds {
    if (_entries.isEmpty) {
      return 0.0;
    }
    final oldestNs = _entries[_entries.firstKey()!]!.captureTimeNs;
    final newestNs = _entries[_entries.lastKey()!]!.captureTimeNs;
    final deltaNs = newestNs - oldestNs;
    return deltaNs <= 0 ? 0.0 : deltaNs / 1e9;
  }

  /// Whether [seq] is currently indexed in the spool.
  bool containsSeq(int seq) => _entries.containsKey(seq);

  /// Returns all indexed sequence numbers strictly greater than [seq] in ascending order.
  List<int> seqsAfter(int seq) =>
      _entries.keys.where((k) => k > seq).toList(growable: false);

  /// File path used on disk for [take].
  File fileForTake(String take) =>
      spoolFileForTake(directory, take, defaultTake);

  /// Spools [header] and [payload] when recorded, or caches kind 0 parameter sets before a recorded key frame.
  ///
  /// Returns `Ok(true)` when written to the spool and `Ok(false)` when skipped
  /// as unrecorded preview data.
  Result<bool> record(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'spool.closed',
        message: 'Cannot append to a closed media spool.',
        fix: 'Open a new MediaSpool before recording.',
      );
    }
    final isRecorded = (header.flags & FrameFlag.recorded) != 0;
    if (!isRecorded) {
      _pendingParamSets = header.kind == FrameKind.parameterSets
          ? (header: header, payload: Uint8List.fromList(payload))
          : null;
      return const Ok(false);
    }
    final pending = _pendingParamSets;
    _pendingParamSets = null;
    if (header.kind == FrameKind.key && pending != null) {
      if (_append(pending.header, pending.payload) case final Err<void> err) {
        return err.retype();
      }
    }
    if (_append(header, payload) case final Err<void> err) {
      return err.retype();
    }
    return const Ok(true);
  }

  /// Drops every indexed entry with sequence number `<= seq` and truncates empty take files lazily.
  void ack(int seq) {
    final toRemove = <int>[];
    for (final key in _entries.keys) {
      if (key > seq) break;
      toRemove.add(key);
    }
    for (final key in toRemove) {
      final removed = _entries.remove(key);
      if (removed == null) continue;
      final takeFile = _files[removed.take];
      if (takeFile == null) continue;
      takeFile.unackedCount--;
      takeFile.truncateIfEmpty();
    }
  }

  /// Removes all entries for [take], closes its handle, and deletes its file from disk.
  Result<void> markSaved(String take) {
    _entries.removeWhere((_, entry) => entry.take == take);
    final takeFile = _files.remove(take);
    try {
      takeFile?.close();
      final file = takeFile?.file ?? fileForTake(take);
      if (file.existsSync()) {
        file.deleteSync();
      }
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'spool.delete',
        message: 'Failed to delete spool file for $take: $error',
        fix: 'Check cache folder permissions on this device.',
      );
    }
  }

  /// Reads the exact wire packet (`96-byte header + payload`) for [seq], or `Ok(null)` if not indexed.
  Result<Uint8List?> readPacket(int seq) {
    final entry = _entries[seq];
    if (entry == null) return const Ok(null);
    final takeFile = _files[entry.take];
    if (takeFile == null) return const Ok(null);
    return switch (takeFile.readAt(seq, entry.offset, entry.length)) {
      Ok(:final value) => Ok<Uint8List?>(value),
      final Err<Uint8List> err => err.retype(),
    };
  }

  /// Closes all open take file handles without deleting files on disk.
  void close() {
    if (_closed) return;
    _closed = true;
    for (final takeFile in _files.values) {
      takeFile.close();
    }
    _files.clear();
    _entries.clear();
    _pendingParamSets = null;
  }

  Result<void> _append(FrameHeader header, Uint8List payload) {
    try {
      final takeFile = _files.putIfAbsent(
        _activeTake,
        () => SpoolTakeFile.open(directory, _activeTake, defaultTake),
      );
      final packet = encodeMediaPacket(header, payload);
      final offset = takeFile.append(packet);
      final previous = _entries[header.seq];
      if (previous != null) {
        final prevFile = _files[previous.take];
        if (prevFile != null && prevFile.unackedCount > 0) {
          prevFile.unackedCount--;
        }
      }
      _entries[header.seq] = _SpoolEntry(
        seq: header.seq,
        offset: offset,
        length: packet.length,
        captureTimeNs: header.captureTimeNs,
        take: _activeTake,
      );
      takeFile.unackedCount++;
      return const Ok(null);
    } on Object catch (error) {
      return Err(
        id: 'spool.write',
        message: 'Failed to append seq ${header.seq} to spool: $error',
        fix: 'Free storage space in the app cache folder.',
      );
    }
  }
}
