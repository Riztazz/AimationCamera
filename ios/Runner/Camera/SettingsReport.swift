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
