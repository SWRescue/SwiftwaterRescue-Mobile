import Flutter
import UIKit
import sw_sys

class SceneDelegate: FlutterSceneDelegate {
  // «In der App öffnen» der Web-App (swiftwaterrescue://material?adresse=…): beim Start und bei laufender App
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    connectionOptions.urlContexts.forEach { SwSysPlugin.materialDa($0.url) }
  }

  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    URLContexts.forEach { SwSysPlugin.materialDa($0.url) }
  }
}
