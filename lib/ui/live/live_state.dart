import '../../data/camera_models.dart';

/// Immutable UI state of the Live screen.
final class LiveState {
  /// Creates a live screen state.
  const LiveState({
    this.pcName = 'DESKTOP',
    this.aimTextureId,
    this.isRecording = false,
    this.recordingSeconds = 0,
    this.width = 3840,
    this.height = 2160,
    this.fps = 60,
    this.mbps = 0.0,
    this.frameRateHz = 0,
    this.shutterLabel = '1/250',
    this.iso = 320,
    this.exposureLocked = true,
    this.sendCameraMatrix = true,
    this.sendImu = true,
    this.dimWhileRecording = false,
    this.flashOnCues = true,
    this.waitingSeconds = 0.0,
    this.droppedFrames = 0,
    this.batteryPercent,
    this.charging = false,
    this.heatState = 'nominal',
    this.wifiState = 'good',
    this.frameCount = 0,
    this.activeCue = const CueNone(),
    this.disconnectedReason,
    this.linkError,
    this.cameraError,
  });

  /// Display name of the paired PC.
  final String pcName;

  /// Flutter external texture ID on iOS, or null on the fake backend.
  final int? aimTextureId;

  /// Whether AImation is recording a take.
  final bool isRecording;

  /// Elapsed recording duration in whole seconds.
  final int recordingSeconds;

  /// Active video width in pixels.
  final int width;

  /// Active video height in pixels.
  final int height;

  /// Active video target frame rate.
  final int fps;

  /// Measured outbound video bitrate in Mbit/s.
  final double mbps;

  /// Measured frame rate in frames per second.
  final int frameRateHz;

  /// Formatted shutter label, such as `1/250`.
  final String shutterLabel;

  /// Current sensor ISO.
  final int iso;

  /// Whether exposure is locked.
  final bool exposureLocked;

  /// Whether camera matrix row is shown.
  final bool sendCameraMatrix;

  /// Whether gravity/gyro row is shown.
  final bool sendImu;

  /// Whether the screen dims while recording.
  final bool dimWhileRecording;

  /// Whether visual cues flash full screen.
  final bool flashOnCues;

  /// Seconds of encoded frames queued in spool waiting to send.
  final double waitingSeconds;

  /// Cumulative dropped camera frames (sequence gaps).
  final int droppedFrames;

  /// Battery level percent (`0`..`100`), or null while unknown.
  final int? batteryPercent;

  /// Whether the device is plugged in and charging.
  final bool charging;

  /// Thermal state label (`nominal`, `fair`, `serious`, `critical`).
  final String heatState;

  /// Wi-Fi quality label (`good`, `weak`, `lost`).
  final String wifiState;

  /// Total frames received from [CameraBackend.frames].
  final int frameCount;

  /// Active full-screen cue flash.
  final CueEvent activeCue;

  /// Non-null once the link dropped or disconnected.
  final String? disconnectedReason;

  /// The refusal or error reported by AImation on `/control`, or null.
  final ({String message, String fix})? linkError;

  /// The camera error banner shown on Live (stopped camera or refused mode).
  final ({String title, String message, String fix})? cameraError;

  /// Formats [recordingSeconds] as `m:ss`.
  String get formattedRecordingTime {
    final mins = recordingSeconds ~/ 60;
    final secs = (recordingSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  /// Returns a copy with selected fields replaced.
  LiveState copyWith({
    String? pcName,
    int? aimTextureId,
    bool? isRecording,
    int? recordingSeconds,
    int? width,
    int? height,
    int? fps,
    double? mbps,
    int? frameRateHz,
    String? shutterLabel,
    int? iso,
    bool? exposureLocked,
    bool? sendCameraMatrix,
    bool? sendImu,
    bool? dimWhileRecording,
    bool? flashOnCues,
    double? waitingSeconds,
    int? droppedFrames,
    int? batteryPercent,
    bool clearBattery = false,
    bool? charging,
    String? heatState,
    String? wifiState,
    int? frameCount,
    CueEvent? activeCue,
    String? disconnectedReason,
    bool clearDisconnect = false,
    ({String message, String fix})? linkError,
    bool clearLinkError = false,
    ({String title, String message, String fix})? cameraError,
    bool clearCameraError = false,
  }) => LiveState(
    pcName: pcName ?? this.pcName,
    aimTextureId: aimTextureId ?? this.aimTextureId,
    isRecording: isRecording ?? this.isRecording,
    recordingSeconds: recordingSeconds ?? this.recordingSeconds,
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    mbps: mbps ?? this.mbps,
    frameRateHz: frameRateHz ?? this.frameRateHz,
    shutterLabel: shutterLabel ?? this.shutterLabel,
    iso: iso ?? this.iso,
    exposureLocked: exposureLocked ?? this.exposureLocked,
    sendCameraMatrix: sendCameraMatrix ?? this.sendCameraMatrix,
    sendImu: sendImu ?? this.sendImu,
    dimWhileRecording: dimWhileRecording ?? this.dimWhileRecording,
    flashOnCues: flashOnCues ?? this.flashOnCues,
    waitingSeconds: waitingSeconds ?? this.waitingSeconds,
    droppedFrames: droppedFrames ?? this.droppedFrames,
    batteryPercent: clearBattery
        ? null
        : (batteryPercent ?? this.batteryPercent),
    charging: charging ?? this.charging,
    heatState: heatState ?? this.heatState,
    wifiState: wifiState ?? this.wifiState,
    frameCount: frameCount ?? this.frameCount,
    activeCue: activeCue ?? this.activeCue,
    disconnectedReason: clearDisconnect
        ? null
        : (disconnectedReason ?? this.disconnectedReason),
    linkError: clearLinkError ? null : (linkError ?? this.linkError),
    cameraError: clearCameraError ? null : (cameraError ?? this.cameraError),
  );
}
