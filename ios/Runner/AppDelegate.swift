import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var playerSystem: PlayerSystem?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    let system = PlayerSystem(messenger: engineBridge.applicationRegistrar.messenger())
    playerSystem = system
    let registry = VideoRegistry(registry: engineBridge.pluginRegistry) { [weak system] texture in
      system?.pictureInPicture.display(texture)
    }
    GeneratedPluginRegistrant.register(with: registry)
  }
}
