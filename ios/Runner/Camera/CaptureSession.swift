import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Owns the AVCaptureSession: the lens and its mode, the live controls, and each
/// camera frame from the device to the encoder. Every method and delegate
/// callback runs on the one serial queue the session was made with.
final class CameraCaptureSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureDepthDataOutputDelegate {
  private let session = AVCaptureSession()
  private let videoOutput = AVCaptureVideoDataOutput()
  private let depthOutput = AVCaptureDepthDataOutput()
  private let sampleQueue: DispatchQueue
  private let aimTexture: AimTexture
  private let sensors: MotionSensors
  private let encoder: VideoEncoder
  private let log: (String, String) -> Void

  private var device: AVCaptureDevice?
  private var stream = ActiveStream(lens: "", width: 0, height: 0, fps: 0, mbps: 0, keyIntervalS: 1)
  private var controls = ControlState()
  private var autoLock = RecordingAutoLock()
  private var sink: FrameSink?
  private var frameIndex: Int64 = 0
  private var lastRgbFrameIndex: Int64 = 0
  private var lastRgbIntrinsics: RgbIntrinsics?
  private var isRecording = false
  private var idleDepthDuration: CMTime?
  private var recordDepthDuration: CMTime?
  private var pendingSettings: SettingsWaiter?
  private var interrupted = false
  private var streamingPaused = false
  private var observers: [NSObjectProtocol] = []

  /// Camera frames AVFoundation dropped since start.
  private(set) var cameraDrops = 0

  init(
    sampleQueue: DispatchQueue, aimTexture: AimTexture, sensors: MotionSensors,
    encoder: VideoEncoder, log: @escaping (String, String) -> Void = { _, msg in NSLog("%@", msg) }
  ) {
    self.sampleQueue = sampleQueue; self.aimTexture = aimTexture
    self.sensors = sensors; self.encoder = encoder; self.log = log
    super.init()
    session.automaticallyConfiguresApplicationAudioSession = false
    videoOutput.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    videoOutput.alwaysDiscardsLateVideoFrames = true
    videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
    depthOutput.isFilteringEnabled = false
    depthOutput.alwaysDiscardsLateDepthData = true
    depthOutput.setDelegate(self, callbackQueue: sampleQueue)
    observers = SessionLifecycle.observe(
      session: session, queue: sampleQueue,
      onInterrupted: { [weak self] reason in
        self?.interrupted = true
        self?.log("warn", "camera: capture session interrupted (\(reason))")
      },
      onResume: { [weak self] trigger in
        if trigger == "interruptionEnded" { self?.log("info", "camera: capture session interruption ended") }
        self?.resumeAfterInterruption(trigger: trigger)
      }
    )
  }

  deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

  /// Opens the lens and mode [config] names, then the encoder at the active mode.
  func configure(config: CameraConfig, completion: @escaping ([String: Any]) -> Void) throws {
    finishPendingSettings()
    let picked: AVCaptureDevice
    switch DepthFormat.resolveDevice(for: config) {
    case .device(let dev): picked = dev
    case .refused(let refusal): completion(settings([refusal])); return
    }
    let format: AVCaptureDevice.Format
    let depthFormat: AVCaptureDevice.Format?
    switch CaptureFormat.findFormat(picked, config) {
    case .matched(let matched, let matchedDepth):
      format = matched; depthFormat = matchedDepth
    case .refused(let refusal):
      completion(settings([refusal])); return
    }
    let input: AVCaptureDeviceInput
    do {
      input = try AVCaptureDeviceInput(device: picked)
    } catch {
      completion(settings([ControlApply.refusal("lens", config.lens, error.localizedDescription)]))
      return
    }

    let videoFps = Int32(clamping: config.fps)
    let ratePlan = depthFormat.map {
      DepthFormat.planRates(depthFormat: $0, requestedDepthFps: config.depthFps, videoFps: videoFps)
    }
    let initialDepthDur = isRecording ? ratePlan?.recordDuration : ratePlan?.idleDuration
    let result = CaptureFormat.attachInput(
      input, device: picked, format: format, fps: videoFps,
      depthFormat: depthFormat, depthDuration: initialDepthDur,
      session: session, videoOutput: videoOutput, depthOutput: depthOutput, lensId: config.lens
    )
    guard result.attached else { completion(settings(result.refused)); return }
    device = picked
    let depthActive = picked.activeDepthDataFormat != nil
    idleDepthDuration = depthActive ? ratePlan?.idleDuration : nil
    recordDepthDuration = depthActive ? ratePlan?.recordDuration : nil
    lastRgbIntrinsics = nil
    let mode = CaptureFormat.activeMode(of: picked)
    stream = ActiveStream(
      lens: config.lens, width: mode.width, height: mode.height, fps: mode.fps,
      mbps: Int32(clamping: config.mbps), keyIntervalS: Int32(clamping: config.keyIntervalS),
      depthEnabled: depthActive, depthFps: depthActive ? (ratePlan?.recordFps ?? 0) : 0
    )
    let refused = result.refused + lockAndApply(controls.asControls, syncOnRefusal: true)
    try encoder.configure(EncoderConfig(
      width: stream.width, height: stream.height, fps: stream.fps,
      mbps: stream.mbps, keyIntervalS: stream.keyIntervalS
    ))
    if sink != nil, !streamingPaused {
      if !session.isRunning, !session.isInterrupted {
        session.startRunning()
        _ = lockAndApply(controls.asControls, syncOnRefusal: true)
      }
      if session.isInterrupted || !session.isRunning {
        interrupted = true
        log("warn", "camera: configure left capture inactive (running=\(session.isRunning), interrupted=\(session.isInterrupted))")
      }
    }
    deliverSettings(refused: refused, asked: nil, completion: completion)
  }

