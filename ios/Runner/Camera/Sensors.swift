import CoreMedia
import CoreMotion
import Foundation

/// One gravity and gyroscope reading stamped on the host monotonic clock.
struct ImuSample {
  let timeNs: Int64
  let gravity: (Double, Double, Double)
  let rotationRate: (Double, Double, Double)
}

/// Samples CoreMotion device motion at 100 Hz, serves the nearest sample for each
/// camera frame, and emits batched 100 Hz gyroscope samples during calibration.
final class MotionSensors: @unchecked Sendable {
  private static let calibrationBatchSize = 8
  private static let calibrationIntervalS = 0.01

  private let manager = CMMotionManager()
  private let controlQueue = DispatchQueue(label: "games.reika.aimation.imu.control")
  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.name = "games.reika.aimation.imu"
    q.maxConcurrentOperationCount = 1
    return q
  }()
  private let lock = NSLock()
  private var ring: [ImuSample] = []
  private let capacity = 64
  private var captureActive = false
  private var calibrationActive = false
  private var calibrationBatch: [CalibrationGyroSample] = []
  private var calibrationCont: AsyncThrowingStream<CalibrationGyroBatch, Error>.Continuation?
  private var calibrationGen = 0

  func start() {
    controlQueue.sync {
      lock.lock()
      captureActive = true
      lock.unlock()
      if !manager.isDeviceMotionActive { startMotionUpdates() }
    }
  }

  func stop() {
    controlQueue.sync {
      lock.lock()
      captureActive = false
      ring.removeAll()
      let shouldStop = !calibrationActive
      lock.unlock()
      if shouldStop && manager.isDeviceMotionActive {
        manager.stopDeviceMotionUpdates()
      }
    }
  }

  /// Enables or disables 100 Hz calibration gyro streaming.
  func setCalibrationGyro(enabled: Bool) {
    controlQueue.sync {
      var flushBatch: [CalibrationGyroSample] = []
      var cont: AsyncThrowingStream<CalibrationGyroBatch, Error>.Continuation?
      var shouldRun = false

      lock.lock()
      calibrationActive = enabled
      if enabled {
        calibrationBatch.removeAll(keepingCapacity: true)
      } else if !calibrationBatch.isEmpty {
        flushBatch = calibrationBatch
        calibrationBatch.removeAll()
        cont = calibrationCont
      }
      shouldRun = captureActive || calibrationActive
      lock.unlock()

      if !flushBatch.isEmpty {
        _ = cont?.yield(CalibrationGyroBatch(samples: flushBatch))
      }
      if shouldRun && !manager.isDeviceMotionActive {
        startMotionUpdates()
      } else if !shouldRun && manager.isDeviceMotionActive {
        manager.stopDeviceMotionUpdates()
      }
    }
  }

  /// Opens the calibration gyro stream Dart listens to; any prior stream finishes.
  func openCalibrationStream() -> AsyncThrowingStream<CalibrationGyroBatch, Error> {
    AsyncThrowingStream(CalibrationGyroBatch.self, bufferingPolicy: .bufferingNewest(64)) { cont in
      self.lock.lock()
      let previous = self.calibrationCont
      self.calibrationGen += 1
      let gen = self.calibrationGen
      self.calibrationCont = cont
      self.lock.unlock()
      cont.onTermination = { [weak self] _ in self?.forgetCalibration(gen) }
      previous?.finish()
    }
  }

  func nearest(toTimeNs targetNs: Int64) -> ImuSample? {
    lock.lock()
    let snapshot = ring
    lock.unlock()
    var best: ImuSample?
    var bestDiff: Int64 = 50_000_000
    for sample in snapshot {
      let diff = abs(sample.timeNs - targetNs)
      if diff < bestDiff {
        bestDiff = diff
        best = sample
      }
    }
    return best
  }

  private func startMotionUpdates() {
    guard manager.isDeviceMotionAvailable else { return }
    manager.deviceMotionUpdateInterval = Self.calibrationIntervalS
    manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
      guard let self, let m = motion else { return }
      // CMDeviceMotion.timestamp uses the host monotonic uptime clock matching CMClockGetHostTimeClock().
      let timeNs = Int64((m.timestamp * 1_000_000_000.0).rounded())
      let sample = ImuSample(
        timeNs: timeNs,
        gravity: (m.gravity.x, m.gravity.y, m.gravity.z),
        rotationRate: (m.rotationRate.x, m.rotationRate.y, m.rotationRate.z)
      )
      var batchToSend: [CalibrationGyroSample]?
      var cont: AsyncThrowingStream<CalibrationGyroBatch, Error>.Continuation?

      self.lock.lock()
      if self.captureActive {
        if self.ring.count >= self.capacity { self.ring.removeFirst() }
        self.ring.append(sample)
      }
      if self.calibrationActive {
        self.calibrationBatch.append(
          CalibrationGyroSample(
            timestampNs: timeNs,
            x: m.rotationRate.x,
            y: m.rotationRate.y,
            z: m.rotationRate.z
          ))
        if self.calibrationBatch.count >= Self.calibrationBatchSize {
          batchToSend = self.calibrationBatch
          self.calibrationBatch.removeAll(keepingCapacity: true)
          cont = self.calibrationCont
        }
      }
      self.lock.unlock()

      if let batch = batchToSend {
        _ = cont?.yield(CalibrationGyroBatch(samples: batch))
      }
    }
  }

  private func forgetCalibration(_ ended: Int) {
    lock.lock()
    if ended == calibrationGen { calibrationCont = nil }
    lock.unlock()
  }
}
