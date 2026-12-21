import AVFoundation
import CoreMedia
import Foundation

/// Applies live controls to a device locked for configuration.
///
/// AVFoundation raises an Objective-C exception on out-of-range zoom, focus,
/// shutter, or ISO values. Each out-of-range value is refused here with its
/// valid range. Every valid control applies independently even when a sibling
/// control in the same request is refused.
enum ControlApply {
  /// One `refused` entry of the settings reply.
  static func refusal(_ field: String, _ asked: Any, _ reason: String) -> [String: Any] {
    ["field": field, "asked": asked, "reason": reason]
  }

  /// Applies each control [c] sets and returns the refused ones.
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

  private static func applyZoom(
    _ zoom: Double, _ dev: AVCaptureDevice,
    _ state: inout ControlState, _ refused: inout [[String: Any]]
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
    _ mode: String, _ position: Double?, _ dev: AVCaptureDevice,
    _ state: inout ControlState, _ refused: inout [[String: Any]], syncOnRefusal: Bool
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
        if syncOnRefusal { state.syncFocus(from: dev) }
        refused.append(
          refusal("focus", position.map { $0 as Any } ?? mode, "A lens position runs from 0 to 1."))
        return
      }
      dev.setFocusModeLocked(lensPosition: Float(pos))
      state.focusPosition = pos
    default:
      if syncOnRefusal { state.syncFocus(from: dev) }
      refused.append(refusal("focus", mode, "This lens has no focus mode '\(mode)'."))
      return
    }
    state.focusMode = mode
  }

  private static func applyExposure(
    _ c: CameraControls, _ dev: AVCaptureDevice,
    _ state: inout ControlState, _ refused: inout [[String: Any]], syncOnRefusal: Bool
  ) {
    let shutter = c.shutterMode ?? state.shutterMode
    if shutter == "fixed" {
      applyFixedExposure(c, dev, &state, &refused, syncOnRefusal: syncOnRefusal)
      return
    }
    if c.isoMode == "fixed" {
      refused.append(refusal(
        "iso", c.isoValue.map { Int($0) as Any } ?? "fixed",
        "iOS fixes the ISO only with a fixed shutter. Set the shutter to fixed, or the ISO to auto."))
      if c.shutterMode == nil {
        if syncOnRefusal { state.syncExposure(from: dev) }
        return
      }
    }
    guard dev.isExposureModeSupported(.continuousAutoExposure) else {
      if syncOnRefusal { state.syncExposure(from: dev) }
      refused.append(refusal("shutter", shutter, "This lens has no auto exposure."))
      return
    }
    switch shutter {
    case "cap":
      guard let cap = c.shutterCapS ?? state.capS else {
        if syncOnRefusal { state.syncExposure(from: dev) }
        refused.append(refusal("shutter", "cap", "A capped shutter needs cap_s in seconds."))
        return
      }
      let duration = CMTime(seconds: cap, preferredTimescale: 1_000_000_000)
      guard inRange(duration, dev.activeFormat) else {
        if syncOnRefusal { state.syncExposure(from: dev) }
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
      if syncOnRefusal { state.syncExposure(from: dev) }
      refused.append(refusal("shutter", shutter, "The shutter modes are auto, cap and fixed."))
      return
    }
    state.shutterMode = shutter
    state.fixedS = nil
    state.isoMode = "auto"
    state.isoValue = nil
  }

  private static func applyFixedExposure(
    _ c: CameraControls, _ dev: AVCaptureDevice,
    _ state: inout ControlState, _ refused: inout [[String: Any]], syncOnRefusal: Bool
  ) {
    guard dev.isExposureModeSupported(.custom) else {
      if syncOnRefusal { state.syncExposure(from: dev) }
      refused.append(refusal("shutter", "fixed", "This lens has no manual exposure."))
      return
    }
    let format = dev.activeFormat
    var validShutter: (seconds: Double, duration: CMTime)?
    if let seconds = c.shutterFixedS ?? state.fixedS {
      let dur = CMTime(seconds: seconds, preferredTimescale: 1_000_000_000)
      if inRange(dur, format) {
        validShutter = (seconds, dur)
      } else {
        refused.append(refusal("shutter", seconds, shutterRange(format)))
      }
    } else {
      refused.append(refusal("shutter", "fixed", "A fixed shutter needs fixed_s in seconds."))
    }

    let isoFixed = (c.isoMode ?? state.isoMode) == "fixed"
    var validIso: Int64?
    if isoFixed {
      if let iso = c.isoValue ?? state.isoValue {
        if Float(iso) < format.minISO || Float(iso) > format.maxISO {
          refused.append(refusal(
            "iso", Int(iso),
            "This mode takes an ISO from \(Int(format.minISO)) to \(Int(format.maxISO))."))
        } else {
          validIso = iso
        }
      } else {
        refused.append(refusal("iso", "fixed", "A fixed ISO needs iso."))
      }
    }

    if let sh = validShutter {
      dev.setExposureModeCustom(
        duration: sh.duration, iso: validIso.map { Float($0) } ?? AVCaptureDevice.currentISO)
      state.shutterMode = "fixed"
      state.fixedS = sh.seconds
      state.capS = nil
      state.isoMode = "fixed"
      state.isoValue = validIso ?? ControlState.clampedIso(dev)
    } else if let iso = validIso {
      dev.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration, iso: Float(iso))
      let curS = CMTimeGetSeconds(dev.exposureDuration)
      state.shutterMode = "fixed"
      state.fixedS = state.fixedS ?? (curS.isFinite && curS > 0 ? curS : nil)
      state.capS = nil
      state.isoMode = "fixed"
      state.isoValue = iso
    } else {
      if syncOnRefusal { state.syncExposure(from: dev) }
      return
    }
    if c.isoMode == "auto" {
      refused.append(refusal(
        "iso", "auto",
        "iOS holds the ISO at its current value while the shutter is fixed. Set the shutter to auto or cap for an auto ISO."))
    }
  }

  private static func applyWhiteBalance(
    _ mode: String, _ dev: AVCaptureDevice, _ state: inout ControlState,
    _ refused: inout [[String: Any]], syncOnRefusal: Bool
  ) {
    let target: AVCaptureDevice.WhiteBalanceMode? =
      mode == "auto" ? .continuousAutoWhiteBalance : (mode == "locked" ? .locked : nil)
    guard let target, dev.isWhiteBalanceModeSupported(target) else {
      if syncOnRefusal { state.syncWhiteBalance(from: dev) }
      refused.append(refusal("whiteBalance", mode, "This lens has no white balance mode '\(mode)'."))
      return
    }
    dev.whiteBalanceMode = target
    state.whiteBalanceMode = mode
  }

  private static func applyTorch(
    _ on: Bool, _ dev: AVCaptureDevice, _ state: inout ControlState, _ refused: inout [[String: Any]]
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

  private static func short(_ value: Double) -> String { String(format: "%.6g", value) }
}
