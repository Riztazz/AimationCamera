import 'dart:convert';
import 'dart:math' as math;

import 'package:phone_link/phone_link.dart' as pl;

import 'camera_api.g.dart';
import 'camera_models.dart';

/// Maximum allowed bitrate (Mbit/s) for offline local recordings.
const int maxOfflineMbps = 50;

/// Target focal length (35 mm equivalent) when selecting the default offline main lens.
const int defaultOfflineFocalMm = 26;

/// One selectable resolution and frame rate option for offline local recording.
final class OfflineModeOption {
  /// Creates an offline recording mode option.
  const OfflineModeOption({
    required this.width,
    required this.height,
    required this.fps,
    required this.mbps,
  });

  /// Frame width in pixels.
  final int width;

  /// Frame height in pixels.
  final int height;

  /// Target frame rate in frames per second.
  final int fps;

  /// Encoder bitrate in Mbit/s (always <= [maxOfflineMbps]).
  final int mbps;

  /// Short UI label, such as `1080p60` or `2160p30`.
  String get label => '${height}p$fps';

  /// Converts this option into a [CameraConfig] for [lensId].
  CameraConfig toCameraConfig(String lensId) => CameraConfig(
    lens: lensId,
    width: width,
    height: height,
    fps: fps,
    mbps: mbps,
    keyIntervalS: 1,
  );

  @override
  bool operator ==(Object other) =>
      other is OfflineModeOption &&
      other.width == width &&
      other.height == height &&
      other.fps == fps &&
      other.mbps == mbps;

  @override
  int get hashCode => Object.hash(width, height, fps, mbps);
}

/// Shutter cap presets shown in offline aiming/recording controls.
final class OfflineShutterPreset {
  /// Creates a shutter preset.
  const OfflineShutterPreset({required this.label, this.capS});

  /// Plain display label (`Auto`, `1/250`, ...).
  final String label;

  /// Shutter cap in seconds, or null for `auto`.
  final double? capS;
}

/// Standard offline shutter presets.
const List<OfflineShutterPreset> offlineShutterPresets = <OfflineShutterPreset>[
  OfflineShutterPreset(label: 'Auto'),
  OfflineShutterPreset(label: '1/120', capS: 1.0 / 120.0),
  OfflineShutterPreset(label: '1/250', capS: 1.0 / 250.0),
  OfflineShutterPreset(label: '1/500', capS: 1.0 / 500.0),
  OfflineShutterPreset(label: '1/1000', capS: 1.0 / 1000.0),
];

/// Selects the default offline recording lens: `back-wide`, else the back lens
/// nearest to 26 mm (35 mm equiv.), else the first available lens.
pl.Lens selectDefaultOfflineLens(List<pl.Lens> lenses) {
  for (final lens in lenses) {
    if (lens.id == 'back-wide') return lens;
  }
  final backLenses = lenses.where((l) => l.position == 'back').toList();
  final candidates = backLenses.isNotEmpty ? backLenses : lenses;
  var best = candidates.first;
  var bestDelta = (best.focal35Mm - defaultOfflineFocalMm).abs();
  for (final lens in candidates.skip(1)) {
    final delta = (lens.focal35Mm - defaultOfflineFocalMm).abs();
    if (delta < bestDelta) {
      best = lens;
      bestDelta = delta;
    }
  }
  return best;
}

/// Builds supported offline modes for [lens], excluding `2160p60` and capping
/// bitrates at [maxOfflineMbps] (50 Mbit/s).
List<OfflineModeOption> buildOfflineModes(
  pl.Lens lens, {
  int maxEncoderMbps = maxOfflineMbps,
}) {
  final capMbps = math.min(maxEncoderMbps, maxOfflineMbps);
  final seen = <String>{};
  final options = <OfflineModeOption>[];
  for (final mode in lens.modes) {
    if (mode.heightPx > 2160 || mode.widthPx > 3840) continue;
    for (final fps in mode.fps) {
      if (fps != 30 && fps != 60) continue;
      // Design 460 offline rule: exclude 2160p60.
      if (mode.heightPx >= 2160 && fps > 30) continue;
      final key = '${mode.widthPx}x${mode.heightPx}@$fps';
      if (!seen.add(key)) continue;
      final targetMbps = _recommendedOfflineMbps(
        heightPx: mode.heightPx,
        fps: fps,
      );
      options.add(
        OfflineModeOption(
          width: mode.widthPx,
          height: mode.heightPx,
          fps: fps,
          mbps: math.min(targetMbps, capMbps),
        ),
      );
    }
  }
  options.sort((a, b) {
    final resCmp = a.height.compareTo(b.height);
    if (resCmp != 0) return resCmp;
    return a.fps.compareTo(b.fps);
  });
  return options;
}

