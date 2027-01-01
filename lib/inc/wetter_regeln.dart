// Regeln zu Regenradar, Regenprognose und Blitzgebieten (Gegenstück zu wetterebenen.ts und wetter-teile.ts der Web-App, gleich halten):
// Zeitpunkte und Stellen der Leiste «Verlauf und Prognose», Alter der Daten, Aussage zur nächsten Stunde. Ohne Oberfläche.
import 'dart:math' as math;

import 'util.dart';

const wetterArten = ['regen', 'blitze'];

/// Ab diesem Alter in Minuten gilt ein Stand als veraltet, nach einer Stunde zeigt ihn die Karte nicht mehr.
const _veraltetAb = {'regen': 15, 'blitze': 25};
const _ausgeblendetAb = 60;

/// Ab hier ist Regen auf der Karte sichtbar (mm/h)
const _nass = 0.2;

/// Deckkraft in Prozent; ohne Wahl die Vorgabe
int wetterDeckkraft(num? v) => v == null || !v.isFinite ? 62 : v.round().clamp(20, 100);

/// Zeit des Servers (ISO 8601); null, wenn sie fehlt oder unlesbar ist
DateTime? wetterZeit(Object? z) => z == null ? null : DateTime.tryParse('$z');

/// Uhrzeit dieses Geräts ohne Sekunden
String wetterUhr(Object? z) {
  final d = (z is DateTime ? z : wetterZeit(z))?.toLocal();
  return d == null ? '–' : '${'${d.hour}'.padLeft(2, '0')}:${'${d.minute}'.padLeft(2, '0')}';
}

/// Gemessen, vom Server aus dem Radar berechnet (nächste Stunde) oder Stundenprognose
enum Zeitart { gemessen, berechnet, prognose }

/// Ein Zeitpunkt der Leiste. [zeit] bleibt so, wie der Server sie nennt; [stand] ist beim Berechneten die Zeit des Radarbilds,
/// aus dem es stammt; [versatz] in Minuten zur neusten Messung.
typedef Wetterzeit = ({String zeit, Zeitart art, String? stand, int versatz});

/// Zeitpunkte der Leiste, ältester zuerst; Berechnetes und Prognosen schliessen an die neuste Messung an.
List<Wetterzeit> wetterzeiten(J? v, String? neuste) {
  if (v == null) return const [];
  List<String> zeiten(String k) => [for (final z in v[k] as List? ?? const []) if (wetterZeit(z) != null) '$z'];
  final gemessen = zeiten('gemessen');
  final bezug = wetterZeit(neuste) ?? wetterZeit(gemessen.lastOrNull) ?? wetterZeit(v['prognoseStand']);
  if (bezug == null) return const [];
  Wetterzeit als(String z, Zeitart art, [String? stand]) => (zeit: z, art: art, stand: stand, versatz: (wetterZeit(z)!.difference(bezug).inSeconds / 60).round());
  return [
    for (final z in gemessen) als(z, Zeitart.gemessen),
    for (final z in zeiten('berechnet')) als(z, Zeitart.berechnet, gemessen.lastOrNull),
    for (final z in zeiten('prognose')) als(z, Zeitart.prognose),
  ].where((z) => z.versatz >= -360 && z.versatz <= 420).toList();
}

/// Stützpunkte der Leiste: Versatz in Minuten und Stelle in Prozent. Die nächste Stunde hat am meisten Platz.
const _leiste = [(-360.0, 0.0), (0.0, 40.0), (60.0, 70.0), (360.0, 100.0)];

double _umgerechnet(double wert, bool zurueck) {
  double von((double, double) p) => zurueck ? p.$2 : p.$1;
  double nach((double, double) p) => zurueck ? p.$1 : p.$2;
  final w = wert.clamp(von(_leiste.first), von(_leiste.last)).toDouble();
  final i = (_leiste.indexWhere((p) => w <= von(p)) - 1).clamp(0, 2), a = _leiste[i], b = _leiste[i + 1];
  return nach(a) + (w - von(a)) / (von(b) - von(a)) * (nach(b) - nach(a));
}

/// Stelle auf der Leiste in Prozent zu einem Versatz in Minuten
double leistenstelle(num versatz) => _umgerechnet(versatz.toDouble(), false);

/// Versatz in Minuten zu einer Stelle auf der Leiste in Prozent
double leistenversatz(num stelle) => _umgerechnet(stelle.toDouble(), true);

/// Index des Zeitpunkts, der einem Versatz am nächsten liegt; −1 ohne Zeitpunkte
int naechsterIndex(List<Wetterzeit> zeiten, num versatz) {
  var best = -1;
  for (var i = 0; i < zeiten.length; i++) {
    if (best < 0 || (zeiten[i].versatz - versatz).abs() < (zeiten[best].versatz - versatz).abs()) best = i;
  }
  return best;
}

enum Frische { frisch, veraltet, keine }

/// Zustand eines Stands zur aktuellen Uhrzeit
Frische wetterFrische(String art, Object? zeit, DateTime jetzt) {
  final z = wetterZeit(zeit);
  if (z == null) return Frische.keine;
  final alter = jetzt.difference(z);
  if (alter > const Duration(minutes: _ausgeblendetAb)) return Frische.keine;
  return alter > Duration(minutes: _veraltetAb[art]!) ? Frische.veraltet : Frische.frisch;
}

/// Aussage zur nächsten Stunde am Einsatzort: «Regen ab etwa 15:20, am stärksten um 15:45»; ohne Berechnung null
String? regenausblick(J o) {
  final n = jl(o['naechste']);
  if (n.isEmpty) return null;
  final werte = [for (final x in n) jd(x['mmH']) ?? 0], hoch = werte.reduce(math.max), stark = wetterUhr(n[werte.indexOf(hoch)]['zeit']);
  final jetzt = jd(o['jetztMmH']) ?? 0;
  if (jetzt < _nass) {
    final erster = werte.indexWhere((w) => w >= _nass);
    if (erster < 0) return 'In der nächsten Stunde kein Regen in Sicht';
    final ab = wetterUhr(n[erster]['zeit']);
    return werte.indexOf(hoch) == erster ? 'Regen ab etwa $ab' : 'Regen ab etwa $ab, am stärksten um $stark';
  }
  final danach = werte.lastIndexWhere((w) => w >= _nass) + 1;
  if (danach < werte.length) return 'Regen bis etwa ${wetterUhr(n[danach]['zeit'])}';
  return hoch > jetzt ? 'Regen hält an, am stärksten um $stark' : 'Regen hält in der nächsten Stunde an';
}

/// Farbe der Karte zu einer Regenrate (Stufen des Servers, aufsteigend)
String regenfarbe(List<J> stufen, num mmH) => js(stufen.where((s) => mmH >= (jn(s['ab']) ?? 0)).lastOrNull?['farbe'] ?? stufen.firstOrNull?['farbe'] ?? '#a6d8f5');
