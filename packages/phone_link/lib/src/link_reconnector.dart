import 'dart:async';

import 'link_config.dart';
import 'link_sockets.dart';
import 'link_target.dart';
import 'result.dart';

/// Runs the bounded retry loop that reopens pinned sockets after a drop.
///
/// Each [start] bumps the internal generation so a superseded attempt or a
/// [cancel] call destroys any late-opening sockets instead of leaking them.
final class LinkReconnector {
  final LinkTarget _target;
  int _generation = 0;
  Timer? _timer;
  Completer<void>? _wake;
  bool _cancelled = false;

  /// Creates a reconnector targeting [_target].
  LinkReconnector(this._target);

  /// Starts retrying [openPinnedSockets] after [initialPause], once every [ReconnectConfig.retryEvery] up to [ReconnectConfig.retryFor].
  ///
  /// Invokes [onAttemptOpened] when sockets open; returning `true` ends the
  /// loop, while returning `false` destroys the sockets and keeps retrying.
  /// Invokes [onTimeout] when [ReconnectConfig.retryFor] elapses without success.
  void start({
    required ReconnectConfig config,
    required bool Function(LinkSockets sockets) onAttemptOpened,
    required void Function(Err<Object?> err) onTimeout,
    Duration initialPause = Duration.zero,
  }) {
    if (_cancelled) {
      return;
    }
    _cancelWait();
    final gen = ++_generation;
    unawaited(
      _run(
        gen: gen,
        config: config,
        initialPause: initialPause,
        onAttemptOpened: onAttemptOpened,
        onTimeout: onTimeout,
      ),
    );
  }

  /// Permanently stops any active or scheduled reconnect attempts.
  void cancel() {
    _cancelled = true;
    _generation++;
    _cancelWait();
  }

  Future<void> _run({
    required int gen,
    required ReconnectConfig config,
    required Duration initialPause,
    required bool Function(LinkSockets sockets) onAttemptOpened,
    required void Function(Err<Object?> err) onTimeout,
  }) async {
    if (initialPause > Duration.zero) {
      await _wait(initialPause);
      if (_cancelled || gen != _generation) return;
    }
    final elapsed = Stopwatch()..start();
    while (!_cancelled && gen == _generation) {
      final opened = await openPinnedSockets(_target);
      if (_cancelled || gen != _generation) {
        if (opened case Ok(:final value)) destroySockets(value);
        return;
      }
      if (opened case Ok(:final value)) {
        if (onAttemptOpened(value)) {
          return;
        }
        destroySockets(value);
      }
      if (elapsed.elapsed >= config.retryFor) {
        onTimeout(
          Err<Object?>(
            id: 'link.reconnect.timeout',
            message:
                'Could not reconnect to ${_target.host}:${_target.wsPort} within ${config.retryFor.inSeconds} s.',
            fix: 'Check Wi-Fi and AImation, then pair again.',
          ),
        );
        return;
      }
      final remaining = config.retryFor - elapsed.elapsed;
      final delay = config.retryEvery < remaining
          ? config.retryEvery
          : remaining;
      await _wait(delay);
    }
  }

  Future<void> _wait(Duration delay) {
    final wake = Completer<void>();
    _wake = wake;
    _timer = Timer(delay, () {
      _timer = null;
      if (!wake.isCompleted) wake.complete();
    });
    return wake.future;
  }

  void _cancelWait() {
    _timer?.cancel();
    _timer = null;
    final wake = _wake;
    _wake = null;
    if (wake != null && !wake.isCompleted) {
      wake.complete();
    }
  }
}