/// Picks the default offline mode: `1080p60` (24 Mbit/s), else `1080p30`,
/// else `2160p30` (50 Mbit/s max), else the first supported mode.
OfflineModeOption selectDefaultOfflineMode(List<OfflineModeOption> modes) {
  for (final m in modes) {
    if (m.width == 1920 && m.height == 1080 && m.fps == 60) return m;
  }
  for (final m in modes) {
    if (m.width == 1920 && m.height == 1080 && m.fps == 30) return m;
  }
  for (final m in modes) {
    if (m.width == 3840 && m.height == 2160 && m.fps == 30) return m;
  }
  if (modes.isNotEmpty) return modes.first;
  return const OfflineModeOption(width: 1920, height: 1080, fps: 30, mbps: 16);
}

/// Estimates remaining offline recording seconds above the 512 MB auto-stop floor.
int? estimateRemainingRecordSeconds({
  required int freeStorageMb,
  required int mbps,
}) {
  if (mbps <= 0 || freeStorageMb <= 0) return null;
  const reserveMb = pl.defaultStopThresholdBytes ~/ (1024 * 1024);
  final usableMb = math.max(0, freeStorageMb - reserveMb);
  final mbPerSec = mbps / 8.0;
  return (usableMb / mbPerSec).floor();
}

/// Formats [seconds] as `Xh Ym` or `Ym Zs` for the offline storage countdown.
String formatRemainingStorageTime(int seconds) {
  if (seconds <= 0) return '0m 00s';
  final hours = seconds ~/ 3600;
  final mins = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return '${hours}h ${mins.toString().padLeft(2, '0')}m';
  }
  return '${mins}m ${secs.toString().padLeft(2, '0')}s';
}

/// Generates an ASCII, filesystem-safe offline take ID from [nowUtc].
String generateOfflineTakeId(DateTime nowUtc) {
  final t = nowUtc.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return 'offline_${t.year.toString().padLeft(4, '0')}'
      '${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
}

/// Masks camera matrix and IMU fields/flags according to Settings opt-outs.
///
/// Shared by both linked streaming and offline recording into [pl.TakeStore].
EncodedFrame maskFrameOptOuts(
  EncodedFrame frame, {
  required bool sendCameraMatrix,
  required bool sendImu,
}) {
  if (sendCameraMatrix && sendImu) return frame;
  var flags = frame.flags;
  if (!sendCameraMatrix) flags &= ~pl.FrameFlag.intrinsicsValid;
  if (!sendImu) flags &= ~pl.FrameFlag.imuValid;
  return EncodedFrame(
    stream: frame.stream,
    kind: frame.kind,
    flags: flags,
    frameIndex: frame.frameIndex,
    captureTimeNs: frame.captureTimeNs,
    exposureNs: frame.exposureNs,
    iso: frame.iso,
    lensPosition: frame.lensPosition,
    fx: sendCameraMatrix ? frame.fx : 0.0,
    fy: sendCameraMatrix ? frame.fy : 0.0,
    cx: sendCameraMatrix ? frame.cx : 0.0,
    cy: sendCameraMatrix ? frame.cy : 0.0,
    zoom: frame.zoom,
    width: frame.width,
    height: frame.height,
    gravityX: sendImu ? frame.gravityX : 0.0,
    gravityY: sendImu ? frame.gravityY : 0.0,
    gravityZ: sendImu ? frame.gravityZ : 0.0,
    rotationRateX: sendImu ? frame.rotationRateX : 0.0,
    rotationRateY: sendImu ? frame.rotationRateY : 0.0,
    rotationRateZ: sendImu ? frame.rotationRateZ : 0.0,
    bytes: frame.bytes,
  );
}

/// Parses a filtered [CapabilityReport] into a Protocol v2 [pl.HelloMessage], or null.
pl.HelloMessage? parseFilteredHello(
  CapabilityReport? report,
  PhoneSendPrefs prefs,
) {
  if (report == null) return null;
  final filtered = report.toFilteredHello(prefs);
  return switch (pl.ControlMessage.parse(jsonEncode(filtered))) {
    pl.Ok(value: final pl.HelloMessage hello) => hello,
    _ => null,
  };
}

int _recommendedOfflineMbps({required int heightPx, required int fps}) {
  if (heightPx >= 2160) return 50;
  if (heightPx >= 1080) return fps >= 60 ? 24 : 16;
  return fps >= 60 ? 12 : 8;
}
