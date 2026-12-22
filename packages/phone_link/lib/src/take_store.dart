import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'aimd_frame.dart';
import 'frame_header.dart';
import 'messages.dart';
import 'protocol.dart';
import 'result.dart';
import 'take_manifest.dart';
import 'take_segment.dart';
import 'take_store_policy.dart';
import 'take_store_recovery.dart';

export 'take_manifest.dart';
export 'take_segment.dart';
export 'take_store_policy.dart';

typedef _LivePacketEntry = ({
  int seq,
  TakeSegmentFile segment,
  int offset,
  int length,
  int captureTimeNs,
  String take,
});

/// One packet read from a stored take for `stream=1` offline upload.
typedef StoredUploadPacket = ({int seq, Uint8List packet, FrameKind kind});

/// Lazy segment-by-segment reader for `stream=1` uploads.
///
/// Opens at most one `.aimf` segment file at a time and reads a single packet
/// on each [nextPacket] call so multi-GB takes stay O(1 packet) in RAM.
final class TakeUploadReader {
  final List<TakeSegmentFile> _segments;
  final int _ackSeq;
  int _segIndex = 0;
  RandomAccessFile? _raf;
  int _offset = 0;
  int _fileLength = 0;
  bool _closed = false;

  TakeUploadReader._(this._segments, this._ackSeq);

  /// Reads the next stored packet with `seq > ackSeq` (with header byte 5 set to
  /// `stream=1`), or `Ok(null)` at end of take.
  Result<StoredUploadPacket?> nextPacket() {
    if (_closed) return const Ok<StoredUploadPacket?>(null);
    while (true) {
      if (_raf == null) {
        if (!_openNextSegment()) {
          return const Ok<StoredUploadPacket?>(null);
        }
      }
      final raf = _raf!;
      final remaining = _fileLength - _offset;
      if (remaining < frameHeaderBytes) {
        _closeCurrentSegment();
        continue;
      }
      try {
        raf.setPositionSync(_offset);
        final headerBytes = raf.readSync(frameHeaderBytes);
        if (headerBytes.length < frameHeaderBytes) {
          _closeCurrentSegment();
          continue;
        }
        final decoded = FrameHeader.decode(headerBytes);
        if (decoded case Err<FrameHeader>()) {
          _closeCurrentSegment();
          continue;
        }
        final header = (decoded as Ok<FrameHeader>).value;
        final packetLen = frameHeaderBytes + header.payloadBytes;
        if (_offset + packetLen > _fileLength) {
          _closeCurrentSegment();
          continue;
        }
        if (header.seq <= _ackSeq) {
          _offset += packetLen;
          continue;
        }
        final packet = Uint8List(packetLen);
        packet.setRange(0, frameHeaderBytes, headerBytes);
        if (header.payloadBytes > 0) {
          final payload = raf.readSync(header.payloadBytes);
          if (payload.length != header.payloadBytes) {
            return Err(
              id: 'link.spool.read',
              message:
                  'Short payload read for seq ${header.seq}: got ${payload.length} of ${header.payloadBytes} bytes.',
              fix: 'Check storage health on the phone.',
            );
          }
          packet.setRange(frameHeaderBytes, packetLen, payload);
        }
        packet[5] = uploadMediaStream;
        _offset += packetLen;
        return Ok<StoredUploadPacket?>((
          seq: header.seq,
          packet: packet,
          kind: header.kind,
        ));
      } on Object catch (error) {
        return Err(
          id: 'link.spool.read',
          message: 'Failed reading upload packet at offset $_offset: $error',
          fix: 'Check storage permissions and health.',
        );
      }
    }
  }

  /// Closes any open segment file handle.
  void close() {
    _closed = true;
    _closeCurrentSegment();
  }

