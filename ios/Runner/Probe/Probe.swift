import AVFoundation
import CoreMedia
import Flutter
import Foundation
import UIKit

/// Thin iOS hardware probe for Wire #7758 Part 2.
final class ProbeApiHandler: ProbeHostApi, @unchecked Sendable {
  private let queue = DispatchQueue(label: "games.reika.aimation.probe")

  func runProbe() async throws -> String {
    let authStatus = await ensureCameraAccess()
    let (sysVer, model) = await MainActor.run {
      (UIDevice.current.systemVersion, UIDevice.current.model)
    }
    return await withCheckedContinuation { continuation in
      queue.async {
        let report = self.buildNativeReport(
          cameraAuth: authStatus,
          systemVersion: sysVer,
          model: model
        )
        let json = self.encodeJson(report)
        _ = try? self.writeToDocuments(filename: "probe-native.json", text: json)
        continuation.resume(returning: json)
      }
    }
  }

  func hostClockNs() throws -> Int64 {
    Self.nowHostNs()
  }

  func saveProbeReport(json: String) throws -> String {
    try writeToDocuments(filename: "probe-report.json", text: json)
  }

  func shareProbeFile(path: String) throws {
    let url = URL(fileURLWithPath: path)
    DispatchQueue.main.async {
      let scene = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .first { $0.activationState == .foregroundActive }
      guard let root = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
        return
      }
      var top = root
      while let presented = top.presentedViewController {
        top = presented
      }
      let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      sheet.popoverPresentationController?.sourceView = top.view
      top.present(sheet, animated: true)
    }
  }

  func streamProbeFrames(
    frameCount: Int64,
    frameBytes: Int64
  ) -> AsyncThrowingStream<ProbeFrame, Error> {
    AsyncThrowingStream { continuation in
      let task = Task.detached(priority: .userInitiated) {
        let count = max(0, Int(frameCount))
        let size = max(0, Int(frameBytes))
        let payload = Data(repeating: 0xA5, count: size)
        let intervalNs: Int64 = 16_666_667
        let startNs = Self.nowHostNs()
        for idx in 0..<count {
          if Task.isCancelled { break }
          let targetNs = startNs + Int64(idx) * intervalNs
          let nowNs = Self.nowHostNs()
          if targetNs > nowNs {
            let sleepNs = UInt64(targetNs - nowNs)
            try? await Task.sleep(nanoseconds: sleepNs)
          }
          let frame = ProbeFrame(
            seq: Int64(idx),
            timestampNs: Self.nowHostNs(),
            payload: FlutterStandardTypedData(bytes: payload)
          )
          continuation.yield(frame)
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  private static func nowHostNs() -> Int64 {
    let t = CMClockGetTime(CMClockGetHostTimeClock())
    return CMTimeConvertScale(t, timescale: 1_000_000_000, method: .default).value
  }

  private func ensureCameraAccess() async -> String {
    let current = AVCaptureDevice.authorizationStatus(for: .video)
    if current == .notDetermined {
      let granted = await AVCaptureDevice.requestAccess(for: .video)
      return granted ? "authorized" : "denied"
    }
    switch current {
    case .authorized: return "authorized"
    case .denied: return "denied"
    case .restricted: return "restricted"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unknown"
    }
  }

  private func buildNativeReport(
    cameraAuth: String,
    systemVersion: String,
    model: String
  ) -> [String: Any] {
    [
      "platform": "ios",
      "systemVersion": systemVersion,
      "model": model,
      "cameraAuth": cameraAuth,
      "isMultiCamSupported": AVCaptureMultiCamSession.isMultiCamSupported,
      "lenses": probeLenses(),
      "encoder4k60": runEncoder4k60Probe(nowHostNs: Self.nowHostNs),
    ]
  }

  private func probeLenses() -> [[String: Any]] {
    let types: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .builtInUltraWideCamera,
      .builtInTelephotoCamera,
      .builtInLiDARDepthCamera,
    ]
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: types,
      mediaType: .video,
      position: .back
    )
    return discovery.devices.map { device in
      [
        "uniqueID": device.uniqueID,
        "localizedName": device.localizedName,
        "deviceType": device.deviceType.rawValue,
        "isFocusModeLockedSupported": device.isFocusModeSupported(.locked),
        "isLockingFocusWithCustomLensPositionSupported":
          device.isLockingFocusWithCustomLensPositionSupported,
        "activeMinISO": finite(Double(device.activeFormat.minISO)),
        "activeMaxISO": finite(Double(device.activeFormat.maxISO)),
        "activeMinExposureS": finite(CMTimeGetSeconds(device.activeFormat.minExposureDuration)),
        "activeMaxExposureS": finite(CMTimeGetSeconds(device.activeFormat.maxExposureDuration)),
        "formats": probeFormats(device: device),
        "intrinsics": probeIntrinsics(device: device),
      ]
    }
  }

  private func probeFormats(device: AVCaptureDevice) -> [[String: Any]] {
    device.formats.compactMap { format in
      let desc = format.formatDescription
      guard CMFormatDescriptionGetMediaType(desc) == kCMMediaType_Video else { return nil }
      let dims = CMVideoFormatDescriptionGetDimensions(desc)
      let fps = format.videoSupportedFrameRateRanges.map { range in
        ["min": finite(range.minFrameRate), "max": finite(range.maxFrameRate)]
      }
      return [
        "width": Int(dims.width),
        "height": Int(dims.height),
        "fourCC": fourCCString(CMFormatDescriptionGetMediaSubType(desc)),
        "fpsRanges": fps,
        "stabOffSupported": format.isVideoStabilizationModeSupported(.off),
        "stabStandardSupported": format.isVideoStabilizationModeSupported(.standard),
        "minISO": finite(Double(format.minISO)),
        "maxISO": finite(Double(format.maxISO)),
        "minExposureS": finite(CMTimeGetSeconds(format.minExposureDuration)),
        "maxExposureS": finite(CMTimeGetSeconds(format.maxExposureDuration)),
        "supportedDepthDataFormats": probeDepthFormats(format: format),
      ]
    }
  }

  private func probeDepthFormats(format: AVCaptureDevice.Format) -> [[String: Any]] {
    format.supportedDepthDataFormats.map { depthFmt in
      let desc = depthFmt.formatDescription
      let dims = CMVideoFormatDescriptionGetDimensions(desc)
      let fps = depthFmt.videoSupportedFrameRateRanges.map {
        ["min": finite($0.minFrameRate), "max": finite($0.maxFrameRate)]
      }
      return [
        "width": Int(dims.width), "height": Int(dims.height),
        "fourCC": fourCCString(CMFormatDescriptionGetMediaSubType(desc)), "fpsRanges": fps,
      ]
    }
  }

  private func probeIntrinsics(device: AVCaptureDevice) -> [String: Any] {
    do {
      let session = AVCaptureSession()
      session.beginConfiguration()
      let input = try AVCaptureDeviceInput(device: device)
      let output = AVCaptureVideoDataOutput()
      guard session.canAddInput(input), session.canAddOutput(output) else {
        session.commitConfiguration()
        return ["error": "session rejected input or output"]
      }
      session.addInput(input)
      session.addOutput(output)
      session.commitConfiguration()
      guard let conn = output.connection(with: .video) else {
        return ["error": "no video connection"]
      }
      conn.preferredVideoStabilizationMode = .off
      let offSupported = conn.isCameraIntrinsicMatrixDeliverySupported
      conn.preferredVideoStabilizationMode = .standard
      let stdSupported = conn.isCameraIntrinsicMatrixDeliverySupported
      return ["stabOff": offSupported, "stabStandard": stdSupported]
    } catch {
      return ["error": error.localizedDescription]
    }
  }

  private func writeToDocuments(filename: String, text: String) throws -> String {
    guard let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    else {
      throw PigeonError(code: "probe.docs", message: "Documents directory unavailable", details: nil)
    }
    let url = docs.appendingPathComponent(filename)
    try text.write(to: url, atomically: true, encoding: .utf8)
    return url.path
  }

  private func encodeJson(_ object: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(
      withJSONObject: object,
      options: [.prettyPrinted, .sortedKeys]
    ), let text = String(data: data, encoding: .utf8) else {
      return "{\"error\":\"json serialization failed\"}"
    }
    return text
  }

  private func finite(_ value: Double) -> Double {
    value.isFinite ? value : -1.0
  }

  private func fourCCString(_ code: FourCharCode) -> String {
    let bytes: [UInt8] = [
      UInt8((code >> 24) & 0xFF),
      UInt8((code >> 16) & 0xFF),
      UInt8((code >> 8) & 0xFF),
      UInt8(code & 0xFF),
    ]
    return String(bytes: bytes, encoding: .ascii) ?? String(code)
  }
}
