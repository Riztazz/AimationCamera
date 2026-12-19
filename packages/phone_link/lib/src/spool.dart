import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'frame_header.dart';
import 'link_config.dart';
import 'result.dart';
import 'spool_file.dart';

typedef _SpoolEntry = ({
  int seq,
  SpoolSegmentFile segment,
  int offset,
  int length,
  int captureTimeNs,
  String take,
});

/// Disk-backed segmented per-take spool for recorded media messages with an in-memory `seq -> offset` index.
///
/// Messages with [FrameFlag.recorded] and [FrameKind.parameterSets] immediately
/// preceding a recorded key frame are appended to bounded segment files per take.
/// [ack] drops entries up to `seq` and deletes every fully acknowledged segment,
/// freeing disk space while recording continues. Past [SpoolPolicy.maxBytes] or
/// below [SpoolPolicy.minFreeBytes], spooling stops for that take with an error.
final class MediaSpool {
  /// Fallback take name used when recorded frames arrive before [startTake].
  static const String defaultTake = 'take';

  /// Folder injected by the caller where per-take segment files are written.
  final Directory directory;

  /// Segment size, total byte cap, and minimum free storage limits.
  final SpoolPolicy policy;

  final int Function()? _readFreeStorageBytes;
  final SplayTreeMap<int, _SpoolEntry> _entries =
      SplayTreeMap<int, _SpoolEntry>();
  final Map<String, TakeSegments> _takes = <String, TakeSegments>{};
  final Set<String> _stoppedTakes = <String>{};
  String _activeTake = defaultTake;
  ({FrameHeader header, Uint8List payload})? _pendingParamSets;
  int _totalBytes = 0;
  bool _closed = false;

  /// Creates a segmented spool storing take files under [directory].
  MediaSpool(
    this.directory, {
    this.policy = const SpoolPolicy(),
    this._readFreeStorageBytes,
  });

  /// Sets the active take name for subsequent recorded messages.
  void startTake(String take) {
    if (take.isNotEmpty) _activeTake = take;
  }

  /// Number of unacknowledged media messages currently indexed in the spool.
  int get length => _entries.length;

  /// Whether no unacknowledged media messages are held in the spool.
  bool get isEmpty => _entries.isEmpty;

  /// Total bytes currently held on disk across all active spool segments.
  int get totalBytes => _totalBytes;

  /// Whether spooling has stopped for [take] due to cap, low storage, or disk error.
  bool isTakeStopped(String take) => _stoppedTakes.contains(take);

  /// Capture time span in seconds between newest and oldest unacknowledged messages.
  double get spoolSeconds {
    if (_entries.isEmpty) return 0.0;
    final oldestNs = _entries[_entries.firstKey()!]!.captureTimeNs;
    final newestNs = _entries[_entries.lastKey()!]!.captureTimeNs;
    final deltaNs = newestNs - oldestNs;
    return deltaNs <= 0 ? 0.0 : deltaNs / 1e9;
  }

  /// Whether [seq] is currently indexed in the spool.
  bool containsSeq(int seq) => _entries.containsKey(seq);

  /// Returns the smallest indexed sequence number strictly greater than [seq] in O(log n), or null.
  int? firstSeqAfter(int seq) => _entries.firstKeyAfter(seq);

  /// Wire byte length of indexed [seq], or null when [seq] is not in the spool.
  int? packetLength(int seq) => _entries[seq]?.length;

  /// Returns all indexed sequence numbers strictly greater than [seq] in ascending order.
  List<int> seqsAfter(int seq) {
    final out = <int>[];
    for (var next = _entries.firstKeyAfter(seq); next != null;) {
      out.add(next);
      next = _entries.firstKeyAfter(next);
    }
    return out;
  }

  /// Active segment files currently on disk for [take].
  List<File> filesForTake(String take) =>
      _takes[take]?.segments.map((s) => s.file).toList(growable: false) ??
      const <File>[];

  /// Deletes any leftover `.spool` files in [directory] from earlier runs.
  void purgeStaleFiles() => deleteStaleSpoolFiles(directory);