  bool _openNextSegment() {
    while (_segIndex < _segments.length) {
      final seg = _segments[_segIndex++];
      if (seg.lastSeq > 0 && seg.lastSeq <= _ackSeq) continue;
      if (!seg.file.existsSync()) continue;
      seg.flush();
      _fileLength = seg.file.lengthSync();
      if (_fileLength < frameHeaderBytes) continue;
      _raf = seg.file.openSync(mode: FileMode.read);
      _offset = 0;
      return true;
    }
    return false;
  }

  void _closeCurrentSegment() {
    final raf = _raf;
    _raf = null;
    _offset = 0;
    _fileLength = 0;
    if (raf != null) {
      try {
        raf.closeSync();
      } on Object {
        // Best-effort close.
      }
    }
  }
}

final RegExp _unsafeFolderChars = RegExp(r'[^A-Za-z0-9._-]');

/// Unified persistent on-disk store for live and offline recorded takes.
///
/// Each take lives in `<root>/<takeId>/` with an atomic `manifest.json` and
/// 16 MB `.aimf` segments (`0000.aimf`, `0001.aimf`, ...) holding verbatim
/// `96-byte AIMF v2 header + Annex B` records.
final class TakeStore {
  /// Fallback take ID used when recorded frames arrive before [startTake].
  static const String defaultTake = 'take';

  /// Root directory holding `<takeId>/` subdirectories.
  final Directory rootDir;

  /// Segment size, retention tier thresholds, and drain batch budget.
  final TakeStorePolicy policy;

  final int? Function()? _readFreeStorageBytes;
  final DateTime Function() _nowUtc;
  final void Function(String take)? _onLowStorageStop;
  final void Function()? _onTakesChanged;

  final Map<String, StoredTake> _takes;
  final SplayTreeMap<int, _LivePacketEntry> _unacked =
      SplayTreeMap<int, _LivePacketEntry>();
  final Set<String> _stoppedTakes = <String>{};
  String _activeTake = defaultTake;
  ({FrameHeader header, Uint8List payload})? _pendingParamSets;
  bool _lowStorageSignaled = false;
  bool _closed = false;

  TakeStore._({
    required this.rootDir,
    required this.policy,
    required this._readFreeStorageBytes,
    required this._nowUtc,
    required this._onLowStorageStop,
    required this._onTakesChanged,
    required this._takes,
  });

