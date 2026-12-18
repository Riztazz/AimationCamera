import CoreVideo
import Flutter
import Foundation

/// Flutter external texture holding the newest camera CVPixelBuffer for the Live aim view.
final class AimTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var latestBuffer: CVPixelBuffer?
  private weak var registry: FlutterTextureRegistry?

  private(set) var textureId: Int64 = -1

  func register(with registry: FlutterTextureRegistry) {
    self.registry = registry
    self.textureId = registry.register(self)
  }

  func update(_ pixelBuffer: CVPixelBuffer) {
    lock.lock()
    latestBuffer = pixelBuffer
    let id = textureId
    lock.unlock()
    if id >= 0 {
      registry?.textureFrameAvailable(id)
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let buffer = latestBuffer else { return nil }
    return Unmanaged.passRetained(buffer)
  }
}
