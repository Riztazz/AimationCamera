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
  );
}
