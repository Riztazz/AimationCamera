/// Clock source quality reported in `hello.clock`.
enum ClockKind {
  /// Hardware sensor clock.
  sensor('sensor'),

  /// Unknown or uncalibrated clock.
  unknown('unknown');

  /// Canonical JSON string value.
  final String wire;

  const ClockKind(this.wire);

  /// Parses [wire], or returns null when invalid.
  static ClockKind? fromWire(String value) => switch (value) {
    'sensor' => ClockKind.sensor,
    'unknown' => ClockKind.unknown,
    _ => null,
  };
}

/// Resolution and supported frame rates of one camera lens mode.
final class VideoMode {
  /// Width in pixels.
  final int widthPx;

  /// Height in pixels.
  final int heightPx;

  /// Supported integer frame rates.
  final List<int> fps;

  /// Creates a video mode.
  const VideoMode({
    required this.widthPx,
    required this.heightPx,
    required this.fps,
  });
}

/// One physical camera lens reported in `hello.lenses`.
final class Lens {
  /// Stable lens identifier.
  final String id;

  /// Human-readable lens label.
  final String label;

  /// Camera facing position (`back` or `front`).
  final String position;

  /// 35mm-equivalent focal length in millimetres.
  final int focal35Mm;

  /// Supported video modes.
  final List<VideoMode> modes;

  /// Supported manual shutter range `(minNs, maxNs)`, or null when absent.
  final (int, int)? shutterNs;

  /// Supported manual ISO range `(min, max)`, or null when absent.
  final (int, int)? iso;

  /// Supported focus mode names.
  final List<String> focusModes;

  /// Supported white balance mode names.
  final List<String> whiteBalanceModes;

  /// Whether optical/electronic stabilization can be turned off.
  final bool stabilizationOff;

  /// Intrinsics availability (`per-frame` or `none`).
  final String intrinsics;

  /// Whether distortion coefficients are reported.
  final bool distortion;

  /// Whether the lens has a torch.
  final bool torch;

  /// Creates a lens capability record.
  const Lens({
    required this.id,
    required this.label,
    required this.position,
    required this.focal35Mm,
    required this.modes,
    this.shutterNs,
    this.iso,
    required this.focusModes,
    required this.whiteBalanceModes,
    required this.stabilizationOff,
    required this.intrinsics,
    required this.distortion,
    required this.torch,
  });
}

/// Device identity reported in `hello.device`.
final class DeviceInfo {
  /// Platform (`ios` or `android`).
  final String platform;

  /// Hardware model identifier.
  final String model;

  /// OS version string.
  final String os;

  /// Display device name.
  final String name;

  /// Creates a device info record.
  const DeviceInfo({
    required this.platform,
    required this.model,
    required this.os,
    required this.name,
  });
}

/// Maximum resolution, frame rate, and bitrate of a hardware video encoder.
final class EncoderMax {
  /// Maximum width in pixels.
  final int widthPx;

  /// Maximum height in pixels.
  final int heightPx;

  /// Maximum frame rate.
  final int fps;

  /// Maximum bitrate in Mbps.
  final int mbps;

  /// Creates an encoder maximum record.
  const EncoderMax({
    required this.widthPx,
    required this.heightPx,
    required this.fps,
    required this.mbps,
  });
}

/// Supported video encoder reported in `hello.encoders`.
final class EncoderCapability {
  /// Codec name (such as `h264`).
  final String codec;

  /// Profile name (such as `high`).
  final String profile;

  /// Maximum supported parameters.
  final EncoderMax max;

  /// Creates an encoder capability.
  const EncoderCapability({
    required this.codec,
    required this.profile,
    required this.max,
  });
}

/// Additional encoder reported under `hello.notUsedYet.encoders`.
final class UnusedEncoder {
  /// Codec name (such as `hevc`).
  final String codec;

  /// Profile name (such as `main`).
  final String profile;

  /// Creates an unused encoder entry.
  const UnusedEncoder({required this.codec, required this.profile});
}

/// Depth sensor reported under `hello.notUsedYet.depth`.
final class DepthCapability {
  /// Depth sensor kind (such as `lidar`).
  final String kind;

  /// Depth map width in pixels.
  final int widthPx;

  /// Depth map height in pixels.
  final int heightPx;

  /// Depth map frame rate.
  final int fps;

  /// Creates a depth capability entry.
  const DepthCapability({
    required this.kind,
    required this.widthPx,
    required this.heightPx,
    required this.fps,
  });
}

/// Capabilities reported by the phone that AImation does not consume yet.
final class NotUsedYet {
  /// Additional codecs.
  final List<UnusedEncoder>? encoders;

  /// Depth sensor info.
  final DepthCapability? depth;

  /// Multi-camera lens pairs.
  final List<List<String>>? multiCamera;

  /// Whether lens pose extrinsics are available.
  final bool? lensPose;

  /// Whether 10-bit HDR capture is available.
  final bool? hdr10;

  /// Creates a notUsedYet capability bundle.
  const NotUsedYet({
    this.encoders,
    this.depth,
    this.multiCamera,
    this.lensPose,
    this.hdr10,
  });
}

/// IMU sensor capabilities reported in `hello.imu`.
final class ImuCapability {
  /// Whether gravity vector is available.
  final bool gravity;

  /// Gyroscope sample rate in Hz.
  final int gyroHz;

  /// Creates an IMU capability record.
  const ImuCapability({required this.gravity, required this.gyroHz});
}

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
