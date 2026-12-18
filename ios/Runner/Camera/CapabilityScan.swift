import AVFoundation
import CoreMedia
import CoreMotion
import CoreVideo
import Foundation
import UIKit

/// Builds a capability report in the exact golden `hello-iphone.json` shape.
enum CapabilityScan {
  private static let phoneIdKey = "aimation.camera.phoneId"

  static func scan(systemVersion: String, model: String, deviceName: String) -> [String: Any] {
    let types: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .builtInTelephotoCamera,
      .builtInUltraWideCamera,
    ]
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: types,
      mediaType: .video,
      position: .back
    )
    let lenses = discovery.devices.map { buildLensEntry($0) }
    let notUsed = buildNotUsedYet(discovery: discovery)
    let motion = CMMotionManager()
    let hasImu = motion.isDeviceMotionAvailable

    return [
      "type": "hello",
      "app": "0.1.0",
      "protocol": 1,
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
          "max": ["w": 3840, "h": 2160, "fps": 60, "mbps": 120],
        ]
      ],
      "notUsedYet": notUsed,
      "imu": [
        "gravity": hasImu,
        "gyro_hz": hasImu ? 100 : 0,
      ],
      "status": ["thermal", "battery", "storage"],
    ]
  }

  static func lensId(for type: AVCaptureDevice.DeviceType) -> String {
    switch type {
    case .builtInWideAngleCamera: return "back-wide"
    case .builtInTelephotoCamera: return "back-tele"
    case .builtInUltraWideCamera: return "back-ultrawide"
    default: return type.rawValue
    }
  }

  private static func lensLabelAndFocal(for type: AVCaptureDevice.DeviceType) -> (String, Int) {
    switch type {
    case .builtInWideAngleCamera: return ("Wide 1x", 26)
    case .builtInTelephotoCamera: return ("Telephoto 3x", 77)
    case .builtInUltraWideCamera: return ("Ultra Wide 0.5x", 13)
    default: return (type.rawValue, 26)
    }
  }

  private static func buildLensEntry(_ device: AVCaptureDevice) -> [String: Any] {
    let id = lensId(for: device.deviceType)
    let (label, focal) = lensLabelAndFocal(for: device.deviceType)
    let modes = supportedModes(for: device)
    let minExpNs = Int64(CMTimeGetSeconds(device.activeFormat.minExposureDuration) * 1e9)
    let maxExpNs = Int64(CMTimeGetSeconds(device.activeFormat.maxExposureDuration) * 1e9)

    var focusModes = ["auto"]
    if device.isFocusModeSupported(.locked) { focusModes.append("locked") }
    if device.isLockingFocusWithCustomLensPositionSupported { focusModes.append("position") }

    var wbModes = ["auto"]
    if device.isWhiteBalanceModeSupported(.locked) { wbModes.append("locked") }

    let stabOff = device.formats.contains { $0.isVideoStabilizationModeSupported(.off) }
    let intrinsics = supportsIntrinsics(device: device) ? "per-frame" : "none"

    return [
      "id": id,
      "label": label,
      "position": "back",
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
  }

  private static func supportedModes(for device: AVCaptureDevice) -> [[String: Any]] {
    let targets: [(Int32, Int32)] = [(1280, 720), (1920, 1080), (3840, 2160)]
    let candidateFps = [30, 60, 120]
    var out: [[String: Any]] = []
    for (w, h) in targets {
      var fpsSet = Set<Int>()
      for fmt in device.formats {
        let desc = fmt.formatDescription
        guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { continue }
        let sub = CMFormatDescriptionGetMediaSubType(desc)
        guard sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
          || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        else { continue }
        let dims = CMVideoFormatDescriptionGetDimensions(desc)
        guard dims.width == w && dims.height == h else { continue }
        for range in fmt.videoSupportedFrameRateRanges {
          for f in candidateFps where Double(f) >= range.minFrameRate && Double(f) <= range.maxFrameRate {
            fpsSet.insert(f)
          }
        }
      }
      if !fpsSet.isEmpty {
        out.append(["w": Int(w), "h": Int(h), "fps": fpsSet.sorted()])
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
    discovery: AVCaptureDevice.DiscoverySession
  ) -> [String: Any] {
    var notUsed: [String: Any] = [
      "encoders": [["codec": "hevc", "profile": "main"]]
    ]
    let lidar = AVCaptureDevice.DiscoverySession(
      deviceTypes: [.builtInLiDARDepthCamera],
      mediaType: .video,
      position: .back
    ).devices
    if !lidar.isEmpty {
      notUsed["depth"] = ["kind": "lidar", "w": 320, "h": 240, "fps": 30]
    }
    let multiSets = discovery.supportedMultiCamDeviceSets
      .map { set in set.map { lensId(for: $0.deviceType) }.sorted() }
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
