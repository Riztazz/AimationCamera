import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let probeHandler = ProbeApiHandler()
  private let cameraHandler = CameraApiImpl()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ProbePlugin") {
      ProbeHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: probeHandler)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "CameraPlugin") {
      cameraHandler.registerTexture(with: registrar.textures())
      CameraApiSetup.setUp(binaryMessenger: registrar.messenger(), api: cameraHandler)
    }
  }
}