  /// Opens [rootDir], recovering any existing takes, truncating torn trailing
  /// `.aimf` packets, and deleting takes marked `savedOnPc: true`.
  static TakeStore open(
    Directory rootDir, {
    TakeStorePolicy policy = const TakeStorePolicy(),
    int? Function()? readFreeStorageBytes,
    DateTime Function()? nowUtc,
    void Function(String take)? onLowStorageStop,
    void Function()? onTakesChanged,
  }) {
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }
    final takes = recoverTakeStoreDirectory(rootDir);
    return TakeStore._(
      rootDir: rootDir,
      policy: policy,
      readFreeStorageBytes: readFreeStorageBytes,
      nowUtc: nowUtc ?? () => DateTime.now().toUtc(),
      onLowStorageStop: onLowStorageStop,
      onTakesChanged: onTakesChanged,
      takes: takes,
    );
  }

  /// Currently active take ID receiving [record] calls.
  String get activeTake => _activeTake;

  /// Number of unacknowledged live media messages currently indexed.
  int get length => _unacked.length;

  /// Whether no unacknowledged live media messages remain.
  bool get isEmpty => _unacked.isEmpty;

  /// Total bytes currently held on disk across all stored takes.
  int get totalBytes =>
      _takes.values.fold<int>(0, (sum, t) => sum + t.manifest.bytes);

  /// Capture time span in seconds between newest and oldest unacknowledged live messages.
  double get spoolSeconds {
    if (_unacked.isEmpty) return 0.0;
    final oldestNs = _unacked[_unacked.firstKey()!]!.captureTimeNs;
    final newestNs = _unacked[_unacked.lastKey()!]!.captureTimeNs;
    final deltaNs = newestNs - oldestNs;
    return deltaNs <= 0 ? 0.0 : deltaNs / 1e9;
  }

  /// Whether [seq] is currently indexed as an unacknowledged live packet.
  bool containsSeq(int seq) => _unacked.containsKey(seq);

  /// Smallest unacknowledged live sequence number strictly greater than [seq], or null.
  int? firstSeqAfter(int seq) => _unacked.firstKeyAfter(seq);

  /// Wire byte length of unacknowledged live [seq], or null when not indexed.
  int? packetLength(int seq) => _unacked[seq]?.length;

  /// Whether recording/spooling stopped for [take] due to low storage or write error.
  bool isTakeStopped(String take) => _stoppedTakes.contains(take);

  /// Manifest for [take], or null when absent.
  TakeManifest? manifestFor(String take) => _takes[take]?.manifest;

  /// Backing directory for [take], or null when absent.
  Directory? directoryFor(String take) => _takes[take]?.directory;

  /// Active `.aimf` segment files currently on disk for [take].
  List<File> filesForTake(String take) =>
      _takes[take]?.segments.map((s) => s.file).toList(growable: false) ??
      const <File>[];

  /// All stored takes eligible for offline upload (excluding actively recording live takes).
  List<TakeManifest> listTakes({bool includeActiveLive = false}) {
    final result = <TakeManifest>[];
    for (final stored in _takes.values) {
      if (stored.manifest.savedOnPc) continue;
      if (!includeActiveLive && stored.isLive) continue;
      result.add(stored.manifest);
    }
    result.sort((a, b) => a.createdUtc.compareTo(b.createdUtc));
    return result;
  }

  /// Builds a Protocol v2 [TakesListMessage] of all stored takes available for upload.
  TakesListMessage buildTakesList({bool includeActiveLive = false}) =>
      TakesListMessage(
        takes: listTakes(includeActiveLive: includeActiveLive)
            .map((m) => m.toSummary())
            .toList(growable: false),
      );

  /// Builds a Protocol v2 [UploadMetaMessage] for [take].
  Result<UploadMetaMessage> buildUploadMeta(
    String take, {
    HelloMessage? fallbackHello,
    SettingsMessage? fallbackSettings,
  }) {
    final stored = _takes[take];
    if (stored == null) {
      return Err(
        id: 'phone.upload.missing',
        message: 'Take $take was not found in local storage.',
        fix: 'Refresh the takes list and pick an available take.',
      );
    }
    return stored.manifest.toUploadMeta(
      fallbackHello: fallbackHello,
      fallbackSettings: fallbackSettings,
    );
  }

  /// Starts or resumes [take] with captured device and camera metadata.
  Result<void> startTake(
    String take, {
    HelloMessage? hello,
    SettingsMessage? settings,
    String? lens,
    String? facing,
    int? sensorOrientationDeg,
    int? widthPx,
    int? heightPx,
    int? fps,
    bool isLive = true,
  }) {
    if (_closed) {
      return const Err(
        id: 'link.spool.closed',
        message: 'Cannot start a take on a closed TakeStore.',
        fix: 'Open a new TakeStore before recording.',
      );
    }
    final name = take.isEmpty ? defaultTake : take;
    final existing = _takes[name];
    if (existing != null && existing.manifest.complete) {
      return Err(
        id: 'phone.store.completed',
        message: 'Take $name is already complete and cannot be reopened.',
        fix: 'Start a new take ID instead of reusing a completed take.',
      );
    }
    _activeTake = name;
    _lowStorageSignaled = false;
    if (existing != null) {
      existing.isLive = isLive;
      existing.manifest = existing.manifest.copyWith(
        hello: hello,
        settings: settings,
        lens: lens,
        facing: facing,
        sensorOrientationDeg: sensorOrientationDeg,
        widthPx: widthPx,
        heightPx: heightPx,
        fps: fps,
      );
      return writeManifestAtomic(existing.directory, existing.manifest);
    }
    final resolvedLens =
        lens ?? settings?.lens ?? hello?.lenses.firstOrNull?.id ?? 'back-wide';
    final matchedLens = hello?.lenses
        .where((l) => l.id == resolvedLens)
        .firstOrNull;
    final resolvedFacing = facing ?? matchedLens?.position ?? 'back';
    final resolvedOrientation =
        sensorOrientationDeg ??
        matchedLens?.sensorOrientationDeg ??
        (resolvedFacing == 'front' ? 270 : 90);
    final dir = _takeDirectory(name);
    final manifest = TakeManifest(
      take: name,
      createdUtc: formatUtcIso(_nowUtc()),
      lens: resolvedLens,
      facing: resolvedFacing,
      sensorOrientationDeg: resolvedOrientation,
      widthPx: widthPx ?? settings?.widthPx ?? 0,
      heightPx: heightPx ?? settings?.heightPx ?? 0,
      fps: fps ?? settings?.fps ?? 0,
      frames: 0,
      durationS: 0.0,
      bytes: 0,
      lastSeq: 0,
      ackSeq: 0,
      prunedThroughSeq: 0,
      complete: false,
      savedOnPc: false,
      hello: hello,
      settings: settings,
      segments: const <String>[],
    );
    final stored = StoredTake(
      directory: dir,
      manifest: manifest,
      segments: <TakeSegmentFile>[],
      nextSegmentIndex: 0,
      isLive: isLive,
    );
    _takes[name] = stored;
    return writeManifestAtomic(dir, manifest);
  }

  /// Appends [header] + [payload] when recorded, caching preceding kind-0 parameter sets.
  Result<bool> record(FrameHeader header, Uint8List payload) {
    if (_closed) {
      return const Err(
        id: 'link.spool.closed',
        message: 'Cannot append to a closed TakeStore.',
        fix: 'Open a new TakeStore before recording.',
      );
    }
    if ((header.flags & FrameFlag.recorded) == 0) {
      if (header.kind == FrameKind.depth) {
        return const Ok(false);
      }
      _pendingParamSets = header.kind == FrameKind.parameterSets
          ? (header: header, payload: Uint8List.fromList(payload))
          : null;
      return const Ok(false);
    }
    if (_stoppedTakes.contains(_activeTake)) {
      _pendingParamSets = null;
      return const Ok(false);
    }
    if (header.kind == FrameKind.depth) {
      final stored = _takes[_activeTake];
      if (stored == null || stored.manifest.frames == 0) {
        return const Ok(false);
      }
      if (_append(header, payload) case final Err<void> err) {
        return err.retype();
      }
      return const Ok(true);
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

  /// Checks current free storage against retention tiers (call on 1 Hz tick and segment roll).
  ///
  /// When in [StorageTier.pruneAcked] during a live take, prunes fully-acked head
  /// segments immediately. When in [StorageTier.lowSpaceStop], signals auto-stop once.
  StorageTier checkStorage() {
    final tier = classifyStorageTier(_readFreeStorageBytes?.call(), policy);
    final current = _takes[_activeTake];
    if (tier == StorageTier.pruneAcked && current != null && current.isLive) {
      _pruneAckedHeadSegments(current);
    } else if (tier == StorageTier.lowSpaceStop &&
        current != null &&
        current.isLive &&
        !_lowStorageSignaled) {
      _lowStorageSignaled = true;
      _onLowStorageStop?.call(current.manifest.take);
    }
    return tier;
  }

  /// Marks all live packets `<= seq` acknowledged by the PC.
  ///
  /// Drops `<= seq` from the unacknowledged live index (so `spoolSeconds` falls
  /// to `0.0`), updates `ackSeq`, and prunes fully-acked head segments only when
  /// free storage is in the 512 MB..2 GB [StorageTier.pruneAcked] tier.
  void ack(int seq, {String? take}) {
    final targetName = (take != null && take.isNotEmpty) ? take : _activeTake;
    final stored = _takes[targetName];
    if (stored != null && seq > stored.manifest.ackSeq) {
      stored.manifest = stored.manifest.copyWith(ackSeq: seq);
    }
    while (_unacked.isNotEmpty) {
      final first = _unacked.firstKey()!;
      if (first > seq) break;
      final entry = _unacked.remove(first)!;
      final entryTake = _takes[entry.take];
      if (entryTake != null && seq > entryTake.manifest.ackSeq) {
        entryTake.manifest = entryTake.manifest.copyWith(ackSeq: seq);
      }
    }
    if (stored != null && stored.isLive) {
      final tier = classifyStorageTier(_readFreeStorageBytes?.call(), policy);
      if (tier == StorageTier.pruneAcked) {
        _pruneAckedHeadSegments(stored);
      }
    }
  }

  /// Marks [take] finished (no longer actively recording), flushes handles, and updates `manifest.json`.
  Result<void> finishTake(String take, {bool complete = true}) {
    final stored = _takes[take];
    if (stored == null) return const Ok(null);
    stored.isLive = false;
    stored.closeHandles();
    stored.manifest = stored.manifest.copyWith(complete: complete);
    final res = writeManifestAtomic(stored.directory, stored.manifest);
    _onTakesChanged?.call();
    return res;
  }

  /// Reconciles live takes against the PC's [activeTake] from `welcome`.
  ///
  /// Finishes any other active live take as interrupted (`complete: false`) so
  /// it becomes visible in [listTakes], and evicts unacknowledged live packets
  /// belonging to takes other than [activeTake] so abandoned frames do not
  /// drain onto `stream=0` or pin [spoolSeconds].
  List<String> reconcileActiveTake(String? activeTake) {
    final stale = _takes.values
        .where((t) => t.isLive && t.manifest.take != activeTake)
        .map((t) => t.manifest.take)
        .toList(growable: false);
    for (final id in stale) {
      finishTake(id, complete: false);
    }
    _unacked.removeWhere((_, entry) => entry.take != activeTake);
    return stale;
  }

  /// Marks [take] saved on the PC, closes its handles, and deletes `<root>/<take>/`.
  Result<void> markSaved(String take) {
    _unacked.removeWhere((_, entry) => entry.take == take);
    _stoppedTakes.remove(take);
    final stored = _takes.remove(take);
    if (stored == null) return const Ok(null);
    stored.isLive = false;
    stored.closeHandles();
    writeManifestAtomic(
      stored.directory,
      stored.manifest.copyWith(savedOnPc: true),
    );
    deleteTakeDirectoryBestEffort(stored.directory);
    _onTakesChanged?.call();
    return const Ok(null);
  }

  /// Deletes every take named in [savedTakes] (from `welcome.savedTakes`).
  List<String> reconcileSavedTakes(List<String> savedTakes) {
    final deleted = <String>[];
    for (final take in savedTakes) {
      if (_takes.containsKey(take)) {
        markSaved(take);
        deleted.add(take);
      }
    }
    return deleted;
  }

  /// Reads the exact wire packet (`96-byte header + payload`) for unacknowledged live [seq].
  Result<Uint8List?> readPacket(int seq) {
    final entry = _unacked[seq];
    if (entry == null) return const Ok(null);
    return switch (entry.segment.readAt(seq, entry.offset, entry.length)) {
      Ok(:final value) => Ok<Uint8List?>(value),
      final Err<Uint8List> err => err.retype(),
    };
  }

  /// Opens a lazy segment-by-segment [TakeUploadReader] for [take] from `ackSeq + 1`.
  ///
  /// Refuses with `phone.upload.pruned` when [ackSeq] falls below
  /// `manifest.prunedThroughSeq` so headless mid-GOP tails are never streamed.
  Result<TakeUploadReader> openUploadReader(String take, {int ackSeq = 0}) {
    final stored = _takes[take];
    if (stored == null) {
      return Err(
        id: 'phone.upload.missing',
        message: 'Take $take was not found in local storage.',
        fix: 'Refresh the takes list and pick an available take.',
      );
    }
    if (ackSeq < stored.manifest.prunedThroughSeq) {
      return Err(
        id: 'phone.upload.pruned',
        message:
            'Take $take was pruned through seq ${stored.manifest.prunedThroughSeq}; cannot upload from seq $ackSeq.',
        fix:
            'Resume from seq ${stored.manifest.prunedThroughSeq} or re-record the take.',
      );
    }
    for (final seg in stored.segments) {
      seg.flush();
    }
    return Ok(
      TakeUploadReader._(List<TakeSegmentFile>.of(stored.segments), ackSeq),
    );
  }

  /// Convenience helper reading all remaining upload packets of [take] via [openUploadReader].
  Result<List<StoredUploadPacket>> readUploadPackets(
    String take, {
    int ackSeq = 0,
  }) {
    final readerRes = openUploadReader(take, ackSeq: ackSeq);
    if (readerRes case final Err<TakeUploadReader> err) return err.retype();
    final reader = (readerRes as Ok<TakeUploadReader>).value;
    final packets = <StoredUploadPacket>[];
    try {
      while (true) {
        switch (reader.nextPacket()) {
          case Ok(value: final StoredUploadPacket pkt):
            packets.add(pkt);
          case Ok():
            return Ok(packets);
          case final Err<StoredUploadPacket?> err:
            return err.retype();
        }
      }
    } finally {
      reader.close();
    }
  }

  /// Flushes manifests and closes all open file handles without deleting persistent takes.
  void close() {
    if (_closed) return;
    _closed = true;
    for (final stored in _takes.values) {
      stored.closeHandles();
      writeManifestAtomic(stored.directory, stored.manifest);
    }
    _unacked.clear();
    _stoppedTakes.clear();
    _pendingParamSets = null;
  }

  Result<void> _append(FrameHeader header, Uint8List payload) {
    var stored = _takes[_activeTake];
    if (stored == null) {
      final started = startTake(_activeTake, isLive: true);
      if (started case final Err<void> err) {
        _stoppedTakes.add(_activeTake);
        return err;
      }
      stored = _takes[_activeTake]!;
    }
    if (stored.manifest.complete) {
      return Err(
        id: 'phone.store.completed',
        message:
            'Take ${stored.manifest.take} is already complete and cannot accept frames.',
        fix: 'Start a new take ID before recording again.',
      );
    }
    final packet = encodeMediaPacket(header, payload);
    final needsRoll =
        stored.segments.isEmpty ||
        (stored.segments.last.byteLength > 0 &&
            stored.segments.last.byteLength + packet.length >
                policy.segmentBytes);
    if (needsRoll) {
      final tier = checkStorage();
      if (tier == StorageTier.lowSpaceStop) {
        _stoppedTakes.add(_activeTake);
        return _lowSpaceError(_activeTake);
      }
    }
    try {
      TakeSegmentFile segment;
      var rolled = false;
      if (needsRoll) {
        if (stored.segments.isNotEmpty) {
          stored.segments.last
            ..flush()
            ..close();
        }
        segment = TakeSegmentFile.create(
          stored.directory,
          stored.nextSegmentIndex++,
        );
        stored.segments.add(segment);
        rolled = true;
      } else {
        segment = stored.segments.last;
      }
      final offset = segment.append(header.seq, packet);
      final isVideo =
          header.kind == FrameKind.key || header.kind == FrameKind.delta;
      final isDepth = header.kind == FrameKind.depth;
      if (isVideo) {
        stored.firstCaptureTimeNs ??= header.captureTimeNs;
        stored.lastCaptureTimeNs = header.captureTimeNs;
      }
      final nextFrames = stored.manifest.frames + (isVideo ? 1 : 0);
      final nextDepthFrames = stored.manifest.depthFrames + (isDepth ? 1 : 0);
      String? detectedDepthKind;
      if (isDepth && stored.manifest.depthKind == null) {
        if (AimdHeader.decode(payload) case Ok(:final value)) {
          detectedDepthKind = value.sourceKind.nameWire;
        }
      }
      final nextBytes = stored.manifest.bytes + packet.length;
      final nextLastSeq = header.seq > stored.manifest.lastSeq
          ? header.seq
          : stored.manifest.lastSeq;
      final nextComplete =
          stored.manifest.complete || header.kind == FrameKind.endOfTake;
      final nextDuration = _durationFor(stored, nextFrames);
      stored.manifest = stored.manifest.copyWith(
        widthPx: isVideo && header.widthPx > 0 ? header.widthPx : null,
        heightPx: isVideo && header.heightPx > 0 ? header.heightPx : null,
        frames: nextFrames,
        depthFrames: nextDepthFrames,
        depthKind: detectedDepthKind,
        durationS: nextDuration,
        bytes: nextBytes,
        lastSeq: nextLastSeq,
        complete: nextComplete,
        segments: stored.segments.map((s) => s.name).toList(growable: false),
      );
      _unacked[header.seq] = (
        seq: header.seq,
        segment: segment,
        offset: offset,
        length: packet.length,
        captureTimeNs: header.captureTimeNs,
        take: _activeTake,
      );
      if (rolled || header.kind == FrameKind.endOfTake) {
        writeManifestAtomic(stored.directory, stored.manifest);
      }
      return const Ok(null);
    } on Object catch (error) {
      _stoppedTakes.add(_activeTake);
      return Err(
        id: 'link.spool.write',
        message: 'Failed to write seq ${header.seq} to take store: $error',
        fix: 'Free storage space on the phone.',
      );
    }
  }

  void _pruneAckedHeadSegments(StoredTake stored) {
    final ackSeq = stored.manifest.ackSeq;
    var prunedSeq = stored.manifest.prunedThroughSeq;
    var freedBytes = 0;
    var changed = false;
    while (stored.segments.length > 1) {
      final head = stored.segments.first;
      if (head.lastSeq == 0 || head.lastSeq > ackSeq) break;
      stored.segments.removeAt(0);
      freedBytes += head.byteLength;
      if (head.lastSeq > prunedSeq) prunedSeq = head.lastSeq;
      head.closeAndDelete();
      changed = true;
    }
    if (!changed) return;
    final nextBytes = (stored.manifest.bytes - freedBytes).clamp(
      0,
      stored.manifest.bytes,
    );
    stored.manifest = stored.manifest.copyWith(
      bytes: nextBytes,
      prunedThroughSeq: prunedSeq,
      segments: stored.segments.map((s) => s.name).toList(growable: false),
    );
    writeManifestAtomic(stored.directory, stored.manifest);
  }

  Directory _takeDirectory(String take) {
    final safe = take.replaceAll(_unsafeFolderChars, '_');
    if (safe == take && safe.isNotEmpty) {
      return Directory('${rootDir.path}${Platform.pathSeparator}$safe');
    }
    final hash = take.codeUnits.fold<int>(
      0x811c9dc5,
      (h, c) => ((h ^ c) * 0x01000193) & 0xFFFFFFFF,
    );
    final prefix = safe.isEmpty ? defaultTake : safe;
    return Directory(
      '${rootDir.path}${Platform.pathSeparator}${prefix}_${hash.toRadixString(16)}',
    );
  }

  double _durationFor(StoredTake stored, int frames) {
    final first = stored.firstCaptureTimeNs;
    final last = stored.lastCaptureTimeNs;
    if (first != null && last != null && last > first) {
      return (last - first) / 1e9;
    }
    if (frames > 0 && stored.manifest.fps > 0) {
      return frames / stored.manifest.fps;
    }
    return stored.manifest.durationS;
  }

  Err<void> _lowSpaceError(String take) {
    final freeBytes = _readFreeStorageBytes?.call() ?? 0;
    final freeMb = (freeBytes / (1024 * 1024)).floor();
    final needMb = (policy.stopThresholdBytes / (1024 * 1024)).ceil();
    return Err(
      id: 'link.storage.low',
      message:
          'Only $freeMb MB free; need at least $needMb MB to keep recording $take.',
      fix: 'Free storage space on the phone before recording again.',
    );
  }
}
