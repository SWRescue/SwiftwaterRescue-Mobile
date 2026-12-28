import Flutter
import UIKit
import XCTest

@testable import Runner

/// Startprobe in der laufenden App (CI, Simulator): Engine, Fenster, CarPlay und Erweiterung hängen richtig zusammen
class RunnerTests: XCTestCase {

  func testDartLaeuftInDerGemeinsamenEngine() {
    XCTAssertNotNil(AppDelegate.engine.isolateId)
    XCTAssertTrue(AppDelegate.engine.hasPlugin("SwSysPlugin"))
  }

  func testFensterZeigtDieGemeinsameEngine() throws {
    let szenen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let ansicht = try XCTUnwrap(szenen.flatMap(\.windows).compactMap { $0.rootViewController as? FlutterViewController }.first)
    XCTAssertTrue(ansicht.engine === AppDelegate.engine)
    let gezeichnet = expectation(description: "erstes Bild")
    if ansicht.isDisplayingFlutterUI {
      gezeichnet.fulfill()
    } else {
      ansicht.setFlutterViewDidRenderCallback { gezeichnet.fulfill() }
    }
    wait(for: [gezeichnet], timeout: 60)
  }

  /// iOS sucht die Klasse über ihren Namen; ein falscher Name fiele sonst erst im Auto auf
  func testKlasseDerCarPlaySzeneGibtEs() throws {
    let manifest = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any])
    let szenen = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: [[String: Any]]])
    let carplay = try XCTUnwrap(szenen["CPTemplateApplicationSceneSessionRoleApplication"]?.first)
    XCTAssertNotNil(NSClassFromString(try XCTUnwrap(carplay["UISceneDelegateClassName"] as? String)))
  }

  func testErweiterungFuerDieLiveAktivitaetIstDabei() throws {
    let url = try XCTUnwrap(Bundle.main.builtInPlugInsURL?.appendingPathComponent("Einsatz.appex"))
    let erweiterung = try XCTUnwrap(Bundle(url: url))
    XCTAssertEqual(erweiterung.bundleIdentifier, "ch.swiftwaterrescue.app.Einsatz")
    XCTAssertEqual(erweiterung.object(forInfoDictionaryKey: "CFBundleVersion") as? String, Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
  }
}
