import CoreMedia
import Foundation

/// Turns VideoToolbox's AVCC H.264 output into Annex B with 4-byte start codes.
enum AnnexB {
  private static let startCode = Data([0x00, 0x00, 0x00, 0x01])

  /// Whether [sb] holds a sync sample. A sample without attachments is one.
  static func isKeyFrame(_ sb: CMSampleBuffer) -> Bool {
    guard let raw = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false),
      let list = raw as? [[CFString: Any]],
      let first = list.first
    else { return true }
    let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
    return !notSync
  }

  /// The SPS and the PPS of [sb]'s format description, each after a start code.
  static func parameterSets(_ sb: CMSampleBuffer) -> Data? {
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

  /// The NAL units of [sb], each after a start code in place of its 4-byte length.
  static func frame(_ sb: CMSampleBuffer) -> Data? {
    guard let bb = CMSampleBufferGetDataBuffer(sb) else { return nil }
    let totalLen = CMBlockBufferGetDataLength(bb)
    guard totalLen > 4 else { return nil }
    var avcc = Data(count: totalLen)
    let copyStatus = avcc.withUnsafeMutableBytes { buf -> OSStatus in
      guard let base = buf.baseAddress else { return -1 }
      return CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: totalLen, destination: base)
    }
    guard copyStatus == kCMBlockBufferNoErr else { return nil }
    var annexB = Data(capacity: totalLen + 16)
    var offset = 0
    while offset + 4 <= totalLen {
      let naluLen =
        (Int(avcc[offset]) << 24) | (Int(avcc[offset + 1]) << 16)
        | (Int(avcc[offset + 2]) << 8) | Int(avcc[offset + 3])
      offset += 4
      guard naluLen > 0, offset + naluLen <= totalLen else { break }
      annexB.append(startCode)
      annexB.append(avcc.subdata(in: offset..<(offset + naluLen)))
      offset += naluLen
    }
    return annexB.isEmpty ? nil : annexB
  }
}
