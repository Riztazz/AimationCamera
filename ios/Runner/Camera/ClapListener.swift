import AVFoundation
import Foundation

/// Per-tap throttle state owned exclusively by the CoreAudio tap callback thread.
private final class TapEmitState {
  var lastEmitTime: CFAbsoluteTime = 0
  var lastAwaiting = false
}

/// Foreground-only on-device double-clap audio listener backed by `AVAudioEngine`.
///
/// Audio samples are analyzed in-memory by `ClapDetector` and discarded immediately:
/// nothing is recorded to disk or transmitted off the device.
final class ClapListener: @unchecked Sendable {
  private let queue = DispatchQueue(label: "games.reika.aimation.camera.clap")
  private let streamLock = NSLock()
  private let log: (String, String) -> Void

  private var continuation: AsyncThrowingStream<ClapDetectorEvent, Error>.Continuation?
  private var streamGeneration = 0

  private var engine: AVAudioEngine?
  private var detector: ClapDetector?
  private var armed = false
  private var interruptionObserver: NSObjectProtocol?

  init(log: @escaping (String, String) -> Void = { _, msg in NSLog("%@", msg) }) {
    self.log = log
    interruptionObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification,
      object: nil,
      queue: nil
    ) { [weak self] note in
      self?.handleInterruption(note)
    }
  }

  deinit {
    if let observer = interruptionObserver {
      NotificationCenter.default.removeObserver(observer)
    }
    if let existing = engine {
      existing.inputNode.removeTap(onBus: 0)
      existing.stop()
      engine = nil
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: [.notifyOthersOnDeactivation]
      )
    }
  }

  /// Opens the event stream Dart listens to; any prior stream finishes cleanly.
  func open() -> AsyncThrowingStream<ClapDetectorEvent, Error> {
    AsyncThrowingStream(ClapDetectorEvent.self, bufferingPolicy: .bufferingNewest(32)) { cont in
      self.streamLock.lock()
      let previous = self.continuation
      self.streamGeneration += 1
      let gen = self.streamGeneration
      self.continuation = cont
      self.streamLock.unlock()
      cont.onTermination = { [weak self] _ in self?.forgetStream(gen) }
      previous?.finish()
    }
  }

  /// Requests microphone permission if needed and starts on-device double-clap detection.
  func start() async throws {
    let granted = await requestPermission()
    guard granted else {
      throw PigeonError(
        code: "camera.mic.permission",
        message: "Microphone permission was denied.",
        details: "Allow microphone access in iOS Settings to use hands-free double-clap."
      )
    }
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
      queue.async { [weak self] in
        guard let self else {
          cont.resume()
          return
        }
        do {
          try self.startEngineLocked()
          cont.resume()
        } catch {
          cont.resume(throwing: error)
        }
      }
    }
  }

  /// Stops double-clap detection and releases the audio input immediately.
  func stop() async {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async { [weak self] in
        self?.stopEngineLocked(deactivateSession: true)
        cont.resume()
      }
    }
  }

  private func requestPermission() async -> Bool {
    let session = AVAudioSession.sharedInstance()
    switch session.recordPermission {
    case .granted:
      return true
    case .denied:
      return false
    case .undetermined:
      return await withCheckedContinuation { cont in
        session.requestRecordPermission { allowed in
          cont.resume(returning: allowed)
        }
      }
    @unknown default:
      return false
    }
  }

  private func startEngineLocked() throws {
    if armed, let existing = engine, existing.isRunning {
      return
    }
    stopEngineLocked(deactivateSession: false)

    let session = AVAudioSession.sharedInstance()
    do {
      try session.setCategory(
        .playAndRecord,
        mode: .measurement,
        options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP]
      )
      try session.setActive(true)
    } catch {
      throw PigeonError(
        code: "camera.mic.session",
        message: "Could not configure iOS audio session: \(error.localizedDescription)",
        details: "Close other audio apps and retry."
      )
    }

    let audioEngine = AVAudioEngine()
    let input = audioEngine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else {
      throw PigeonError(
        code: "camera.mic.unavailable",
        message: "No microphone input is available.",
        details: "Check iOS microphone settings and retry."
      )
    }

    let clapDetector = ClapDetector(sampleRateHz: format.sampleRate)
    let tapState = TapEmitState()
    detector = clapDetector

    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      self?.processTapBuffer(buffer, detector: clapDetector, tapState: tapState)
    }

    do {
      try audioEngine.start()
    } catch {
      input.removeTap(onBus: 0)
      detector = nil
      throw PigeonError(
        code: "camera.mic.start",
        message: "Could not start microphone listener: \(error.localizedDescription)",
        details: "Ensure no call or audio app holds the microphone exclusively."
      )
    }

    engine = audioEngine
    armed = true
    log("info", "clap: iOS listener started at \(Int(format.sampleRate)) Hz")
  }

  private func stopEngineLocked(deactivateSession: Bool) {
    armed = false
    if let existing = engine {
      existing.inputNode.removeTap(onBus: 0)
      existing.stop()
      engine = nil
    }
    detector = nil
    if deactivateSession {
      try? AVAudioSession.sharedInstance().setActive(
        false,
        options: [.notifyOthersOnDeactivation]
      )
    }
  }

  private func processTapBuffer(
    _ buffer: AVAudioPCMBuffer,
    detector: ClapDetector,
    tapState: TapEmitState
  ) {
    guard let channelData = buffer.floatChannelData else { return }
    let count = Int(buffer.frameLength)
    guard count > 0 else { return }
    let mono = UnsafeBufferPointer(start: channelData[0], count: count)
    let result = detector.processMono(mono)
    let awaiting = detector.awaitingSecondClap
    let triggered = result.event == .doubleClapTriggered
    let now = CFAbsoluteTimeGetCurrent()
    let shouldEmit = triggered || awaiting != tapState.lastAwaiting || (now - tapState.lastEmitTime) >= 0.066
    guard shouldEmit else { return }
    tapState.lastEmitTime = now
    tapState.lastAwaiting = awaiting
    emit(ClapDetectorEvent(
      triggered: triggered,
      awaitingSecondClap: awaiting,
      level01: min(max(result.peak, 0.0), 1.0)
    ))
  }

  private func handleInterruption(_ note: Notification) {
    guard let info = note.userInfo,
      let rawType = info[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: rawType)
    else { return }
    let rawOpts = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
    queue.async { [weak self] in
      guard let self, self.armed else { return }
      switch type {
      case .began:
        self.engine?.pause()
        self.log("warn", "clap: iOS audio session interrupted")
      case .ended:
        let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpts)
        if opts.contains(.shouldResume) {
          do {
            try AVAudioSession.sharedInstance().setActive(true)
            // Reset detector while the engine is paused so the tap callback cannot race reset().
            self.detector?.reset()
            try self.engine?.start()
            self.log("info", "clap: iOS audio session resumed")
          } catch {
            self.log("warn", "clap: resume failed: \(error.localizedDescription)")
          }
        }
      @unknown default:
        break
      }
    }
  }

  private func emit(_ event: ClapDetectorEvent) {
    streamLock.lock()
    let cont = continuation
    streamLock.unlock()
    _ = cont?.yield(event)
  }

  private func forgetStream(_ ended: Int) {
    streamLock.lock()
    if ended == streamGeneration { continuation = nil }
    streamLock.unlock()
  }
}
