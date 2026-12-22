import 'package:phone_link/phone_link.dart' as pl;

import 'camera_api.g.dart';
import 'offline_capture_policy.dart';

/// Result of resolving an offline capture mode when LiDAR depth is turned on.
typedef OfflineDepthResolution = ({
  OfflineModeOption mode,
  pl.DepthMode depthMode,
  OfflineModeOption? fallbackFrom,
});

/// Returns true when [lens] is `back-wide` and advertises at least one depth mode.
bool lensSupportsDepth(pl.Lens? lens) =>
    lens != null &&
    lens.id == 'back-wide' &&
    lens.depth != null &&
    lens.depth!.modes.isNotEmpty;

/// Returns the matching [pl.DepthMode] on [lens] for [option], or null when unsupported.
pl.DepthMode? matchingDepthMode(pl.Lens lens, OfflineModeOption option) {
  final depth = lens.depth;
  if (depth == null) return null;
  for (final mode in depth.modes) {
    if (mode.widthPx == option.width &&
        mode.heightPx == option.height &&
        mode.fps.contains(option.fps)) {
      return mode;
    }
  }
  return null;
}

/// Resolves an offline mode compatible with [lens]'s depth modes.
///
/// Keeps [current] when depth supports it directly; otherwise switches to the
/// highest depth-capable frame rate at the same resolution (e.g. `1080p60` to
/// `1080p30`) and records [current] in `fallbackFrom` so turning depth off can
/// restore it. Falls back to `1080p30`, `2160p30`, or the first supported mode.
OfflineDepthResolution? resolveOfflineModeForDepth({
  required pl.Lens lens,
  required List<OfflineModeOption> modes,
  required OfflineModeOption current,
}) {
  if (!lensSupportsDepth(lens)) return null;
  final direct = matchingDepthMode(lens, current);
  if (direct != null) {
    return (mode: current, depthMode: direct, fallbackFrom: null);
  }
  final sameRes = modes
      .where(
        (m) =>
            m.width == current.width &&
            m.height == current.height &&
            matchingDepthMode(lens, m) != null,
      )
      .toList();
  if (sameRes.isNotEmpty) {
    sameRes.sort((a, b) => b.fps.compareTo(a.fps));
    final picked = sameRes.first;
    return (
      mode: picked,
      depthMode: matchingDepthMode(lens, picked)!,
      fallbackFrom: current,
    );
  }
  final compatible = modes
      .where((m) => matchingDepthMode(lens, m) != null)
      .toList();
  if (compatible.isEmpty) return null;
  final picked = selectDefaultOfflineMode(compatible);
  return (
    mode: picked,
    depthMode: matchingDepthMode(lens, picked)!,
    fallbackFrom: current,
  );
}

/// Converts [option] for [lensId] into a [CameraConfig] with explicit depth flags.
CameraConfig toOfflineCameraConfig(
  OfflineModeOption option,
  String lensId, {
  bool depth = false,
  int? depthFps,
}) => CameraConfig(
  lens: lensId,
  width: option.width,
  height: option.height,
  fps: option.fps,
  mbps: option.mbps,
  keyIntervalS: 1,
  depth: depth,
  depthFps: depth ? depthFps : null,
);
