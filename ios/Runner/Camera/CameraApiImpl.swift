import CoreMedia
import Flutter
import Foundation
import UIKit

/// Implements Pigeon's `CameraApi` on one serial DispatchQueue.
final class CameraApiImpl: CameraApi, @unchecked Sendable {
  private let queue = DispatchQueue(label: "games.reika.aimation.camera")
  private let aimTexture = AimTexture()
  private let sensors = MotionSensors()
  private let encoder = VideoEncoder()
  private lazy var capture = CameraCaptureSession(
    sampleQueue: queue,
    aimTexture: aimTexture,
    sensors: sensors,
    encoder: encoder
  )
  private let streamLock = NSLock()
  private var continuation: AsyncThrowingStream<EncodedFrame, Error>.Continuation?

  func registerTexture(with registry: FlutterTextureRegistry) {
    aimTexture.register(with: registry)
  }

  func scan() async throws -> String {
    let (sysVer, model, name) = await MainActor.run {
      (UIDevice.current.systemVersion, UIDevice.current.model, UIDevice.current.name)
    }
    return await withCheckedContinuation { cont in
      queue.async {
        let report = CapabilityScan.scan(
          systemVersion: sysVer,
          model: model,
          deviceName: name
        )
        cont.resume(returning: Self.encodeJson(report))
      }
    }
  }

  func configure(config: CameraConfig) async throws -> String {
    await withCheckedContinuation { cont in
      queue.async {
        let settings = self.capture.configure(config: config)
        cont.resume(returning: Self.encodeJson(settings))
      }
    }
  }

  func set(controls: CameraControls) async throws -> String {
    await withCheckedContinuation { cont in
      queue.async {
        let settings = self.capture.applyControls(controls: controls)
        cont.resume(returning: Self.encodeJson(settings))
      }
    }
  }

  func start() async throws {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async {
        self.capture.start { [weak self] packet in
          self?.emitPacket(packet)
        }
        cont.resume()
      }
    }
  }

  func stop() async throws {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      queue.async {
        self.capture.stop()
        cont.resume()
      }
    }
  }

  func hostTimeNs() throws -> Int64 {
    let t = CMClockGetTime(CMClockGetHostTimeClock())
    return CMTimeConvertScale(t, timescale: 1_000_000_000, method: .default).value
  }

  func aimTextureId() throws -> Int64? {
    aimTexture.textureId >= 0 ? aimTexture.textureId : nil
  }

  func frames() -> AsyncThrowingStream<EncodedFrame, Error> {
    AsyncThrowingStream { cont in
      self.streamLock.lock()
      self.continuation?.finish()
      self.continuation = cont
      self.streamLock.unlock()
      cont.onTermination = { [weak self] _ in
        self?.streamLock.lock()
        self?.continuation = nil
        self?.streamLock.unlock()
      }
    }
  }

  private func emitPacket(_ packet: EncodedPacket) {
    streamLock.lock()
    let active = continuation
    streamLock.unlock()
    guard let cont = active else { return }
    let m = packet.meta
    let frame = EncodedFrame(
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
    cont.yield(frame)
  }

  private static func encodeJson(_ object: [String: Any]) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: []),
      let text = String(data: data, encoding: .utf8)
    else { return "{}" }
    return text
  }
}
