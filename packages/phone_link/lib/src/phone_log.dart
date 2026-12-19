import 'dart:collection';

import 'clock.dart';
import 'message_types.dart';
import 'messages.dart';
import 'result.dart';

/// Default ring-buffer capacity of [PhoneLog].
const int defaultPhoneLogCapacity = 2000;

/// Callback used by [PhoneLog] to forward one [LogMessage] over an active link.
typedef LogSink = Result<void> Function(LogMessage message);

/// Bounded ring buffer of phone log lines that forwards live lines and flushes offline ones on reconnect.
final class PhoneLog {
  final Clock _clock;

  /// Maximum number of recent lines retained in memory.
  final int maxLines;

  final ListQueue<({int id, LogMessage message})> _entries =
      ListQueue<({int id, LogMessage message})>();
  int _nextId = 1;
  int _lastSentId = 0;
  LogSink? _sink;

  /// Creates a [PhoneLog] retaining up to [maxLines] recent entries (default 2,000).
  PhoneLog({Clock? clock, this.maxLines = defaultPhoneLogCapacity})
    : assert(maxLines > 0, 'maxLines must be positive'),
      _clock = clock ?? StopwatchClock();

  /// Number of log lines currently retained in the ring buffer.
  int get length => _entries.length;

  /// Retained log messages from oldest to newest.
  List<LogMessage> get lines =>
      _entries.map((entry) => entry.message).toList(growable: false);

  /// Records one log line at [level] and forwards it immediately when a link sink is attached.
  void log(LogLevel level, String line) {
    final entry = (
      id: _nextId++,
      message: LogMessage(tNs: _clock.nowNs(), level: level, line: line),
    );
    if (_entries.length >= maxLines) {
      _entries.removeFirst();
    }
    _entries.addLast(entry);
    final sink = _sink;
    if (sink != null && _lastSentId == entry.id - 1) {
      if (sink(entry.message) is Ok<void>) {
        _lastSentId = entry.id;
      }
    } else if (sink != null) {
      flush();
    }
  }

  /// Logs a `debug` line.
  void debug(String line) => log(LogLevel.debug, line);

  /// Logs an `info` line.
  void info(String line) => log(LogLevel.info, line);

  /// Logs a `warn` line.
  void warn(String line) => log(LogLevel.warn, line);

  /// Logs an `error` line.
  void error(String line) => log(LogLevel.error, line);

  /// Attaches an active link [sink] and flushes all lines recorded while offline.
  void attach(LogSink sink) {
    _sink = sink;
    flush();
  }

  /// Detaches the active link sink so subsequent lines accumulate until reconnect.
  void detach() {
    _sink = null;
  }

  /// Sends every retained unsent line in order through the attached sink.
  ///
  /// Stops on the first failed send so remaining lines stay queued for the next reconnect.
  int flush() {
    final sink = _sink;
    if (sink == null) {
      return 0;
    }
    var sent = 0;
    for (final entry in _entries) {
      if (entry.id <= _lastSentId) {
        continue;
      }
      if (sink(entry.message) case Err<void>()) {
        break;
      }
      _lastSentId = entry.id;
      sent++;
    }
    return sent;
  }
}
