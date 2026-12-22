import AVFoundation
import CoreMedia
import Foundation

/// The stream the phone sends: its lens, the size and rate the device delivers, and the encoder's rate.
struct ActiveStream {
  var lens: String
  var width: Int32
  var height: Int32
  var fps: Int32
  var mbps: Int32
  var keyIntervalS: Int32
  var depthEnabled: Bool = false
  var depthFps: Int32 = 0
}

/// The control modes AImation asked for and the phone took, which the settings reply reports.
struct ControlState {
  var zoom: Double?
  var focusMode = "auto"
  var focusPosition: Double?
  var shutterMode = "auto"
  var capS: Double?
  var fixedS: Double?
  var isoMode = "auto"
  var isoValue: Int64?
  var whiteBalanceMode = "auto"
  var torch = false

  /// The controls that bring a newly configured device back to this state.
  var asControls: CameraControls {
    CameraControls(
      zoom: zoom, focusMode: focusMode, focusPosition: focusPosition,
      shutterMode: shutterMode, shutterCapS: capS, shutterFixedS: fixedS,
      isoMode: isoMode, isoValue: isoValue, whiteBalanceMode: whiteBalanceMode,
      torch: torch
    )
  }

  /// Syncs every field of this state to [dev]'s active modes.
  mutating func syncAll(from dev: AVCaptureDevice) {
    zoom = Double(dev.videoZoomFactor)
    syncFocus(from: dev)
    syncExposure(from: dev)
    syncWhiteBalance(from: dev)
    torch = dev.torchMode == .on
  }

  mutating func syncFocus(from dev: AVCaptureDevice) {
    focusMode = dev.focusMode == .locked ? "locked" : "auto"
    focusPosition = nil
  }

  mutating func syncExposure(from dev: AVCaptureDevice) {
    if dev.exposureMode == .custom {
      let s = CMTimeGetSeconds(dev.exposureDuration)
      if s.isFinite, s > 0 {
        shutterMode = "fixed"
        fixedS = s
        capS = nil
        isoMode = "fixed"
        isoValue = Self.clampedIso(dev)
        return
      }
    }
    let cap = dev.activeMaxExposureDuration
    let capSVal = CMTimeGetSeconds(cap)
    if cap.isValid, !cap.isIndefinite, cap.value > 0, capSVal.isFinite, capSVal > 0 {
      shutterMode = "cap"
      capS = capSVal
    } else {
      shutterMode = "auto"
      capS = nil
    }
    fixedS = nil
    isoMode = "auto"
    isoValue = nil
  }

  mutating func syncWhiteBalance(from dev: AVCaptureDevice) {
    whiteBalanceMode = dev.whiteBalanceMode == .locked ? "locked" : "auto"
  }

  static func clampedIso(_ dev: AVCaptureDevice) -> Int64 {
    let f = dev.activeFormat
    let lo = Int64(ceil(f.minISO))
    let hi = Int64(floor(f.maxISO))
    let cur = Int64(dev.iso.rounded())
    return lo <= hi ? min(max(cur, lo), hi) : cur
  }
}

