import 'package:phone_link/phone_link.dart' show Clock, Err, Ok, Result;

/// Monotonic [Clock] anchored to the native steady clock so `synced` and `log`
/// timestamps share the frame header's epoch without a per-call channel trip.
final class HostClock implements Clock {
  /// Creates a clock backed by [stopwatch], or a fresh running [Stopwatch].
  HostClock({Stopwatch? stopwatch})
    : _watch = stopwatch ?? (Stopwatch()..start());

  final Stopwatch _watch;
  int _offsetNs = 0;

  /// Aligns this clock to [readHostTimeNs] using the midpoint of the call.
  Future<Result<void>> syncWith(
    Future<Result<int>> Function() readHostTimeNs,
  ) async {
    final beforeNs = _watch.elapsedMicroseconds * 1000;
    final result = await readHostTimeNs();
    final afterNs = _watch.elapsedMicroseconds * 1000;
    return switch (result) {
      Ok(:final value) => () {
        _offsetNs = value - ((beforeNs + afterNs) ~/ 2);
        return const Ok<void>(null);
      }(),
      final Err<int> err => err.retype(),
    };
  }

  @override
  int nowNs() => _offsetNs + _watch.elapsedMicroseconds * 1000;
}
