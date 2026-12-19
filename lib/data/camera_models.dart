import 'package:phone_link/phone_link.dart' show Err, Ok, Result;

import 'camera_api.g.dart';

/// Current app semantic version sent in `hello` and shown in Settings.
const appVersion = '0.1.0';

/// Phone-link wire protocol version matching `shared/phone-link/PROTOCOL`.
const protocolVersion = 1;

/// Short SHA of the pinned `shared/` submodule, passed via `--dart-define`.
const sharedPin = String.fromEnvironment('SHARED_PIN', defaultValue: 'unknown');

/// User-toggled switches on the Settings screen.
final class PhoneSendPrefs {
  /// Creates phone preferences with Design 451 defaults.
  const PhoneSendPrefs({
    this.sendCameraMatrix = true,
    this.sendImu = true,
    this.allowTorch = true,
    this.dimWhileRecording = false,
    this.flashOnCues = true,
  });

  /// Whether per-frame camera intrinsics are advertised and sent.
  final bool sendCameraMatrix;

  /// Whether gravity and gyroscope samples are advertised and sent.
  final bool sendImu;

  /// Whether AImation is allowed to toggle the torch.
  final bool allowTorch;

  /// Whether the screen dims during active recording.
  final bool dimWhileRecording;

  /// Whether cues flash the full screen (amber/green/red).
  final bool flashOnCues;

  /// Returns a copy with selected fields replaced.
  PhoneSendPrefs copyWith({
    bool? sendCameraMatrix,
    bool? sendImu,
    bool? allowTorch,
    bool? dimWhileRecording,
    bool? flashOnCues,
  }) => PhoneSendPrefs(
    sendCameraMatrix: sendCameraMatrix ?? this.sendCameraMatrix,
    sendImu: sendImu ?? this.sendImu,
    allowTorch: allowTorch ?? this.allowTorch,
    dimWhileRecording: dimWhileRecording ?? this.dimWhileRecording,
    flashOnCues: flashOnCues ?? this.flashOnCues,
  );
}

/// Parsed pairing parameters from AImation's QR URL.
final class PairingRecord {
  /// Creates a pairing record.
  const PairingRecord({
    required this.address,
    required this.pcName,
    required this.host,
    required this.key,
    required this.fingerprint,
  });

  /// Full QR URL (`https://<ip>:47613/?key=...&fp=...&v=1`).
  final String address;

  /// Display name of the PC (host or welcome name).
  final String pcName;

  /// IPv4 address or hostname of the PC.
  final String host;

  /// Session link key.
  final String key;

  /// 64-char lowercase hex SHA-256 of the PC's TLS certificate DER.
  final String fingerprint;

  /// Parses an AImation QR URL into a [PairingRecord].
  static Result<PairingRecord> parseQrUrl(String raw, {String? pcName}) {
    final trimmed = raw.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return const Err<PairingRecord>(
        id: 'pair.url',
        message: 'Address must be an https QR URL from AImation.',
        fix: 'Scan the QR code in AImation Record or paste the full https URL.',
      );
    }
    final key = uri.queryParameters['key'] ?? '';
    final fp = uri.queryParameters['fp'] ?? '';
    if (key.isEmpty || fp.length != 64) {
      return const Err<PairingRecord>(
        id: 'pair.params',
        message: 'QR URL is missing key or 64-character certificate fp.',
        fix: 'Copy the complete QR URL from AImation Record.',
      );
    }
    return Ok<PairingRecord>(
      PairingRecord(
        address: trimmed,
        pcName: (pcName != null && pcName.isNotEmpty) ? pcName : uri.host,
        host: uri.host,
        key: key,
        fingerprint: fp.toLowerCase(),
      ),
    );
  }
}

/// Capability report produced by [CameraBackend.scan].
final class CapabilityReport {
  /// Creates a capability report.
  const CapabilityReport({
    required this.platform,
    required this.model,
    required this.os,
    required this.name,
    required this.expiresDays,
    required this.hasCameraMatrix,
    required this.hasImu,
    required this.hasTorch,
    required this.notUsedYetLabels,
    required this.rawHello,
  });

  /// Platform string (`ios`, `android`, `fake`).
  final String platform;

  /// Device model identifier.
  final String model;

  /// OS version string.
  final String os;

  /// Device display name.
  final String name;

  /// Days until free Apple ID signature expires, or null while unknown.
  final int? expiresDays;

  /// Whether at least one lens supports camera intrinsics.
  final bool hasCameraMatrix;

  /// Whether gravity or gyroscope sensors are available.
  final bool hasImu;

  /// Whether at least one lens has a torch.
  final bool hasTorch;

  /// Human-readable lines for the Settings "FOUND, NOT USED YET" section.
  final List<String> notUsedYetLabels;

  /// Base `hello` JSON payload before applying user opt-out switches.
  final Map<String, Object?> rawHello;