  /// Applies live controls and answers once the device reflects the change.
  func applyControls(controls asked: CameraControls, completion: @escaping ([String: Any]) -> Void) {
    finishPendingSettings()
    let refused = lockAndApply(asked)
    deliverSettings(refused: refused, asked: asked, completion: completion)
  }

  /// Starts capture and encoding to [sink].
  func start(sink: FrameSink) throws {
    try encoder.reopenIfClosed()
    self.sink = sink
    interrupted = false
    streamingPaused = false
    frameIndex = 0
    lastRgbFrameIndex = 0
    lastRgbIntrinsics = nil
    isRecording = false
    cameraDrops = 0
    sensors.start()
    if !session.isRunning { session.startRunning() }
    if session.isInterrupted || !session.isRunning {
      interrupted = true
      log("warn", "camera: capture session inactive after start (running=\(session.isRunning), interrupted=\(session.isInterrupted))")
    }
    reapplyDeviceState()
  }

  /// Stops the camera, encoder and sensors while keeping encoder config.
  func stop() {
    finishPendingSettings()
    interrupted = false
    streamingPaused = false
    isRecording = false
    lastRgbIntrinsics = nil
    autoLock.reset()
    if session.isRunning { session.stopRunning() }
    encoder.stop()
    sensors.stop()
    sink = nil
  }

  /// Atomically locks any currently-auto focus/WB axes, boosts depth to recording rate,
  /// and requests an IDR keyframe.
  func startRecording(autoLock shouldLock: Bool) {
    isRecording = true
    autoLock.reset()
    if shouldLock, let dev = device {
      autoLock.engage(device: dev, controls: &controls, log: log)
    }
    if let dev = device, let dur = recordDepthDuration {
      DepthFormat.applyDuration(dev, duration: dur, log: log)
    }
    encoder.requestKeyFrame()
  }

  /// Restores focus/WB axes locked by `startRecording(autoLock: true)` and returns depth to idle rate.
  func stopRecording() {
    isRecording = false
    guard let dev = device else { autoLock.reset(); return }
    autoLock.release(device: dev, controls: &controls, log: log)
    if let dur = idleDepthDuration {
      DepthFormat.applyDuration(dev, duration: dur, log: log)
    }
  }

  /// Pauses or resumes capture and encoding for exclusive offline upload mode.
  func setStreamingPaused(_ paused: Bool) throws {
    guard paused != streamingPaused else { return }
    if paused {
      streamingPaused = true
      finishPendingSettings()
      if session.isRunning { session.stopRunning() }
      encoder.stop()
      return
    }
    if sink != nil {
      try encoder.reopenIfClosed()
      streamingPaused = false
      if !session.isRunning { session.startRunning() }
      if session.isInterrupted || !session.isRunning {
        interrupted = true
        log("warn", "camera: capture session inactive after unpause (running=\(session.isRunning), interrupted=\(session.isInterrupted))")
      }
      reapplyDeviceState()
      encoder.requestKeyFrame()
    } else {
      streamingPaused = false
    }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    aimTexture.update(pixelBuffer)
    if let waiter = pendingSettings, waiter.onFrame(device: device, state: controls) {
      pendingSettings = nil
      waiter.finish()
    }
    guard !streamingPaused, let sink else { return }
    let meta = FrameMeta.read(
      sampleBuffer: sampleBuffer, pixelBuffer: pixelBuffer, device: device,
      sensors: sensors, synchronizationClock: session.synchronizationClock, frameIndex: frameIndex
    )
    lastRgbFrameIndex = meta.frameIndex
    if (meta.flags & 0x10) != 0 {
      lastRgbIntrinsics = RgbIntrinsics(
        width: meta.width, height: meta.height, fx: meta.fx, fy: meta.fy, cx: meta.cx, cy: meta.cy
      )
    }
    frameIndex += 1
    encoder.encode(
      pixelBuffer: pixelBuffer, pts: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
      duration: CMTime(value: 1, timescale: max(1, stream.fps)), meta: meta, sink: sink
    )
  }

