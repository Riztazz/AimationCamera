import 'package:phone_link/phone_link.dart' as pl;

import '../../data/camera_models.dart';
import '../../data/capture_controller.dart';
import '../../data/offline_capture_policy.dart';

/// Immutable UI state of the Live screen (linked and standalone offline modes).
final class LiveState {
  /// Creates a live screen state.
  const LiveState({
    this.mode = CaptureMode.linked,
    this.pcName = 'DESKTOP',
    this.aimTextureId,
    this.lensId = 'back-wide',
    this.lensFacing = 'back',
    this.sensorOrientationDeg = 90,
    this.isRecording = false,
    this.isFinalizing = false,
    this.isUploading = false,
    this.uploadingTake,
    this.uploadAckSeq = 0,
    this.uploadTotalSeq = 0,
    this.canStopAndSaveLocally = false,
    this.savedLocallyNotice,
    this.recordingSeconds = 0,
    this.width = 3840,
    this.height = 2160,
    this.fps = 60,
    this.mbps = 0.0,
    this.targetMbps = 24,
    this.frameRateHz = 0,
    this.shutterLabel = '1/250',
    this.iso = 320,
    this.exposureLocked = true,
    this.activeFlags = 0,
    this.torchOn = false,
    this.allowTorch = true,
    this.lensHasTorch = true,
    this.sendCameraMatrix = true,
    this.sendImu = true,
    this.dimWhileRecording = false,
    this.flashOnCues = true,
    this.handsFreeClap = false,
    this.clapListening = false,
    this.clapAwaitingSecond = false,
    this.clapLevel01 = 0.0,
    this.clapError,
    this.offlineCountdownSeconds = 0,
    this.offlineCountdownRemaining,
    this.offlineFlashTorch = true,
    this.waitingSeconds = 0.0,
    this.droppedFrames = 0,
    this.batteryPercent,
    this.charging = false,
    this.heatState = 'nominal',
    this.wifiState = 'good',
    this.freeStorageMb,
    this.remainingRecordSeconds,
    this.frameCount = 0,
    this.activeCue = const CueNone(),
    this.disconnectedReason,
    this.linkError,
    this.cameraError,
    this.offlineLenses = const <pl.Lens>[],
    this.offlineModes = const <OfflineModeOption>[],
    this.selectedOfflineMode,
    this.selectedShutterIndex = 0,
    this.depthEnabled = false,
    this.depthFps = 0,
    this.depthFrameCount = 0,
    this.depthRateHz = 0,
    this.depthWidth = 0,
    this.depthHeight = 0,
    this.lensHasDepth = false,
  });

  /// Active session mode (linked to PC or standalone offline).
  final CaptureMode mode;

  /// Display name of the paired PC.
  final String pcName;

  /// Flutter external texture ID on iOS, or null on the fake backend.
  final int? aimTextureId;

  /// Active lens identifier (`back-wide`, etc.).
  final String lensId;

  /// Physical camera facing (`back` or `front`).
  final String lensFacing;

  /// Physical sensor mounting orientation in clockwise degrees (0, 90, 180, 270).
  final int sensorOrientationDeg;

  /// Whether a take is currently recording.
  final bool isRecording;

  /// Whether a take is currently finalizing/saving to disk.
  final bool isFinalizing;

  /// Whether an exclusive `stream=1` offline upload is active.
  final bool isUploading;

  /// Take ID currently uploading, or null.
  final String? uploadingTake;

  /// Highest uploaded sequence number acknowledged by the PC.
  final int uploadAckSeq;

  /// Total sequence count for the uploading take.
  final int uploadTotalSeq;

  /// Whether the mid-take Wi-Fi drop "Stop & Save Locally" recovery action is available.
  final bool canStopAndSaveLocally;

  /// Brief confirmation message shown after saving a take locally.
  final String? savedLocallyNotice;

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

  /// Configured target bitrate in Mbit/s (used for offline remaining time estimate).
  final int targetMbps;

  /// Measured frame rate in frames per second.
  final int frameRateHz;

  /// Formatted shutter label, such as `1/250`.
  final String shutterLabel;

  /// Current sensor ISO.
  final int iso;

  /// Whether exposure is locked.
  final bool exposureLocked;

  /// Latest AIMF v2 frame header flag bitmask.
  final int activeFlags;

  /// Whether hardware torch is currently active.
  final bool torchOn;

  /// Whether Settings allows torch usage.
  final bool allowTorch;

  /// Whether the active lens supports a torch.
  final bool lensHasTorch;

  /// Whether camera matrix row is shown.
  final bool sendCameraMatrix;

  /// Whether gravity/gyro row is shown.
  final bool sendImu;

  /// Whether the screen dims while recording.
  final bool dimWhileRecording;

  /// Whether visual cues flash full screen.
  final bool flashOnCues;

  /// Whether hands-free double-clap detection is enabled in Settings.
  final bool handsFreeClap;

  /// Whether the native microphone clap listener is currently active in the foreground.
  final bool clapListening;

