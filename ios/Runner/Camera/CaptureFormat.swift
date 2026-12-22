import AVFoundation
import CoreMedia
import CoreVideo

/// The physical camera lenses, their 4:2:0 formats, and the mode a device runs.
enum CaptureFormat {
  /// Result of matching a requested mode against a lens's supported formats.
  enum FormatLookup {
    case matched(AVCaptureDevice.Format, depthFormat: AVCaptureDevice.Format?)
    case refused([String: Any])
  }

  /// Physical camera types. Virtual multi-lens devices are never used.
  static let lensTypes: [AVCaptureDevice.DeviceType] = [
    .builtInWideAngleCamera,
    .builtInTelephotoCamera,
    .builtInUltraWideCamera,
  ]

  /// Discovers all physical back and front lenses (back lenses first).
  static func lensDiscovery() -> AVCaptureDevice.DiscoverySession {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: lensTypes,
      mediaType: .video,
      position: .unspecified
    )
  }

  /// All physical lenses with back lenses ordered before front lenses.
  static func discoveredLenses() -> [AVCaptureDevice] {
    let devices = lensDiscovery().devices.filter { $0.position == .back || $0.position == .front }
    let back = devices.filter { $0.position == .back }
    let front = devices.filter { $0.position == .front }
    return back + front
  }

  /// The physical lens with link id [id], or nil when this phone has none.
  static func lens(id: String) -> AVCaptureDevice? {
    discoveredLenses().first { lensId(for: $0) == id }
  }

  /// Stable protocol lens id for [device].
  static func lensId(for device: AVCaptureDevice) -> String {
    let prefix = device.position == .front ? "front" : "back"
    switch device.deviceType {
    case .builtInWideAngleCamera: return "\(prefix)-wide"
    case .builtInTelephotoCamera: return "\(prefix)-tele"
    case .builtInUltraWideCamera: return "\(prefix)-ultrawide"
    default: return "\(prefix)-\(device.deviceType.rawValue)"
    }
  }

  /// Position string ("back" or "front") for [device].
  static func positionName(for device: AVCaptureDevice) -> String {
    device.position == .front ? "front" : "back"
  }

  /// Physical sensor mounting orientation in degrees (90 back, 270 front).
  static func sensorOrientationDeg(for device: AVCaptureDevice) -> Int64 {
    device.position == .front ? 270 : 90
  }

  /// Whether [format] is an 8-bit 4:2:0 video format (420v / 420f).
  static func is8Bit420(_ format: AVCaptureDevice.Format) -> Bool {
    let desc = format.formatDescription
    guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { return false }
    let sub = CMFormatDescriptionGetMediaSubType(desc)
    return sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
  }

  /// Whether [format] is an 8-bit (420v/420f) or 10-bit (x420/xf20) 4:2:0 video format.
  /// AVCaptureVideoDataOutput converts 10-bit sensor formats to 8-bit 420v in hardware.
  static func is420(_ format: AVCaptureDevice.Format) -> Bool {
    if is8Bit420(format) { return true }
    let desc = format.formatDescription
    guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { return false }
    let sub = CMFormatDescriptionGetMediaSubType(desc)
    return sub == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
      || sub == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
  }

  /// Whether [width] x [height] at [fps] stays within the 4K@30fps ceiling.
  static func withinCeiling(width: Int32, height: Int32, fps: Int32) -> Bool {
    !(width >= 3840 && height >= 2160 && fps > 30)
  }

  /// The 8-bit and 10-bit 4:2:0 formats of [device] at exactly [width] x [height].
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

  /// Finds the best 4:2:0 format of [dev] for [config], enforcing the 4K@30fps ceiling
  /// and matching a depth format when `config.depth` is true.
  static func findFormat(_ dev: AVCaptureDevice, _ config: CameraConfig) -> FormatLookup {
    let width = Int32(clamping: config.width)
    let height = Int32(clamping: config.height)
    let fps = Int32(clamping: config.fps)
    guard withinCeiling(width: width, height: height, fps: fps) else {
      return .refused(
        ControlApply.refusal("fps", Int(config.fps), "Modes at 3840x2160 are capped at 30 fps."))
    }
    if config.depth, let reqDepthFps = config.depthFps, reqDepthFps <= 0 {
      return .refused(
        ControlApply.refusal("depthFps", Int(reqDepthFps), "Depth frame rate must be positive."))
    }
    let sized = formats(of: dev, width: width, height: height)
    guard !sized.isEmpty else {
      return .refused(
        ControlApply.refusal("w", Int(config.width), "This lens has no 4:2:0 mode of \(width)x\(height)."))
    }
    let matching = sized.filter { supports($0, fps: fps) }
    guard fps > 0, !matching.isEmpty else {
      return .refused(
        ControlApply.refusal("fps", Int(config.fps), "This lens gives no \(fps) fps at \(width)x\(height)."))
    }
    if config.depth {
      let depthCapable = matching.filter { DepthFormat.bestDepthFormat(for: $0) != nil }
      guard !depthCapable.isEmpty else {
        return .refused(
          ControlApply.refusal("depth", true, "No LiDAR depth format is available for \(width)x\(height) at \(fps) fps."))
      }
      let chosen = depthCapable.first(where: is8Bit420) ?? depthCapable[0]
      return .matched(chosen, depthFormat: DepthFormat.bestDepthFormat(for: chosen))
    }
    return .matched(matching.first(where: is8Bit420) ?? matching[0], depthFormat: nil)
  }

  /// Sets [format], [fps], and optional [depthFormat] / [depthDuration] on [dev].
  /// Always assigns `activeDepthDataFormat` BEFORE `activeDepthDataMinFrameDuration`.
  static func applyMode(
    _ dev: AVCaptureDevice,
    format: AVCaptureDevice.Format,
    fps: Int32,
    depthFormat: AVCaptureDevice.Format? = nil,
    depthDuration: CMTime? = nil
  ) -> [[String: Any]] {
    do {
      try dev.lockForConfiguration()
    } catch {
      return [ControlApply.refusal("fps", Int(fps), error.localizedDescription)]
    }
    defer { dev.unlockForConfiguration() }
    dev.activeFormat = format
    let duration = CMTime(value: 1, timescale: fps)
    dev.activeVideoMinFrameDuration = duration
    dev.activeVideoMaxFrameDuration = duration
    if let dFmt = depthFormat {
      dev.activeDepthDataFormat = dFmt
      if let dDur = depthDuration {
        dev.activeDepthDataMinFrameDuration = dDur
      }
    } else if dev.activeDepthDataFormat != nil {
      dev.activeDepthDataFormat = nil
    }
    return []
  }

  /// Attaches [input], [videoOutput], and optional [depthOutput] to [session],
  /// applies [format]/[fps]/[depthFormat], disables stabilization and mirroring,
  /// and enables intrinsics delivery.
  static func attachInput(
    _ input: AVCaptureDeviceInput,
    device: AVCaptureDevice,
    format: AVCaptureDevice.Format,
    fps: Int32,
    depthFormat: AVCaptureDevice.Format?,
    depthDuration: CMTime?,
    session: AVCaptureSession,
    videoOutput: AVCaptureVideoDataOutput,
    depthOutput: AVCaptureDepthDataOutput,
    lensId: String
  ) -> (attached: Bool, refused: [[String: Any]]) {
    session.beginConfiguration()
    if session.canSetSessionPreset(.inputPriority) { session.sessionPreset = .inputPriority }
    let previousInputs = session.inputs
    previousInputs.forEach { session.removeInput($0) }
    guard session.canAddInput(input) else {
      previousInputs.filter { session.canAddInput($0) }.forEach { session.addInput($0) }
      session.commitConfiguration()
      return (false, [ControlApply.refusal("lens", lensId, "The camera session takes no input from this lens.")])
    }
    session.addInput(input)
    if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
      session.addOutput(videoOutput)
    }
    var activeDepthFormat = depthFormat
    var depthRefused: [[String: Any]] = []
    if activeDepthFormat != nil {
      if !session.outputs.contains(depthOutput) {
        if session.canAddOutput(depthOutput) {
          session.addOutput(depthOutput)
        } else {
          activeDepthFormat = nil
          depthRefused.append(ControlApply.refusal("depth", true, "The camera session cannot attach depth output."))
        }
      }
      if activeDepthFormat != nil {
        depthOutput.isFilteringEnabled = false
        depthOutput.alwaysDiscardsLateDepthData = true
        if let dConn = depthOutput.connection(with: .depthData) {
          dConn.isEnabled = true
          if dConn.isVideoMirroringSupported {
            dConn.automaticallyAdjustsVideoMirroring = false
            dConn.isVideoMirrored = false
          }
        }
      }
    } else if session.outputs.contains(depthOutput) {
      session.removeOutput(depthOutput)
    }
    let refused = depthRefused + applyMode(
      device, format: format, fps: fps,
      depthFormat: activeDepthFormat, depthDuration: activeDepthFormat != nil ? depthDuration : nil
    )
    if let connection = videoOutput.connection(with: .video) {
      connection.preferredVideoStabilizationMode = .off
      if connection.isVideoMirroringSupported {
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = false
      }
      if connection.isCameraIntrinsicMatrixDeliverySupported {
        connection.isCameraIntrinsicMatrixDeliveryEnabled = true
      }
    }
    session.commitConfiguration()
    return (true, refused)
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
