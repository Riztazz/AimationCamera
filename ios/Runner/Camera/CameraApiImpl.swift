import AVFoundation
import CoreMedia
import Flutter
import Foundation
import UIKit

/// Implements Pigeon's `CameraApi`. One serial queue owns the capture session
/// and its frames; the capability scan runs on a queue of its own.
final class CameraApiImpl: CameraApi, @unchecked Sendable {
  private let queue = DispatchQueue(label: "games.reika.aimation.camera")
  private let scanQueue = DispatchQueue(label: "games.reika.aimation.camera.scan")
  private let aimTexture = AimTexture()
  private let sensors = MotionSensors()
  private let encoder = VideoEncoder()
  private let frameStream = FrameStream()
  private let logStream = LogStream()
  private lazy var clapListener = ClapListener(
    log: { [logStream] level, message in logStream.emit(level, message) }
  )
  private lazy var capture = CameraCaptureSession(
    sampleQueue: queue,
    aimTexture: aimTexture,
    sensors: sensors,
    encoder: encoder,
    log: { [logStream] level, message in logStream.emit(level, message) }
  )
  /// The first scan made with camera permission before capture starts. Touched only on scanQueue.
  private var scanReport: String?
  private let activeLock = NSLock()
  private var captureActive = false

  init() { frameStream.onDrop = { [encoder] in encoder.requestKeyFrame() } }

  func registerTexture(with registry: FlutterTextureRegistry) { aimTexture.register(with: registry) }

  /// Scans physical lenses once after camera permission is granted and caches the report.
  func scan() async throws -> String {
    let (systemVersion, model, name) = await MainActor.run {
      (UIDevice.current.systemVersion, UIDevice.current.model, UIDevice.current.name)
    }
    return await withCheckedContinuation { cont in
      scanQueue.async {
        if let kept = self.scanReport {
          cont.resume(returning: kept)
          return
        }
        let probeAllowed = !self.isCaptureActive()
        let report = Self.encodeJson(
          CapabilityScan.scan(
            systemVersion: systemVersion, model: model, deviceName: name,
            allowSessionProbe: probeAllowed))
        if probeAllowed && AVCaptureDevice.authorizationStatus(for: .video) == .authorized {
          self.scanReport = report
        }
        cont.resume(returning: report)
      }
    }
  }

  func listLenses() async throws -> [LensInfo] {
    await withCheckedContinuation { cont in
      scanQueue.async {
        cont.resume(returning: CapabilityScan.listLenses())
      }
    }
  }

  func configure(config: CameraConfig) async throws -> String {
    try await withCheckedThrowingContinuation { cont in
      queue.async {
        self.setCaptureActive(true)
        do {
          try self.capture.configure(config: config) { report in
            cont.resume(returning: Self.encodeJson(report))
          }
        } catch {
          cont.resume(throwing: error)
        }
      }
    }
  }

  func set(controls: CameraControls) async throws -> String {
    await withCheckedContinuation { cont in
      queue.async {
        self.capture.applyControls(controls: controls) { report in
          cont.resume(returning: Self.encodeJson(report))
        }
      }
    }
  }

