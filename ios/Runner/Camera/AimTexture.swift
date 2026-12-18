import CoreVideo
import Flutter
import Foundation

/// Flutter external texture holding the newest camera CVPixelBuffer for the Live aim view.
final class AimTexture: NSObject, FlutterTexture {
  private let lock = NSLock()
  private var latestBuffer: CVPixelBuffer?
  private weak var registry: FlutterTextureRegistry?

  private(set) var textureId: Int64 = -1

  /// Registers the texture with Flutter. Runs on the main thread.
  func register(with registry: FlutterTextureRegistry) {
    self.registry = registry
    let id = registry.register(self)
    lock.lock()
    textureId = id
    lock.unlock()
  }

  /// Keeps [pixelBuffer] as the newest frame. Runs on the capture queue, and
  /// tells Flutter's texture registry on the main thread, where it is used.
  func update(_ pixelBuffer: CVPixelBuffer) {
    lock.lock()
    latestBuffer = pixelBuffer
    let id = textureId
    lock.unlock()
    guard id >= 0 else { return }
    DispatchQueue.main.async { [weak self] in
      self?.registry?.textureFrameAvailable(id)
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let buffer = latestBuffer else { return nil }
    return Unmanaged.passRetained(buffer)
  }
}
