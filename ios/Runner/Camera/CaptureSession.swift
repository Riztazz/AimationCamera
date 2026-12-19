import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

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

  private var device: AVCaptureDevice?
  private var stream = ActiveStream(lens: "", width: 0, height: 0, fps: 0, mbps: 0, keyIntervalS: 1)
  private var controls = ControlState()
  private var sink: FrameSink?
  private var frameIndex: Int64 = 0
  private var pendingSettings: SettingsWaiter?

  /// Camera frames AVFoundation dropped since start.
  private(set) var cameraDrops = 0

  init(sampleQueue: DispatchQueue, aimTexture: AimTexture, sensors: MotionSensors, encoder: VideoEncoder) {
    self.sampleQueue = sampleQueue
    self.aimTexture = aimTexture
    self.sensors = sensors
    self.encoder = encoder
    super.init()
    videoOutput.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    ]
    // A late frame is discarded, never queued: the queue's memory and the
    // preview's latency stay bounded, and each discarded frame reaches
    // captureOutput(_:didDrop:from:), which leaves its frameIndex gap.
    videoOutput.alwaysDiscardsLateVideoFrames = true
    videoOutput.setSampleBufferDelegate(self, queue: sampleQueue)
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
    session.inputs.forEach { session.removeInput($0) }
    guard session.canAddInput(input) else {
      session.commitConfiguration()
      device = nil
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
    var refused = selectMode(picked, config)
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
    refused += lockAndApply(controls.asControls)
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
    frameIndex = 0
    cameraDrops = 0
    sensors.start()
    if !session.isRunning { session.startRunning() }
    if device != nil { _ = lockAndApply(controls.asControls) }
  }

  /// Stops the camera, the encoder and the sensors. The encoder keeps its config.
  func stop() {
    finishPendingSettings()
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

  /// Sets the format of [config]'s size and rate on [dev], or refuses it.
  private func selectMode(_ dev: AVCaptureDevice, _ config: CameraConfig) -> [[String: Any]] {
    let width = Int32(clamping: config.width)
    let height = Int32(clamping: config.height)
    let fps = Int32(clamping: config.fps)
    let sized = CaptureFormat.formats(of: dev, width: width, height: height)
    guard !sized.isEmpty else {
      return [
        ControlApply.refusal("w", Int(config.width), "This lens has no 8-bit 4:2:0 mode of \(width)x\(height).")
      ]
    }
    guard fps > 0, let format = sized.first(where: { CaptureFormat.supports($0, fps: fps) }) else {
      return [ControlApply.refusal("fps", Int(config.fps), "This lens gives no \(fps) fps at \(width)x\(height).")]
    }
    do {
      try dev.lockForConfiguration()
    } catch {
      return [ControlApply.refusal("fps", Int(config.fps), error.localizedDescription)]
    }
    dev.activeFormat = format
    let duration = CMTime(value: 1, timescale: fps)
    dev.activeVideoMinFrameDuration = duration
    dev.activeVideoMaxFrameDuration = duration
    dev.unlockForConfiguration()
    return []
  }

  private func lockAndApply(_ asked: CameraControls) -> [[String: Any]] {
    guard let dev = device else {
      return [ControlApply.refusal("camera", "set", "AImation sets the controls only after it configured the camera.")]
    }
    do {
      try dev.lockForConfiguration()
    } catch {
      return [ControlApply.refusal("camera", "set", error.localizedDescription)]
    }
    defer { dev.unlockForConfiguration() }
    return ControlApply.apply(asked, to: dev, state: &controls)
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
}
