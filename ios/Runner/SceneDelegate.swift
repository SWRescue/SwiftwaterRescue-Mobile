import Flutter
import UIKit

/// Fenster am Handy: zeigt die Engine der App (AppDelegate), die unter CarPlay auch ohne Fenster läuft
class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    if let szene = scene as? UIWindowScene {
      let engine = AppDelegate.engine
      engine.viewController = nil // ein früheres Fenster, das iOS im Hintergrund abgebaut hat
      let ansicht = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
      ansicht.loadDefaultSplashScreenView()
      let fenster = UIWindow(windowScene: szene)
      fenster.rootViewController = ansicht
      window = fenster
      fenster.makeKeyAndVisible()
    }
    // danach: Erst mit dem Fenster kennt Flutter die Engine dieser Szene und gibt ihr den Grund des Starts weiter
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
