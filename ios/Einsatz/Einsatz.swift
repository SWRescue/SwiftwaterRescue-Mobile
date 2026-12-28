import ActivityKit
import SwiftUI
import WidgetKit

// Live-Aktivität des laufenden Einsatzes: Sperrbildschirm, Dynamic Island und Dashboard von CarPlay. Nur Anzeige.
// Der Typ steht gleich nochmals im Plugin sw_sys (LiveAnzeige.swift): ActivityKit verbindet beide über seinen Namen.
struct EinsatzAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var code: String?
    var status: String?
    var ziel: String?
    var eintreffen: Double? // Unix-Sekunden
    var zusagen: Int
  }

  var konto: String
  var einsatz: String
  var titel: String
  var textZiel: String
  var textEintreffen: String
  var textDabei: String
}

/// Ein WidgetBundle kennt kein «sonst» zu einer iOS-Version, darum entscheidet der Start der Erweiterung
@main
enum Start {
  @MainActor
  static func main() {
    if #available(iOS 18.0, *) {
      ErweiterungMitAuto.main()
    } else {
      Erweiterung.main()
    }
  }
}

struct Erweiterung: WidgetBundle {
  var body: some Widget { EinsatzAnzeige() }
}

/// Mit eigener Form für das Dashboard von CarPlay
@available(iOS 18.0, *)
struct ErweiterungMitAuto: WidgetBundle {
  var body: some Widget { EinsatzAnzeigeKlein() }
}

struct EinsatzAnzeige: Widget {
  var body: some WidgetConfiguration { konfiguration { GrosseAnsicht(k: $0) } }
}

@available(iOS 18.0, *)
struct EinsatzAnzeigeKlein: Widget {
  var body: some WidgetConfiguration {
    konfiguration { Ansicht(k: $0) }.supplementalActivityFamilies([.small])
  }
}

private typealias Kontext = ActivityViewContext<EinsatzAttributes>
private let orange = Color(red: 1, green: 0.62, blue: 0.11)

private func konfiguration<Inhalt: View>(@ViewBuilder _ sperrbildschirm: @escaping (Kontext) -> Inhalt) -> ActivityConfiguration<EinsatzAttributes> {
  ActivityConfiguration(for: EinsatzAttributes.self) { k in
    sperrbildschirm(k)
  } dynamicIsland: { k in
    DynamicIsland {
      DynamicIslandExpandedRegion(.leading) { Zeichen() }
      DynamicIslandExpandedRegion(.center) { Text(k.attributes.titel).font(.headline).lineLimit(1) }
      DynamicIslandExpandedRegion(.trailing) { Ankunft(k: k) }
      DynamicIslandExpandedRegion(.bottom) { Zeilen(k: k) }
    } compactLeading: {
      Zeichen()
    } compactTrailing: {
      Ankunft(k: k)
    } minimal: {
      Zeichen()
    }
  }
}

private struct Zeichen: View {
  var body: some View { Image(systemName: "water.waves").foregroundStyle(orange) }
}

/// Uhrzeit des Eintreffens; sie bleibt richtig, auch wenn lange keine Nachricht kommt
private struct Ankunft: View {
  let k: Kontext
  var body: some View {
    if let t = k.state.eintreffen {
      Text(Date(timeIntervalSince1970: t), style: .time).monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 60)
    }
  }
}

private struct Zeilen: View {
  let k: Kontext
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if let z = k.state.ziel { Text("\(k.attributes.textZiel): \(z)").lineLimit(1) }
      HStack {
        if let s = k.state.status { Text(s).foregroundStyle(orange).lineLimit(1) }
        Spacer(minLength: 8)
        Text("\(k.state.zusagen) \(k.attributes.textDabei)").foregroundStyle(.secondary)
      }
    }
    .font(.subheadline)
  }
}

private struct GrosseAnsicht: View {
  let k: Kontext
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline) {
        Zeichen()
        Text(k.attributes.titel).font(.headline).lineLimit(1)
        Spacer(minLength: 8)
        if k.state.eintreffen != nil {
          Text(k.attributes.textEintreffen).font(.caption).foregroundStyle(.secondary)
          Ankunft(k: k).font(.headline)
        }
      }
      Zeilen(k: k)
    }
    .padding()
  }
}

@available(iOS 18.0, *)
private struct Ansicht: View {
  @Environment(\.activityFamily) private var form
  let k: Kontext
  var body: some View {
    if form == .small {
      VStack(alignment: .leading, spacing: 2) {
        HStack {
          Zeichen()
          Text(k.state.status ?? k.attributes.titel).font(.headline).lineLimit(1)
          Spacer(minLength: 4)
          Ankunft(k: k)
        }
        if let z = k.state.ziel { Text(z).font(.subheadline).lineLimit(1) }
      }
      .padding(8)
    } else {
      GrosseAnsicht(k: k)
    }
  }
}
