import ActivityKit
import Flutter
import Foundation

// Live-Aktivität des laufenden Einsatzes (Aufruf: lib/auto/live.dart). Gezeichnet wird sie in der Erweiterung ios/Einsatz.
// ActivityKit findet sie über den Namen des Typs: EinsatzAttributes steht dort gleich nochmals. ContentState ist der Vertrag mit dem
// Server, der die Anzeige über Push nachführt (content-state).
@available(iOS 16.2, *)
struct EinsatzAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var code: String?
        var status: String?
        var ziel: String?
        var eintreffen: Double? // Unix-Sekunden; bewusst keine Date, sie zählt in JSON ab 2001
        var zusagen: Int
    }

    var konto: String
    var einsatz: String
    var titel: String
    // Beschriftungen in der Sprache der App
    var textZiel: String
    var textEintreffen: String
    var textDabei: String
}

@available(iOS 16.2, *)
enum LiveAnzeige {
    private static let merker = "sw_live_einsatz" // je Konto der Einsatz, für den die Anzeige schon lief
    private typealias Aktivitaet = Activity<EinsatzAttributes>

    /// Mit «einsatz»: starten oder nachführen. Ohne: die Anzeigen dieses Kontos beenden.
    /// Ergebnis: token (für den Push des Servers, kommt erst kurz nach dem Start) und beendet ([{einsatz, token}])
    static func setzen(_ args: [String: Any], _ result: @escaping FlutterResult) {
        Task { @MainActor in
            let konto = args["konto"] as? String ?? "", einsatz = args["einsatz"] as? String
            var beendet: [[String: String]] = []
            var lauf: Aktivitaet?
            for a in Aktivitaet.activities where a.attributes.konto == konto && (a.activityState == .active || a.activityState == .stale) {
                if a.attributes.einsatz == einsatz, lauf == nil {
                    lauf = a
                    continue
                }
                if let t = hex(a.pushToken) { beendet.append(["einsatz": a.attributes.einsatz, "token": t]) }
                await a.end(nil, dismissalPolicy: .immediate)
            }
            var gelaufen = UserDefaults.standard.dictionary(forKey: merker) as? [String: String] ?? [:]
            guard let einsatz, let stand = args["stand"] as? [String: Any] else {
                gelaufen[konto] = nil
                UserDefaults.standard.set(gelaufen, forKey: merker)
                result(["beendet": beendet])
                return
            }
            let inhalt = ActivityContent(
                state: EinsatzAttributes.ContentState(
                    code: stand["code"] as? String, status: stand["status"] as? String, ziel: stand["ziel"] as? String,
                    eintreffen: (stand["eintreffen"] as? NSNumber)?.doubleValue, zusagen: stand["zusagen"] as? Int ?? 0),
                staleDate: nil)
            if let lauf {
                if lauf.content.state != inhalt.state { await lauf.update(inhalt) }
            } else if gelaufen[konto] != einsatz, ActivityAuthorizationInfo().areActivitiesEnabled {
                // Weggewischt bleibt weg; im Hintergrund erlaubt iOS den Start nicht, dann klappt es beim nächsten Öffnen
                let texte = args["texte"] as? [String: String] ?? [:]
                lauf = try? Aktivitaet.request(
                    attributes: EinsatzAttributes(
                        konto: konto, einsatz: einsatz, titel: args["titel"] as? String ?? "", textZiel: texte["ziel"] ?? "",
                        textEintreffen: texte["eintreffen"] ?? "", textDabei: texte["dabei"] ?? ""),
                    content: inhalt, pushType: .token)
                if lauf != nil {
                    gelaufen[konto] = einsatz
                    UserDefaults.standard.set(gelaufen, forKey: merker)
                }
            }
            for _ in 0..<12 where lauf != nil && lauf?.pushToken == nil { try? await Task.sleep(nanoseconds: 250_000_000) }
            var antwort: [String: Any] = ["beendet": beendet]
            if let t = hex(lauf?.pushToken) { antwort["token"] = t }
            result(antwort)
        }
    }

    private static func hex(_ d: Data?) -> String? { d?.map { String(format: "%02x", $0) }.joined() }
}
