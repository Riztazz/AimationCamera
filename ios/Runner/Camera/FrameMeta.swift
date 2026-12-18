import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import simd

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

  /// Reads one frame's facts: its capture time on the host clock, K when the
  /// sample carries the intrinsic matrix, the device's exposure, ISO, lens
  /// position and zoom, and the IMU sample nearest the capture time. The
  /// flag bits are those of the frame header in `shared/phone-link/README.md`.
  static func read(
    sampleBuffer: CMSampleBuffer,
    pixelBuffer: CVPixelBuffer,
    device: AVCaptureDevice?,
    sensors: MotionSensors,
    frameIndex: Int64
  ) -> FrameMeta {
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let captureNs = CMTimeConvertScale(pts, timescale: 1_000_000_000, method: .default).value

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

    if let dev = device {
      if dev.exposureMode == .locked || dev.exposureMode == .custom { flags |= 0x02 }
      if dev.focusMode == .locked { flags |= 0x04 }
      if dev.whiteBalanceMode == .locked { flags |= 0x08 }
    }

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
      fx: k.fx,
      fy: k.fy,
      cx: k.cx,
      cy: k.cy,
      zoom: device.map { Double($0.videoZoomFactor) } ?? 1,
      width: Int64(CVPixelBufferGetWidth(pixelBuffer)),
      height: Int64(CVPixelBufferGetHeight(pixelBuffer)),
      flags: flags,
      gravity: imu?.gravity ?? (0, 0, 0),
      rotationRate: imu?.rotationRate ?? (0, 0, 0)
    )
  }
}