  /// Whether a validated first clap is awaiting a second clap.
  final bool clapAwaitingSecond;

  /// Metered microphone peak level in `[0.0, 1.0]` while listening.
  final double clapLevel01;

  /// Non-blocking notice when microphone access for double-clap failed or was denied.
  final ({String message, String fix})? clapError;

  /// Selected offline self-timer preset in seconds (`0`, `3`, `5`, `10`).
  final int offlineCountdownSeconds;

  /// Active offline self-timer countdown remaining in seconds, or null when idle.
  final int? offlineCountdownRemaining;

  /// Whether offline recording flashes the hardware torch briefly on start.
  final bool offlineFlashTorch;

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

  /// Wi-Fi quality label (`good`, `reconnecting`, `lost`, `offline`).
  final String wifiState;

  /// Device free storage in megabytes, or null while unknown.
  final int? freeStorageMb;

  /// Estimated remaining offline recordable seconds above 512 MB floor, or null.
  final int? remainingRecordSeconds;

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

  /// Available lenses when in offline mode.
  final List<pl.Lens> offlineLenses;

  /// Available resolution/fps modes (excluding 2160p60) for the selected offline lens.
  final List<OfflineModeOption> offlineModes;

  /// Currently selected offline mode, if in offline mode.
  final OfflineModeOption? selectedOfflineMode;

  /// Selected index into [offlineShutterPresets].
  final int selectedShutterIndex;

  /// Whether LiDAR/depth streaming is active on the current camera configuration.
  final bool depthEnabled;

  /// Configured target depth frame rate in Hz (0 when depth is off).
  final int depthFps;

  /// Total depth frames received from [CameraBackend.frames].
  final int depthFrameCount;

  /// Measured depth frame rate in Hz (0 before depth frames are measured).
  final int depthRateHz;

  /// Latest received depth grid width in pixels (0 when inactive).
  final int depthWidth;

  /// Latest received depth grid height in pixels (0 when inactive).
  final int depthHeight;

  /// Whether the active offline lens supports LiDAR/depth capture.
  final bool lensHasDepth;

  /// Effective depth rate shown on the Live status badge and stream row.
  int get activeDepthHz {
    if (!depthEnabled) return 0;
    if (depthRateHz > 0) return depthRateHz;
    if (depthFps <= 0) return 0;
    return isRecording ? depthFps : (depthFps < 15 ? depthFps : 15);
  }

  /// Compact badge label shown on the Live preview when depth is active.
  String get depthBadgeLabel {
    final hz = activeDepthHz;
    return hz > 0 ? 'LiDAR $hz Hz' : 'LiDAR';
  }

  /// Whether Disconnect / Done is allowed (disabled while recording, finalizing, or uploading).
  bool get canDisconnect => !isRecording && !isFinalizing && !isUploading;

  /// Upload progress fraction in `[0.0, 1.0]`, or null while indeterminate.
  double? get uploadFraction => uploadTotalSeq > 0
      ? (uploadAckSeq / uploadTotalSeq).clamp(0.0, 1.0)
      : null;