  func start() async throws {
    let sink = FrameSink(
      send: frameStream.send,
      sendKeyPair: frameStream.sendKeyPair,
      sendDepth: frameStream.sendDepth,
      fail: frameStream.fail
    )
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
      queue.async {
        self.setCaptureActive(true)
        cont.resume(with: Result { try self.capture.start(sink: sink) })
      }
    }
  }

  func stop() async throws {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async {
        self.capture.stop()
        self.setCaptureActive(false)
        NSLog(
          "%@",
          "camera: stopped; \(self.capture.cameraDrops) frames dropped by the camera, "
            + "\(self.frameStream.droppedFrames) by the frame stream")
        cont.resume()
      }
    }
  }

  func startRecording(autoLock: Bool) async throws {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async {
        self.capture.startRecording(autoLock: autoLock)
        cont.resume()
      }
    }
  }

  func stopRecording() async throws {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async {
        self.capture.stopRecording()
        cont.resume()
      }
    }
  }

  func setStreamingPaused(paused: Bool) async throws {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
      queue.async {
        cont.resume(with: Result { try self.capture.setStreamingPaused(paused) })
      }
    }
  }

  func setCalibrationGyro(enabled: Bool) async throws { sensors.setCalibrationGyro(enabled: enabled) }

  func excludeFromBackup(path: String) async throws {
    var url = URL(fileURLWithPath: path)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
  }

  /// The encoder takes the request under its own lock, so it is safe from Pigeon's thread.
  func requestKeyFrame() throws { encoder.requestKeyFrame() }

  func hostTimeNs() throws -> Int64 {
    let t = CMClockGetTime(CMClockGetHostTimeClock())
    return CMTimeConvertScale(t, timescale: 1_000_000_000, method: .default).value
  }

  func aimTextureId() throws -> Int64? { aimTexture.textureId >= 0 ? aimTexture.textureId : nil }

  func deviceStatus() async throws -> DeviceStatus {
    let (batteryPercent, charging) = await MainActor.run { () -> (Int64?, Bool) in
      let device = UIDevice.current
      device.isBatteryMonitoringEnabled = true
      let level = device.batteryLevel
      let percent: Int64? =
        level >= 0
        ? min(Int64(100), max(Int64(0), Int64((Double(level) * 100.0).rounded())))
        : nil
      let state = device.batteryState
      return (percent, state == .charging || state == .full)
    }
    let thermal: String
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: thermal = "nominal"
    case .fair: thermal = "fair"
    case .serious: thermal = "serious"
    case .critical: thermal = "critical"
    @unknown default: thermal = "nominal"
    }
    let docsUrl = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    let freeBytes =
      (try? docsUrl?.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
      .volumeAvailableCapacityForImportantUsage ?? 0
    return DeviceStatus(
      batteryPercent: batteryPercent,
      charging: charging,
      thermalState: thermal,
      freeStorageMb: max(Int64(0), freeBytes / (1024 * 1024))
    )
  }

  func expiresDays() throws -> Int64? {
    Self.readExpiresDays(
      from: Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      now: Date()
    )
  }

  private static func readExpiresDays(from url: URL?, now: Date) -> Int64? {
    guard let url,
      let data = try? Data(contentsOf: url),
      let text = String(data: data, encoding: .isoLatin1),
      let keyRange = text.range(of: "<key>ExpirationDate</key>"),
      let dateStart = text.range(of: "<date>", range: keyRange.upperBound..<text.endIndex),
      let dateEnd = text.range(of: "</date>", range: dateStart.upperBound..<text.endIndex)
    else {
      return nil
    }
    let iso = String(text[dateStart.upperBound..<dateEnd.lowerBound])
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let expiry = ISO8601DateFormatter().date(from: iso) else { return nil }
    return max(Int64(0), Int64(floor(expiry.timeIntervalSince(now) / 86400.0)))
  }

  func frames() -> AsyncThrowingStream<EncodedFrame, Error> { frameStream.open() }
  func calibrationGyro() -> AsyncThrowingStream<CalibrationGyroBatch, Error> { sensors.openCalibrationStream() }
  func logs() -> AsyncThrowingStream<String, Error> { logStream.open() }
  func startClapListener() async throws { try await clapListener.start() }
  func stopClapListener() async throws { await clapListener.stop() }
  func clapEvents() -> AsyncThrowingStream<ClapDetectorEvent, Error> { clapListener.open() }

  private func isCaptureActive() -> Bool {
    activeLock.lock(); defer { activeLock.unlock() }; return captureActive
  }

  private func setCaptureActive(_ active: Bool) {
    activeLock.lock(); captureActive = active; activeLock.unlock()
  }

  private static func encodeJson(_ object: [String: Any]) -> String {
    guard JSONSerialization.isValidJSONObject(object),
      let data = try? JSONSerialization.data(withJSONObject: object, options: []),
      let text = String(data: data, encoding: .utf8)
    else {
      NSLog("%@", "camera: a native reply is not valid JSON: \(object)")
      return "{}"
    }
    return text
  }
}
