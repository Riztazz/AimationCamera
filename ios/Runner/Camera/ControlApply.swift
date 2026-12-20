import AVFoundation
import CoreMedia
import Foundation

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
      zoom: zoom,
      focusMode: focusMode,
      focusPosition: focusPosition,
      shutterMode: shutterMode,
      shutterCapS: capS,
      shutterFixedS: fixedS,
      isoMode: isoMode,
      isoValue: isoValue,
      whiteBalanceMode: whiteBalanceMode,
      torch: torch
    )
  }
}

/// Applies live controls to a device locked for configuration.
///
/// AVFoundation raises an Objective-C exception, which ends the app, on a zoom,
/// lens position, shutter or ISO outside the active format's range. Each such
/// value is refused here with its range, never clamped and never applied.
enum ControlApply {
  /// One `refused` entry of the settings reply.
  static func refusal(_ field: String, _ asked: Any, _ reason: String) -> [String: Any] {
    ["field": field, "asked": asked, "reason": reason]
  }

  /// Applies each control [c] sets and returns the refused ones. [state] takes
  /// each mode the device took. When [syncOnRefusal] is true, a refused control
  /// syncs its fields in [state] back to the device's active mode.
  static func apply(
    _ c: CameraControls,
    to dev: AVCaptureDevice,
    state: inout ControlState,
    syncOnRefusal: Bool = false
  ) -> [[String: Any]] {
    var refused: [[String: Any]] = []
    if let zoom = c.zoom { applyZoom(zoom, dev, &state, &refused) }
    if let mode = c.focusMode {
      applyFocus(mode, c.focusPosition, dev, &state, &refused, syncOnRefusal: syncOnRefusal)
    }
    if c.shutterMode != nil || c.isoMode != nil {
      applyExposure(c, dev, &state, &refused, syncOnRefusal: syncOnRefusal)
    }
    if let mode = c.whiteBalanceMode {
      applyWhiteBalance(mode, dev, &state, &refused, syncOnRefusal: syncOnRefusal)
    }
    if let torch = c.torch { applyTorch(torch, dev, &state, &refused) }
    return refused
  }

  /// Syncs every field of [state] to the device's active modes.
  static func syncAll(from dev: AVCaptureDevice, state: inout ControlState) {
    state.zoom = Double(dev.videoZoomFactor)
    syncFocus(from: dev, state: &state)
    syncExposure(from: dev, state: &state)
    syncWhiteBalance(from: dev, state: &state)
    state.torch = dev.torchMode == .on
  }

