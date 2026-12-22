import 'package:phone_link/phone_link.dart' as pl;

import 'camera_api.g.dart';
import 'camera_models.dart';

/// Converts one inbound link control message into a [LinkEvent], or null when
/// the UI does not act on that message type.
LinkEvent? mapControlMessage(
  pl.ControlMessage msg, {
  required String pcName,
}) => switch (msg) {
  pl.WelcomeMessage(:final take, :final configure, :final savedTakes) =>
    LinkWelcome(
      pcName: pcName,
      activeTake: take,
      configure: configure == null
          ? null
          : CameraConfig(
              lens: configure.lens,
              width: configure.widthPx,
              height: configure.heightPx,
              fps: configure.fps,
              mbps: configure.mbps,
              keyIntervalS: configure.keyIntervalS,
              depth: configure.depth,
              depthFps: configure.depthFps,
            ),
      savedTakes: savedTakes,
    ),
  pl.ConfigureMessage() => LinkConfigure(
    CameraConfig(
      lens: msg.lens,
      width: msg.widthPx,
      height: msg.heightPx,
      fps: msg.fps,
      mbps: msg.mbps,
      keyIntervalS: msg.keyIntervalS,
      depth: msg.depth,
      depthFps: msg.depthFps,
    ),
    cmdId: msg.cmdId,
  ),
  pl.SetMessage() => LinkSet(mapCameraControls(msg), cmdId: msg.cmdId),
  pl.RecordMessage(:final cmdId, :final take, :final autoLock) => LinkRecord(
    take,
    cmdId: cmdId,
    autoLock: autoLock,
  ),
  pl.StopMessage(:final cmdId, :final take) => LinkStop(take, cmdId: cmdId),
  pl.SavedMessage(:final cmdId, :final take) => LinkSaved(take, cmdId: cmdId),
  pl.CalibrateMessage(:final cmdId, :final active) => LinkCalibrate(
    cmdId: cmdId,
    active: active,
  ),
  pl.CueMessage(:final kind, :final count, :final durationMs) => LinkCue(
    switch (kind) {
      pl.CueKind.countdown => CueCountdown(count ?? 3, durationMs: durationMs),
      pl.CueKind.start => CueStart(durationMs: durationMs),
      pl.CueKind.stop => CueStop(durationMs: durationMs),
    },
  ),
  pl.ErrorMessage(:final replyTo, :final id, :final message, :final fix) =>
    LinkError(id: id, message: message, fix: fix, replyTo: replyTo),
  _ => null,
};

/// Maps a protocol [pl.SetMessage] into Pigeon's [CameraControls].
CameraControls mapCameraControls(pl.SetMessage msg) {
  final (focusMode, focusPos) = switch (msg.focus) {
    null => (null, null),
    pl.FocusAuto() => ('auto', null),
    pl.FocusLocked() => ('locked', null),
    pl.FocusPosition(:final position) => ('position', position),
  };
  final (shutterMode, capS, fixedS) = switch (msg.shutter) {
    null => (null, null, null),
    pl.ShutterAuto() => ('auto', null, null),
    pl.ShutterCap(:final capS) => ('cap', capS, null),
    pl.ShutterFixed(:final fixedS) => ('fixed', null, fixedS),
  };
  final (isoMode, isoVal) = switch (msg.iso) {
    null => (null, null),
    pl.IsoAuto() => ('auto', null),
    pl.IsoFixed(:final iso) => ('fixed', iso),
  };
  return CameraControls(
    zoom: msg.zoom,
    focusMode: focusMode,
    focusPosition: focusPos,
    shutterMode: shutterMode,
    shutterCapS: capS,
    shutterFixedS: fixedS,
    isoMode: isoMode,
    isoValue: isoVal,
    whiteBalanceMode: msg.whiteBalance?.wire,
    torch: msg.torch,
  );
}

/// Maps a Pigeon [EncodedFrame] into a protocol [pl.FrameHeader].
pl.FrameHeader mapFrameHeader(EncodedFrame frame) => pl.FrameHeader(
  stream: frame.stream,
  kind: pl.FrameKind.fromWire(frame.kind) ?? pl.FrameKind.delta,
  flags: frame.flags,
  seq: 0,
  frameIndex: frame.frameIndex,
  captureTimeNs: frame.captureTimeNs,
  exposureNs: frame.exposureNs,
  iso: frame.iso,
  lensPosition: frame.lensPosition,
  fx: frame.fx,
  fy: frame.fy,
  cx: frame.cx,
  cy: frame.cy,
  zoom: frame.zoom,
  widthPx: frame.width,
  heightPx: frame.height,
  gravity: (frame.gravityX, frame.gravityY, frame.gravityZ),
  rotationRateRadPerS: (
    frame.rotationRateX,
    frame.rotationRateY,
    frame.rotationRateZ,
  ),
  payloadBytes: frame.bytes.length,
);