  /// Spools [header] and [payload] when recorded, or caches kind 0 parameter sets before a recorded key frame.
  Result<bool> record(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.spool.closed',
        message: 'Cannot append to a closed media spool.',
        fix: 'Open a new MediaSpool before recording.',
      );
    }
    if ((header.flags & FrameFlag.recorded) == 0) {
      _pendingParamSets = header.kind == FrameKind.parameterSets
          ? (header: header, payload: Uint8List.fromList(payload))
          : null;
      return const Ok(false);
    }
    if (_stoppedTakes.contains(_activeTake)) {
      _pendingParamSets = null;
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

  /// Drops every indexed entry `<= seq` and deletes each segment whose entries are all acknowledged.
  void ack(int seq) {
    while (_entries.isNotEmpty) {
      final first = _entries.firstKey()!;
      if (first > seq) break;
      final segment = _entries.remove(first)!.segment;
      segment.unackedCount--;
      if (segment.unackedCount <= 0) {
        _dropSegment(segment);
      }
    }
  }

  /// Removes all entries for [take], closes its segment handles, and deletes all its segment files.
  Result<void> markSaved(String take) {
    _entries.removeWhere((_, entry) => entry.take == take);
    _stoppedTakes.remove(take);
    final freed = _takes.remove(take)?.closeAll(deleteFiles: true) ?? 0;
    _totalBytes = (_totalBytes - freed).clamp(0, _totalBytes);
    return const Ok(null);
  }

  /// Reads the exact wire packet (`96-byte header + payload`) for [seq], or `Ok(null)` if not indexed.
  Result<Uint8List?> readPacket(int seq) {
    final entry = _entries[seq];
    if (entry == null) return const Ok(null);
    return switch (entry.segment.readAt(seq, entry.offset, entry.length)) {
      Ok(:final value) => Ok<Uint8List?>(value),
      final Err<Uint8List> err => err.retype(),
    };
  }

  /// Closes all open segment handles, deleting remaining take files when [deleteFiles] is true.
  void close({bool deleteFiles = false}) {
    if (_closed) return;
    _closed = true;
    for (final take in _takes.values) {
      take.closeAll(deleteFiles: deleteFiles);
    }
    _takes.clear();
    _entries.clear();
    _stoppedTakes.clear();
    _pendingParamSets = null;
    _totalBytes = 0;
  }

  Result<void> _append(FrameHeader header, Uint8List payload) {
    final takeSegments = _takes.putIfAbsent(_activeTake, TakeSegments.new);
    if (!takeSegments.spaceChecked) {
      takeSegments.spaceChecked = true;
      final freeReader = _readFreeStorageBytes;
      if (freeReader != null) {
        final spaceErr = checkSpoolFreeSpace(freeReader(), policy, _activeTake);
        if (spaceErr != null) {
          _stoppedTakes.add(_activeTake);
          return spaceErr;
        }
      }
    }
    final packet = encodeMediaPacket(header, payload);
    final capErr = checkSpoolCap(
      _totalBytes,
      packet.length,
      policy,
      _activeTake,
    );
    if (capErr != null) {
      _stoppedTakes.add(_activeTake);
      return capErr;
    }
    try {
      final segment = takeSegments.segmentFor(
        directory: directory,
        take: _activeTake,
        fallbackName: defaultTake,
        segmentBytes: policy.segmentBytes,
        nextPacketLength: packet.length,
      );
      final offset = segment.append(packet);
      _totalBytes += packet.length;
      final previous = _entries[header.seq];
      if (previous != null) {
        previous.segment.unackedCount--;
        if (previous.segment.unackedCount <= 0) _dropSegment(previous.segment);
      }
      _entries[header.seq] = (
        seq: header.seq,
        segment: segment,
        offset: offset,
        length: packet.length,
        captureTimeNs: header.captureTimeNs,
        take: _activeTake,
      );
      segment.unackedCount++;
      return const Ok(null);
    } on Object catch (error) {
      _stoppedTakes.add(_activeTake);
      return Err(
        id: 'link.spool.write',
        message: 'Failed to write seq ${header.seq} to spool: $error',
        fix: 'Free storage space in the app cache folder.',
      );
    }
  }

  void _dropSegment(SpoolSegmentFile segment) {
    final freed = _takes[segment.take]?.remove(segment) ?? 0;
    _totalBytes = (_totalBytes - freed).clamp(0, _totalBytes);
  }
}
