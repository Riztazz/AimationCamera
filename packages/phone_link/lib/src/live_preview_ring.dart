import 'dart:collection';
import 'dart:typed_data';

/// Default capacity of [LivePreviewRing] (4 unrecorded preview frames).
const int defaultLivePreviewCapacity = 4;

/// Bounded ring buffer for unrecorded live preview packets (`stream=0`).
///
/// When full, pushing a newer preview frame evicts the oldest frame so memory
/// stays bounded during reconnect spool drains or temporary socket stalls.
final class LivePreviewRing {
  /// Maximum number of preview packets retained at once.
  final int capacity;

  final ListQueue<({int seq, Uint8List packet})> _queue =
      ListQueue<({int seq, Uint8List packet})>();
  int _droppedCount = 0;

  /// Creates a preview ring holding at most [capacity] packets (default 4).
  LivePreviewRing({this.capacity = defaultLivePreviewCapacity})
    : assert(capacity > 0, 'capacity must be positive');

  /// Number of preview packets currently buffered.
  int get length => _queue.length;

  /// Whether no preview packets are buffered.
  bool get isEmpty => _queue.isEmpty;

  /// Whether at least one preview packet is buffered.
  bool get isNotEmpty => _queue.isNotEmpty;

  /// Total number of older preview frames evicted because the ring was full.
  int get droppedCount => _droppedCount;

  /// Oldest buffered preview packet, or null when empty.
  ({int seq, Uint8List packet})? get first =>
      _queue.isEmpty ? null : _queue.first;

  /// Appends [packet] for [seq], dropping the oldest packet if full.
  ///
  /// Returns `true` when an older packet was evicted to make room.
  bool push(int seq, Uint8List packet) {
    var evicted = false;
    while (_queue.length >= capacity) {
      _queue.removeFirst();
      _droppedCount++;
      evicted = true;
    }
    _queue.addLast((seq: seq, packet: packet));
    return evicted;
  }

  /// Removes and returns the oldest buffered preview packet.
  ({int seq, Uint8List packet}) removeFirst() => _queue.removeFirst();

  /// Drops all leading preview packets with sequence number `<= seq`.
  void dropThrough(int seq) {
    while (_queue.isNotEmpty && _queue.first.seq <= seq) {
      _queue.removeFirst();
    }
  }

  /// Drops all buffered preview packets.
  void clear() => _queue.clear();
}
