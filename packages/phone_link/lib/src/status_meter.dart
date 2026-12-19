import 'clock.dart';
import 'frame_header.dart';
import 'message_types.dart';
import 'messages.dart';

/// App-injected telemetry values combined with link-measured `mbps`, `spool_s`, and `dropped`.
final class StatusInputs {
  /// Camera capture rate in frames per second.
  final double fps;

  /// Current device thermal state.
  final ThermalState thermal;

  /// Battery charge fraction in `[0.0, 1.0]`.
  final double battery;

  /// Whether the device is plugged in and charging.
  final bool charging;

  /// Free storage available on the phone in megabytes.
  final int freeStorageMb;

  /// Days until the app signing expires, or null when not applicable.
  final int? expiresDays;

  /// Creates an app-injected status snapshot.
  const StatusInputs({
    required this.fps,
    required this.thermal,
    required this.battery,
    required this.charging,
    required this.freeStorageMb,
    required this.expiresDays,
  });
}

/// Measures socket throughput (`mbps`) and camera frame drops from `frameIndex` gaps.
final class StatusMeter {
  final Clock _clock;
  int? _windowStartNs;
  int _windowBytes = 0;
  int? _lastFrameIndex;
  int _dropped = 0;

  /// Creates a status meter using [clock] for throughput windows.
  StatusMeter(this._clock);

  /// Anchors the throughput window at [clock]'s current time.
  void resetWindow() {
    _windowStartNs = _clock.nowNs();
    _windowBytes = 0;
  }

  /// Total dropped camera frames observed from gaps in video `frameIndex`.
  int get dropped => _dropped;

  /// Observes one outgoing camera media header to track `frameIndex` gaps.
  ///
  /// Only video frames ([FrameKind.key] and [FrameKind.delta]) advance the
  /// expected index; parameter sets and end-of-take sentinels do not count as gaps.
  void onMediaFrame(FrameHeader header) {
    if (header.kind != FrameKind.key && header.kind != FrameKind.delta) {
      return;
    }
    final previous = _lastFrameIndex;
    if (previous == null || header.frameIndex < previous) {
      _lastFrameIndex = header.frameIndex;
      return;
    }
    if (header.frameIndex > previous + 1) {
      _dropped += header.frameIndex - previous - 1;
    }
    if (header.frameIndex > previous) {
      _lastFrameIndex = header.frameIndex;
    }
  }

  /// Records [byteCount] bytes written to the media WebSocket.
  void onSocketBytes(int byteCount) {
    if (byteCount <= 0) {
      return;
    }
    _windowStartNs ??= _clock.nowNs();
    _windowBytes += byteCount;
  }

  /// Computes Mbit/s written to the socket since the previous sample and resets the window.
  double sampleMbps() {
    final nowNs = _clock.nowNs();
    final startNs = _windowStartNs;
    final bytes = _windowBytes;
    _windowStartNs = nowNs;
    _windowBytes = 0;
    if (startNs == null || bytes <= 0) {
      return 0.0;
    }
    final elapsedNs = nowNs - startNs;
    if (elapsedNs <= 0) {
      return 0.0;
    }
    return (bytes * 8.0 * 1000.0) / elapsedNs;
  }

  /// Builds a [StatusMessage] from [inputs], current [spoolS], measured Mbit/s, and tracked drops.
  StatusMessage build(StatusInputs inputs, {required double spoolS}) =>
      StatusMessage(
        fps: inputs.fps,
        mbps: sampleMbps(),
        spoolS: spoolS,
        dropped: _dropped,
        thermal: inputs.thermal,
        battery: inputs.battery,
        charging: inputs.charging,
        freeStorageMb: inputs.freeStorageMb,
        expiresDays: inputs.expiresDays,
      );
}