  /// Formats [recordingSeconds] as `m:ss`.
  String get formattedRecordingTime {
    final mins = recordingSeconds ~/ 60;
    final secs = (recordingSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  /// Returns a copy with selected fields replaced.
  LiveState copyWith({
    CaptureMode? mode,
    String? pcName,
    int? aimTextureId,
    String? lensId,
    String? lensFacing,
    int? sensorOrientationDeg,
    bool? isRecording,
    bool? isFinalizing,
    bool? isUploading,
    String? uploadingTake,
    bool clearUploadingTake = false,
    int? uploadAckSeq,
    int? uploadTotalSeq,
    bool? canStopAndSaveLocally,
    String? savedLocallyNotice,
    bool clearSavedLocallyNotice = false,
    int? recordingSeconds,
    int? width,
    int? height,
    int? fps,
    double? mbps,
    int? targetMbps,
    int? frameRateHz,
    String? shutterLabel,
    int? iso,
    bool? exposureLocked,
    int? activeFlags,
    bool? torchOn,
    bool? allowTorch,
    bool? lensHasTorch,
    bool? sendCameraMatrix,
    bool? sendImu,
    bool? dimWhileRecording,
    bool? flashOnCues,
    bool? handsFreeClap,
    bool? clapListening,
    bool? clapAwaitingSecond,
    double? clapLevel01,
    ({String message, String fix})? clapError,
    bool clearClapError = false,
    int? offlineCountdownSeconds,
    int? offlineCountdownRemaining,
    bool clearOfflineCountdownRemaining = false,
    bool? offlineFlashTorch,
    double? waitingSeconds,
    int? droppedFrames,
    int? batteryPercent,
    bool clearBattery = false,
    bool? charging,
    String? heatState,
    String? wifiState,
    int? freeStorageMb,
    int? remainingRecordSeconds,
    int? frameCount,
    CueEvent? activeCue,
    String? disconnectedReason,
    bool clearDisconnect = false,
    ({String message, String fix})? linkError,
    bool clearLinkError = false,
    ({String title, String message, String fix})? cameraError,
    bool clearCameraError = false,
    List<pl.Lens>? offlineLenses,
    List<OfflineModeOption>? offlineModes,
    OfflineModeOption? selectedOfflineMode,
    int? selectedShutterIndex,
    bool? depthEnabled,
    int? depthFps,
    int? depthFrameCount,
    int? depthRateHz,
    int? depthWidth,
    int? depthHeight,
    bool? lensHasDepth,
  }) => LiveState(
    mode: mode ?? this.mode,
    pcName: pcName ?? this.pcName,
    aimTextureId: aimTextureId ?? this.aimTextureId,
    lensId: lensId ?? this.lensId,
    lensFacing: lensFacing ?? this.lensFacing,
    sensorOrientationDeg: sensorOrientationDeg ?? this.sensorOrientationDeg,
    isRecording: isRecording ?? this.isRecording,
    isFinalizing: isFinalizing ?? this.isFinalizing,
    isUploading: isUploading ?? this.isUploading,
    uploadingTake: clearUploadingTake
        ? null
        : (uploadingTake ?? this.uploadingTake),
    uploadAckSeq: uploadAckSeq ?? this.uploadAckSeq,
    uploadTotalSeq: uploadTotalSeq ?? this.uploadTotalSeq,
    canStopAndSaveLocally: canStopAndSaveLocally ?? this.canStopAndSaveLocally,
    savedLocallyNotice: clearSavedLocallyNotice
        ? null
        : (savedLocallyNotice ?? this.savedLocallyNotice),
    recordingSeconds: recordingSeconds ?? this.recordingSeconds,
    width: width ?? this.width,
    height: height ?? this.height,
    fps: fps ?? this.fps,
    mbps: mbps ?? this.mbps,
    targetMbps: targetMbps ?? this.targetMbps,
    frameRateHz: frameRateHz ?? this.frameRateHz,
    shutterLabel: shutterLabel ?? this.shutterLabel,
    iso: iso ?? this.iso,
    exposureLocked: exposureLocked ?? this.exposureLocked,
    activeFlags: activeFlags ?? this.activeFlags,
    torchOn: torchOn ?? this.torchOn,
    allowTorch: allowTorch ?? this.allowTorch,
    lensHasTorch: lensHasTorch ?? this.lensHasTorch,
    sendCameraMatrix: sendCameraMatrix ?? this.sendCameraMatrix,
    sendImu: sendImu ?? this.sendImu,
    dimWhileRecording: dimWhileRecording ?? this.dimWhileRecording,
    flashOnCues: flashOnCues ?? this.flashOnCues,
    handsFreeClap: handsFreeClap ?? this.handsFreeClap,
    clapListening: clapListening ?? this.clapListening,
    clapAwaitingSecond: clapAwaitingSecond ?? this.clapAwaitingSecond,
    clapLevel01: clapLevel01 ?? this.clapLevel01,
    clapError: clearClapError ? null : (clapError ?? this.clapError),
    offlineCountdownSeconds:
        offlineCountdownSeconds ?? this.offlineCountdownSeconds,
    offlineCountdownRemaining: clearOfflineCountdownRemaining
        ? null
        : (offlineCountdownRemaining ?? this.offlineCountdownRemaining),
    offlineFlashTorch: offlineFlashTorch ?? this.offlineFlashTorch,
    waitingSeconds: waitingSeconds ?? this.waitingSeconds,
    droppedFrames: droppedFrames ?? this.droppedFrames,
    batteryPercent: clearBattery
        ? null
        : (batteryPercent ?? this.batteryPercent),
    charging: charging ?? this.charging,
    heatState: heatState ?? this.heatState,
    wifiState: wifiState ?? this.wifiState,
    freeStorageMb: freeStorageMb ?? this.freeStorageMb,
    remainingRecordSeconds:
        remainingRecordSeconds ?? this.remainingRecordSeconds,
    frameCount: frameCount ?? this.frameCount,
    activeCue: activeCue ?? this.activeCue,
    disconnectedReason: clearDisconnect
        ? null
        : (disconnectedReason ?? this.disconnectedReason),
    linkError: clearLinkError ? null : (linkError ?? this.linkError),
    cameraError: clearCameraError ? null : (cameraError ?? this.cameraError),
    offlineLenses: offlineLenses ?? this.offlineLenses,
    offlineModes: offlineModes ?? this.offlineModes,
    selectedOfflineMode: selectedOfflineMode ?? this.selectedOfflineMode,
    selectedShutterIndex: selectedShutterIndex ?? this.selectedShutterIndex,
    depthEnabled: depthEnabled ?? this.depthEnabled,
    depthFps: depthFps ?? this.depthFps,
    depthFrameCount: depthFrameCount ?? this.depthFrameCount,
    depthRateHz: depthRateHz ?? this.depthRateHz,
    depthWidth: depthWidth ?? this.depthWidth,
    depthHeight: depthHeight ?? this.depthHeight,
    lensHasDepth: lensHasDepth ?? this.lensHasDepth,
  );
}
