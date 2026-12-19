import 'dart:collection';
import 'dart:typed_data';

import 'frame_header.dart';
import 'link_config.dart';
import 'result.dart';
import 'spool.dart';

/// Writes one encoded binary media packet (`96-byte header + payload`) to the active socket.
typedef MediaPacketWriter = Result<void> Function(Uint8List packet);

/// Writes and flushes one bounded batch of encoded binary media packets with backpressure.
typedef AsyncMediaBatchWriter = Future<Result<void>> Function(
  List<Uint8List> batch,
);

/// Coordinates spooling, backpressured resend from `ackSeq + 1`, and live queuing behind the spool.
///
/// While connected and live, messages go straight to the socket after spooling
/// recorded ones. A spool failure reports through `onSpoolError` without
/// blocking live delivery. After a drop, recorded messages spool to disk and
/// unrecorded preview messages are dropped. On `welcome`, [drainOnWelcome]
/// reads at most [drainBudgetBytes] at a time using O(log n) next-key lookup
/// and awaits each batch flush before reading more, preserving strict `seq`
/// order for live frames that arrive mid-drain.
final class MediaOutbox {
  /// Optional disk spool for recorded messages.
  final MediaSpool? spool;

  /// Maximum bytes read from disk and held in flight per socket flush during drain.
  final int drainBudgetBytes;

  final ListQueue<({int seq, Uint8List packet})> _liveQueue =
      ListQueue<({int seq, Uint8List packet})>();
  bool _buffering = false;
  int _lastSentSeq = 0;

  /// Creates an outbox backed by [spool], if any.
  MediaOutbox({this.spool, this.drainBudgetBytes = defaultDrainBudgetBytes});

  /// Whether live sends are currently queued behind a pending reconnect `welcome` or spool drain.
  bool get isBuffering => _buffering;

  /// Number of unrecorded live packets currently queued behind the spool.
  int get queuedLiveCount => _liveQueue.length;

  /// Records [header] + [payload] in [spool] when recorded, and sends or queues it according to state.
  ///
  /// Spool errors are reported via [onSpoolError] and never fail live sending.
  /// Returns `Err` only when [writeSocket] itself fails.
  Result<void> send(
    FrameHeader header,
    Uint8List payload, {
    required bool connected,
    required MediaPacketWriter writeSocket,
    void Function(Err<Object?> err)? onSpoolError,
  }) {
    var spooled = false;
    final activeSpool = spool;
    if (activeSpool != null) {
      switch (activeSpool.record(header, payload)) {
        case Ok(:final value):
          spooled = value;
        case final Err<bool> err:
          onSpoolError?.call(err.retype());
      }
    }
    if (!connected) {
      return const Ok(null);
    }
    if (_buffering) {
      if (!spooled) {
        _liveQueue.addLast((
          seq: header.seq,
          packet: encodeMediaPacket(header, payload),
        ));
      }
      return const Ok(null);
    }
    final packet = encodeMediaPacket(header, payload);
    final sent = writeSocket(packet);
    if (sent is Ok<void>) {
      _lastSentSeq = header.seq;
    }
    return sent;
  }

  /// Drops queued unrecorded preview frames and holds sends until the next `welcome` drain finishes.
  void onDisconnected() {
    _liveQueue.clear();
    _buffering = true;
  }

  /// Applies [ackSeq] to [spool] and drains spooled + live packets in ascending `seq` order with backpressure.
  Future<Result<void>> drainOnWelcome(
    int ackSeq, {
    required AsyncMediaBatchWriter writeBatch,
    required bool Function() isCancelled,
    void Function(Err<Object?> err)? onSpoolError,
  }) async {
    spool?.ack(ackSeq);
    if (!_buffering) {
      return const Ok(null);
    }
    _lastSentSeq = ackSeq;
    while (!isCancelled()) {
      final batch = _nextBatch(onSpoolError);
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

  List<Uint8List> _nextBatch(void Function(Err<Object?> err)? onSpoolError) {
    final batch = <Uint8List>[];
    var batchBytes = 0;
    final budget = drainBudgetBytes > 0 ? drainBudgetBytes : 1;
    while (true) {
      while (_liveQueue.isNotEmpty && _liveQueue.first.seq <= _lastSentSeq) {
        _liveQueue.removeFirst();
      }
      final nextSpoolSeq = spool?.firstSeqAfter(_lastSentSeq);
      final nextLiveSeq = _liveQueue.isEmpty ? null : _liveQueue.first.seq;
      if (nextSpoolSeq == null && nextLiveSeq == null) {
        break;
      }
      final useSpool =
          nextSpoolSeq != null &&
          (nextLiveSeq == null || nextSpoolSeq <= nextLiveSeq);
      final nextLength = useSpool
          ? (spool!.packetLength(nextSpoolSeq) ?? 0)
          : _liveQueue.first.packet.length;
      if (batch.isNotEmpty && batchBytes + nextLength > budget) {
        break;
      }
      if (useSpool) {
        if (nextLiveSeq == nextSpoolSeq) {
          _liveQueue.removeFirst();
        }
        final read = spool!.readPacket(nextSpoolSeq);
        _lastSentSeq = nextSpoolSeq;
        switch (read) {
          case Ok(value: final Uint8List packet):
            batch.add(packet);
            batchBytes += packet.length;
          case Ok():
            break;
          case final Err<Uint8List?> err:
            onSpoolError?.call(err.retype());
        }
      } else {
        final item = _liveQueue.removeFirst();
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
