import 'package:phone_link/phone_link.dart' as pl;

import 'camera_api.g.dart';

/// Visual cue requested by AImation (`cue` control message).
sealed class CueEvent {
  /// Creates a cue event with an optional display duration in milliseconds.
  const CueEvent({this.durationMs});

  /// Display duration in milliseconds, or null to use the default duration.
  final int? durationMs;
}

/// No cue flash active.
final class CueNone extends CueEvent {
  /// Creates an inactive cue.
  const CueNone();
}

/// Amber countdown cue showing [seconds].
final class CueCountdown extends CueEvent {
  /// Creates a countdown cue.
  const CueCountdown(this.seconds, {super.durationMs});

  /// Countdown number displayed full-screen.
  final int seconds;
}

/// Green start-of-take flash.
final class CueStart extends CueEvent {
  /// Creates a start cue.
  const CueStart({super.durationMs});
}

/// Red stop-of-take flash.
final class CueStop extends CueEvent {
  /// Creates a stop cue.
  const CueStop({super.durationMs});
}

/// Inbound control event delivered by `LinkClient`.
sealed class LinkEvent {
  /// Creates a link event.
  const LinkEvent();
}

/// PC accepted `hello` and returned its name, active take, optional resume
/// configure params, and takes already saved on the PC.
final class LinkWelcome extends LinkEvent {
  /// Creates a welcome event.
  const LinkWelcome({
    required this.pcName,
    this.activeTake,
    this.configure,
    this.savedTakes = const <String>[],
  });

  /// Display name of the PC.
  final String pcName;

  /// Active take name, or null when idle.
  final String? activeTake;

  /// Optional camera configuration carried on take resume.
  final pl.ConfigureParams? configure;

  /// Take IDs confirmed saved on the PC for local reconciliation.
  final List<String> savedTakes;
}

/// PC asked to configure the camera stream.
final class LinkConfigure extends LinkEvent {
  /// Creates a configure event.
  const LinkConfigure(this.config, {this.cmdId = 1});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Requested stream configuration.
  final CameraConfig config;
}

/// PC asked to change live camera controls.
final class LinkSet extends LinkEvent {
  /// Creates a set event.
  const LinkSet(this.controls, {this.cmdId = 1});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Requested control overrides.
  final CameraControls controls;
}

/// PC started recording [take].
final class LinkRecord extends LinkEvent {
  /// Creates a record event.
  const LinkRecord(this.take, {this.cmdId = 1, this.autoLock = false});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Take identifier.
  final String take;

  /// Whether AE/AF/AWB auto-lock should engage atomically on start.
  final bool autoLock;
}

/// PC stopped recording [take].
final class LinkStop extends LinkEvent {
  /// Creates a stop event.
  const LinkStop(this.take, {this.cmdId = 1});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Take identifier.
  final String take;
}

/// PC confirmed [take] is safely persisted on PC disk.
final class LinkSaved extends LinkEvent {
  /// Creates a saved event.
  const LinkSaved(this.take, {this.cmdId = 1});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Take identifier confirmed saved on PC.
  final String take;
}

/// PC toggled 100 Hz gyroscope calibration streaming.
final class LinkCalibrate extends LinkEvent {
  /// Creates a calibrate event.
  const LinkCalibrate({this.cmdId = 1, required this.active});

  /// Protocol v2 command correlation ID.
  final int cmdId;

  /// Whether calibration gyro streaming should be enabled.
  final bool active;
}

/// Exclusive `stream=1` offline take upload started.
final class LinkUploadStarted extends LinkEvent {
  /// Creates an upload-started event.
  const LinkUploadStarted({
    required this.take,
    this.ackSeq = 0,
    this.totalSeq = 0,
    this.totalBytes = 0,
  });

  /// Take identifier currently uploading.
  final String take;

  /// Initial acknowledged sequence number.
  final int ackSeq;

  /// Last sequence number stored in the take manifest.
  final int totalSeq;

  /// Total byte size of the stored take.
  final int totalBytes;
}

/// Progress update for an active `stream=1` offline take upload.
final class LinkUploadProgress extends LinkEvent {
  /// Creates an upload-progress event.
  const LinkUploadProgress({
    required this.take,
    required this.ackSeq,
    required this.totalSeq,
  });

  /// Take identifier currently uploading.
  final String take;

  /// Highest sequence number acknowledged by the PC on `stream=1`.
  final int ackSeq;

  /// Last sequence number stored in the take manifest.
  final int totalSeq;
}

/// Exclusive `stream=1` offline take upload ended (completed, aborted, or failed).
final class LinkUploadEnded extends LinkEvent {
  /// Creates an upload-ended event.
  const LinkUploadEnded({
    required this.take,
    this.completed = false,
    this.aborted = false,
  });

  /// Take identifier whose upload ended.
  final String take;

  /// Whether all packets finished pumping without abort.
  final bool completed;

  /// Whether the upload was aborted by user or PC.
  final bool aborted;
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
  const LinkError({
    required this.id,
    required this.message,
    required this.fix,
    this.replyTo,
  });

  /// Correlated command ID, or null when unsolicited.
  final int? replyTo;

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

/// Latest device and link telemetry sampled by the link.
final class LinkStatus extends LinkEvent {
  /// Creates a link status event.
  const LinkStatus({
    required this.batteryPercent,
    required this.charging,
    required this.thermalState,
    required this.freeStorageMb,
    required this.spoolSeconds,
    required this.isReconnecting,
  });

  /// Battery level percent (`0`..`100`), or null when unknown.
  final int? batteryPercent;

  /// Whether the device is charging or full.
  final bool charging;

  /// Thermal state label (`nominal`, `fair`, `serious`, `critical`).
  final String thermalState;

  /// Free storage in megabytes.
  final int freeStorageMb;

  /// Seconds of recorded frames waiting in the spool.
  final double spoolSeconds;

  /// Whether the link is currently reconnecting after a drop.
  final bool isReconnecting;
}
