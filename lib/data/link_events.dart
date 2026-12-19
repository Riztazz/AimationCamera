import 'camera_api.g.dart';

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

/// Inbound control event delivered by `LinkClient`.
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
