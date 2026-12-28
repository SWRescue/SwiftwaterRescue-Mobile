import Flutter
import UIKit
import UserNotifications
import flutter_local_notifications
import flutter_secure_storage_darwin
import shared_preferences_foundation

@main
@objc class AppDelegate: FlutterAppDelegate {
  // Eine Engine für alles: Startet CarPlay die App bei gesperrtem Handy, läuft Dart ohne Fenster. Kommt das Fenster am Handy dazu
  // (SceneDelegate), zeigt es dieselbe Engine und damit denselben Stand.
  static let engine = FlutterEngine(name: "SwiftwaterRescue", project: nil, allowHeadlessExecution: true)

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Meldungen auch bei offener App zeigen (flutter_local_notifications, firebase_messaging)
    UNUserNotificationCenter.current().delegate = self
    AppDelegate.ohneSicherung()
    // Knöpfe in Meldungen laufen in einem eigenen Isolate und brauchen dort die Plugins (Anmeldung, Einstellungen)
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    // vor super: Die Plugins sehen den Start der App und seinen Grund (Meldung, Beacon)
    AppDelegate.engine.run()
    GeneratedPluginRegistrant.register(with: AppDelegate.engine)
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

  // Knöpfe der Push-Nachrichten: flutter_local_notifications beachtet nur Meldungen, die es selbst erstellt hat, und
  // firebase_messaging gibt sie nur an die laufende App weiter. Beide erhalten diese Antworten deshalb nicht.
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let anfrage = response.notification.request
    if anfrage.identifier.hasPrefix(PushAktion.hinweis) { // unser Hinweis: Antippen öffnet nur die App
      completionHandler()
      return
    }
    if anfrage.content.categoryIdentifier.hasPrefix("push_"), response.actionIdentifier != UNNotificationDefaultActionIdentifier,
      response.actionIdentifier != UNNotificationDismissActionIdentifier
    {
      PushAktion.annehmen(response, fertig: completionHandler)
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if notification.request.identifier.hasPrefix(PushAktion.hinweis) {
      completionHandler([.banner, .list])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }
}

/// Antwort aus einem Knopf einer Push-Nachricht: läuft in einer eigenen Flutter-Engine ohne Oberfläche (`pushAktionStart` in
/// lib/push.dart), auch bei geschlossener App. Mehrere Antworten laufen nacheinander. Die Engine erhält nur die Plugins, die sie
/// braucht: firebase_messaging und flutter_local_notifications gibt es je App nur einmal, sie hingen sonst an dieser Engine.
private final class PushAktion {
  static let hinweis = "push_antwort_"
  private static var schlange: [PushAktion] = [] // die erste läuft; nur auf dem Hauptthread

  private let aktion: String
  private let daten: [String: String]
  private let meldung: String
  private let fertig: () -> Void
  private var engine: FlutterEngine?
  private var kanal: FlutterMethodChannel?
  private var frist: DispatchWorkItem?
  private var ungewiss = ["titel": "Antwort nicht bestätigt", "text": "Bitte in der App nachsehen."] // übersetzt, sobald Dart läuft
  private var beendet = false

  static func annehmen(_ response: UNNotificationResponse, fertig: @escaping () -> Void) {
    let neu = PushAktion(response, fertig: fertig)
    DispatchQueue.main.async {
      schlange.append(neu)
      if schlange.count == 1 { neu.starten() }
    }
  }

  private init(_ response: UNNotificationResponse, fertig: @escaping () -> Void) {
    aktion = response.actionIdentifier
    var d: [String: String] = [:]
    for (k, v) in response.notification.request.content.userInfo {
      if let k = k as? String, let v = v as? String { d[k] = v }
    }
    daten = d
    meldung = response.notification.request.identifier
    self.fertig = fertig
  }

  private func starten() {
    // Das System gibt rund 30 s; vorher beenden, sonst bricht es die App ab
    let f = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.beenden(self.ungewiss)
    }
    frist = f
    DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: f)

    let e = FlutterEngine(name: "PushAktion", project: nil, allowHeadlessExecution: true)
    engine = e
    guard e.run(withEntrypoint: "pushAktionStart", libraryURI: "package:swiftwater_rescue/push.dart") else {
      beenden(ungewiss)
      return
    }
    if let r = e.registrar(forPlugin: "SharedPreferencesPlugin") { SharedPreferencesPlugin.register(with: r) }
    if let r = e.registrar(forPlugin: "FlutterSecureStorageDarwinPlugin") { FlutterSecureStorageDarwinPlugin.register(with: r) }
    let k = FlutterMethodChannel(name: "ch.swiftwaterrescue/push_aktion", binaryMessenger: e.binaryMessenger)
    kanal = k
    k.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "bereit":
        if let t = call.arguments as? [String: String] { self.ungewiss = t }
        result(["aktion": self.aktion, "daten": self.daten] as [String: Any])
      case "fertig":
        result(nil)
        self.beenden(call.arguments as? [String: String])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func beenden(_ text: [String: String]?) {
    if beendet { return }
    beendet = true
    frist?.cancel()
    if let text {
      let c = UNMutableNotificationContent()
      c.title = text["titel"] ?? ""
      c.body = text["text"] ?? ""
      UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: PushAktion.hinweis + meldung, content: c, trigger: nil)) { _ in
        DispatchQueue.main.async { self.abschliessen() }
      }
    } else {
      abschliessen()
    }
  }

  private func abschliessen() {
    kanal?.setMethodCallHandler(nil)
    engine?.destroyContext()
    engine = nil
    fertig()
    PushAktion.schlange.removeFirst()
    PushAktion.schlange.first?.starten()
  }
}
