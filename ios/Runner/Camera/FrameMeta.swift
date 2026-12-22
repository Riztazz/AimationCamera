import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import UIKit
import simd

/// Latest RGB frame intrinsics used to scale K onto the aligned depth grid.
struct RgbIntrinsics {
  let width: Int64
  let height: Int64
  let fx: Double
  let fy: Double
  let cx: Double
  let cy: Double
}

/// Per-frame facts carried from capture through VideoToolbox to Dart.
struct FrameMeta {
  let frameIndex: Int64
  let captureTimeNs: Int64
  let exposureNs: Int64
  let iso: Double
  let lensPosition: Double
  let fx: Double
  let fy: Double
  let cx: Double
  let cy: Double
  let zoom: Double
  let width: Int64
  let height: Int64
  let flags: Int64
  let gravity: (Double, Double, Double)
  let rotationRate: (Double, Double, Double)

  /// Converts [pts] on [synchronizationClock] onto the host monotonic clock in nanoseconds.
  static func toHostNs(_ pts: CMTime, synchronizationClock: CMClock?) -> Int64 {
    let hostPts: CMTime
    if let sourceClock = synchronizationClock {
      let converted = CMSyncConvertTime(pts, from: sourceClock, to: CMClockGetHostTimeClock())
      hostPts = converted.isValid ? converted : pts
    } else {
      hostPts = pts
    }
    return CMTimeConvertScale(hostPts, timescale: 1_000_000_000, method: .default).value
  }

  /// Reads one frame's facts: its capture time converted to the host clock via
  /// `CMSyncConvertTime`, K when the sample carries the intrinsic matrix, the
  /// device's exposure, ISO, lens position and zoom, and the nearest IMU sample.
  /// The flag bits are those of the frame header in `shared/phone-link/README.md`.
  static func read(
    sampleBuffer: CMSampleBuffer,
    pixelBuffer: CVPixelBuffer,
    device: AVCaptureDevice?,
    sensors: MotionSensors,
    synchronizationClock: CMClock?,
    frameIndex: Int64
  ) -> FrameMeta {
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let captureNs = toHostNs(pts, synchronizationClock: synchronizationClock)

    var flags: Int64 = 0
    var k = (fx: 0.0, fy: 0.0, cx: 0.0, cy: 0.0)
    if let rawK = CMGetAttachment(
      sampleBuffer,
      key: kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
      attachmentModeOut: nil
    ) as? Data, rawK.count >= MemoryLayout<matrix_float3x3>.size {
      let m = rawK.withUnsafeBytes { $0.loadUnaligned(as: matrix_float3x3.self) }
      k = (
        fx: Double(m.columns.0.x),
        fy: Double(m.columns.1.y),
        cx: Double(m.columns.2.x),
        cy: Double(m.columns.2.y)
      )
      flags |= 0x10
    }

    flags |= lockFlags(device)
    let imu = sensors.nearest(toTimeNs: captureNs)
    if imu != nil { flags |= 0x20 }

    return FrameMeta(
      frameIndex: frameIndex,
      captureTimeNs: captureNs,
      exposureNs: device.map {
        CMTimeConvertScale($0.exposureDuration, timescale: 1_000_000_000, method: .default).value
      } ?? 0,
      iso: device.map { Double($0.iso) } ?? 0,
      lensPosition: device.map { Double($0.lensPosition) } ?? 0,
      fx: k.fx, fy: k.fy, cx: k.cx, cy: k.cy,
      zoom: device.map { Double($0.videoZoomFactor) } ?? 1,
      width: Int64(CVPixelBufferGetWidth(pixelBuffer)),
      height: Int64(CVPixelBufferGetHeight(pixelBuffer)),
      flags: flags,
      gravity: imu?.gravity ?? (0, 0, 0),
      rotationRate: imu?.rotationRate ?? (0, 0, 0)
    )
  }

