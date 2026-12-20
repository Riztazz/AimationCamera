import AVFoundation
import CoreMedia
import CoreVideo

/// The physical back lenses, their 8-bit 4:2:0 formats, and the mode a device runs.
enum CaptureFormat {
  /// The physical back lens types. A virtual multi-lens device is never used.
  static let backLensTypes: [AVCaptureDevice.DeviceType] = [
    .builtInWideAngleCamera,
    .builtInTelephotoCamera,
    .builtInUltraWideCamera,
  ]

  /// A discovery of the physical back lenses.
  static func backLensDiscovery() -> AVCaptureDevice.DiscoverySession {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: backLensTypes,
      mediaType: .video,
      position: .back
    )
  }

  /// The physical back lens with the link id [id], or nil when this phone has none.
  static func backLens(id: String) -> AVCaptureDevice? {
    backLensDiscovery().devices.first { CapabilityScan.lensId(for: $0.deviceType) == id }
  }

  /// Whether [format] is an 8-bit 4:2:0 video format.
  static func is420(_ format: AVCaptureDevice.Format) -> Bool {
    let desc = format.formatDescription
    guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { return false }
    let sub = CMFormatDescriptionGetMediaSubType(desc)
    return sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
  }

  /// The 8-bit 4:2:0 formats of [device] at exactly [width] x [height].
  static func formats(
    of device: AVCaptureDevice,
    width: Int32,
    height: Int32
  ) -> [AVCaptureDevice.Format] {
    device.formats.filter { format in
      let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
      return is420(format) && dims.width == width && dims.height == height
    }
  }

  /// Whether [format] runs at [fps] in one of its frame rate ranges.
  static func supports(_ format: AVCaptureDevice.Format, fps: Int32) -> Bool {
    format.videoSupportedFrameRateRanges.contains {
      Double(fps) >= $0.minFrameRate && Double(fps) <= $0.maxFrameRate
    }
  }

  /// The size of the device's active format and the rate its frame duration gives,
  /// falling back to the active format's frame rate range when the duration is invalid.
  static func activeMode(of device: AVCaptureDevice) -> (width: Int32, height: Int32, fps: Int32) {
    let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
    let duration = device.activeVideoMinFrameDuration
    let fps: Int32
    if duration.isValid, !duration.isIndefinite, duration.value > 0, duration.timescale > 0 {
      fps = max(1, Int32((Double(duration.timescale) / Double(duration.value)).rounded()))
    } else {
      let rangeMax = device.activeFormat.videoSupportedFrameRateRanges
        .map(\.maxFrameRate)
        .filter { $0.isFinite && $0 > 0 }
        .max()
      fps = rangeMax.map { max(1, Int32($0.rounded())) } ?? 30
    }
    return (width: dims.width, height: dims.height, fps: fps)
  }
}
