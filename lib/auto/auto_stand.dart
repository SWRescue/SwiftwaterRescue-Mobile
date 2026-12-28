// Fahrzeugdisplay (CarPlay, Android Auto): Verbindung und Einstellungen dieses Geräts. Ohne weitere Abhängigkeiten, damit auch
// Meldungen und Hintergrund-Isolate sie lesen können.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Schlüssel des Moduls beim Server
const autoModul = 'uhr_auto';

/// Ist CarPlay verbunden? Dann läuft die App auch bei gesperrtem Handy im Vordergrund weiter.
final autoVerbunden = ValueNotifier<bool>(false);

/// Rückfrage im Auto, wenn am Handy niemand antworten kann (Ausnahme zu Rang oder Ausbildung); gesetzt von carplay.dart
Future<bool> Function(String frage)? autoFrage;

/// Einstellungen je Gerät
class AutoEinstellungen {
  const AutoEinstellungen({this.nutzen = true, this.vorlesen = true, this.funk = true, this.mitbringen = true, this.fragen = false});

  static const kNutzen = 'auto_nutzen', kVorlesen = 'auto_vorlesen', kFunk = 'auto_funk', kMitbringen = 'auto_mitbringen', kFragen = 'auto_fragen';

  /// Fahrzeugdisplay nutzen; Neues sofort vorlesen; Funk mithören; «Bitte mitbringen» nach dem Annehmen vorlesen; «Fährst du selbst?» fragen
  final bool nutzen, vorlesen, funk, mitbringen, fragen;

  static AutoEinstellungen i = const AutoEinstellungen();

  bool wert(String k) => switch (k) { kNutzen => nutzen, kVorlesen => vorlesen, kFunk => funk, kMitbringen => mitbringen, _ => fragen };

  /// Frisch lesen, auch aus einem anderen Isolate
  static Future<AutoEinstellungen> laden() async {
    try {
      final m = await SharedPreferencesAsync().getAll(allowList: {kNutzen, kVorlesen, kFunk, kMitbringen, kFragen});
      bool b(String k, bool v) => m[k] is bool ? m[k]! as bool : v;
      i = AutoEinstellungen(nutzen: b(kNutzen, true), vorlesen: b(kVorlesen, true), funk: b(kFunk, true), mitbringen: b(kMitbringen, true), fragen: b(kFragen, false));
    } catch (_) {}
    return i;
  }

  static Future<void> setzen(String k, bool v) async {
    await SharedPreferencesAsync().setBool(k, v);
    await laden();
  }
}

/// Vorgaben der Organisation zum Fahrzeugdisplay
class AutoVorgaben {
  const AutoVorgaben({this.bedienung = 'wie_handy', this.auftraege = true, this.rueckzug = true, this.freieAntworten = false, this.namen = true});

  /// Aus der Antwort des Servers bzw. dem gemerkten Stand; null auf einem Server, der sie nicht kennt
  static AutoVorgaben? aus(Object? j) => j is! Map
      ? null
      : AutoVorgaben(
          bedienung: '${j['bedienung'] ?? 'wie_handy'}',
          auftraege: j['auftraege'] != false,
          rueckzug: j['rueckzug'] != false,
          freieAntworten: j['freieAntworten'] == true,
          namen: j['namen'] != false,
        );

  /// wie_handy | halterung | stand | vorlesen
  final String bedienung;
  final bool auftraege, rueckzug, freieAntworten, namen;

  Map<String, dynamic> toJson() => {'bedienung': bedienung, 'auftraege': auftraege, 'rueckzug': rueckzug, 'freieAntworten': freieAntworten, 'namen': namen};
}
