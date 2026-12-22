import Flutter
import Foundation

/// The one encoded frame stream to Dart, bounded with atomic (SPS/PPS, Key) delivery.
///
/// Pigeon drains the stream on the main thread and Dart applies no backpressure,
/// so the buffer holds at most `capacity` packets. A keyframe and its SPS/PPS
/// parameter sets are enqueued together or dropped together so an orphan SPS/PPS
/// is never emitted without its paired keyframe.
final class FrameStream: @unchecked Sendable {
  /// About two seconds of 60 fps video.
  static let capacity = 120

  /// Asks for a key frame after a drop. Set once, before the first `open`.
  var onDrop: (() -> Void)?

  private let lock = NSLock()
  private var buffer: [EncodedFrame] = []
  private var waiter: CheckedContinuation<EncodedFrame?, Error>?
  private var terminalError: PigeonError?
  private var active = false
  private var skipping = false
  private var dropped = 0
  private var generation = 0

  /// Frames dropped since the stream opened.
  var droppedFrames: Int {
    lock.lock()
    defer { lock.unlock() }
    return dropped
  }

  /// Opens the stream Dart listens to; any prior stream finishes.
  func open() -> AsyncThrowingStream<EncodedFrame, Error> {
    let gen = resetForOpen()
    return AsyncThrowingStream(unfolding: { [weak self] in
      guard let self else { return nil }
      return try await self.next(generation: gen)
    })
  }

  /// Sends one delta packet, or drops it while waiting for a key frame.
  func send(_ packet: EncodedPacket) {
    enqueue([packet], isKey: packet.kind == 1, isDepth: false)
  }

  /// Sends one depth packet without affecting H.264 skip/keyframe state on overflow.
  func sendDepth(_ packet: EncodedPacket) {
    enqueue([packet], isKey: false, isDepth: true)
  }

  /// Sends an IDR keyframe paired atomically with its SPS/PPS parameter sets.
  /// Both are delivered together or both are dropped together.
  func sendKeyPair(_ parameterSets: EncodedPacket?, _ keyFrame: EncodedPacket) {
    let batch = parameterSets.map { [$0, keyFrame] } ?? [keyFrame]
    enqueue(batch, isKey: true, isDepth: false)
  }

  /// Ends the stream with [error], which Dart receives on its frame stream.
  func fail(_ error: PigeonError) {
    lock.lock()
    guard active else {
      lock.unlock()
      return
    }
    buffer.removeAll()
    if let pending = waiter {
      waiter = nil
      active = false
      lock.unlock()
      pending.resume(throwing: error)
    } else {
      terminalError = error
      lock.unlock()
    }
  }

  private func enqueue(_ packets: [EncodedPacket], isKey: Bool, isDepth: Bool) {
    lock.lock()
    guard active else {
      lock.unlock()
      return
    }
    if skipping && !isKey {
      if !isDepth { dropped += 1 }
      lock.unlock()
      return
    }
    let hasWaiter = waiter != nil && buffer.isEmpty
    let afterCount = hasWaiter ? (packets.count - 1) : (buffer.count + packets.count)
    guard afterCount <= Self.capacity else {
      if isDepth {
        lock.unlock()
        return
      }
      skipping = true
      dropped += 1
      let dropHook = onDrop
      lock.unlock()
      dropHook?()
      return
    }
    if isKey { skipping = false }
    let frames = packets.map(Self.frame)
    if let pending = waiter, buffer.isEmpty {
      waiter = nil
      if frames.count > 1 { buffer.append(contentsOf: frames.dropFirst()) }
      lock.unlock()
      pending.resume(returning: frames[0])
      return
    }
    buffer.append(contentsOf: frames)
    lock.unlock()
  }

  private func resetForOpen() -> Int {
    lock.lock()
    generation += 1
    let gen = generation
    active = true
    skipping = false
    dropped = 0
    terminalError = nil
    buffer.removeAll()
    let previous = waiter
    waiter = nil
    lock.unlock()
    previous?.resume(returning: nil)
    return gen
  }

  private func next(generation: Int) async throws -> EncodedFrame? {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { cont in
        lock.lock()
        guard active, generation == self.generation, !Task.isCancelled else {
          lock.unlock()
          cont.resume(returning: nil)
          return
        }
        if !buffer.isEmpty {
          let item = buffer.removeFirst()
          lock.unlock()
          cont.resume(returning: item)
          return
        }
        if let err = terminalError {
          terminalError = nil
          active = false
          lock.unlock()
          cont.resume(throwing: err)
          return
        }
        waiter = cont
        lock.unlock()
      }
    } onCancel: {
      self.cancel(generation: generation)
    }
  }

  private func cancel(generation: Int) {
    lock.lock()
    guard generation == self.generation else {
      lock.unlock()
      return
    }
    active = false
    buffer.removeAll()
    let pending = waiter
    waiter = nil
    lock.unlock()
    pending?.resume(returning: nil)
  }

  private static func frame(_ packet: EncodedPacket) -> EncodedFrame {
    let m = packet.meta
    return EncodedFrame(
      stream: 0, kind: packet.kind, flags: m.flags, frameIndex: m.frameIndex,
      captureTimeNs: m.captureTimeNs, exposureNs: m.exposureNs, iso: m.iso,
      lensPosition: m.lensPosition, fx: m.fx, fy: m.fy, cx: m.cx, cy: m.cy,
      zoom: m.zoom, width: m.width, height: m.height,
      gravityX: m.gravity.0, gravityY: m.gravity.1, gravityZ: m.gravity.2,
      rotationRateX: m.rotationRate.0, rotationRateY: m.rotationRate.1,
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
