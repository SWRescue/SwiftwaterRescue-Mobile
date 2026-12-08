import CoreLocation
import Flutter
import UIKit

// Richtungskegel (Issue #317): Kompassrichtung des Geräts in Grad ab geografisch Nord (ohne Standort magnetisch Nord), im Uhrzeigersinn,
// bezogen auf den oberen Bildschirmrand (headingOrientation folgt der Drehung der Oberfläche). Eigener CLLocationManager, damit die Beacons
// (SwSysPlugin) unberührt bleiben. Gesendet wird ab 1° Änderung; ohne Kompass endet der Strom mit einem Fehler.
class Heading: NSObject, FlutterStreamHandler, CLLocationManagerDelegate {
    private let lm = CLLocationManager()
    private var sink: FlutterEventSink?
    private var obs: NSObjectProtocol?

    override init() {
        super.init()
        lm.delegate = self
        lm.headingFilter = 1
    }

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        if !CLLocationManager.headingAvailable() {
            return FlutterError(code: "none", message: "Kein Kompass", details: nil)
        }
        sink = events
        orient()
        obs = NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.orient() }
        lm.startUpdatingHeading()
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        lm.stopUpdatingHeading()
        if let o = obs { NotificationCenter.default.removeObserver(o) }
        obs = nil
        sink = nil
        return nil
    }

    private func orient() {
        let o = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.interfaceOrientation }.first ?? .portrait
        switch o {
        case .landscapeLeft: lm.headingOrientation = .landscapeRight // Oberfläche links gedreht = Gerät rechts gedreht
        case .landscapeRight: lm.headingOrientation = .landscapeLeft
        case .portraitUpsideDown: lm.headingOrientation = .portraitUpsideDown
        default: lm.headingOrientation = .portrait
        }
    }

    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        if h.headingAccuracy < 0 { return } // ungültig (Kompass nicht kalibriert)
        sink?(h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading)
    }

    func locationManagerShouldDisplayHeadingCalibration(_ m: CLLocationManager) -> Bool { false }
}
