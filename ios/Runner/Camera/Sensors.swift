import CoreMotion
import Foundation

/// One gravity and gyroscope reading stamped on the host monotonic clock.
struct ImuSample {
  let timeNs: Int64
  let gravity: (Double, Double, Double)
  let rotationRate: (Double, Double, Double)
}

/// Samples CoreMotion device motion at 100 Hz and serves the sample nearest a frame timestamp.
final class MotionSensors {
  private let manager = CMMotionManager()
  private let queue: OperationQueue = {
    let q = OperationQueue()
    q.name = "games.reika.aimation.imu"
    q.maxConcurrentOperationCount = 1
    return q
  }()
  private let lock = NSLock()
  private var ring: [ImuSample] = []
  private let capacity = 64

  func start() {
    guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
    manager.deviceMotionUpdateInterval = 1.0 / 100.0
    manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
      guard let self = self, let m = motion else { return }
      let sample = ImuSample(
        timeNs: Int64(m.timestamp * 1_000_000_000.0),
        gravity: (m.gravity.x, m.gravity.y, m.gravity.z),
        rotationRate: (m.rotationRate.x, m.rotationRate.y, m.rotationRate.z)
      )
      self.lock.lock()
      if self.ring.count >= self.capacity {
        self.ring.removeFirst()
      }
      self.ring.append(sample)
      self.lock.unlock()
    }
  }

  func stop() {
    if manager.isDeviceMotionActive {
      manager.stopDeviceMotionUpdates()
    }
    lock.lock()
    ring.removeAll()
    lock.unlock()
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
}
