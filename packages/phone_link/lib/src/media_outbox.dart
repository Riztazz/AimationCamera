import 'dart:collection';
import 'dart:typed_data';

import 'frame_header.dart';
import 'live_preview_ring.dart';
import 'result.dart';
import 'take_store.dart';

/// Writes and flushes one bounded batch of encoded binary media packets with backpressure.
typedef AsyncMediaBatchWriter = Future<Result<void>> Function(
  List<Uint8List> batch,
);

/// Coordinates persistent [TakeStore] recording, backpressured resend from `ackSeq + 1`,
/// and a bounded 4-frame [LivePreviewRing] for unrecorded preview frames.
final class MediaOutbox {
  /// Optional persistent disk store for recorded messages.
  final TakeStore? store;

  /// Maximum bytes read from disk and held in flight per socket flush during drain.
  final int drainBudgetBytes;

  /// Bounded ring buffer for unrecorded H.264 preview packets (default 4 frames).
  final LivePreviewRing previewRing;

  /// Dedicated 1-slot drop-oldest buffer for idle preview depth packets so depth never evicts H.264 preview frames.
  ({int seq, Uint8List packet})? _latestPreviewDepth;
  int _droppedPreviewDepthCount = 0;

  /// Fallback FIFO for recorded packets when no [store] is attached.
  final ListQueue<({int seq, Uint8List packet})> _unspooledRecorded =
      ListQueue<({int seq, Uint8List packet})>();

  /// Bounded in-memory cache for just-encoded live recorded packets so live
  /// sending avoids an immediate disk seek+read after writing to [store].
  final Map<int, Uint8List> _liveRecordedCache = <int, Uint8List>{};
  int _liveRecordedCacheBytes = 0;

  bool _buffering = false;
  int _lastSentSeq = 0;

  /// Creates an outbox backed by [store] and a bounded [LivePreviewRing].
  MediaOutbox({
    this.store,
    this.drainBudgetBytes = defaultDrainBudgetBytes,
    int livePreviewCapacity = defaultLivePreviewCapacity,
  }) : previewRing = LivePreviewRing(capacity: livePreviewCapacity);

  /// Whether live sends are currently queued behind a pending reconnect `welcome` or spool drain.
  bool get isBuffering => _buffering;

  /// Number of unrecorded preview packets currently held in [previewRing].
  int get queuedLiveCount => previewRing.length;

  /// Total older preview packets evicted because [previewRing] was full.
  int get droppedPreviewCount => previewRing.droppedCount;

  /// Total older idle preview depth packets replaced in the 1-slot depth buffer.
  int get droppedPreviewDepthCount => _droppedPreviewDepthCount;

  /// Whether an idle preview depth packet is currently queued.
  bool get hasPreviewDepth => _latestPreviewDepth != null;

  /// Whether any recorded or preview packets are waiting to be flushed to `/media`.
  bool get hasPendingPackets =>
      previewRing.isNotEmpty ||
      _latestPreviewDepth != null ||
      _unspooledRecorded.isNotEmpty ||
      (store?.firstSeqAfter(_lastSentSeq) != null);

  /// Records [header] + [payload] into [store] when recorded, and queues it for async `/media` write.
  ///
  /// When [connected] is false, unrecorded preview frames are dropped immediately
  /// while recorded frames remain safely persisted in [store].
  /// Spool/store errors are reported via [onStoreError] without blocking live delivery.
  void enqueue(
    FrameHeader header,
    Uint8List payload, {
    required bool connected,
    void Function(Err<Object?> err)? onStoreError,
  }) {
    var stored = false;
    final activeStore = store;
    if (activeStore != null) {
      switch (activeStore.record(header, payload)) {
        case Ok(:final value):
          stored = value;
        case final Err<bool> err:
          onStoreError?.call(err.retype());
      }
    }
    if (!connected) {
      return;
    }
    if (stored) {
      if (!_buffering) {
        final packet = encodeMediaPacket(header, payload);
        if (_liveRecordedCacheBytes + packet.length <= drainBudgetBytes) {
          _liveRecordedCache[header.seq] = packet;
          _liveRecordedCacheBytes += packet.length;
        }
      }
      return;
    }
    final packet = encodeMediaPacket(header, payload);
    if ((header.flags & FrameFlag.recorded) != 0) {
      if (activeStore != null && header.kind == FrameKind.depth) {
        return;
      }
      _unspooledRecorded.addLast((seq: header.seq, packet: packet));
    } else if (header.kind == FrameKind.depth) {
      if (_latestPreviewDepth != null) {
        _droppedPreviewDepthCount++;
      }
      _latestPreviewDepth = (seq: header.seq, packet: packet);
    } else {
      previewRing.push(header.seq, packet);
    }
  }

  /// Drops queued unrecorded preview frames and holds sends until the next `welcome` drain finishes.
  void onDisconnected() {
    previewRing.clear();
    _latestPreviewDepth = null;
    _unspooledRecorded.clear();
    _liveRecordedCache.clear();
    _liveRecordedCacheBytes = 0;
    _buffering = true;
  }

