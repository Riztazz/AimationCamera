/// Monotonic nanosecond clock source for frame timestamps and clock sync.
abstract interface class Clock {
  /// Current monotonic timestamp in nanoseconds.
  int nowNs();
}

/// Default [Clock] backed by Dart's monotonic [Stopwatch].
final class StopwatchClock implements Clock {
  final Stopwatch _stopwatch;

  /// Creates a running monotonic clock starting at zero.
  StopwatchClock() : _stopwatch = Stopwatch()..start();

  @override
  int nowNs() => _stopwatch.elapsedMicroseconds * 1000;
}
