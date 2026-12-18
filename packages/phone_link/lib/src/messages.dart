import 'dart:convert';

import 'capabilities.dart';
import 'message_types.dart';
import 'messages_hello_write.dart';
import 'messages_read.dart';
import 'result.dart';

/// Sealed root of all 18 control-socket JSON messages.
sealed class ControlMessage {
  const ControlMessage();

  /// Encodes this message as a canonical key-ordered JSON map.
  Map<String, Object?> toJson();

  /// Encodes this message as exact compact JSON text with no trailing newline.
  String toJsonString() => jsonEncode(toJson());

  /// Parses one control-socket JSON message.
  static Result<ControlMessage> parse(String text) =>
      parseControlMessageText(text);
}

/// Phone capability report sent first on `/control`.
final class HelloMessage extends ControlMessage {
  final String app;
  final int protocol;
  final String shared;
  final String phoneId;
  final DeviceInfo device;
  final ClockKind clock;
  final int? expiresDays;
  final List<Lens> lenses;
  final List<EncoderCapability> encoders;
  final NotUsedYet? notUsedYet;
  final ImuCapability imu;
  final List<String> status;

  const HelloMessage({
    required this.app,
    required this.protocol,
    required this.shared,
    required this.phoneId,
    required this.device,
    required this.clock,
    required this.expiresDays,
    required this.lenses,
    required this.encoders,
    this.notUsedYet,
    required this.imu,
    required this.status,
  });

  /// Returns a copy with overridden [protocol] and/or [shared] pin.
  HelloMessage copyWith({int? protocol, String? shared}) => HelloMessage(
    app: app,
    protocol: protocol ?? this.protocol,
    shared: shared ?? this.shared,
    phoneId: phoneId,
    device: device,
    clock: clock,
    expiresDays: expiresDays,
    lenses: lenses,
    encoders: encoders,
    notUsedYet: notUsedYet,
    imu: imu,
    status: status,
  );

  @override
  Map<String, Object?> toJson() => helloToJsonMap(this);
}

/// PC handshake reply to [HelloMessage].
final class WelcomeMessage extends ControlMessage {
  final int protocol;
  final String shared;
  final int ackSeq;
  final String? take;

  const WelcomeMessage({
    required this.protocol,
    required this.shared,
    required this.ackSeq,
    required this.take,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'welcome',
    'protocol': protocol,
    'shared': shared,
    'ackSeq': ackSeq,
    'take': take,
  };
}

/// PC command selecting lens, resolution, frame rate, bitrate, and key interval.
final class ConfigureMessage extends ControlMessage {
  final String lens;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int mbps;
  final int keyIntervalS;

  const ConfigureMessage({
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'configure',
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
  };
}

/// PC command updating live camera controls.
final class SetMessage extends ControlMessage {
  final double? zoom;
  final SetFocus? focus;
  final SetShutter? shutter;
  final SetIso? iso;
  final WhiteBalanceMode? whiteBalance;
  final bool? torch;

  const SetMessage({
    this.zoom,
    this.focus,
    this.shutter,
    this.iso,
    this.whiteBalance,
    this.torch,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'set',
    if (zoom != null) 'zoom': zoom,
    if (focus != null) 'focus': focus!.toJson(),
    if (shutter != null) 'shutter': shutter!.toJson(),
    if (iso != null) 'iso': iso!.toJson(),
    if (whiteBalance != null)
      'whiteBalance': <String, Object?>{'mode': whiteBalance!.wire},
    if (torch != null) 'torch': torch,
  };
}

/// Phone report of applied settings and any refused fields.
final class SettingsMessage extends ControlMessage {
  final String lens;
  final int widthPx;
  final int heightPx;
  final int fps;
  final int mbps;
  final int keyIntervalS;
  final double zoom;
  final FocusControl focus;
  final ShutterControl shutter;
  final IsoControl iso;
  final WhiteBalanceMode whiteBalance;
  final String stabilization;
  final bool torch;
  final List<RefusedSetting> refused;

  const SettingsMessage({
    required this.lens,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
    required this.keyIntervalS,
    required this.zoom,
    required this.focus,
    required this.shutter,
    required this.iso,
    required this.whiteBalance,
    required this.stabilization,
    required this.torch,
    required this.refused,
  });

  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'settings',
    'lens': lens,
    'w': widthPx,
    'h': heightPx,
    'fps': fps,
    'mbps': mbps,
    'keyInterval_s': keyIntervalS,
    'zoom': zoom,
    'focus': focus.toJson(),
    'shutter': shutter.toJson(),
    'iso': iso.toJson(),
    'whiteBalance': <String, Object?>{'mode': whiteBalance.wire},
    'stabilization': stabilization,
    'torch': torch,
    'refused': refused.map((r) => r.toJson()).toList(),
  };
}

/// PC command to start recording [take].
final class RecordMessage extends ControlMessage {
  final String take;
  const RecordMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'record',
    'take': take,
  };
}

/// PC command to stop recording [take].
final class StopMessage extends ControlMessage {
  final String take;
  const StopMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stop',
    'take': take,
  };
}

/// Phone confirmation that recording stopped at [lastSeq].
final class StoppedMessage extends ControlMessage {
  final String take;
  final int lastSeq;
  const StoppedMessage({required this.take, required this.lastSeq});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'stopped',
    'take': take,
    'lastSeq': lastSeq,
  };
}

/// PC confirmation that [take] is saved to disk.
final class SavedMessage extends ControlMessage {
  final String take;
  const SavedMessage({required this.take});
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'saved',
    'take': take,
  };
}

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

/// Structured error message on `/control`.
final class ErrorMessage extends ControlMessage {
  final String id;
  final String message;
  final String fix;
  const ErrorMessage({
    required this.id,
    required this.message,
    required this.fix,
  });
  @override
  Map<String, Object?> toJson() => <String, Object?>{
    'type': 'error',
    'id': id,
    'message': message,
    'fix': fix,
  };
}
