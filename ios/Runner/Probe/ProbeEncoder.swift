import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Runs a 10 s 3840x2160 60 fps H.264 High 80 Mbit/s VTCompressionSession benchmark.
func runEncoder4k60Probe(nowHostNs: @escaping () -> Int64) -> [String: Any] {
  var sessionOpt: VTCompressionSession?
  let createStatus = VTCompressionSessionCreate(
    allocator: kCFAllocatorDefault,
    width: 3840,
    height: 2160,
    codecType: kCMVideoCodecType_H264,
    encoderSpecification: nil,
    imageBufferAttributes: nil,
    compressedDataAllocator: nil,
    outputCallback: nil,
    refcon: nil,
    compressionSessionOut: &sessionOpt
  )
  guard createStatus == noErr, let session = sessionOpt else {
    return ["error": "VTCompressionSessionCreate failed: \(createStatus)"]
  }
  defer { VTCompressionSessionInvalidate(session) }

  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_ProfileLevel,
    value: kVTProfileLevel_H264_High_AutoLevel
  )
  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_AverageBitRate,
    value: NSNumber(value: 80_000_000)
  )
  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_AllowFrameReordering,
    value: kCFBooleanFalse
  )
  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_MaxKeyFrameInterval,
    value: NSNumber(value: 60)
  )
  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_ExpectedFrameRate,
    value: NSNumber(value: 60)
  )
  _ = VTSessionSetProperty(
    session,
    key: kVTCompressionPropertyKey_RealTime,
    value: kCFBooleanTrue
  )
  _ = VTCompressionSessionPrepareToEncodeFrames(session)

  guard let buffers = makeProbePixelBuffers(count: 4, width: 3840, height: 2160) else {
    return ["error": "CVPixelBufferCreate failed"]
  }

  let lock = NSLock()
  var framesOut = 0
  var dropped = 0
  var totalBytes = 0
  var encodeSumMs = 0.0
  var encodeMaxMs = 0.0
  let framesIn = 600
  let dur = CMTime(value: 1, timescale: 60)
  let intervalNs: Int64 = 16_666_667
  let startNs = nowHostNs()

  for idx in 0..<framesIn {
    let targetNs = startNs + Int64(idx) * intervalNs
    let nowNs = nowHostNs()
    if targetNs > nowNs {
      usleep(useconds_t(min(Int64(50_000), (targetNs - nowNs) / 1000)))
    }
    let submitNs = nowHostNs()
    let pts = CMTime(value: Int64(idx), timescale: 60)
    var flags = VTEncodeInfoFlags()
    let status = VTCompressionSessionEncodeFrame(
      session,
      imageBuffer: buffers[idx % buffers.count],
      presentationTimeStamp: pts,
      duration: dur,
      frameProperties: nil,
      infoFlagsOut: &flags,
      outputHandler: { cbStatus, cbFlags, sampleBuffer in
        let doneNs = nowHostNs()
        lock.lock()
        defer { lock.unlock() }
        if cbStatus != noErr || sampleBuffer == nil || cbFlags.contains(.frameDropped) {
          dropped += 1
          return
        }
        framesOut += 1
        if let sb = sampleBuffer, let bb = CMSampleBufferGetDataBuffer(sb) {
          totalBytes += CMBlockBufferGetDataLength(bb)
        }
        let ms = Double(doneNs - submitNs) / 1e6
        encodeSumMs += ms
        if ms > encodeMaxMs { encodeMaxMs = ms }
      }
    )
    if status != noErr {
      lock.lock()
      dropped += 1
      lock.unlock()
    }
  }

  _ = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
  let elapsedS = Double(nowHostNs() - startNs) / 1e9
  lock.lock()
  let outCount = framesOut
  let dropCount = dropped
  let bytes = totalBytes
  let meanMs = outCount > 0 ? encodeSumMs / Double(outCount) : 0.0
  let maxMs = encodeMaxMs
  lock.unlock()
  let mbps = elapsedS > 0 ? (Double(bytes) * 8.0 / elapsedS) / 1e6 : 0.0

  return [
    "width": 3840,
    "height": 2160,
    "targetFps": 60,
    "targetBitrateMbps": 80,
    "framesIn": framesIn,
    "framesOut": outCount,
    "dropped": dropCount,
    "meanEncodeMs": roundFinite(meanMs),
    "maxEncodeMs": roundFinite(maxMs),
    "totalBytes": bytes,
    "elapsedS": roundFinite(elapsedS),
    "actualBitrateMbps": roundFinite(mbps),
  ]
}

private func makeProbePixelBuffers(count: Int, width: Int, height: Int) -> [CVPixelBuffer]? {
  let attrs: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]]
  var result: [CVPixelBuffer] = []
  for idx in 0..<count {
    var pbOpt: CVPixelBuffer?
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      attrs as CFDictionary,
      &pbOpt
    )
    guard status == kCVReturnSuccess, let pb = pbOpt else { return nil }
    CVPixelBufferLockBaseAddress(pb, [])
    if let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
      let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
      let rows = CVPixelBufferGetHeightOfPlane(pb, 0)
      memset(yBase, Int32((idx * 53 + 32) & 0xFF), bytesPerRow * rows)
    }
    if let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
      let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
      let rows = CVPixelBufferGetHeightOfPlane(pb, 1)
      memset(uvBase, 128, bytesPerRow * rows)
    }
    CVPixelBufferUnlockBaseAddress(pb, [])
    result.append(pb)
  }
  return result
}

private func roundFinite(_ value: Double) -> Double {
  value.isFinite ? (value * 1000.0).rounded() / 1000.0 : -1.0
}