  func captureOutput(
    _ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    guard !streamingPaused, sink != nil else { return }
    frameIndex += 1; cameraDrops += 1
  }

  func depthDataOutput(
    _ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData,
    timestamp: CMTime, connection: AVCaptureConnection
  ) {
    guard !streamingPaused, let sink else { return }
    guard let encoded = DepthEncoder.encode(depthData) else { return }
    let meta = FrameMeta.readDepth(
      depthData: depthData, timestamp: timestamp, depthWidth: encoded.width, depthHeight: encoded.height,
      device: device, sensors: sensors, synchronizationClock: session.synchronizationClock,
      nearestRgbFrameIndex: lastRgbFrameIndex, lastRgbIntrinsics: lastRgbIntrinsics, isRecording: isRecording
    )
    sink.sendDepth(EncodedPacket(kind: 4, meta: meta, annexB: encoded.payload))
  }

  func depthDataOutput(
    _ output: AVCaptureDepthDataOutput, didDrop depthData: AVDepthData,
    timestamp: CMTime, connection: AVCaptureConnection, reason: AVCaptureOutput.DataDroppedReason
  ) {}

  private func finishPendingSettings() {
    guard let waiter = pendingSettings else { return }
    pendingSettings = nil; waiter.finish()
  }

  private func settings(_ refused: [[String: Any]]) -> [String: Any] {
    SettingsReport.build(stream: stream, device: device, state: controls, refused: refused)
  }

  private func lockAndApply(_ asked: CameraControls, syncOnRefusal: Bool = false) -> [[String: Any]] {
    guard let dev = device else {
      return [ControlApply.refusal("camera", "set", "AImation sets the controls only after it configured the camera.")]
    }
    do { try dev.lockForConfiguration() } catch {
      if syncOnRefusal { controls.syncAll(from: dev) }
      return [ControlApply.refusal("camera", "set", error.localizedDescription)]
    }
    defer { dev.unlockForConfiguration() }
    return ControlApply.apply(asked, to: dev, state: &controls, syncOnRefusal: syncOnRefusal)
  }

  private func deliverSettings(
    refused: [[String: Any]], asked: CameraControls?, completion: @escaping ([String: Any]) -> Void
  ) {
    guard session.isRunning, device != nil else { completion(settings(refused)); return }
    let needsExpOrFocus = asked == nil || asked?.shutterMode != nil || asked?.isoMode != nil || asked?.focusMode != nil
    let waiter = SettingsWaiter(refused: refused, asked: asked, minFrames: needsExpOrFocus ? 2 : 1, maxFrames: 10) {
      [weak self] keptRefused in
      completion(self?.settings(keptRefused) ?? SettingsReport.build(
        stream: ActiveStream(lens: "", width: 0, height: 0, fps: 0, mbps: 0, keyIntervalS: 1),
        device: nil, state: ControlState(), refused: keptRefused))
    }
    let timer = DispatchWorkItem { [weak self, weak waiter] in
      guard let self, let waiter, self.pendingSettings === waiter else { return }
      self.pendingSettings = nil
      waiter.finish()
    }
    waiter.timeout = timer
    pendingSettings = waiter
    sampleQueue.asyncAfter(deadline: .now() + 0.3, execute: timer)
  }

  private func resumeAfterInterruption(trigger: String) {
    guard !streamingPaused, sink != nil, !session.isInterrupted else { return }
    guard !session.isRunning || interrupted else { return }
    if !session.isRunning { session.startRunning() }
    if session.isInterrupted || !session.isRunning {
      interrupted = true
      log("warn", "camera: capture session resume deferred (\(trigger), running=\(session.isRunning), interrupted=\(session.isInterrupted))")
      return
    }
    interrupted = false
    try? encoder.reopenIfClosed()
    reapplyDeviceState()
    encoder.requestKeyFrame()
    log("info", "camera: capture session resumed (\(trigger), running=\(session.isRunning))")
  }

  private func reapplyDeviceState() {
    guard let dev = device else { return }
    _ = lockAndApply(controls.asControls, syncOnRefusal: true)
    if let dur = isRecording ? recordDepthDuration : idleDepthDuration {
      DepthFormat.applyDuration(dev, duration: dur, log: log)
    }
  }
}
