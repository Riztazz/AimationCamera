import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import UIKit

/// Owns the AVCaptureSession: the lens and its mode, the live controls, and each
/// camera frame from the device to the encoder. Every method and delegate
/// callback runs on the one serial queue the session was made with.
final class CameraCaptureSession: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let videoOutput = AVCaptureVideoDataOutput()
  private let sampleQueue: DispatchQueue
  private let aimTexture: AimTexture
  private let sensors: MotionSensors
  private let encoder: VideoEncoder
  private let log: (String, String) -> Void

  private var device: AVCaptureDevice?
  private var stream = ActiveStream(lens: "", width: 0, height: 0, fps: 0, mbps: 0, keyIntervalS: 1)
  private var controls = ControlState()
  private var sink: FrameSink?
  private var frameIndex: Int64 = 0
  private var pendingSettings: SettingsWaiter?
  private var interrupted = false
  private var observers: [NSObjectProtocol] = []

  /// Camera frames AVFoundation dropped since start.
  private(set) var cameraDrops = 0

  init(
    sampleQueue: DispatchQueue,
    aimTexture: AimTexture,
    sensors: MotionSensors,
    encoder: VideoEncoder,
    log: @escaping (String, String) -> Void = { _, msg in NSLog("%@", msg) }
  ) {
    self.sampleQueue = sampleQueue
    self.aimTexture = aimTexture
    self.sensors = sensors
    self.encoder = encoder
    self.log = log
    super.init()
    videoOutput.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    // A late frame is discarded, never queued: the queue's memory and the
    // preview's latency stay bounded, and each discarded frame reaches
    // captureOutput(_:didDrop:from:), which leaves its frameIndex gap.
    videoOutput.alwaysDiscardsLateVideoFrames = true
    videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
    registerLifecycleObservers()
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
  }

  /// Opens the lens and the mode [config] names, then the encoder at the size
  /// and rate the device delivers, which a refused mode leaves as they were.
  /// The live controls are applied again, since a new format resets them.
  /// Answers through [completion] once the device reflects the new settings.
  func configure(config: CameraConfig, completion: @escaping ([String: Any]) -> Void) throws {
    finishPendingSettings()
    guard let picked = CaptureFormat.backLens(id: config.lens) else {
      completion(
        settings([
          ControlApply.refusal("lens", config.lens, "This phone has no physical back lens '\(config.lens)'.")
        ]))
      return
    }
    let format: AVCaptureDevice.Format
    switch findFormat(picked, config) {
    case .matched(let matched):
      format = matched
    case .refused(let refusal):
      completion(settings([refusal]))
      return
    }
    let input: AVCaptureDeviceInput
    do {
      input = try AVCaptureDeviceInput(device: picked)
    } catch {
      completion(settings([ControlApply.refusal("lens", config.lens, error.localizedDescription)]))
      return
    }

    session.beginConfiguration()
    // The device's own active format decides the mode, never a session preset.
    if session.canSetSessionPreset(.inputPriority) { session.sessionPreset = .inputPriority }
    let previousInputs = session.inputs
    previousInputs.forEach { session.removeInput($0) }
    guard session.canAddInput(input) else {
      previousInputs.filter { session.canAddInput($0) }.forEach { session.addInput($0) }
      session.commitConfiguration()
      completion(
        settings([
          ControlApply.refusal("lens", config.lens, "The camera session takes no input from this lens.")
        ]))
      return
    }
    session.addInput(input)
    if !session.outputs.contains(videoOutput), session.canAddOutput(videoOutput) {
      session.addOutput(videoOutput)
    }
    var refused = applyMode(picked, format: format, fps: Int32(clamping: config.fps))
    if let connection = videoOutput.connection(with: .video) {
      connection.preferredVideoStabilizationMode = .off
      if connection.isCameraIntrinsicMatrixDeliverySupported {
        connection.isCameraIntrinsicMatrixDeliveryEnabled = true
      }
    }
    session.commitConfiguration()

    device = picked
    let mode = CaptureFormat.activeMode(of: picked)
    stream = ActiveStream(
      lens: config.lens,
      width: mode.width,
      height: mode.height,
      fps: mode.fps,
      mbps: Int32(clamping: config.mbps),
      keyIntervalS: Int32(clamping: config.keyIntervalS)
    )
    refused += lockAndApply(controls.asControls, syncOnRefusal: true)
    try encoder.configure(
      EncoderConfig(
        width: stream.width,
        height: stream.height,
        fps: stream.fps,
        mbps: stream.mbps,
        keyIntervalS: stream.keyIntervalS
      ))
    deliverSettings(refused: refused, asked: nil, completion: completion)
  }

  /// Applies live controls and answers through [completion] once the device
  /// reflects the change.
  func applyControls(controls asked: CameraControls, completion: @escaping ([String: Any]) -> Void) {
    finishPendingSettings()
    let refused = lockAndApply(asked)
    deliverSettings(refused: refused, asked: asked, completion: completion)
  }

  /// Starts the frames to [sink]. An encoder that stop closed opens again from
  /// its config; before the first configure the frames reach only the aim view.
  /// The kept controls are applied again once the session runs: a session that
  /// sets its preset or the device's format at start resets the shutter cap
  /// (activeMaxExposureDuration) to the format's default.
  func start(sink: FrameSink) throws {
    try encoder.reopenIfClosed()
    self.sink = sink
    interrupted = false
    frameIndex = 0
    cameraDrops = 0
    sensors.start()
    if !session.isRunning { session.startRunning() }
    if device != nil { _ = lockAndApply(controls.asControls, syncOnRefusal: true) }
  }

  /// Stops the camera, the encoder and the sensors. The encoder keeps its config.
  func stop() {
    finishPendingSettings()
    interrupted = false
    if session.isRunning { session.stopRunning() }
    encoder.stop()
    sensors.stop()
    sink = nil
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    aimTexture.update(pixelBuffer)
    if let waiter = pendingSettings, waiter.onFrame(device: device, state: controls) {
      pendingSettings = nil
      waiter.finish()
    }
    guard let sink else { return }
    let meta = FrameMeta.read(
      sampleBuffer: sampleBuffer,
      pixelBuffer: pixelBuffer,
      device: device,
      sensors: sensors,
      frameIndex: frameIndex
    )
    frameIndex += 1
    encoder.encode(
      pixelBuffer: pixelBuffer,
      pts: CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
      duration: CMTime(value: 1, timescale: max(1, stream.fps)),
      meta: meta,
      sink: sink
    )
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didDrop sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard sink != nil else { return }
    frameIndex += 1
    cameraDrops += 1
  }

  private enum FormatLookup {
    case matched(AVCaptureDevice.Format)
    case refused([String: Any])
  }

  /// Finds the 8-bit 4:2:0 format of [dev] for [config]'s size and rate, or refuses it.
  private func findFormat(_ dev: AVCaptureDevice, _ config: CameraConfig) -> FormatLookup {
    let width = Int32(clamping: config.width)
    let height = Int32(clamping: config.height)
    let fps = Int32(clamping: config.fps)
    let sized = CaptureFormat.formats(of: dev, width: width, height: height)
    guard !sized.isEmpty else {
      return .refused(
        ControlApply.refusal("w", Int(config.width), "This lens has no 8-bit 4:2:0 mode of \(width)x\(height)."))
    }
    guard fps > 0, let format = sized.first(where: { CaptureFormat.supports($0, fps: fps) }) else {
      return .refused(
        ControlApply.refusal("fps", Int(config.fps), "This lens gives no \(fps) fps at \(width)x\(height)."))
    }
    return .matched(format)
  }

  /// Sets [format] and [fps] on [dev], or returns the lock refusal.
  private func applyMode(
    _ dev: AVCaptureDevice,
    format: AVCaptureDevice.Format,
    fps: Int32
  ) -> [[String: Any]] {
    do {
      try dev.lockForConfiguration()
    } catch {
      return [ControlApply.refusal("fps", Int(fps), error.localizedDescription)]
    }
    dev.activeFormat = format
    let duration = CMTime(value: 1, timescale: fps)
    dev.activeVideoMinFrameDuration = duration
    dev.activeVideoMaxFrameDuration = duration
    dev.unlockForConfiguration()
    return []
  }

  private func lockAndApply(_ asked: CameraControls, syncOnRefusal: Bool = false) -> [[String: Any]] {
    guard let dev = device else {
      return [ControlApply.refusal("camera", "set", "AImation sets the controls only after it configured the camera.")]
    }
    do {
      try dev.lockForConfiguration()
    } catch {
      if syncOnRefusal { ControlApply.syncAll(from: dev, state: &controls) }
      return [ControlApply.refusal("camera", "set", error.localizedDescription)]
    }
    defer { dev.unlockForConfiguration() }
    return ControlApply.apply(asked, to: dev, state: &controls, syncOnRefusal: syncOnRefusal)
  }

  private func deliverSettings(
    refused: [[String: Any]],
    asked: CameraControls?,
    completion: @escaping ([String: Any]) -> Void
  ) {
    guard session.isRunning, device != nil else {
      completion(settings(refused))
      return
    }
    let needsExposureOrFocus =
      asked == nil || asked?.shutterMode != nil || asked?.isoMode != nil || asked?.focusMode != nil
    let waiter = SettingsWaiter(
      refused: refused,
      asked: asked,
      minFrames: needsExposureOrFocus ? 2 : 1,
      maxFrames: 10
    ) { [weak self] keptRefused in
      guard let self else {
        completion(SettingsReport.build(
          stream: ActiveStream(lens: "", width: 0, height: 0, fps: 0, mbps: 0, keyIntervalS: 1),
          device: nil,
          state: ControlState(),
          refused: keptRefused
        ))
        return
      }
      completion(self.settings(keptRefused))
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

  private func finishPendingSettings() {
    guard let waiter = pendingSettings else { return }
    pendingSettings = nil
    waiter.finish()
  }

  private func settings(_ refused: [[String: Any]]) -> [String: Any] {
    SettingsReport.build(stream: stream, device: device, state: controls, refused: refused)
  }

  private func registerLifecycleObservers() {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: AVCaptureSession.wasInterruptedNotification,
        object: session,
        queue: nil
      ) { [weak self] note in
        let rawReason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber)?.intValue
        let reason = Self.interruptionReasonName(rawReason)
        self?.sampleQueue.async {
          guard let self else { return }
          self.interrupted = true
          self.log("warn", "camera: capture session interrupted (\(reason))")
        }
      }
    )
    observers.append(
      center.addObserver(
        forName: AVCaptureSession.interruptionEndedNotification,
        object: session,
        queue: nil
      ) { [weak self] _ in
        self?.sampleQueue.async {
          guard let self else { return }
          self.log("info", "camera: capture session interruption ended")
          self.resumeAfterInterruption(trigger: "interruptionEnded")
        }
      }
    )
    observers.append(
      center.addObserver(
        forName: UIApplication.didBecomeActiveNotification,
        object: nil,
        queue: nil
      ) { [weak self] _ in
        self?.sampleQueue.async {
          self?.resumeAfterInterruption(trigger: "didBecomeActive")
        }
      }
    )
  }

  /// Restarts the capture session and re-applies kept controls when returning
  /// from an iOS interruption (such as Control Center) while capture is active.
  private func resumeAfterInterruption(trigger: String) {
    guard sink != nil else { return }
    guard !session.isInterrupted else { return }
    guard !session.isRunning || interrupted else { return }
    interrupted = false
    if !session.isRunning { session.startRunning() }
    try? encoder.reopenIfClosed()
    if device != nil { _ = lockAndApply(controls.asControls, syncOnRefusal: true) }
    encoder.requestKeyFrame()
    log("info", "camera: capture session resumed (\(trigger), running=\(session.isRunning))")
  }

  private static func interruptionReasonName(_ raw: Int?) -> String {
    guard let raw, let reason = AVCaptureSession.InterruptionReason(rawValue: raw) else {
      return raw.map { "reason \($0)" } ?? "unknown"
    }
    switch reason {
    case .videoDeviceNotAvailableInBackground: return "background"
    case .audioDeviceInUseByAnotherClient: return "audioInUse"
    case .videoDeviceInUseByAnotherClient: return "videoInUse"
    case .videoDeviceNotAvailableWithMultipleForegroundApps: return "multipleApps"
    case .videoDeviceNotAvailableDueToSystemPressure: return "systemPressure"
    @unknown default: return "reason \(raw)"
    }
  }
}
