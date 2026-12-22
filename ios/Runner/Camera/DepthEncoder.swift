import AVFoundation
import CoreVideo
import Foundation
import simd

/// Encodes unfiltered `AVDepthData` maps into Protocol v3 `AIMD` payloads
/// (16-byte little-endian header + RFC 1950 zlib level 1 compressed `uint16_le` mm).
enum DepthEncoder {
  private static let magic: [UInt8] = [0x41, 0x49, 0x4D, 0x44]
  private static let formatU16Mm: UInt8 = 1
  private static let compressionZlib: UInt8 = 1
  private static let flagsAlignedUnfiltered: UInt8 = 0x02
  private static let sourceKindLidar: UInt8 = 1
  private static let headerBytes = 16
  private static let maxUncompressedBytes = 8 * 1024 * 1024

  /// Converts [depthData] (DepthFloat16 or DepthFloat32 meters) to canonical
  /// `uint16_le` mm, compresses with RFC 1950 zlib level 1 via `<zlib.h>`,
  /// and prepends the 16-byte `AIMD` subheader.
  static func encode(_ depthData: AVDepthData) -> (width: Int64, height: Int64, payload: Data)? {
    let resolved: AVDepthData
    let pixelType = depthData.depthDataType
    if pixelType == kCVPixelFormatType_DepthFloat16 || pixelType == kCVPixelFormatType_DepthFloat32 {
      resolved = depthData
    } else {
      resolved = depthData.converting(toDepthDataType: kCVPixelFormatType_DepthFloat16)
    }
    let map = resolved.depthDataMap
    let mapType = CVPixelBufferGetPixelFormatType(map)
    let isFloat16 = mapType == kCVPixelFormatType_DepthFloat16
    let isFloat32 = mapType == kCVPixelFormatType_DepthFloat32
    guard isFloat16 || isFloat32 else { return nil }

    let width = CVPixelBufferGetWidth(map)
    let height = CVPixelBufferGetHeight(map)
    guard width > 0, height > 0, width <= 0xFFFF, height <= 0xFFFF else { return nil }
    let uncompressedBytes = width * height * 2
    guard uncompressedBytes <= maxUncompressedBytes else { return nil }

    guard CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(map)

    var rawMm = [UInt8](repeating: 0, count: uncompressedBytes)
    rawMm.withUnsafeMutableBufferPointer { outBuf in
      guard let dst = outBuf.baseAddress else { return }
      var outIdx = 0
      for y in 0..<height {
        let rowBase = base.advanced(by: y * bytesPerRow)
        if isFloat16 {
          #if arch(arm64)
            let row = rowBase.assumingMemoryBound(to: Float16.self)
            for x in 0..<width {
              let mm = metersToMm(Float(row[x]))
              dst[outIdx] = UInt8(mm & 0xFF)
              dst[outIdx + 1] = UInt8(mm >> 8)
              outIdx += 2
            }
          #else
            let row = rowBase.assumingMemoryBound(to: UInt16.self)
            for x in 0..<width {
              let mm = metersToMm(halfToFloat(row[x]))
              dst[outIdx] = UInt8(mm & 0xFF)
              dst[outIdx + 1] = UInt8(mm >> 8)
              outIdx += 2
            }
          #endif
        } else {
          let row = rowBase.assumingMemoryBound(to: Float.self)
          for x in 0..<width {
            let mm = metersToMm(row[x])
            dst[outIdx] = UInt8(mm & 0xFF)
            dst[outIdx + 1] = UInt8(mm >> 8)
            outIdx += 2
          }
        }
      }
    }

    let srcLen = uLong(rawMm.count)
    let bound = Int(compressBound(srcLen))
    guard bound > 0 else { return nil }
    var compressed = [UInt8](repeating: 0, count: bound)
    var destLen = uLongf(bound)
    let status: Int32 = rawMm.withUnsafeBufferPointer { srcBuf in
      compressed.withUnsafeMutableBufferPointer { dstBuf in
        guard let src = srcBuf.baseAddress, let dst = dstBuf.baseAddress else { return -1 }
        return compress2(dst, &destLen, src, srcLen, Z_BEST_SPEED)
      }
    }
    guard status == Z_OK else { return nil }
    let compLen = Int(destLen)

    var payload = Data(capacity: headerBytes + compLen)
    let w16 = UInt16(width)
    let h16 = UInt16(height)
    let u32 = UInt32(uncompressedBytes)
    let header: [UInt8] = [
      magic[0], magic[1], magic[2], magic[3],
      formatU16Mm, compressionZlib, flagsAlignedUnfiltered, sourceKindLidar,
      UInt8(w16 & 0xFF), UInt8(w16 >> 8),
      UInt8(h16 & 0xFF), UInt8(h16 >> 8),
      UInt8(u32 & 0xFF), UInt8((u32 >> 8) & 0xFF),
      UInt8((u32 >> 16) & 0xFF), UInt8((u32 >> 24) & 0xFF),
    ]
    payload.append(contentsOf: header)
    compressed.withUnsafeBufferPointer { buf in
      if let ptr = buf.baseAddress { payload.append(ptr, count: compLen) }
    }
    return (width: Int64(width), height: Int64(height), payload: payload)
  }

