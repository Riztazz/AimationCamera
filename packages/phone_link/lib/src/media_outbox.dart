import 'dart:collection';
import 'dart:typed_data';

import 'frame_header.dart';
import 'result.dart';
import 'spool.dart';

/// Writes one encoded binary media packet (`96-byte header + payload`) to the active socket.
typedef MediaPacketWriter = Result<void> Function(Uint8List packet);

/// Coordinates spooling, resend from `ackSeq + 1` after `welcome`, and live queuing behind the spool.
///
/// While connected and live, messages go straight to the socket (after spooling
/// recorded ones). After a drop, recorded messages keep writing to [spool] and
/// unrecorded preview messages are dropped. Once reconnected and awaiting
/// `welcome`, live unrecorded messages queue behind the spool; [onWelcome]
/// drains spooled entries from `ackSeq + 1` and queued live packets in strict
/// ascending `seq` order so nothing is reordered.
final class MediaOutbox {
  /// Optional disk spool for recorded messages.
  final MediaSpool? spool;

  final ListQueue<({int seq, Uint8List packet})> _liveQueue =
      ListQueue<({int seq, Uint8List packet})>();
  bool _buffering = false;
  int _lastSentSeq = 0;

  /// Creates an outbox backed by [spool], if any.
  MediaOutbox({this.spool});

  /// Whether live sends are currently queued behind a pending reconnect `welcome` or spool drain.
  bool get isBuffering => _buffering;

  /// Number of unrecorded live packets currently queued behind the spool.
  int get queuedLiveCount => _liveQueue.length;

  /// Records [header] + [payload] in [spool] when recorded, and sends or queues it according to state.
  Result<void> send(
    FrameHeader header,
    Uint8List payload, {
    required bool connected,
    required MediaPacketWriter writeSocket,
  }) {
    var spooled = false;
    if (spool != null) {
      final recorded = spool!.record(header, payload);
      if (recorded case final Err<bool> err) {
        return err.retype();
      }
      spooled = (recorded as Ok<bool>).value;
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

  /// Drops queued unrecorded preview frames and holds sends until the next `welcome`.
  void onDisconnected() {
    _liveQueue.clear();
    _buffering = true;
  }

  /// Applies [ackSeq] to [spool], sends spooled entries from `ackSeq + 1` and queued live packets in order.
  Result<void> onWelcome(int ackSeq, {required MediaPacketWriter writeSocket}) {
    spool?.ack(ackSeq);
    if (!_buffering) {
      return const Ok(null);
    }
    _lastSentSeq = ackSeq;
    while (true) {
      while (_liveQueue.isNotEmpty && _liveQueue.first.seq <= _lastSentSeq) {
        _liveQueue.removeFirst();
      }
      final nextSpoolSeq = _nextSpoolSeq();
      final nextLiveSeq = _liveQueue.isEmpty ? null : _liveQueue.first.seq;
      if (nextSpoolSeq == null && nextLiveSeq == null) {
        _buffering = false;
        return const Ok(null);
      }
      if (nextSpoolSeq != null &&
          (nextLiveSeq == null || nextSpoolSeq <= nextLiveSeq)) {
        if (nextLiveSeq == nextSpoolSeq) {
          _liveQueue.removeFirst();
        }
        final read = spool!.readPacket(nextSpoolSeq);
        if (read case final Err<Uint8List?> err) {
          return err.retype();
        }
        final packet = (read as Ok<Uint8List?>).value;
        if (packet == null) {
          _lastSentSeq = nextSpoolSeq;
          continue;
        }
        final sent = writeSocket(packet);
        if (sent case final Err<void> err) {
          return err;
        }
        _lastSentSeq = nextSpoolSeq;
      } else {
        final item = _liveQueue.first;
        final sent = writeSocket(item.packet);
        if (sent case final Err<void> err) {
          return err;
        }
        _liveQueue.removeFirst();
        _lastSentSeq = item.seq;
      }
    }
  }

  int? _nextSpoolSeq() {
    final s = spool;
    if (s == null) {
      return null;
    }
    final remaining = s.seqsAfter(_lastSentSeq);
    return remaining.isEmpty ? null : remaining.first;
  }
}