  /// Drops cached live packets that were evicted from [store] during `welcome` reconciliation.
  void pruneLiveRecordedCache() {
    final activeStore = store;
    if (activeStore == null || _liveRecordedCache.isEmpty) return;
    _liveRecordedCache.removeWhere((seq, packet) {
      if (activeStore.containsSeq(seq)) return false;
      _liveRecordedCacheBytes = (_liveRecordedCacheBytes - packet.length).clamp(
        0,
        _liveRecordedCacheBytes,
      );
      return true;
    });
  }

  /// Applies [ackSeq] to [store] and drains stored + preview packets in ascending `seq` order with backpressure.
  Future<Result<void>> drainOnWelcome(
    int ackSeq, {
    required AsyncMediaBatchWriter writeBatch,
    required bool Function() isCancelled,
    void Function(Err<Object?> err)? onStoreError,
  }) async {
    store?.ack(ackSeq);
    if (!_buffering) {
      return const Ok(null);
    }
    _lastSentSeq = ackSeq;
    while (!isCancelled()) {
      final batch = nextBatch(onStoreError: onStoreError);
      if (batch.isEmpty) {
        _buffering = false;
        return const Ok(null);
      }
      final sent = await writeBatch(batch);
      if (sent case final Err<void> err) {
        return err;
      }
    }
    return const Ok(null);
  }

  /// Pulls the next bounded batch (up to [drainBudgetBytes]) in strict ascending `seq` order.
  List<Uint8List> nextBatch({void Function(Err<Object?> err)? onStoreError}) {
    final batch = <Uint8List>[];
    var batchBytes = 0;
    final budget = drainBudgetBytes > 0 ? drainBudgetBytes : 1;
    while (true) {
      previewRing.dropThrough(_lastSentSeq);
      if (_latestPreviewDepth != null &&
          _latestPreviewDepth!.seq <= _lastSentSeq) {
        _latestPreviewDepth = null;
      }
      while (_unspooledRecorded.isNotEmpty &&
          _unspooledRecorded.first.seq <= _lastSentSeq) {
        _unspooledRecorded.removeFirst();
      }
      final nextStoreSeq = store?.firstSeqAfter(_lastSentSeq);
      final nextRecSeq = _unspooledRecorded.isEmpty
          ? null
          : _unspooledRecorded.first.seq;
      final nextPreviewSeq = previewRing.first?.seq;
      final nextDepthSeq = _latestPreviewDepth?.seq;

      final candidate = _minSeq4(
        nextStoreSeq,
        nextRecSeq,
        nextPreviewSeq,
        nextDepthSeq,
      );
      if (candidate == null) break;

      final fromStore = nextStoreSeq != null && nextStoreSeq == candidate;
      final fromRec =
          !fromStore && nextRecSeq != null && nextRecSeq == candidate;
      final fromDepth =
          !fromStore &&
          !fromRec &&
          nextDepthSeq != null &&
          nextDepthSeq == candidate;
      final nextLength = fromStore
          ? (store!.packetLength(nextStoreSeq) ?? 0)
          : fromRec
          ? _unspooledRecorded.first.packet.length
          : fromDepth
          ? _latestPreviewDepth!.packet.length
          : previewRing.first!.packet.length;
      if (batch.isNotEmpty && batchBytes + nextLength > budget) {
        break;
      }

      if (fromStore) {
        if (nextPreviewSeq == nextStoreSeq) previewRing.removeFirst();
        if (nextDepthSeq == nextStoreSeq) _latestPreviewDepth = null;
        if (nextRecSeq == nextStoreSeq) _unspooledRecorded.removeFirst();
        final cached = _liveRecordedCache.remove(nextStoreSeq);
        if (cached != null) {
          _liveRecordedCacheBytes = (_liveRecordedCacheBytes - cached.length)
              .clamp(0, _liveRecordedCacheBytes);
          _lastSentSeq = nextStoreSeq;
          batch.add(cached);
          batchBytes += cached.length;
        } else {
          final read = store!.readPacket(nextStoreSeq);
          _lastSentSeq = nextStoreSeq;
          switch (read) {
            case Ok(value: final Uint8List packet):
              batch.add(packet);
              batchBytes += packet.length;
            case Ok():
              break;
            case final Err<Uint8List?> err:
              onStoreError?.call(err.retype());
          }
        }
      } else if (fromRec) {
        final item = _unspooledRecorded.removeFirst();
        if (nextPreviewSeq == item.seq) previewRing.removeFirst();
        if (nextDepthSeq == item.seq) _latestPreviewDepth = null;
        _lastSentSeq = item.seq;
        batch.add(item.packet);
        batchBytes += item.packet.length;
      } else if (fromDepth) {
        final item = _latestPreviewDepth!;
        _latestPreviewDepth = null;
        if (nextPreviewSeq == item.seq) previewRing.removeFirst();
        _lastSentSeq = item.seq;
        batch.add(item.packet);
        batchBytes += item.packet.length;
      } else {
        final item = previewRing.removeFirst();
        _lastSentSeq = item.seq;
        batch.add(item.packet);
        batchBytes += item.packet.length;
      }
      if (batchBytes >= budget) {
        break;
      }
    }
    return batch;
  }
}

int? _minSeq4(int? a, int? b, int? c, int? d) {
  int? best;
  if (a != null) best = a;
  if (b != null && (best == null || b < best)) best = b;
  if (c != null && (best == null || c < best)) best = c;
  if (d != null && (best == null || d < best)) best = d;
  return best;
}
