import 'dart:convert';

import 'package:aimation_camera/data/probe_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('computeClockBurst reports exact spread, mean, and median RTT', () {
    const samples = <ClockSample>[
      (dartUs: 1000, hostNs: 2000000, rttUs: 20),
      (dartUs: 2000, hostNs: 3050000, rttUs: 40),
      (dartUs: 3000, hostNs: 4020000, rttUs: 30),
    ];

    final stats = computeClockBurst(samples);

    expect(stats.count, 3, reason: 'burst count matches input samples');
    expect(stats.minOffsetUs, 1000.0, reason: 'min offset is 2000 - 1000 us');
    expect(stats.maxOffsetUs, 1050.0, reason: 'max offset is 3050 - 2000 us');
    expect(stats.spreadUs, 50.0, reason: 'spread is max minus min offset');
    expect(stats.medianRttUs, 30.0, reason: 'median of [20, 30, 40] is 30');
    expect(stats.maxRttUs, 40, reason: 'max RTT is 40 us');
  });

  test('buildClockReport computes drift and ppm across two bursts', () {
    const burst1 = <ClockSample>[
      (dartUs: 1000, hostNs: 2000000, rttUs: 10),
      (dartUs: 2000, hostNs: 3000000, rttUs: 12),
    ];
    const burst2 = <ClockSample>[
      (dartUs: 61001000, hostNs: 61002060000, rttUs: 10),
      (dartUs: 61002000, hostNs: 61003060000, rttUs: 14),
    ];

    final report = buildClockReport(
      burst1: burst1,
      burst2: burst2,
      elapsedSeconds: 60.0,
    );

    expect(report['driftUs'], 60.0, reason: 'offset shifted by +60 us');
    expect(report['driftPpm'], 1.0, reason: '60 us over 60 s is 1 ppm');
    expect(report['offsetSpreadUs'], 0.0, reason: 'both bursts have 0 spread');
  });

  test('buildChannelReport computes lost frames and bytes per second', () {
    final report = buildChannelReport(
      framesExpected: 300,
      framesReceived: 295,
      sequenceGaps: 2,
      totalBytes: 50000000,
      elapsedSeconds: 5.0,
    );

    expect(report['framesLost'], 5, reason: '300 expected minus 295 received');
    expect(report['sequenceGaps'], 2, reason: 'sequence gap count preserved');
    expect(
      report['bytesPerSecond'],
      10000000.0,
      reason: '50 MB over 5 s is 10 MB/s',
    );
    expect(
      report['megabitsPerSecond'],
      80.0,
      reason: '10 MB/s equals 80 Mbit/s',
    );
  });

  test('mergeProbeReport preserves partial results on bad native JSON', () {
    final merged = mergeProbeReport(
      nativeJson: '{not valid json',
      nativeError: null,
      channel: <String, Object?>{'framesLost': 0},
      clock: <String, Object?>{'driftPpm': 0.5},
    );

    final decoded = jsonDecode(merged) as Map<String, Object?>;
    expect(
      decoded.containsKey('nativeParseError'),
      isTrue,
      reason: 'malformed native JSON records nativeParseError',
    );
    expect(decoded['channel'], <String, Object?>{
      'framesLost': 0,
    }, reason: 'channel data survives native JSON parse error');
    expect(decoded['clock'], <String, Object?>{
      'driftPpm': 0.5,
    }, reason: 'clock data survives native JSON parse error');
  });
}