/// Builds the `settings` reply in the shape of `shared/phone-link/control-settings.json`.
enum SettingsReport {
  static func build(
    stream: ActiveStream,
    device: AVCaptureDevice?,
    state: ControlState,
    refused: [[String: Any]]
  ) -> [String: Any] {
    let nowS = device.map { CMTimeGetSeconds($0.exposureDuration) }.flatMap { $0.isFinite ? $0 : nil }
    let nowIso = device.map { Int($0.iso.rounded()) }

    var focus: [String: Any] = ["mode": state.focusMode]
    if state.focusMode != "auto" {
      focus["position"] = device.map { Double($0.lensPosition) } ?? state.focusPosition
    }

    var shutter: [String: Any] = ["mode": state.shutterMode]
    if state.shutterMode == "cap" { shutter["cap_s"] = state.capS }
    if state.shutterMode == "fixed" { shutter["fixed_s"] = state.fixedS }
    shutter["now_s"] = nowS

    var iso: [String: Any] = ["mode": state.isoMode]
    if state.isoMode == "fixed" { iso["iso"] = state.isoValue.map { Int($0) } ?? nowIso }
    iso["now"] = nowIso

    return [
      "type": "settings",
      "replyTo": NSNull(),
      "lens": stream.lens,
      "w": Int(stream.width),
      "h": Int(stream.height),
      "fps": Int(stream.fps),
      "mbps": Int(stream.mbps),
      "keyInterval_s": Int(stream.keyIntervalS),
      "zoom": device.map { Double($0.videoZoomFactor) } ?? 1.0,
      "focus": focus,
      "shutter": shutter,
      "iso": iso,
      "whiteBalance": ["mode": state.whiteBalanceMode],
      "stabilization": "off",
      "torch": device?.torchMode == .on,
      "depth": stream.depthEnabled,
      "depthFps": stream.depthEnabled ? Int(stream.depthFps) : 0,
      "refused": refused,
    ]
  }
}

/// Holds one pending settings reply until the capture device's live frames
/// reflect the applied control change, or a frame/time cap fires. Touched only
/// on the capture session's serial sample queue.
final class SettingsWaiter {
  let refused: [[String: Any]]
  private let refusedFields: Set<String>
  let asked: CameraControls?
  let minFrames: Int
  let maxFrames: Int
  private var seenFrames = 0
  var timeout: DispatchWorkItem?
  private var completion: (([[String: Any]]) -> Void)?

  init(
    refused: [[String: Any]],
    asked: CameraControls?,
    minFrames: Int,
    maxFrames: Int,
    completion: @escaping ([[String: Any]]) -> Void
  ) {
    self.refused = refused
    self.refusedFields = Set(refused.compactMap { $0["field"] as? String })
    self.asked = asked
    self.minFrames = minFrames
    self.maxFrames = maxFrames
    self.completion = completion
  }

  /// Advances one live frame and returns true once all non-refused controls
  /// have settled or the frame budget is reached.
  func onFrame(device: AVCaptureDevice?, state: ControlState) -> Bool {
    seenFrames += 1
    if seenFrames < minFrames { return false }
    if seenFrames >= maxFrames { return true }
    guard let dev = device else { return true }

    let shutterAsked = (asked == nil || asked?.shutterMode != nil) && !refusedFields.contains("shutter")
    let isoAsked = (asked == nil || asked?.isoMode != nil) && !refusedFields.contains("iso")
    if shutterAsked {
      let nowS = CMTimeGetSeconds(dev.exposureDuration)
      if state.shutterMode == "cap", let cap = state.capS, nowS.isFinite, nowS > cap * 1.1 {
        return false
      }
      if state.shutterMode == "fixed", let fixed = state.fixedS, nowS.isFinite {
        if abs(nowS - fixed) > max(fixed * 0.1, 0.0001) { return false }
      }
      if state.shutterMode == "auto", dev.isAdjustingExposure { return false }
    }
    if isoAsked, state.shutterMode == "fixed", let iso = state.isoValue {
      if abs(Double(dev.iso) - Double(iso)) > max(Double(iso) * 0.1, 2.0) { return false }
    }
    if asked?.focusMode != nil, !refusedFields.contains("focus") {
      if state.focusMode == "position", let pos = state.focusPosition {
        if abs(Double(dev.lensPosition) - pos) > 0.02 { return false }
      } else if dev.isAdjustingFocus { return false }
    }
    if let wantTorch = asked?.torch, !refusedFields.contains("torch"),
      (dev.torchMode == .on) != wantTorch
    {
      return false
    }
    return true
  }

  /// Completes this waiter once and cancels its fallback timer.
  func finish() {
    timeout?.cancel()
    timeout = nil
    guard let done = completion else { return }
    completion = nil
    done(refused)
  }
}
