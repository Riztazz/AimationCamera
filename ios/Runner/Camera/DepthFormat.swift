import AVFoundation
import CoreMedia
import CoreVideo

/// LiDAR depth device discovery, format matching, and safe frame-duration clamping.
enum DepthFormat {
  /// Computed idle and recording depth frame durations for one active depth format.
  struct RatePlan {
    let idleDuration: CMTime
    let recordDuration: CMTime
    let recordFps: Int32
  }

  /// Result of resolving the capture device for [config].
  enum DeviceLookup {
    case device(AVCaptureDevice)
    case refused([String: Any])
  }

  /// The back LiDAR depth camera device, or nil when this phone has no LiDAR.
  static func lidarDevice() -> AVCaptureDevice? {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInLiDARDepthCamera],
      mediaType: .video,
      position: .back
    ).devices.first
  }

  /// Resolves the physical lens or `.builtInLiDARDepthCamera` for [config].
  static func resolveDevice(for config: CameraConfig) -> DeviceLookup {
    if config.depth {
      guard config.lens == "back-wide" else {
        return .refused(ControlApply.refusal(
          "depth", true, "Depth capture is only available on the back-wide lens."))
      }
      guard let lidar = lidarDevice() else {
        return .refused(ControlApply.refusal(
          "depth", true, "This device has no LiDAR depth camera."))
      }
      return .device(lidar)
    }
    guard let physical = CaptureFormat.lens(id: config.lens) else {
      return .refused(ControlApply.refusal(
        "lens", config.lens, "This phone has no physical lens '\(config.lens)'."))
    }
    return .device(physical)
  }

  /// Picks the highest-resolution DepthFloat16 (fallback DepthFloat32) depth format
  /// supported by [videoFormat], or nil when none exists.
  static func bestDepthFormat(for videoFormat: AVCaptureDevice.Format) -> AVCaptureDevice.Format? {
    let formats = videoFormat.supportedDepthDataFormats
    guard !formats.isEmpty else { return nil }
    let f16 = formats.filter {
      CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat16
    }
    let pool = !f16.isEmpty ? f16 : formats.filter {
      CMFormatDescriptionGetMediaSubType($0.formatDescription) == kCVPixelFormatType_DepthFloat32
    }
    return pool.max { a, b in
      let da = CMVideoFormatDescriptionGetDimensions(a.formatDescription)
      let db = CMVideoFormatDescriptionGetDimensions(b.formatDescription)
      let areaA = Int64(da.width) * Int64(da.height)
      let areaB = Int64(db.width) * Int64(db.height)
      if areaA != areaB { return areaA < areaB }
      return maxFps(of: a, fallback: 0) < maxFps(of: b, fallback: 0)
    }
  }

  /// Maximum finite frame rate supported by [format], or [fallback] when absent.
  static func maxFps(of format: AVCaptureDevice.Format, fallback: Int32 = 30) -> Int32 {
    let rangeMax = format.videoSupportedFrameRateRanges
      .map(\.maxFrameRate)
      .filter { $0.isFinite && $0 > 0 }
      .max()
    return rangeMax.map { max(1, Int32($0.rounded())) } ?? fallback
  }

  /// Computes decoupled idle (min 15 Hz) and recording depth frame durations.
  static func planRates(
    depthFormat: AVCaptureDevice.Format,
    requestedDepthFps: Int64?,
    videoFps: Int32
  ) -> RatePlan {
    let maxDFps = maxFps(of: depthFormat, fallback: 30)
    let reqRecFps = Int32(clamping: requestedDepthFps ?? 30)
    let rec = frameDuration(targetFps: min(reqRecFps, maxDFps), depthFormat: depthFormat, videoFps: videoFps)
    let idle = frameDuration(targetFps: min(15, maxDFps), depthFormat: depthFormat, videoFps: videoFps)
    return RatePlan(idleDuration: idle.duration, recordDuration: rec.duration, recordFps: rec.fps)
  }

  /// Computes a safe `(fps, duration)` for `activeDepthDataMinFrameDuration`,
  /// clamped to [depthFormat]'s supported frame rate ranges and [videoFps].
  static func frameDuration(
    targetFps: Int32,
    depthFormat: AVCaptureDevice.Format,
    videoFps: Int32
  ) -> (fps: Int32, duration: CMTime) {
    let capped = max(1, min(targetFps, max(1, videoFps)))
    let ranges = depthFormat.videoSupportedFrameRateRanges
    guard !ranges.isEmpty else { return (capped, CMTime(value: 1, timescale: capped)) }
    if let match = ranges.first(where: {
      Double(capped) >= $0.minFrameRate - 0.01 && Double(capped) <= $0.maxFrameRate + 0.01
    }) {
      let clamped = min(max(Double(capped), match.minFrameRate), match.maxFrameRate)
      let fps = max(1, Int32(clamped.rounded()))
      return (fps, clampDuration(CMTime(value: 1, timescale: fps), min: match.minFrameDuration, max: match.maxFrameDuration))
    }
    var bestRate = ranges[0].maxFrameRate
    var bestDur = ranges[0].minFrameDuration
    var bestDiff = abs(bestRate - Double(capped))
    for r in ranges {
      let cand = min(max(Double(capped), r.minFrameRate), r.maxFrameRate)
      let diff = abs(cand - Double(capped))
      if diff < bestDiff {
        bestDiff = diff
        bestRate = cand
        let fps = max(1, Int32(cand.rounded()))
        bestDur = clampDuration(CMTime(value: 1, timescale: fps), min: r.minFrameDuration, max: r.maxFrameDuration)
      }
    }
    return (max(1, Int32(bestRate.rounded())), bestDur)
  }

  /// Updates `activeDepthDataMinFrameDuration` while `activeDepthDataFormat != nil`.
  static func applyDuration(
    _ dev: AVCaptureDevice,
    duration: CMTime,
    log: (String, String) -> Void
  ) {
    guard dev.activeDepthDataFormat != nil else { return }
    do {
      try dev.lockForConfiguration()
      defer { dev.unlockForConfiguration() }
      guard dev.activeDepthDataFormat != nil else { return }
      dev.activeDepthDataMinFrameDuration = duration
    } catch {
      log("warn", "camera: depth rate update failed: \(error.localizedDescription)")
    }
  }

  private static func clampDuration(_ dur: CMTime, min minDur: CMTime, max maxDur: CMTime) -> CMTime {
    if CMTimeCompare(dur, minDur) < 0 { return minDur }
    if CMTimeCompare(dur, maxDur) > 0 { return maxDur }
    return dur
  }
}
