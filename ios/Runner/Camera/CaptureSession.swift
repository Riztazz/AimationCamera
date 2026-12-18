import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import simd

/// Owns the iOS AVCaptureSession, lens/format selection, controls, and per-frame metadata extraction.
final class CameraCaptureSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let videoOutput = AVCaptureVideoDataOutput()
  private let sampleQueue: DispatchQueue
  private let aimTexture: AimTexture
  private let sensors: MotionSensors
  private let encoder: VideoEncoder

  private var device: AVCaptureDevice?
  private var onPacket: ((EncodedPacket) -> Void)?
  private var frameIndex: Int64 = 0
  private var currentLensId = "back-wide"
  private var currentWidth: Int32 = 1920
  private var currentHeight: Int32 = 1080
  private var currentFps: Int32 = 60
  private var currentMbps: Int32 = 40
  private var currentKeyIntervalS: Int32 = 1

  init(
    sampleQueue: DispatchQueue,
    aimTexture: AimTexture,
    sensors: MotionSensors,
    encoder: VideoEncoder
  ) {
    self.sampleQueue = sampleQueue
    self.aimTexture = aimTexture
    self.sensors = sensors
    self.encoder = encoder
    super.init()
    videoOutput.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    videoOutput.alwaysDiscardsLateVideoFrames = false
    videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
  }

  func configure(config: CameraConfig) -> [String: Any] {
    var refused: [[String: Any]] = []
    guard let picked = findPhysicalBackLens(lensId: config.lens) else {
      refused.append([
        "field": "lens",
        "asked": config.lens,
        "reason": "Physical back lens not found on this device.",
      ])
      return buildSettingsDict(refused: refused)
    }

    session.beginConfiguration()
    for input in session.inputs { session.removeInput(input) }
    for output in session.outputs { session.removeOutput(output) }

    do {
      let input = try AVCaptureDeviceInput(device: picked)
      if session.canAddInput(input) { session.addInput(input) }
      if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
    } catch {
      session.commitConfiguration()
      refused.append([
        "field": "lens",
        "asked": config.lens,
        "reason": error.localizedDescription,
      ])
      return buildSettingsDict(refused: refused)
    }

    let reqW = Int32(config.width)
    let reqH = Int32(config.height)
    let reqFps = Int32(config.fps)
    if let fmt = findFormat(device: picked, width: reqW, height: reqH, fps: reqFps) {
      do {
        try picked.lockForConfiguration()
        picked.activeFormat = fmt
        let dur = CMTime(value: 1, timescale: reqFps)
        picked.activeVideoMinFrameDuration = dur
        picked.activeVideoMaxFrameDuration = dur
        picked.unlockForConfiguration()
        currentWidth = reqW
        currentHeight = reqH
        currentFps = reqFps
      } catch {
        refused.append([
          "field": "fps",
          "asked": Int(config.fps),
          "reason": error.localizedDescription,
        ])
      }
    } else {
      refused.append([
        "field": "fps",
        "asked": Int(config.fps),
        "reason": "No 8-bit 4:2:0 format matches \(reqW)x\(reqH) at \(reqFps) fps.",
      ])
    }

    if let conn = videoOutput.connection(with: .video) {
      conn.preferredVideoStabilizationMode = .off
      if conn.isCameraIntrinsicMatrixDeliverySupported {
        conn.isCameraIntrinsicMatrixDeliveryEnabled = true
      }
    }
    session.commitConfiguration()

    device = picked
    currentLensId = CapabilityScan.lensId(for: picked.deviceType)
    currentMbps = Int32(config.mbps)
    currentKeyIntervalS = Int32(config.keyIntervalS)
    _ = encoder.configure(
      width: currentWidth,
      height: currentHeight,
      fps: currentFps,
      mbps: currentMbps,
      keyIntervalS: currentKeyIntervalS
    )
    return buildSettingsDict(refused: refused)
  }

  func applyControls(controls: CameraControls) -> [String: Any] {
    var refused: [[String: Any]] = []
    guard let dev = device else {
      refused.append(["field": "camera", "asked": "set", "reason": "Camera not configured."])
      return buildSettingsDict(refused: refused)
    }
    do {
      try dev.lockForConfiguration()
      defer { dev.unlockForConfiguration() }

      if let z = controls.zoom {
        let clamped = max(1.0, min(CGFloat(z), dev.activeFormat.videoMaxZoomFactor))
        dev.videoZoomFactor = clamped
      }
      if let fMode = controls.focusMode {
        applyFocus(dev: dev, mode: fMode, position: controls.focusPosition, refused: &refused)
      }
      applyExposure(
        dev: dev,
        shutterMode: controls.shutterMode,
        capS: controls.shutterCapS,
        fixedS: controls.shutterFixedS,
        isoMode: controls.isoMode,
        isoVal: controls.isoValue,
        refused: &refused
      )
      if let wb = controls.whiteBalanceMode {
        let target: AVCaptureDevice.WhiteBalanceMode =
          wb == "locked" ? .locked : .continuousAutoWhiteBalance
        if dev.isWhiteBalanceModeSupported(target) {
          dev.whiteBalanceMode = target
        } else {
          refused.append(["field": "whiteBalance", "asked": wb, "reason": "Unsupported WB mode."])
        }
      }
      if let torch = controls.torch {
        if dev.hasTorch {
          dev.torchMode = torch ? .on : .off
        } else if torch {
          refused.append(["field": "torch", "asked": true, "reason": "No torch on this lens."])
        }
      }
    } catch {
      refused.append(["field": "camera", "asked": "set", "reason": error.localizedDescription])
    }
    return buildSettingsDict(refused: refused)
  }

  func start(onPacket: @escaping (EncodedPacket) -> Void) {
    self.onPacket = onPacket
    frameIndex = 0
    sensors.start()
    if !session.isRunning {
      session.startRunning()
    }
  }

  func stop() {
    if session.isRunning {
      session.stopRunning()
    }
    encoder.stop()
    sensors.stop()
    onPacket = nil
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    aimTexture.update(pb)
    guard let emit = onPacket else { return }

    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let captureNs = CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default).value
    let dur = CMTime(value: 1, timescale: max(1, currentFps))

    var flags: Int64 = 0
    var fx = 0.0
    var fy = 0.0
    var cx = 0.0
    var cy = 0.0
    if let rawK = CMGetAttachment(
      sampleBuffer,
      key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
      attachmentModeOut: nil
    ) as? Data, rawK.count >= MemoryLayout<matrix_float3x3>.size {
      let m = rawK.withUnsafeBytes { $0.loadUnaligned(as: matrix_float3x3.self) }
      fx = Double(m.columns.0.x)
      fy = Double(m.columns.1.y)
      cx = Double(m.columns.2.x)
      cy = Double(m.columns.2.y)
      flags |= 0x10
    }

    var expNs: Int64 = 0
    var iso = 0.0
    var lensPos = 0.0
    var zoom = 1.0
    if let dev = device {
      expNs = Int64(CMTimeGetSeconds(dev.exposureDuration) * 1e9)
      iso = Double(dev.iso)
      lensPos = Double(dev.lensPosition)
      zoom = Double(dev.videoZoomFactor)
      if dev.exposureMode == .locked || dev.exposureMode == .custom { flags |= 0x02 }
      if dev.focusMode == .locked { flags |= 0x04 }
      if dev.whiteBalanceMode == .locked { flags |= 0x08 }
    }

    var grav = (0.0, 0.0, 0.0)
    var rot = (0.0, 0.0, 0.0)
    if let imu = sensors.nearest(toTimeNs: captureNs) {
      grav = imu.gravity
      rot = imu.rotationRate
      flags |= 0x20
    }

    let idx = frameIndex
    frameIndex += 1
    let meta = FrameMeta(
      frameIndex: idx,
      captureTimeNs: captureNs,
      exposureNs: expNs,
      iso: iso,
      lensPosition: lensPos,
      fx: fx,
      fy: fy,
      cx: cx,
      cy: cy,
      zoom: zoom,
      width: Int64(CVPixelBufferGetWidth(pb)),
      height: Int64(CVPixelBufferGetHeight(pb)),
      flags: flags,
      gravity: grav,
      rotationRate: rot
    )
    encoder.encode(pixelBuffer: pb, pts: pts, duration: dur, meta: meta, onPacket: emit)
  }

  private func findPhysicalBackLens(lensId: String) -> AVCaptureDevice? {
    let types: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .builtInTelephotoCamera,
      .builtInUltraWideCamera,
    ]
    let devices = AVCaptureDevice.DiscoverySession(
      deviceTypes: types,
      mediaType: .video,
      position: .back
    ).devices
    return devices.first { CapabilityScan.lensId(for: $0.deviceType) == lensId } ?? devices.first
  }

  private func findFormat(
    device: AVCaptureDevice,
    width: Int32,
    height: Int32,
    fps: Int32
  ) -> AVCaptureDevice.Format? {
    device.formats.first { fmt in
      let desc = fmt.formatDescription
      guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { return false }
      let sub = CMFormatDescriptionGetMediaSubType(desc)
      guard sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        || sub == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
      else { return false }
      let dims = CMVideoFormatDescriptionGetDimensions(desc)
      guard dims.width == width && dims.height == height else { return false }
      return fmt.videoSupportedFrameRateRanges.contains {
        Double(fps) >= $0.minFrameRate && Double(fps) <= $0.maxFrameRate
      }
    }
  }

  private func applyFocus(
    dev: AVCaptureDevice,
    mode: String,
    position: Double?,
    refused: inout [[String: Any]]
  ) {
    if mode == "position", let pos = position, dev.isLockingFocusWithCustomLensPositionSupported {
      dev.setFocusModeLocked(lensPosition: Float(max(0.0, min(1.0, pos))))
    } else if mode == "locked", dev.isFocusModeSupported(.locked) {
      dev.focusMode = .locked
    } else if mode == "auto", dev.isFocusModeSupported(.continuousAutoFocus) {
      dev.focusMode = .continuousAutoFocus
    } else {
      refused.append(["field": "focus", "asked": mode, "reason": "Unsupported focus mode."])
    }
  }

  private func applyExposure(
    dev: AVCaptureDevice,
    shutterMode: String?,
    capS: Double?,
    fixedS: Double?,
    isoMode: String?,
    isoVal: Int64?,
    refused: inout [[String: Any]]
  ) {
    if shutterMode == "fixed" || isoMode == "fixed" {
      guard dev.isExposureModeSupported(.custom) else {
        refused.append(["field": "shutter", "asked": "fixed", "reason": "Custom exposure unsupported."])
        return
      }
      let dur = fixedS.map { CMTime(seconds: $0, preferredTimescale: 1_000_000_000) }
        ?? AVCaptureDevice.currentExposureDuration
      let targetIso: Float
      if let v = isoVal {
        targetIso = max(dev.activeFormat.minISO, min(Float(v), dev.activeFormat.maxISO))
      } else {
        targetIso = AVCaptureDevice.currentISO
      }
      dev.setExposureModeCustom(duration: dur, iso: targetIso)
      return
    }
    if shutterMode == "cap", let cap = capS {
      if dev.isExposureModeSupported(.continuousAutoExposure) {
        dev.exposureMode = .continuousAutoExposure
      }
      dev.activeMaxExposureDuration = CMTime(seconds: cap, preferredTimescale: 1_000_000_000)
    } else if shutterMode == "auto" {
      if dev.isExposureModeSupported(.continuousAutoExposure) {
        dev.exposureMode = .continuousAutoExposure
      }
      dev.activeMaxExposureDuration = .invalid
    }
  }

  private func buildSettingsDict(refused: [[String: Any]]) -> [String: Any] {
    let dev = device
    let nowS = dev.map { CMTimeGetSeconds($0.exposureDuration) } ?? 0.004
    let nowIso = dev.map { Int($0.iso.rounded()) } ?? 100
    let zoom = dev.map { Double($0.videoZoomFactor) } ?? 1.0
    let torch = dev?.torchMode == .on
    return [
      "type": "settings",
      "lens": currentLensId,
      "w": Int(currentWidth),
      "h": Int(currentHeight),
      "fps": Int(currentFps),
      "mbps": Int(currentMbps),
      "keyInterval_s": Int(currentKeyIntervalS),
      "zoom": zoom,
      "focus": ["mode": dev?.focusMode == .locked ? "locked" : "auto"],
      "shutter": ["mode": dev?.exposureMode == .custom ? "fixed" : "auto", "now_s": nowS],
      "iso": ["mode": dev?.exposureMode == .custom ? "fixed" : "auto", "now": nowIso],
      "whiteBalance": ["mode": dev?.whiteBalanceMode == .locked ? "locked" : "auto"],
      "stabilization": "off",
      "torch": torch,
      "refused": refused,
    ]
  }
}