  private static func applyZoom(
    _ zoom: Double,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]]
  ) {
    let maxZoom = Double(dev.activeFormat.videoMaxZoomFactor)
    guard zoom >= 1, zoom <= maxZoom else {
      state.zoom = Double(dev.videoZoomFactor)
      refused.append(refusal("zoom", zoom, "This mode zooms from 1 to \(short(maxZoom))."))
      return
    }
    dev.videoZoomFactor = CGFloat(zoom)
    state.zoom = zoom
  }

  private static func applyFocus(
    _ mode: String,
    _ position: Double?,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]],
    syncOnRefusal: Bool
  ) {
    switch mode {
    case "auto" where dev.isFocusModeSupported(.continuousAutoFocus):
      dev.focusMode = .continuousAutoFocus
      state.focusPosition = nil
    case "locked" where dev.isFocusModeSupported(.locked):
      dev.focusMode = .locked
      state.focusPosition = nil
    case "position" where dev.isLockingFocusWithCustomLensPositionSupported:
      guard let pos = position, pos >= 0, pos <= 1 else {
        if syncOnRefusal { syncFocus(from: dev, state: &state) }
        refused.append(
          refusal("focus", position.map { $0 as Any } ?? mode, "A lens position runs from 0 to 1."))
        return
      }
      dev.setFocusModeLocked(lensPosition: Float(pos))
      state.focusPosition = pos
    default:
      if syncOnRefusal { syncFocus(from: dev, state: &state) }
      refused.append(refusal("focus", mode, "This lens has no focus mode '\(mode)'."))
      return
    }
    state.focusMode = mode
  }

  private static func applyExposure(
    _ c: CameraControls,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]],
    syncOnRefusal: Bool
  ) {
    let shutter = c.shutterMode ?? state.shutterMode
    if shutter == "fixed" {
      applyFixedExposure(c, dev, &state, &refused, syncOnRefusal: syncOnRefusal)
      return
    }
    if c.isoMode == "fixed" {
      if syncOnRefusal { syncExposure(from: dev, state: &state) }
      refused.append(refusal(
        "iso", c.isoValue.map { Int($0) as Any } ?? "fixed",
        "iOS fixes the ISO only with a fixed shutter. Set the shutter to fixed, or the ISO to auto."))
      return
    }
    guard dev.isExposureModeSupported(.continuousAutoExposure) else {
      if syncOnRefusal { syncExposure(from: dev, state: &state) }
      refused.append(refusal("shutter", shutter, "This lens has no auto exposure."))
      return
    }
    switch shutter {
    case "cap":
      guard let cap = c.shutterCapS ?? state.capS else {
        if syncOnRefusal { syncExposure(from: dev, state: &state) }
        refused.append(refusal("shutter", "cap", "A capped shutter needs cap_s in seconds."))
        return
      }
      let duration = CMTime(seconds: cap, preferredTimescale: 1_000_000_000)
      guard inRange(duration, dev.activeFormat) else {
        if syncOnRefusal { syncExposure(from: dev, state: &state) }
        refused.append(refusal("shutter", cap, shutterRange(dev.activeFormat)))
        return
      }
      dev.exposureMode = .continuousAutoExposure
      dev.activeMaxExposureDuration = duration
      state.capS = cap
    case "auto":
      dev.exposureMode = .continuousAutoExposure
      dev.activeMaxExposureDuration = .invalid
      state.capS = nil
    default:
      if syncOnRefusal { syncExposure(from: dev, state: &state) }
      refused.append(refusal("shutter", shutter, "The shutter modes are auto, cap and fixed."))
      return
    }
    state.shutterMode = shutter
    state.fixedS = nil
    state.isoMode = "auto"
    state.isoValue = nil
  }

  private static func applyFixedExposure(
    _ c: CameraControls,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]],
    syncOnRefusal: Bool
  ) {
    guard dev.isExposureModeSupported(.custom) else {
      if syncOnRefusal { syncExposure(from: dev, state: &state) }
      refused.append(refusal("shutter", "fixed", "This lens has no manual exposure."))
      return
    }
    let format = dev.activeFormat
    let before = refused.count
    let seconds = c.shutterFixedS ?? state.fixedS
    let duration = seconds.map { CMTime(seconds: $0, preferredTimescale: 1_000_000_000) }
    if let seconds, let duration, !inRange(duration, format) {
      refused.append(refusal("shutter", seconds, shutterRange(format)))
    } else if seconds == nil {
      refused.append(refusal("shutter", "fixed", "A fixed shutter needs fixed_s in seconds."))
    }
    let isoFixed = (c.isoMode ?? state.isoMode) == "fixed"
    let iso = isoFixed ? (c.isoValue ?? state.isoValue) : nil
    if isoFixed && iso == nil {
      refused.append(refusal("iso", "fixed", "A fixed ISO needs iso."))
    } else if let iso, Float(iso) < format.minISO || Float(iso) > format.maxISO {
      refused.append(refusal(
        "iso", Int(iso),
        "This mode takes an ISO from \(Int(format.minISO)) to \(Int(format.maxISO))."))
    }
    guard refused.count == before, let seconds, let duration else {
      if syncOnRefusal { syncExposure(from: dev, state: &state) }
      return
    }
    dev.setExposureModeCustom(duration: duration, iso: iso.map { Float($0) } ?? AVCaptureDevice.currentISO)
    state.shutterMode = "fixed"
    state.fixedS = seconds
    state.capS = nil
    state.isoMode = "fixed"
    state.isoValue = iso ?? clampedIso(dev)
    if c.isoMode == "auto" {
      refused.append(refusal(
        "iso", "auto",
        "iOS holds the ISO at its current value while the shutter is fixed. Set the shutter to auto or cap for an auto ISO."))
    }
  }

  private static func applyWhiteBalance(
    _ mode: String,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]],
    syncOnRefusal: Bool
  ) {
    let modes: [String: AVCaptureDevice.WhiteBalanceMode] = [
      "auto": .continuousAutoWhiteBalance,
      "locked": .locked,
    ]
    let target = modes[mode]
    guard let target, dev.isWhiteBalanceModeSupported(target) else {
      if syncOnRefusal { syncWhiteBalance(from: dev, state: &state) }
      refused.append(refusal("whiteBalance", mode, "This lens has no white balance mode '\(mode)'."))
      return
    }
    dev.whiteBalanceMode = target
    state.whiteBalanceMode = mode
  }

  private static func clampedIso(_ dev: AVCaptureDevice) -> Int64 {
    let format = dev.activeFormat
    let minIso = Int64(ceil(format.minISO))
    let maxIso = Int64(floor(format.maxISO))
    let current = Int64(dev.iso.rounded())
    return minIso <= maxIso ? min(max(current, minIso), maxIso) : current
  }

  private static func syncFocus(from dev: AVCaptureDevice, state: inout ControlState) {
    state.focusMode = dev.focusMode == .locked ? "locked" : "auto"
    state.focusPosition = nil
  }

  private static func syncExposure(from dev: AVCaptureDevice, state: inout ControlState) {
    if dev.exposureMode == .custom {
      let durationS = CMTimeGetSeconds(dev.exposureDuration)
      if durationS.isFinite, durationS > 0 {
        state.shutterMode = "fixed"
        state.fixedS = durationS
        state.capS = nil
        state.isoMode = "fixed"
        state.isoValue = clampedIso(dev)
        return
      }
    }
    let cap = dev.activeMaxExposureDuration
    let capS = CMTimeGetSeconds(cap)
    if cap.isValid, !cap.isIndefinite, cap.value > 0, capS.isFinite, capS > 0 {
      state.shutterMode = "cap"
      state.capS = capS
    } else {
      state.shutterMode = "auto"
      state.capS = nil
    }
    state.fixedS = nil
    state.isoMode = "auto"
    state.isoValue = nil
  }

  private static func syncWhiteBalance(from dev: AVCaptureDevice, state: inout ControlState) {
    state.whiteBalanceMode = dev.whiteBalanceMode == .locked ? "locked" : "auto"
  }

  private static func applyTorch(
    _ on: Bool,
    _ dev: AVCaptureDevice,
    _ state: inout ControlState,
    _ refused: inout [[String: Any]]
  ) {
    guard on else {
      if dev.hasTorch { dev.torchMode = .off }
      state.torch = false
      return
    }
    guard dev.hasTorch, dev.isTorchModeSupported(.on), dev.isTorchAvailable else {
      state.torch = false
      refused.append(refusal("torch", true, "The torch of this lens is missing or too hot now."))
      return
    }
    dev.torchMode = .on
    state.torch = true
  }

  private static func inRange(_ duration: CMTime, _ format: AVCaptureDevice.Format) -> Bool {
    CMTimeCompare(duration, format.minExposureDuration) >= 0
      && CMTimeCompare(duration, format.maxExposureDuration) <= 0
  }

  private static func shutterRange(_ format: AVCaptureDevice.Format) -> String {
    let low = CMTimeGetSeconds(format.minExposureDuration)
    let high = CMTimeGetSeconds(format.maxExposureDuration)
    return "This mode takes a shutter from \(short(low)) to \(short(high)) s."
  }

  private static func short(_ value: Double) -> String {
    String(format: "%.6g", value)
  }
}