  /// Scales camera intrinsics onto the depth grid `(depthWidth, depthHeight)`,
  /// preferring the active RGB intrinsics (which already track crop and zoom)
  /// and falling back to `depthData.cameraCalibrationData`.
  static func scaledIntrinsics(
    depthData: AVDepthData,
    depthWidth: Int64,
    depthHeight: Int64,
    lastRgb: RgbIntrinsics?
  ) -> (fx: Double, fy: Double, cx: Double, cy: Double)? {
    let dw = Double(depthWidth)
    let dh = Double(depthHeight)
    guard dw > 0, dh > 0 else { return nil }
    if let rgb = lastRgb, rgb.width > 0, rgb.height > 0 {
      let sx = dw / Double(rgb.width)
      let sy = dh / Double(rgb.height)
      return (rgb.fx * sx, rgb.fy * sy, rgb.cx * sx, rgb.cy * sy)
    }
    guard let calib = depthData.cameraCalibrationData else { return nil }
    let rw = Double(calib.intrinsicMatrixReferenceDimensions.width)
    let rh = Double(calib.intrinsicMatrixReferenceDimensions.height)
    guard rw > 0, rh > 0 else { return nil }
    let m = calib.intrinsicMatrix
    if abs((rw / rh) - (dw / dh)) < 0.01 {
      let sx = dw / rw
      let sy = dh / rh
      return (Double(m.columns.0.x) * sx, Double(m.columns.1.y) * sy, Double(m.columns.2.x) * sx, Double(m.columns.2.y) * sy)
    }
    let scale = max(dw / rw, dh / rh)
    let offX = (rw * scale - dw) * 0.5
    let offY = (rh * scale - dh) * 0.5
    return (
      Double(m.columns.0.x) * scale,
      Double(m.columns.1.y) * scale,
      Double(m.columns.2.x) * scale - offX,
      Double(m.columns.2.y) * scale - offY
    )
  }

  @inline(__always)
  private static func metersToMm(_ meters: Float) -> UInt16 {
    guard meters.isFinite, meters > 0.0, meters <= 65.535 else { return 0 }
    let mm = (meters * 1000.0).rounded()
    guard mm.isFinite, mm >= 1.0, mm <= 65535.0 else { return 0 }
    return UInt16(mm)
  }

  #if !arch(arm64)
    private static func halfToFloat(_ h: UInt16) -> Float {
      let sign = UInt32(h & 0x8000) << 16
      let exp = UInt32((h >> 10) & 0x1F)
      let mant = UInt32(h & 0x03FF)
      if exp == 0 {
        if mant == 0 { return Float(bitPattern: sign) }
        var m = mant
        var e: Int32 = -14
        while (m & 0x0400) == 0 { m <<= 1; e -= 1 }
        return Float(bitPattern: sign | (UInt32(e + 127) << 23) | ((m & 0x03FF) << 13))
      }
      if exp == 31 { return Float(bitPattern: sign | 0x7F800000 | (mant << 13)) }
      return Float(bitPattern: sign | ((exp + 112) << 23) | (mant << 13))
    }
  #endif
}
