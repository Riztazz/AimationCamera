import AVFoundation
import CoreMedia
import CoreMotion
import CoreVideo
import Foundation
import UIKit

/// Builds a capability report in the exact golden `hello-iphone.json` shape.
enum CapabilityScan {
  private static let phoneIdKey = "aimation.camera.phoneId"
  private static let cacheLock = NSLock()
  private static var cachedScan: [String: Any]?

  static func listLenses() -> [LensInfo] {
    CaptureFormat.discoveredLenses().map { device in
      let (label, _) = lensLabelAndFocal(for: device)
      return LensInfo(
        id: CaptureFormat.lensId(for: device),
        label: label,
        position: CaptureFormat.positionName(for: device),
        sensorOrientationDeg: CaptureFormat.sensorOrientationDeg(for: device)
      )
    }
  }

  static func scan(
    systemVersion: String,
    model: String,
    deviceName: String,
    allowSessionProbe: Bool = true
  ) -> [String: Any] {
    cacheLock.lock()
    if let cached = cachedScan {
      cacheLock.unlock()
      return cached
    }
    cacheLock.unlock()

    let discovery = CaptureFormat.lensDiscovery()
    let lidarDepth = scanLidarDepth()
    let lenses = CaptureFormat.discoveredLenses().map {
      buildLensEntry($0, allowSessionProbe: allowSessionProbe, lidarDepth: lidarDepth)
    }
    let notUsed = buildNotUsedYet(discovery: discovery, hasSupportedDepth: lidarDepth != nil)
    let motion = CMMotionManager()
    let hasImu = motion.isDeviceMotionAvailable

    let report: [String: Any] = [
      "type": "hello",
      "app": "0.3.1",
      "protocol": 3,
      "shared": "unknown",
      "phoneId": stablePhoneId(),
      "device": [
        "platform": "ios",
        "model": model,
        "os": systemVersion,
        "name": deviceName,
      ],
      "clock": "sensor",
      "expires_days": NSNull(),
      "lenses": lenses,
      "encoders": [
        [
          "codec": "h264",
          "profile": "high",
          "max": ["w": 3840, "h": 2160, "fps": 30, "mbps": 120],
        ]
      ],
      "notUsedYet": notUsed,
      "imu": [
        "gravity": hasImu,
        "gyro_hz": hasImu ? 100 : 0,
      ],
      "status": ["thermal", "battery", "storage"],
    ]
    if allowSessionProbe && AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
      cacheLock.lock()
      cachedScan = report
      cacheLock.unlock()
    }
    return report
  }

  private static func lensLabelAndFocal(for device: AVCaptureDevice) -> (String, Int) {
    if device.position == .front {
      return ("Front", 23)
    }
    switch device.deviceType {
    case .builtInWideAngleCamera: return ("Wide 1x", 26)
    case .builtInTelephotoCamera: return ("Telephoto 3x", 77)
    case .builtInUltraWideCamera: return ("Ultra Wide 0.5x", 13)
    default: return (device.deviceType.rawValue, 26)
    }
  }

  private static func buildLensEntry(
    _ device: AVCaptureDevice,
    allowSessionProbe: Bool,
    lidarDepth: [String: Any]?
  ) -> [String: Any] {
    let id = CaptureFormat.lensId(for: device)
    let (label, focal) = lensLabelAndFocal(for: device)
    let modes = supportedModes(for: device)
    let minExpNs = Int64(CMTimeGetSeconds(device.activeFormat.minExposureDuration) * 1e9)
    let maxExpNs = Int64(CMTimeGetSeconds(device.activeFormat.maxExposureDuration) * 1e9)

    var focusModes = ["auto"]
    if device.isFocusModeSupported(.locked) { focusModes.append("locked") }
    if device.isLockingFocusWithCustomLensPositionSupported { focusModes.append("position") }

    var wbModes = ["auto"]
    if device.isWhiteBalanceModeSupported(.locked) { wbModes.append("locked") }

    let stabOff = device.formats.contains { $0.isVideoStabilizationModeSupported(.off) }
    let intrinsics = allowSessionProbe && supportsIntrinsics(device: device) ? "per-frame" : "none"

    var entry: [String: Any] = [
      "id": id,
      "label": label,
      "position": CaptureFormat.positionName(for: device),
      "sensorOrientation_deg": Int(CaptureFormat.sensorOrientationDeg(for: device)),
      "focal35_mm": focal,
      "modes": modes,
      "shutter_ns": [max(1, minExpNs), max(1, maxExpNs)],
      "iso": [Int(device.activeFormat.minISO.rounded()), Int(device.activeFormat.maxISO.rounded())],
      "focus": focusModes,
      "whiteBalance": wbModes,
      "stabilizationOff": stabOff,
      "intrinsics": intrinsics,
      "distortion": false,
      "torch": device.hasTorch,
    ]
    if id == "back-wide", let depth = lidarDepth {
      entry["depth"] = depth
    }
    return entry
  }

  /// Dynamically probes `.builtInLiDARDepthCamera` 4:2:0 formats with non-empty
  /// `supportedDepthDataFormats` and extracts actual `(depthW, depthH)` and `maxDepthFps`.
  private static func scanLidarDepth() -> [String: Any]? {
    guard let lidar = DepthFormat.lidarDevice() else { return nil }
    let targets: [(Int32, Int32)] = [(1280, 720), (1920, 1080), (3840, 2160)]
    let candidateFps: [Int32] = [30, 60]
    var depthModes: [[String: Any]] = []
    for (w, h) in targets {
      let depthCapable = CaptureFormat.formats(of: lidar, width: w, height: h).filter {
        !$0.supportedDepthDataFormats.isEmpty && DepthFormat.bestDepthFormat(for: $0) != nil
      }
      let fps = candidateFps.filter { f in
        CaptureFormat.withinCeiling(width: w, height: h, fps: f)
          && depthCapable.contains { CaptureFormat.supports($0, fps: f) }
      }
      guard let firstFps = fps.first else { continue }
      let matching = depthCapable.filter { CaptureFormat.supports($0, fps: firstFps) }
      guard let chosen = matching.first(where: CaptureFormat.is8Bit420) ?? matching.first,
        let depthFmt = DepthFormat.bestDepthFormat(for: chosen)
      else { continue }
      let dDims = CMVideoFormatDescriptionGetDimensions(depthFmt.formatDescription)
      guard dDims.width > 0, dDims.height > 0 else { continue }
      depthModes.append([
        "w": Int(w), "h": Int(h), "fps": fps.map { Int($0) },
        "depthW": Int(dDims.width), "depthH": Int(dDims.height),
        "maxDepthFps": Int(DepthFormat.maxFps(of: depthFmt, fallback: 30)),
      ])
    }
    return depthModes.isEmpty ? nil : ["kind": "lidar", "modes": depthModes]
  }

  private static func supportedModes(for device: AVCaptureDevice) -> [[String: Any]] {
    let targets: [(Int32, Int32)] = [(1280, 720), (1920, 1080), (3840, 2160)]
    let candidateFps: [Int32] = [30, 60, 120]
    var out: [[String: Any]] = []
    for (w, h) in targets {
      let sized = CaptureFormat.formats(of: device, width: w, height: h)
      let fps = candidateFps.filter { f in
        CaptureFormat.withinCeiling(width: w, height: h, fps: f)
          && sized.contains { CaptureFormat.supports($0, fps: f) }
      }
      if !fps.isEmpty {
        out.append(["w": Int(w), "h": Int(h), "fps": fps.map { Int($0) }])
      }
    }
    return out
  }

  private static func supportsIntrinsics(device: AVCaptureDevice) -> Bool {
    do {
      let session = AVCaptureSession()
      session.beginConfiguration()
      let input = try AVCaptureDeviceInput(device: device)
      let output = AVCaptureVideoDataOutput()
      guard session.canAddInput(input), session.canAddOutput(output) else {
        session.commitConfiguration()
        return false
      }
      session.addInput(input)
      session.addOutput(output)
      session.commitConfiguration()
      guard let conn = output.connection(with: .video) else { return false }
      conn.preferredVideoStabilizationMode = .off
      return conn.isCameraIntrinsicMatrixDeliverySupported
    } catch {
      return false
    }
  }

  private static func buildNotUsedYet(
    discovery: AVCaptureDevice.DiscoverySession,
    hasSupportedDepth: Bool
  ) -> [String: Any] {
    var notUsed: [String: Any] = [
      "encoders": [["codec": "hevc", "profile": "main"]]
    ]
    if !hasSupportedDepth, DepthFormat.lidarDevice() != nil {
      notUsed["depth"] = ["kind": "lidar", "w": 320, "h": 240, "fps": 30]
    }
    let multiSets = discovery.supportedMultiCamDeviceSets
      .map { set in set.map { CaptureFormat.lensId(for: $0) }.sorted() }
      .filter { $0.count >= 2 }
    if !multiSets.isEmpty {
      notUsed["multiCamera"] = multiSets
      notUsed["lensPose"] = true
    }
    let hasHdr10 = discovery.devices.contains { device in
      device.formats.contains {
        CMFormatDescriptionGetMediaSubType($0.formatDescription)
          == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
      }
    }
    if hasHdr10 {
      notUsed["hdr10"] = true
    }
    return notUsed
  }

  private static func stablePhoneId() -> String {
    let defaults = UserDefaults.standard
    if let existing = defaults.string(forKey: phoneIdKey), !existing.isEmpty {
      return existing
    }
    let created = UUID().uuidString.lowercased()
    defaults.set(created, forKey: phoneIdKey)
    return created
  }
}
