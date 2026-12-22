import 'capabilities.dart';

/// Lens features queried before sending a camera setting.
enum LensFeature {
  /// Manual shutter control.
  manualShutter,

  /// Manual ISO control.
  manualIso,

  /// Focus lock mode.
  focusLock,

  /// Manual focus lens position.
  focusPosition,

  /// White balance lock mode.
  whiteBalanceLock,

  /// Stabilization disable support.
  stabilizationOff,

  /// Per-frame camera intrinsics.
  perFrameIntrinsics,

  /// Lens distortion reporting.
  distortion,

  /// Torch control.
  torch,

  /// Synchronized depth capture.
  depth,
}

/// Whether [lens] advertises support for [feature].
bool supportsLensFeature(Lens lens, LensFeature feature) => switch (feature) {
  LensFeature.manualShutter => lens.shutterNs != null,
  LensFeature.manualIso => lens.iso != null,
  LensFeature.focusLock => lens.focusModes.contains('locked'),
  LensFeature.focusPosition => lens.focusModes.contains('position'),
  LensFeature.whiteBalanceLock => lens.whiteBalanceModes.contains('locked'),
  LensFeature.stabilizationOff => lens.stabilizationOff,
  LensFeature.perFrameIntrinsics => lens.intrinsics == 'per-frame',
  LensFeature.distortion => lens.distortion,
  LensFeature.torch => lens.torch,
  LensFeature.depth => lens.depth != null && lens.depth!.modes.isNotEmpty,
};

final List<(String, bool Function(NotUsedYet))> _unusedRows = [
  ('HEVC', (u) => u.encoders != null && u.encoders!.isNotEmpty),
  ('LiDAR depth', (u) => u.depth != null),
  ('second camera', (u) => u.multiCamera != null && u.multiCamera!.isNotEmpty),
  ('lens pose', (u) => u.lensPose ?? false),
  ('10-bit HDR', (u) => u.hdr10 ?? false),
];

/// Plain display names for the capabilities present in [unused].
List<String> notUsedYetNames(NotUsedYet unused) =>
    _unusedRows.where((row) => row.$2(unused)).map((row) => row.$1).toList();
