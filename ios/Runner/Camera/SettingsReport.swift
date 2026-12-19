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
}

/// Builds the `settings` reply in the shape of `shared/phone-link/control-settings.json`.
///
/// Each mode carries its value: a focus that is not auto its lens position, a
/// capped shutter `cap_s`, a fixed one `fixed_s`, a fixed ISO `iso`. The `now`
/// values are what the device uses at this moment. Dart reads the reply
/// through the link's settings parser, which puts the keys in the golden order.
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
      "refused": refused,
    ]
  }
}

/// Holds one pending settings reply until the capture device's live frames
/// reflect the applied control change, or a frame/time cap fires. Touched only
/// on the capture session's serial sample queue.
final class SettingsWaiter {
  let refused: [[String: Any]]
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
    self.asked = asked
    self.minFrames = minFrames
    self.maxFrames = maxFrames
    self.completion = completion
  }

  /// Advances one live frame and returns true once the device state has settled
  /// or the frame budget is reached.
  func onFrame(device: AVCaptureDevice?, state: ControlState) -> Bool {
    seenFrames += 1
    if seenFrames < minFrames { return false }
    if seenFrames >= maxFrames { return true }
    guard let dev = device else { return true }

    let exposureAsked = asked == nil || asked?.shutterMode != nil || asked?.isoMode != nil
    if exposureAsked {
      let nowS = CMTimeGetSeconds(dev.exposureDuration)
      if state.shutterMode == "cap", let cap = state.capS, nowS.isFinite, nowS > cap * 1.1 {
        return false
      }
      if state.shutterMode == "fixed", let fixed = state.fixedS, nowS.isFinite {
        if abs(nowS - fixed) > max(fixed * 0.1, 0.0001) { return false }
        if let iso = state.isoValue, abs(Double(dev.iso) - Double(iso)) > max(Double(iso) * 0.1, 2.0) {
          return false
        }
      }
      if state.shutterMode == "auto", dev.isAdjustingExposure {
        return false
      }
    }

    if asked?.focusMode != nil {
      if state.focusMode == "position", let pos = state.focusPosition {
        if abs(Double(dev.lensPosition) - pos) > 0.02 { return false }
      } else if dev.isAdjustingFocus {
        return false
      }
    }

    if let wantTorch = asked?.torch, (dev.torchMode == .on) != wantTorch {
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
