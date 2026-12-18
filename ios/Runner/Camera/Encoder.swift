import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Per-frame metadata carried from capture through VideoToolbox to Dart.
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
}

/// One Annex B encoded packet ready to cross Pigeon (`kind`: 0=SPS/PPS, 1=key, 2=delta).
struct EncodedPacket {
  let kind: Int64
  let meta: FrameMeta
  let annexB: Data
}

/// Hardware H.264 High VideoToolbox encoder emitting Annex B packets.
final class VideoEncoder {
  private static let startCode = Data([0x00, 0x00, 0x00, 0x01])
  private var session: VTCompressionSession?

  func configure(
    width: Int32,
    height: Int32,
    fps: Int32,
    mbps: Int32,
    keyIntervalS: Int32
  ) -> OSStatus {
    stop()
    var sessionOpt: VTCompressionSession?
    let status = VTCompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      width: width,
      height: height,
      codecType: kCMVideoCodecType_H264,
      encoderSpecification: nil,
      imageBufferAttributes: nil,
      compressedDataAllocator: nil,
      outputCallback: nil,
      refcon: nil,
      compressionSessionOut: &sessionOpt
    )
    guard status == noErr, let created = sessionOpt else { return status }

    let bitRate = Int64(max(1, mbps)) * 1_000_000
    let byteLimit = Int64(max(1, mbps)) * 125_000
    let keyFrames = max(1, fps * max(1, keyIntervalS))

    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_ProfileLevel,
      value: kVTProfileLevel_H264_High_AutoLevel
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_RealTime,
      value: kCFBooleanTrue
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_AllowFrameReordering,
      value: kCFBooleanFalse
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration,
      value: NSNumber(value: max(1, keyIntervalS))
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_MaxKeyFrameInterval,
      value: NSNumber(value: keyFrames)
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_ExpectedFrameRate,
      value: NSNumber(value: max(1, fps))
    )
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_AverageBitRate,
      value: NSNumber(value: bitRate)
    )
    let limits: [NSNumber] = [NSNumber(value: byteLimit), NSNumber(value: 1)]
    _ = VTSessionSetProperty(
      created,
      key: kVTCompressionPropertyKey_DataRateLimits,
      value: limits as CFArray
    )
    _ = VTCompressionSessionPrepareToEncodeFrames(created)
    session = created
    return noErr
  }

  func encode(
    pixelBuffer: CVPixelBuffer,
    pts: CMTime,
    duration: CMTime,
    meta: FrameMeta,
    onPacket: @escaping (EncodedPacket) -> Void
  ) {
    guard let active = session else { return }
    var flags = VTEncodeInfoFlags()
    _ = VTCompressionSessionEncodeFrame(
      active,
      imageBuffer: pixelBuffer,
      presentationTimeStamp: pts,
      duration: duration,
      frameProperties: nil,
      infoFlagsOut: &flags,
      outputHandler: { status, infoFlags, sampleBuffer in
        guard status == noErr,
          !infoFlags.contains(.frameDropped),
          let sb = sampleBuffer
        else { return }
        let isKey = Self.isKeyFrame(sb)
        if isKey, let paramData = Self.extractParameterSets(sb) {
          onPacket(EncodedPacket(kind: 0, meta: meta, annexB: paramData))
        }
        guard let annexB = Self.convertAvccToAnnexB(sb) else { return }
        onPacket(EncodedPacket(kind: isKey ? 1 : 2, meta: meta, annexB: annexB))
      }
    )
  }

  func stop() {
    guard let active = session else { return }
    session = nil
    _ = VTCompressionSessionCompleteFrames(active, untilPresentationTimeStamp: .invalid)
    VTCompressionSessionInvalidate(active)
  }

  private static func isKeyFrame(_ sb: CMSampleBuffer) -> Bool {
    guard let raw = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false),
      let list = raw as? [[CFString: Any]],
      let first = list.first
    else { return true }
    let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
    return !notSync
  }

  private static func extractParameterSets(_ sb: CMSampleBuffer) -> Data? {
    guard let desc = CMSampleBufferGetFormatDescription(sb) else { return nil }
    var out = Data()
    for idx in 0..<2 {
      var ptr: UnsafePointer<UInt8>?
      var size = 0
      let st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
        desc,
        parameterSetIndex: idx,
        parameterSetPointerOut: &ptr,
        parameterSetSizeOut: &size,
        parameterSetCountOut: nil,
        nalUnitHeaderLengthOut: nil
      )
      guard st == noErr, let base = ptr, size > 0 else { return nil }
      out.append(startCode)
      out.append(base, count: size)
    }
    return out
  }

  private static func convertAvccToAnnexB(_ sb: CMSampleBuffer) -> Data? {
    guard let bb = CMSampleBufferGetDataBuffer(sb) else { return nil }
    let totalLen = CMBlockBufferGetDataLength(bb)
    guard totalLen > 4 else { return nil }
    var avcc = Data(count: totalLen)
    let copyStatus = avcc.withUnsafeMutableBytes { buf -> OSStatus in
      guard let base = buf.baseAddress else { return -1 }
      return CMBlockBufferCopyDataBytes(
        bb,
        atOffset: 0,
        dataLength: totalLen,
        destination: base
      )
    }
    guard copyStatus == kCMBlockBufferNoErr else { return nil }
    var annexB = Data(capacity: totalLen + 16)
    var offset = 0
    while offset + 4 <= totalLen {
      let b0 = Int(avcc[offset])
      let b1 = Int(avcc[offset + 1])
      let b2 = Int(avcc[offset + 2])
      let b3 = Int(avcc[offset + 3])
      let naluLen = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
      offset += 4
      guard naluLen > 0, offset + naluLen <= totalLen else { break }
      annexB.append(startCode)
      annexB.append(avcc.subdata(in: offset..<(offset + naluLen)))
      offset += naluLen
    }
    return annexB.isEmpty ? nil : annexB
  }
}