/// Maps a Pigeon [CalibrationGyroBatch] into protocol [pl.GyroSample]s.
List<pl.GyroSample> mapGyroSamples(CalibrationGyroBatch batch) => batch.samples
    .map((s) => pl.GyroSample(tNs: s.timestampNs, x: s.x, y: s.y, z: s.z))
    .toList(growable: false);

/// Returns a copy of [settings] with [replyTo] set to the requested correlation ID.
pl.SettingsMessage withSettingsReplyTo(
  pl.SettingsMessage settings,
  int? replyTo,
) {
  if (settings.replyTo == replyTo) return settings;
  return pl.SettingsMessage(
    replyTo: replyTo,
    lens: settings.lens,
    widthPx: settings.widthPx,
    heightPx: settings.heightPx,
    fps: settings.fps,
    mbps: settings.mbps,
    keyIntervalS: settings.keyIntervalS,
    zoom: settings.zoom,
    focus: settings.focus,
    shutter: settings.shutter,
    iso: settings.iso,
    whiteBalance: settings.whiteBalance,
    stabilization: settings.stabilization,
    torch: settings.torch,
    depth: settings.depth,
    depthFps: settings.depthFps,
    refused: settings.refused,
  );
}

/// Retains the latest session-opening link events so a screen that subscribes
/// after connect still receives them.
final class LinkEventCache {
  LinkWelcome? _lastWelcome;
  LinkConfigure? _lastConfigure;
  LinkSet? _lastSet;
  LinkRecord? _lastRecord;
  LinkCalibrate? _lastCalibrate;
  LinkUploadStarted? _activeUpload;
  LinkError? _lastError;
  LinkDisconnected? _lastDisconnected;
  LinkStatus? _lastStatus;

  /// Latest welcome received since the connection opened.
  LinkWelcome? get lastWelcome => _lastWelcome;

  /// Latest configure received since the connection opened.
  LinkConfigure? get lastConfigure => _lastConfigure;

  /// Latest set received since the connection opened. AImation sends its
  /// default set right after the configure, before a screen may listen.
  LinkSet? get lastSet => _lastSet;

  /// Pending record received before Live subscribed, cleared on stop or welcome.
  LinkRecord? get lastRecord => _lastRecord;

  /// Latest calibration command received before Live subscribed.
  LinkCalibrate? get lastCalibrate => _lastCalibrate;

  /// Active upload metadata if an upload is in progress, or null.
  LinkUploadStarted? get activeUpload => _activeUpload;

  /// Latest error refusal received since the connection opened.
  LinkError? get lastError => _lastError;

  /// Disconnect event received since the connection opened, if any.
  LinkDisconnected? get lastDisconnected => _lastDisconnected;

  /// Latest status sample emitted by the link, if any.
  LinkStatus? get lastStatus => _lastStatus;

  /// Records [event] in the matching slot.
  void record(LinkEvent event) {
    switch (event) {
      case LinkWelcome():
        _lastWelcome = event;
        _lastRecord = null;
        _lastCalibrate = null;
      case LinkConfigure():
        _lastConfigure = event;
      case LinkSet():
        _lastSet = event;
      case LinkRecord():
        _lastRecord = event;
      case LinkStop():
        _lastRecord = null;
      case LinkCalibrate():
        _lastCalibrate = event;
      case LinkUploadStarted():
        _activeUpload = event;
      case LinkUploadEnded():
        _activeUpload = null;
      case LinkError():
        _lastError = event;
      case LinkDisconnected():
        _lastDisconnected = event;
        _activeUpload = null;
        _lastCalibrate = null;
      case LinkStatus():
        _lastStatus = event;
      case LinkSaved():
      case LinkUploadProgress():
      case LinkCue():
        break;
    }
  }

  /// Clears all retained events on a new connect or user disconnect.
  void clear() {
    _lastWelcome = null;
    _lastConfigure = null;
    _lastSet = null;
    _lastRecord = null;
    _lastCalibrate = null;
    _activeUpload = null;
    _lastError = null;
    _lastDisconnected = null;
    _lastStatus = null;
  }
}
