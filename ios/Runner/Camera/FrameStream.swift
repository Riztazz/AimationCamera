import Flutter
import Foundation

/// The one encoded frame stream to Dart, bounded.
///
/// Pigeon drains the stream on the main thread and Dart applies no
/// backpressure, so the buffer holds at most `capacity` packets. When a
/// packet does not fit, the stream drops every frame up to the next parameter
/// sets, since a delta frame decodes only after its key frame, asks the encoder
/// for a key frame at once through `onDrop`, and counts each dropped frame. A
/// dropped frame leaves a frameIndex gap on the PC.
final class FrameStream {
  /// About two seconds of 60 fps video.
  static let capacity = 120

  /// Asks for a key frame after a drop. Set once, before the first `open`.
  var onDrop: (() -> Void)?

  private let lock = NSLock()
  private var continuation: AsyncThrowingStream<EncodedFrame, Error>.Continuation?
  private var skipping = false
  private var dropped = 0
  private var generation = 0

  /// Frames dropped since the stream opened.
  var droppedFrames: Int {
    lock.lock()
    defer { lock.unlock() }
    return dropped
  }

  /// Opens the stream Dart listens to; a stream open before it finishes.
  func open() -> AsyncThrowingStream<EncodedFrame, Error> {
    AsyncThrowingStream(EncodedFrame.self, bufferingPolicy: .bufferingOldest(Self.capacity)) {
      cont in
      self.lock.lock()
      let previous = self.continuation
      self.generation += 1
      let generation = self.generation
      self.continuation = cont
      self.skipping = false
      self.dropped = 0
      self.lock.unlock()
      cont.onTermination = { [weak self] _ in self?.forget(generation) }
      // Finishing runs the previous stream's onTermination, which takes the lock.
      previous?.finish()
    }
  }

  /// Sends one packet, or drops it while the stream waits for a key frame.
  func send(_ packet: EncodedPacket) {
    lock.lock()
    defer { lock.unlock() }
    guard let cont = continuation else { return }
    if skipping && packet.kind != 0 {
      dropped += 1
      return
    }
    switch cont.yield(Self.frame(packet)) {
    case .enqueued:
      if packet.kind == 0 { skipping = false }
    case .dropped:
      skipping = true
      if packet.kind != 0 { dropped += 1 }
      onDrop?()
    case .terminated:
      continuation = nil
    @unknown default:
      break
    }
  }

  /// Ends the stream with [error], which Dart receives on its frame stream.
  func fail(_ error: PigeonError) {
    lock.lock()
    let active = continuation
    continuation = nil
    lock.unlock()
    active?.finish(throwing: error)
  }

  private func forget(_ ended: Int) {
    lock.lock()
    if ended == generation { continuation = nil }
    lock.unlock()
  }

  private static func frame(_ packet: EncodedPacket) -> EncodedFrame {
    let m = packet.meta
    return EncodedFrame(
      stream: 0,
      kind: packet.kind,
      flags: m.flags,
      frameIndex: m.frameIndex,
      captureTimeNs: m.captureTimeNs,
      exposureNs: m.exposureNs,
      iso: m.iso,
      lensPosition: m.lensPosition,
      fx: m.fx,
      fy: m.fy,
      cx: m.cx,
      cy: m.cy,
      zoom: m.zoom,
      width: m.width,
      height: m.height,
      gravityX: m.gravity.0,
      gravityY: m.gravity.1,
      gravityZ: m.gravity.2,
      rotationRateX: m.rotationRate.0,
      rotationRateY: m.rotationRate.1,
      rotationRateZ: m.rotationRate.2,
      bytes: FlutterStandardTypedData(bytes: packet.annexB)
    )
  }
}

/// Bounded native camera lifecycle log stream forwarded to Dart's PhoneLog.
final class LogStream: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: AsyncThrowingStream<String, Error>.Continuation?
  private var generation = 0

  /// Opens the stream Dart listens to; any prior stream finishes.
  func open() -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream(String.self, bufferingPolicy: .bufferingNewest(64)) { cont in
      self.lock.lock()
      let previous = self.continuation
      self.generation += 1
      let generation = self.generation
      self.continuation = cont
      self.lock.unlock()
      cont.onTermination = { [weak self] _ in self?.forget(generation) }
      previous?.finish()
    }
  }

  /// Emits one `level:line` entry to Dart and mirrors it to NSLog.
  func emit(_ level: String, _ message: String) {
    NSLog("%@", message)
    lock.lock()
    let cont = continuation
    lock.unlock()
    _ = cont?.yield("\(level):\(message)")
  }

  private func forget(_ ended: Int) {
    lock.lock()
    if ended == generation { continuation = nil }
    lock.unlock()
  }
}
