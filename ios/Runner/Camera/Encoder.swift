import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// One encoded packet ready to cross Pigeon (`kind`: 0=SPS/PPS, 1=key, 2=delta, 4=depth).
struct EncodedPacket {
  let kind: Int64
  let meta: FrameMeta
  let annexB: Data
}

/// Where the capture sends what it makes: each encoded packet, atomic key pairs,
/// depth frames, and the failure that ends the stream.
struct FrameSink {
  let send: (EncodedPacket) -> Void
  let sendKeyPair: (EncodedPacket?, EncodedPacket) -> Void
  let sendDepth: (EncodedPacket) -> Void
  let fail: (PigeonError) -> Void
}

/// The encoder's size, rate and key frame interval, as configure set them.
struct EncoderConfig {
  let width: Int32
  let height: Int32
  let fps: Int32
  let mbps: Int32
  let keyIntervalS: Int32
}

/// Hardware H.264 High VideoToolbox encoder emitting Annex B packets.
///
/// It keeps its config, so start opens a session that stop closed, and a
/// session iOS invalidated while the app was in the background
/// (kVTInvalidSessionErr) is opened again from it on the next frame.
final class VideoEncoder {
  private var session: VTCompressionSession?
  private var config: EncoderConfig?
  private let keyLock = NSLock()
  private var keyFrameWanted = false

  /// Opens a session for [config] and keeps the config.
  func configure(_ config: EncoderConfig) throws {
    stop()
    self.config = config
    try open(config)
  }

  /// Opens a session from the kept config when none is open. Before the first
  /// configure it opens nothing: configure opens the session then.
  func reopenIfClosed() throws {
    guard session == nil, let config else { return }
    try open(config)
  }

  /// Makes the next frame a key frame. Safe from any thread.
  func requestKeyFrame() {
    keyLock.lock()
    keyFrameWanted = true
    keyLock.unlock()
  }

  /// Encodes one frame. Before the first configure no session is open and the
  /// frame is not encoded. A failure other than an invalidated session goes to
  /// [sink] as a Pigeon error.
  func encode(
    pixelBuffer: CVPixelBuffer,
    pts: CMTime,
    duration: CMTime,
    meta: FrameMeta,
    sink: FrameSink
  ) {
    guard let active = session else { return }
    var status = submit(active, pixelBuffer, pts, duration, meta, sink)
    if status == OSStatus(kVTInvalidSessionErr), let config {
      NSLog("%@", "camera: VideoToolbox invalidated the encoder session; opening it again")
      stop()
      do {
        try open(config)
      } catch {
        sink.fail(error as? PigeonError ?? Self.failure("camera.encoder.create", "\(error)"))
        return
      }
      guard let reopened = session else { return }
      status = submit(reopened, pixelBuffer, pts, duration, meta, sink)
    }
    if status != noErr {
      sink.fail(Self.failure(
        "camera.encoder.encode",
        "VideoToolbox refused frame \(meta.frameIndex) with status \(status)."))
    }
  }

  /// Closes the session and keeps the config.
  func stop() {
    guard let active = session else { return }
    session = nil
    _ = VTCompressionSessionCompleteFrames(active, untilPresentationTimeStamp: .invalid)
    VTCompressionSessionInvalidate(active)
  }

  private func submit(
    _ active: VTCompressionSession,
    _ pixelBuffer: CVPixelBuffer,
    _ pts: CMTime,
    _ duration: CMTime,
    _ meta: FrameMeta,
    _ sink: FrameSink
  ) -> OSStatus {
    keyLock.lock()
    let forceKey = keyFrameWanted
    keyFrameWanted = false
    keyLock.unlock()
    let properties: CFDictionary? =
      forceKey ? ([kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary) : nil
    var flags = VTEncodeInfoFlags()
    return VTCompressionSessionEncodeFrame(
      active,
      imageBuffer: pixelBuffer,
      presentationTimeStamp: pts,
      duration: duration,
      frameProperties: properties,
      infoFlagsOut: &flags,
      outputHandler: { status, infoFlags, sampleBuffer in
        // A frame of an invalidated session is lost, which leaves a frameIndex
        // gap, and the next encode opens the session again.
        if status == OSStatus(kVTInvalidSessionErr) { return }
        guard status == noErr else {
          sink.fail(Self.failure(
            "camera.encoder.output",
            "VideoToolbox failed frame \(meta.frameIndex) with status \(status)."))
          return
        }
        // A frame the encoder dropped leaves a frameIndex gap.
        guard !infoFlags.contains(.frameDropped), let sb = sampleBuffer else { return }
        let isKey = AnnexB.isKeyFrame(sb)
        guard let annexB = AnnexB.frame(sb) else { return }
        let framePacket = EncodedPacket(kind: isKey ? 1 : 2, meta: meta, annexB: annexB)
        if isKey {
          let spsPacket = AnnexB.parameterSets(sb).map {
            EncodedPacket(kind: 0, meta: meta, annexB: $0)
          }
          sink.sendKeyPair(spsPacket, framePacket)
        } else {
          sink.send(framePacket)
        }
      }
    )
  }

  private func open(_ config: EncoderConfig) throws {
    var created: VTCompressionSession?
    let status = VTCompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      width: config.width,
      height: config.height,
      codecType: kCMVideoCodecType_H264,
      encoderSpecification: nil,
      imageBufferAttributes: nil,
      compressedDataAllocator: nil,
      outputCallback: nil,
      refcon: nil,
      compressionSessionOut: &created
    )
    guard status == noErr, let created else {
      throw Self.failure(
        "camera.encoder.create",
        "VideoToolbox refused an H.264 session of \(config.width)x\(config.height) "
          + "at \(config.fps) fps with status \(status).")
    }
    let fps = max(1, config.fps)
    let keyIntervalS = max(1, config.keyIntervalS)
    let mbps = Int64(max(1, config.mbps))
    let properties: [(CFString, CFTypeRef)] = [
      (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel),
      (kVTCompressionPropertyKey_RealTime, true as NSNumber),
      (kVTCompressionPropertyKey_AllowFrameReordering, false as NSNumber),
      (kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, NSNumber(value: keyIntervalS)),
      (kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: Int64(fps) * Int64(keyIntervalS))),
      (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps)),
      (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: mbps * 1_000_000)),
      (
        kVTCompressionPropertyKey_DataRateLimits,
        [NSNumber(value: mbps * 125_000), NSNumber(value: 1)] as CFArray
      ),
    ]
    let refused = properties.first { VTSessionSetProperty(created, key: $0.0, value: $0.1) != noErr }
    let prepared = VTCompressionSessionPrepareToEncodeFrames(created)
    guard refused == nil, prepared == noErr else {
      VTCompressionSessionInvalidate(created)
      throw Self.failure(
        "camera.encoder.create",
        "VideoToolbox refused \(refused.map { $0.0 as String } ?? "to prepare") "
          + "for \(config.width)x\(config.height) at \(config.fps) fps.")
    }
    session = created
  }

  private static func failure(_ id: String, _ message: String) -> PigeonError {
    NSLog("%@", "camera: \(id): \(message)")
    return PigeonError(
      code: id,
      message: message,
      details: "Choose another mode or lens in AImation Record, or tap Disconnect then Reconnect."
    )
  }
}