  /// Builds a [CapabilityReport] from a `hello` JSON map.
  factory CapabilityReport.fromHelloJson(Map<String, Object?> json) {
    final device =
        (json['device'] as Map<Object?, Object?>?) ?? <Object?, Object?>{};
    final lenses = (json['lenses'] as List<Object?>?) ?? const <Object?>[];
    final hasK = lenses.any(
      (l) => l is Map && (l['intrinsics'] as String? ?? 'none') != 'none',
    );
    final hasTorch = lenses.any((l) => l is Map && l['torch'] == true);
    final imu = (json['imu'] as Map<Object?, Object?>?) ?? <Object?, Object?>{};
    final hasImu =
        imu['gravity'] == true || ((imu['gyro_hz'] as int?) ?? 0) > 0;
    final notUsed =
        (json['notUsedYet'] as Map<Object?, Object?>?) ?? <Object?, Object?>{};
    final labels = _notUsedLabels(notUsed);
    return CapabilityReport(
      platform: device['platform'] as String? ?? 'unknown',
      model: device['model'] as String? ?? 'unknown',
      os: device['os'] as String? ?? 'unknown',
      name: device['name'] as String? ?? 'Phone',
      expiresDays: json['expires_days'] as int?,
      hasCameraMatrix: hasK,
      hasImu: hasImu,
      hasTorch: hasTorch,
      notUsedYetLabels: labels,
      rawHello: Map<String, Object?>.of(json),
    );
  }

  /// Returns a `hello` JSON map with disabled capabilities removed.
  Map<String, Object?> toFilteredHello(PhoneSendPrefs prefs) {
    final copy = Map<String, Object?>.of(rawHello);
    copy['app'] = appVersion;
    copy['protocol'] = protocolVersion;
    copy['shared'] = sharedPin;
    final lenses = (copy['lenses'] as List<Object?>?) ?? const <Object?>[];
    copy['lenses'] = lenses.map((item) {
      if (item is! Map) return item;
      final lens = Map<String, Object?>.from(item);
      if (!prefs.sendCameraMatrix) {
        lens['intrinsics'] = 'none';
      }
      if (!prefs.allowTorch) {
        lens['torch'] = false;
      }
      return lens;
    }).toList();
    if (!prefs.sendImu) {
      copy['imu'] = <String, Object?>{'gravity': false, 'gyro_hz': 0};
    }
    return copy;
  }

  static List<String> _notUsedLabels(Map<Object?, Object?> notUsed) {
    final out = <String>[];
    if (notUsed['depth'] is Map) {
      final kind = (notUsed['depth']! as Map)['kind'] as String? ?? 'depth';
      out.add(kind == 'lidar' ? 'LiDAR depth' : 'Depth sensor');
    }
    final enc = notUsed['encoders'] as List<Object?>?;
    if (enc != null && enc.isNotEmpty) {
      out.add('HEVC encoder');
    }
    final multi = notUsed['multiCamera'] as List<Object?>?;
    if (multi != null && multi.isNotEmpty) {
      out.add('Second camera at once');
    }
    if (notUsed['hdr10'] == true) {
      out.add('HDR10');
    }
    return out;
  }
}

/// Visual cue requested by AImation (`cue` control message).
sealed class CueEvent {
  /// Creates a cue event.
  const CueEvent();
}

/// No cue flash active.
final class CueNone extends CueEvent {
  /// Creates an inactive cue.
  const CueNone();
}

/// Amber countdown cue showing [seconds].
final class CueCountdown extends CueEvent {
  /// Creates a countdown cue.
  const CueCountdown(this.seconds);

  /// Countdown number displayed full-screen.
  final int seconds;
}

/// Green start-of-take flash.
final class CueStart extends CueEvent {
  /// Creates a start cue.
  const CueStart();
}

/// Red stop-of-take flash.
final class CueStop extends CueEvent {
  /// Creates a stop cue.
  const CueStop();
}

/// Inbound control event delivered by [LinkClient].
sealed class LinkEvent {
  /// Creates a link event.
  const LinkEvent();
}

/// PC accepted `hello` and returned its name and active take if any.
final class LinkWelcome extends LinkEvent {
  /// Creates a welcome event.
  const LinkWelcome({required this.pcName, this.activeTake});

  /// Display name of the PC.
  final String pcName;

  /// Active take name, or null when idle.
  final String? activeTake;
}

/// PC asked to configure the camera stream.
final class LinkConfigure extends LinkEvent {
  /// Creates a configure event.
  const LinkConfigure(this.config);

  /// Requested stream configuration.
  final CameraConfig config;
}

/// PC asked to change live camera controls.
final class LinkSet extends LinkEvent {
  /// Creates a set event.
  const LinkSet(this.controls);

  /// Requested control overrides.
  final CameraControls controls;
}

/// PC started recording [take].
final class LinkRecord extends LinkEvent {
  /// Creates a record event.
  const LinkRecord(this.take);

  /// Take identifier.
  final String take;
}

/// PC stopped recording [take].
final class LinkStop extends LinkEvent {
  /// Creates a stop event.
  const LinkStop(this.take);

  /// Take identifier.
  final String take;
}

/// PC triggered a visual [cue].
final class LinkCue extends LinkEvent {
  /// Creates a cue event.
  const LinkCue(this.cue);

  /// Visual cue to display.
  final CueEvent cue;
}

/// PC reported a structured error or refusal on `/control`.
final class LinkError extends LinkEvent {
  /// Creates a link error event.
  const LinkError({required this.id, required this.message, required this.fix});

  /// Dotted error identifier from AImation.
  final String id;

  /// Plain description of the error.
  final String message;

  /// Plain next step for the user.
  final String fix;
}

/// Link dropped or closed with [reason].
final class LinkDisconnected extends LinkEvent {
  /// Creates a disconnected event.
  const LinkDisconnected(this.reason);

  /// Plain reason for the disconnect.
  final String reason;
}
