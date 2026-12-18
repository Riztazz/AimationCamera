import 'dart:convert';
import 'dart:math' as math;

/// One paired read of Dart's monotonic clock and Apple's host clock.
typedef ClockSample = ({int dartUs, int hostNs, int rttUs});

/// Summary statistics for one burst of paired clock reads.
final class ClockBurstStats {
  /// Creates burst statistics.
  const ClockBurstStats({
    required this.count,
    required this.minOffsetUs,
    required this.maxOffsetUs,
    required this.meanOffsetUs,
    required this.spreadUs,
    required this.medianRttUs,
    required this.maxRttUs,
  });

  /// Number of paired samples in the burst.
  final int count;

  /// Minimum (hostUs - dartUs) offset in microseconds.
  final double minOffsetUs;

  /// Maximum (hostUs - dartUs) offset in microseconds.
  final double maxOffsetUs;

  /// Arithmetic mean offset in microseconds.
  final double meanOffsetUs;

  /// Spread (max - min) in microseconds.
  final double spreadUs;

  /// Median round-trip time in microseconds.
  final double medianRttUs;

  /// Maximum round-trip time in microseconds.
  final int maxRttUs;

  /// Encodes these stats as a JSON-ready map.
  Map<String, Object?> toJson() => <String, Object?>{
    'count': count,
    'minOffsetUs': _round3(minOffsetUs),
    'maxOffsetUs': _round3(maxOffsetUs),
    'meanOffsetUs': _round3(meanOffsetUs),
    'spreadUs': _round3(spreadUs),
    'medianRttUs': _round3(medianRttUs),
    'maxRttUs': maxRttUs,
  };
}

/// Computes offset spread and RTT statistics for one burst of [samples].
ClockBurstStats computeClockBurst(List<ClockSample> samples) {
  if (samples.isEmpty) {
    return const ClockBurstStats(
      count: 0,
      minOffsetUs: 0,
      maxOffsetUs: 0,
      meanOffsetUs: 0,
      spreadUs: 0,
      medianRttUs: 0,
      maxRttUs: 0,
    );
  }
  final offsets = samples.map((s) => s.hostNs / 1000.0 - s.dartUs).toList();
  final minOff = offsets.reduce(math.min);
  final maxOff = offsets.reduce(math.max);
  final meanOff = offsets.fold<double>(0, (a, b) => a + b) / offsets.length;
  final rtts = samples.map((s) => s.rttUs).toList()..sort();
  final mid = rtts.length ~/ 2;
  final medianRtt = rtts.length.isOdd
      ? rtts[mid].toDouble()
      : (rtts[mid - 1] + rtts[mid]) / 2.0;
  return ClockBurstStats(
    count: samples.length,
    minOffsetUs: minOff,
    maxOffsetUs: maxOff,
    meanOffsetUs: meanOff,
    spreadUs: maxOff - minOff,
    medianRttUs: medianRtt,
    maxRttUs: rtts.last,
  );
}

/// Builds the combined clock probe JSON map from two bursts separated by
/// [elapsedSeconds].
Map<String, Object?> buildClockReport({
  required List<ClockSample> burst1,
  required List<ClockSample> burst2,
  required double elapsedSeconds,
}) {
  final first = computeClockBurst(burst1);
  final second = computeClockBurst(burst2);
  final driftUs = second.meanOffsetUs - first.meanOffsetUs;
  final driftPpm = elapsedSeconds > 0 ? driftUs / elapsedSeconds : 0.0;
  return <String, Object?>{
    'elapsedSeconds': _round3(elapsedSeconds),
    'burst1': first.toJson(),
    'burst2': second.toJson(),
    'offsetSpreadUs': _round3(math.max(first.spreadUs, second.spreadUs)),
    'driftUs': _round3(driftUs),
    'driftPpm': _round3(driftPpm),
  };
}

/// Builds the event-channel throughput JSON map from isolate counters.
Map<String, Object?> buildChannelReport({
  required int framesExpected,
  required int framesReceived,
  required int sequenceGaps,
  required int totalBytes,
  required double elapsedSeconds,
}) {
  final framesLost = math.max(0, framesExpected - framesReceived);
  final bytesPerSecond = elapsedSeconds > 0 ? totalBytes / elapsedSeconds : 0.0;
  final mbps = (bytesPerSecond * 8.0) / 1e6;
  return <String, Object?>{
    'framesExpected': framesExpected,
    'framesReceived': framesReceived,
    'framesLost': framesLost,
    'sequenceGaps': sequenceGaps,
    'totalBytes': totalBytes,
    'elapsedSeconds': _round3(elapsedSeconds),
    'bytesPerSecond': _round3(bytesPerSecond),
    'megabitsPerSecond': _round3(mbps),
  };
}

/// Merges the native Swift probe JSON with Dart-side channel and clock results.
/// Never throws on malformed native JSON; records the parse error instead.
String mergeProbeReport({
  required String? nativeJson,
  required String? nativeError,
  required Map<String, Object?> channel,
  required Map<String, Object?> clock,
}) {
  final root = <String, Object?>{};
  if (nativeJson != null) {
    try {
      final decoded = jsonDecode(nativeJson);
      if (decoded is Map<String, Object?>) {
        root.addAll(decoded);
      } else {
        root['nativeRaw'] = decoded;
      }
    } on FormatException catch (e) {
      root['nativeParseError'] = e.message;
      root['nativeRaw'] = nativeJson;
    }
  }
  if (nativeError != null) {
    root['nativeError'] = nativeError;
  }
  root['channel'] = channel;
  root['clock'] = clock;
  return const JsonEncoder.withIndent('  ').convert(root);
}

double _round3(double value) => (value * 1000.0).roundToDouble() / 1000.0;
