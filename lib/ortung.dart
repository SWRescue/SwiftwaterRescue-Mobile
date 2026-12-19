// Adaptive Ortung und Abfrage: Lange Einsätze sollen den Akku nicht leeren. Wer sich bewegt, nahe am Gewässer ist oder überwacht wird
// (Totmann, Wasserzeit; beides schaltet der Server je nach Rolle ein), meldet häufig; wer ruht, seltener und erst ab einer Distanz.
// Bei tiefem Akku (und ohne Ladekabel) wird jede Stufe sparsamer. Reine Logik ohne Plugins, damit sie sich testen lässt.
import 'dart:math' as math;

/// Ab diesem Akkustand (Prozent, ohne Laden) spart die App.
const akkuTiefSchwelle = 20;

/// Akku tief und nicht am Laden?
bool akkuTief(int? prozent, bool laedt) => prozent != null && !laedt && prozent <= akkuTiefSchwelle;

/// Stufe der Ortung im Hintergrund.
enum Ortungsstufe {
  aktiv(sendenMs: 5000, intervall: Duration(seconds: 5), distanzM: 0),
  aktivSparsam(sendenMs: 10000, intervall: Duration(seconds: 10), distanzM: 0),
  ruhig(sendenMs: 20000, intervall: Duration(seconds: 15), distanzM: 10),
  ruhigSparsam(sendenMs: 60000, intervall: Duration(seconds: 30), distanzM: 25);

  const Ortungsstufe({required this.sendenMs, required this.intervall, required this.distanzM});

  /// Mindestabstand zwischen zwei Meldungen an den Server.
  final int sendenMs;

  /// Intervall des Positionsstroms (nur Android).
  final Duration intervall;

  /// Distanzfilter des Positionsstroms in Metern (nur Android; unter iOS teilt sich die Einsatz-App den Strom).
  final int distanzM;
}

/// Stufe aus Bewegung bzw. Überwachung und Akkustand.
Ortungsstufe ortungsstufe({required bool aktiv, int? akku, bool laedt = false}) {
  final sparen = akkuTief(akku, laedt);
  if (aktiv) return sparen ? Ortungsstufe.aktivSparsam : Ortungsstufe.aktiv;
  return sparen ? Ortungsstufe.ruhigSparsam : Ortungsstufe.ruhig;
}

/// Erkennt, ob sich das Gerät bewegt: Geschwindigkeit ab 1 m/s oder mehr als 25 m vom letzten Ruhepunkt. Nach einer Bewegung bleibt es
/// 2 min aktiv, damit ein kurzer Halt nicht gleich zur seltenen Ortung führt. Die erste Position zählt als Bewegung (Beginn des Einsatzes).
class Bewegungsmelder {
  static const halteMs = 120000, schnellMs = 1.0, weitM = 25.0;

  double? _lat, _lon;
  int _bis = 0;

  void position(double lat, double lon, double speed, int jetzt) {
    if (_lat == null || speed >= schnellMs || abstandM(_lat!, _lon!, lat, lon) > weitM) {
      _lat = lat;
      _lon = lon;
      _bis = jetzt + halteMs;
    }
  }

  /// Bewegung aus einer anderen Quelle (Bewegungssensor, Gewässer in der Nähe).
  void anstossen(int jetzt) => _bis = math.max(_bis, jetzt + halteMs);

  bool aktiv(int jetzt) => jetzt < _bis;
}

/// Abstand in Metern (Haversine).
double abstandM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  double rad(double g) => g * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLon = rad(lon2 - lon1);
  final a = math.pow(math.sin(dLat / 2), 2) + math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(dLon / 2), 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// Abfrageintervall ohne Push in Sekunden, ausgehend vom eingestellten [basis]: Im Einsatz höchstens 15 s (Nachrichten und Ende kommen
/// rasch an), solange der Akku nicht tief ist; ausserhalb von Einsätzen bei tiefem Akku doppelt so lang, höchstens 60 s.
int abfrageIntervall(int basis, {required bool imEinsatz, int? akku, bool laedt = false}) {
  final sparen = akkuTief(akku, laedt);
  if (imEinsatz) return sparen ? basis : math.min(basis, 15);
  return sparen ? math.max(basis, math.min(basis * 2, 60)) : basis;
}
