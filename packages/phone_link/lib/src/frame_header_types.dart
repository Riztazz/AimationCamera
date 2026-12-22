/// Media message payload kind carried in byte 6 of the binary frame header.
enum FrameKind {
  /// H.264 SPS + PPS parameter sets.
  parameterSets(0),

  /// H.264 key frame (IDR).
  key(1),

  /// H.264 delta frame.
  delta(2),

  /// End-of-take sentinel with zero payload.
  endOfTake(3),

  /// Depth frame carrying a 16-byte AIMD subheader plus raw or zlib depth bytes.
  depth(4);

  /// Wire byte value.
  final int wire;

  const FrameKind(this.wire);

  /// Decodes a wire byte into a [FrameKind], or null when unknown.
  static FrameKind? fromWire(int value) => switch (value) {
    0 => FrameKind.parameterSets,
    1 => FrameKind.key,
    2 => FrameKind.delta,
    3 => FrameKind.endOfTake,
    4 => FrameKind.depth,
    _ => null,
  };
}

/// Bit masks carried in byte 7 of the binary frame header; bits 6-7 are zero.
abstract final class FrameFlag {
  /// Frame belongs to an active recording.
  static const int recorded = 1 << 0;

  /// Exposure is locked.
  static const int exposureLocked = 1 << 1;

  /// Focus is locked.
  static const int focusLocked = 1 << 2;

  /// White balance is locked.
  static const int whiteBalanceLocked = 1 << 3;

  /// Camera intrinsics (fx, fy, cx, cy) are valid.
  static const int intrinsicsValid = 1 << 4;

  /// IMU gravity and rotation rate are valid.
  static const int imuValid = 1 << 5;

  /// Reserved bits 6-7 that must be zero.
  static const int reservedMask = 0xC0;
}
