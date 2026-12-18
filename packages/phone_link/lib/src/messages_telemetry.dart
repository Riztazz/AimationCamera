part of 'messages.dart';

/// PC clock sync probe carrying [t0Ns].
final class SyncMessage extends ControlMessage {
  final int t0Ns;
  const SyncMessage({required this.t0Ns});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'sync',
    't0_ns': t0Ns,
  };
}

/// Phone clock sync reply echoing [t0Ns] with [t1Ns] and [t2Ns].
final class SyncedMessage extends ControlMessage {
  final int t0Ns;
  final int t1Ns;
  final int t2Ns;
  const SyncedMessage({
    required this.t0Ns,
    required this.t1Ns,
    required this.t2Ns,
  });
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'synced',
    't0_ns': t0Ns,
    't1_ns': t1Ns,
    't2_ns': t2Ns,
  };
}

/// PC acknowledgement of media [seq].
final class AckMessage extends ControlMessage {
  final int seq;
  const AckMessage({required this.seq});
  @override
  Map<String, Object?> toJson() => <String, Object?>{'type': 'ack', 'seq': seq};
}

/// Periodic phone telemetry message.
final class StatusMessage extends ControlMessage {
  final double fps;
  final double mbps;
  final double spoolS;
  final int dropped;
  final ThermalState thermal;
  final double battery;
  final bool charging;
  final int freeStorageMb;
  final int? expiresDays;

  const StatusMessage({
    required this.fps,
    required this.mbps,
    required this.spoolS,
    required this.dropped,
    required this.thermal,
    required this.battery,
    required this.charging,
    required this.freeStorageMb,
    required this.expiresDays,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'status',
    'fps': fps,
    'mbps': mbps,
    'spool_s': spoolS,
    'dropped': dropped,
    'thermal': thermal.wire,
    'battery': battery,
    'charging': charging,
    'freeStorage_mb': freeStorageMb,
    'expires_days': expiresDays,
  };
}

/// PC on-screen cue message.
final class CueMessage extends ControlMessage {
  final CueKind kind;
  final int? count;
  final int? durationMs;
  const CueMessage({required this.kind, this.count, this.durationMs});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'cue',
    'kind': kind.wire,
    if (count != null) 'count': count,
    if (durationMs != null) 'duration_ms': durationMs,
  };
}

/// PC calibration toggle command.
final class CalibrateMessage extends ControlMessage {
  final bool active;
  const CalibrateMessage({required this.active});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'calibrate',
    'active': active,
  };
}

/// Phone gyroscope calibration batch.
final class GyroMessage extends ControlMessage {
  final List<GyroSample> samples;
  const GyroMessage({required this.samples});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'gyro',
    'samples': samples.map((s) => <num>[s.tNs, s.x, s.y, s.z]).toList(),
  };
}

/// Forwarded phone log line.
final class LogMessage extends ControlMessage {
  final int tNs;
  final LogLevel level;
  final String line;
  const LogMessage({
    required this.tNs,
    required this.level,
    required this.line,
  });
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'log',
    't_ns': tNs,
    'level': level.wire,
    'line': line,
  };
}
