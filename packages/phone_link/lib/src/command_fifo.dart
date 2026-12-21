import 'dart:async';
import 'dart:collection';

import 'messages.dart';

/// Asynchronous handler for one stateful Protocol v2 PC command.
///
/// Returning a [ControlMessage] transmits that terminal reply on `/control`
/// (with `replyTo` verified/filled to match the command's `cmdId`). Returning
/// `null` means the handler already sent its terminal reply directly.
typedef StatefulCommandHandler = FutureOr<ControlMessage?> Function(
  ControlMessage command,
);

/// Returns `true` when [message] is one of the 8 Protocol v2 stateful commands.
bool isStatefulCommand(ControlMessage message) => commandIdOf(message) != null;

/// Returns the `cmdId` of [message] if it is a stateful PC command, or `null`.
int? commandIdOf(ControlMessage message) => switch (message) {
  ConfigureMessage(:final cmdId) => cmdId,
  SetMessage(:final cmdId) => cmdId,
  RecordMessage(:final cmdId) => cmdId,
  StopMessage(:final cmdId) => cmdId,
  SavedMessage(:final cmdId) => cmdId,
  CalibrateMessage(:final cmdId) => cmdId,
  UploadStartMessage(:final cmdId) => cmdId,
  UploadAbortMessage(:final cmdId) => cmdId,
  _ => null,
};

/// Returns [reply] with `replyTo` stamped to [cmdId] when absent.
ControlMessage stampReplyTo(ControlMessage reply, int cmdId) => switch (reply) {
  CmdAckMessage() when reply.replyTo == null => CmdAckMessage(
    replyTo: cmdId,
    ok: reply.ok,
    id: reply.id,
    message: reply.message,
    fix: reply.fix,
  ),
  SettingsMessage() when reply.replyTo == null => SettingsMessage(
    replyTo: cmdId,
    lens: reply.lens,
    widthPx: reply.widthPx,
    heightPx: reply.heightPx,
    fps: reply.fps,
    mbps: reply.mbps,
    keyIntervalS: reply.keyIntervalS,
    zoom: reply.zoom,
    focus: reply.focus,
    shutter: reply.shutter,
    iso: reply.iso,
    whiteBalance: reply.whiteBalance,
    stabilization: reply.stabilization,
    torch: reply.torch,
    refused: reply.refused,
  ),
  StoppedMessage() when reply.replyTo == null => StoppedMessage(
    replyTo: cmdId,
    take: reply.take,
    lastSeq: reply.lastSeq,
  ),
  ErrorMessage() when reply.replyTo == null => ErrorMessage(
    replyTo: cmdId,
    id: reply.id,
    message: reply.message,
    fix: reply.fix,
  ),
  _ => reply,
};

/// Strict serial FIFO executing one stateful Protocol v2 command at a time.
///
/// Commands run strictly in arrival order. Calling [reset] increments the
/// generation and drops pending commands from a closed or reconnecting session.
final class CommandFifo {
  final ListQueue<({int gen, int cmdId, Future<void> Function() run})> _queue =
      ListQueue<({int gen, int cmdId, Future<void> Function() run})>();
  int _generation = 0;
  bool _running = false;

  /// Number of commands currently queued (excluding the active one).
  int get pendingCount => _queue.length;

  /// Whether a command is currently executing.
  bool get isBusy => _running;

  /// Enqueues [run] for [cmdId] in the current session generation.
  void enqueue(int cmdId, Future<void> Function() run) {
    _queue.addLast((gen: _generation, cmdId: cmdId, run: run));
    if (!_running) {
      unawaited(_drain());
    }
  }

  /// Drops all queued commands from the current session and invalidates in-flight results.
  void reset() {
    _generation++;
    _queue.clear();
  }

  /// Current FIFO generation; changes on every [reset].
  int get generation => _generation;

  Future<void> _drain() async {
    _running = true;
    try {
      while (_queue.isNotEmpty) {
        final item = _queue.removeFirst();
        if (item.gen != _generation) continue;
        await item.run();
      }
    } finally {
      _running = false;
    }
  }
}