  /// Builds header metadata for one depth frame stamped onto [synchronizationClock].
  static func readDepth(
    depthData: AVDepthData,
    timestamp: CMTime,
    depthWidth: Int64,
    depthHeight: Int64,
    device: AVCaptureDevice?,
    sensors: MotionSensors,
    synchronizationClock: CMClock?,
    nearestRgbFrameIndex: Int64,
    lastRgbIntrinsics: RgbIntrinsics?,
    isRecording: Bool
  ) -> FrameMeta {
    let captureNs = toHostNs(timestamp, synchronizationClock: synchronizationClock)
    var flags: Int64 = isRecording ? 0x01 : 0
    flags |= lockFlags(device)
    let k = DepthEncoder.scaledIntrinsics(
      depthData: depthData, depthWidth: depthWidth, depthHeight: depthHeight, lastRgb: lastRgbIntrinsics
    )
    if k != nil { flags |= 0x10 }
    let imu = sensors.nearest(toTimeNs: captureNs)
    if imu != nil { flags |= 0x20 }
    return FrameMeta(
      frameIndex: nearestRgbFrameIndex,
      captureTimeNs: captureNs,
      exposureNs: 0,
      iso: 0,
      lensPosition: 0,
      fx: k?.fx ?? 0, fy: k?.fy ?? 0, cx: k?.cx ?? 0, cy: k?.cy ?? 0,
      zoom: device.map { Double($0.videoZoomFactor) } ?? 1,
      width: depthWidth,
      height: depthHeight,
      flags: flags,
      gravity: imu?.gravity ?? (0, 0, 0),
      rotationRate: imu?.rotationRate ?? (0, 0, 0)
    )
  }

  private static func lockFlags(_ device: AVCaptureDevice?) -> Int64 {
    guard let dev = device else { return 0 }
    var bits: Int64 = 0
    if dev.exposureMode == .locked || dev.exposureMode == .custom { bits |= 0x02 }
    if dev.focusMode == .locked { bits |= 0x04 }
    if dev.whiteBalanceMode == .locked { bits |= 0x08 }
    return bits
  }
}

/// Recording-scoped AF/AWB auto-lock that preserves any manual pre-lock.
struct RecordingAutoLock {
  private var lockedFocus = false
  private var lockedWhiteBalance = false

  mutating func reset() {
    lockedFocus = false
    lockedWhiteBalance = false
  }

  /// Atomically locks any currently-auto focus/WB axes under `lockForConfiguration`.
  mutating func engage(
    device: AVCaptureDevice,
    controls: inout ControlState,
    log: (String, String) -> Void
  ) {
    reset()
    do {
      try device.lockForConfiguration()
      defer { device.unlockForConfiguration() }
      if device.focusMode != .locked, device.isFocusModeSupported(.locked) {
        device.focusMode = .locked
        lockedFocus = true
        controls.focusMode = "locked"
      }
      if device.whiteBalanceMode != .locked, device.isWhiteBalanceModeSupported(.locked) {
        device.whiteBalanceMode = .locked
        lockedWhiteBalance = true
        controls.whiteBalanceMode = "locked"
      }
    } catch {
      log("warn", "camera: autoLock failed: \(error.localizedDescription)")
    }
  }

  /// Restores only the axes locked by `engage`, preserving any prior manual lock.
  mutating func release(
    device: AVCaptureDevice,
    controls: inout ControlState,
    log: (String, String) -> Void
  ) {
    let restoreFocus = lockedFocus
    let restoreWb = lockedWhiteBalance
    reset()
    guard restoreFocus || restoreWb else { return }
    do {
      try device.lockForConfiguration()
      defer { device.unlockForConfiguration() }
      if restoreFocus, device.isFocusModeSupported(.continuousAutoFocus) {
        device.focusMode = .continuousAutoFocus
        controls.focusMode = "auto"
        controls.focusPosition = nil
      }
      if restoreWb, device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
        device.whiteBalanceMode = .continuousAutoWhiteBalance
        controls.whiteBalanceMode = "auto"
      }
    } catch {
      log("warn", "camera: stopRecording unlock failed: \(error.localizedDescription)")
    }
  }
}

/// Registers iOS interruption and foreground observers for an AVCaptureSession.
enum SessionLifecycle {
  static func observe(
    session: AVCaptureSession,
    queue: DispatchQueue,
    onInterrupted: @escaping (String) -> Void,
    onResume: @escaping (String) -> Void
  ) -> [NSObjectProtocol] {
    let nc = NotificationCenter.default
    return [
      nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { note in
        let raw = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
        let reason = interruptionReasonName(raw)
        queue.async { onInterrupted(reason) }
      },
      nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { _ in
        queue.async { onResume("interruptionEnded") }
      },
      nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
        queue.async { onResume("didBecomeActive") }
      },
    ]
  }

  private static func interruptionReasonName(_ raw: Int?) -> String {
    guard let raw, let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
      return raw.map { "reason \($0)" } ?? "unknown"
    }
    switch reason {
    case .videoDeviceNotAvailableInBackground: return "background"
    case .audioDeviceInUseByAnotherClient: return "audioInUse"
    case .videoDeviceInUseByAnotherClient: return "videoInUse"
    case .videoDeviceNotAvailableWithMultipleForegroundApps: return "multipleApps"
    case .videoDeviceNotAvailableDueToSystemPressure: return "systemPressure"
    @unknown default: return "reason \(raw)"
    }
  }
}
