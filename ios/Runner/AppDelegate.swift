import Flutter
import UIKit
import UserNotifications
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Meldungen auch bei offener App zeigen (flutter_local_notifications, firebase_messaging)
    UNUserNotificationCenter.current().delegate = self
    AppDelegate.ohneSicherung()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // Einsatzdaten nicht in die iCloud- oder Computer-Sicherung (Gegenstück zu allowBackup="false" unter Android): Der Ordner
  // «Application Support» enthält die Offline-Dokumente und wartende Fotos (path_provider: getApplicationSupportDirectory).
  // Die Zwischenstände in den Einstellungen (UserDefaults) lassen sich nicht ausnehmen; sie sind mit einem Schlüssel
  // verschlüsselt, der das Gerät nicht verlässt (lib/tresor.dart).
  private static func ohneSicherung() {
    guard var url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
    do {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      var werte = URLResourceValues()
      werte.isExcludedFromBackup = true
      try url.setResourceValues(werte)
    } catch {
      NSLog("Sicherung: Ordner nicht ausgenommen: %@", error.localizedDescription)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // Knöpfe in Meldungen laufen in einem eigenen Isolate und brauchen dort die Plugins (Anmeldung, Einstellungen)
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
