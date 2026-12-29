// Regeln zum Einsatzort (SWRescue/SwiftwaterRescue#246), ohne Oberfläche: Entwurf im Formular, Verhältnis zur {LS}, Anzeige und Meldung
// im Standardformat. Gleich wie in der Web-App, damit beide dasselbe speichern und vorschlagen.
//
// Form in der App: {'adr', 'lat', 'lon', 'obj', 'zus'}; ohne Punkt ist die Adresse Freitext.
import 'package:latlong2/latlong.dart';

import 'util.dart';

/// Woher der Punkt kommt: Nur einen selbst gesetzten Punkt (Karte, Standort) behält das Feld beim Weiterschreiben.
enum Ortsquelle { text, adresse, koordinaten, punkt }

/// Einsatzort im Formular
class Ort {
  const Ort({this.adr = '', this.p, this.quelle = Ortsquelle.text, this.obj = '', this.zus = ''});

  factory Ort.aus(J? o) {
    final p = llOf(o), adr = js(o?['adr']);
    return Ort(adr: adr, p: p, quelle: p == null ? Ortsquelle.text : (adr.isEmpty ? Ortsquelle.koordinaten : Ortsquelle.adresse), obj: js(o?['obj']), zus: js(o?['zus']));
  }

  final String adr, obj, zus;
  final LatLng? p;
  final Ortsquelle quelle;

  /// Anderer Ort, Objekt und Zusatz bleiben
  Ort mitOrt(String adr, LatLng? p, Ortsquelle quelle) => Ort(adr: adr, p: p, quelle: quelle, obj: obj, zus: zus);
  Ort mitAngaben({String? obj, String? zus}) => Ort(adr: adr, p: p, quelle: quelle, obj: obj ?? this.obj, zus: zus ?? this.zus);

  /// Verschobener Punkt. Die Adresse bleibt nur in der Nähe stehen, sonst führte sie an einen anderen Ort.
  Ort mitPunkt(LatLng neu) => mitOrt(p != null && geoDist(p!, neu) > ortAdresseBis ? '' : adr, neu, Ortsquelle.punkt);

  /// Für die Brücke; ohne jede Angabe null
  J? get inhalt {
    final a = adr.trim(), o = obj.trim(), z = zus.trim();
    if (a.isEmpty && p == null && o.isEmpty && z.isEmpty) return null;
    return {'adr': a, 'lat': p?.latitude, 'lon': p?.longitude, 'obj': o, 'zus': z};
  }
}

/// Weiter weg (Meter) gehört eine Adresse nicht mehr zum Punkt.
const ortAdresseBis = 500;

/// LS beim Start: am Einsatzort, an einem eigenen Punkt oder keine (mit Bezug: die des Bezugs)
enum LsWahl { ort, eigen, ohne }

/// Ohne eigene Wahl folgt die LS dem Einsatzort; mit Bezug gilt dessen LS, sonst verlöre die Drift ihren Ausgangspunkt.
LsWahl lsWahl(LsWahl? gewaehlt, {required bool ort, required bool bezug}) => ort ? (gewaehlt ?? (bezug ? LsWahl.ohne : LsWahl.ort)) : LsWahl.eigen;

bool _gleich(LatLng a, LatLng b) => geoDist(a, b) < 2;

/// Vorgabe für «Auch als LS setzen» im laufenden Einsatz: beim ersten Einsatzort ohne LS und solange beide am selben Punkt liegen.
/// Eine LS an anderer Stelle bleibt, damit sich das Suchgebiet nie unbemerkt verschiebt.
bool lsFolgt(LatLng? bisher, LatLng? ls) => bisher != null && ls != null ? _gleich(bisher, ls) : bisher == null && ls == null;

/// Punkt, an den die LS mit dem Einsatzort rückt; null = sie bleibt, wie sie ist.
LatLng? neueLs(bool auchLs, LatLng? punkt, LatLng? ls) => auchLs && punkt != null && !(ls != null && _gleich(punkt, ls)) ? punkt : null;

/// Koordinaten so, dass die Suche sie wieder lesen kann: «aus» und Grad/Minuten/Sekunden als WGS84 dezimal
String eingabeKoordinaten(LatLng p, String sys) => fmtC(p.latitude, p.longitude, sys == 'lv95' || sys == 'lv03' ? sys : 'wgs84');

/// Kurzer Text: Adresse, sonst Koordinaten, sonst Objekt oder Zusatz
String ortText(J? o, String sys) {
  final p = llOf(o);
  return [js(o?['adr']), if (p != null) eingabeKoordinaten(p, sys), js(o?['obj']), js(o?['zus'])].firstWhere((x) => x.isNotEmpty, orElse: () => '');
}

/// Objekt und Zusatz, soweit sie nicht schon im kurzen Text stehen
String ortRest(J? o, String sys) => {js(o?['obj']), js(o?['zus'])}.where((x) => x.isNotEmpty && x != ortText(o, sys)).join(', ');

/// Alles in einer Zeile: «Ort, Strasse Nummer, weitere Angaben»
String ortZeile(J? o, String sys) => [ortText(o, sys), ortRest(o, sys)].where((x) => x.isNotEmpty).join(', ');

/// Vorgabe der Plattform; die Organisation und jeder Einsatztyp können ein eigenes Format haben.
const meldungsformat = '{Datum} {Zeit}; {Einsatztyp}; {Gruppen}; {Adresse};';

/// Längste Meldung
const meldungMax = 500;

/// Meldung im Standardformat. Ein Teil zwischen Strichpunkten oder Kommas fällt weg, wenn alle seine Platzhalter leer sind,
/// z. B. die Adresse, solange es keinen Einsatzort gibt.
String standardmeldung(String? format, {DateTime? zeit, String typ = '', String gruppen = '', String adresse = ''}) {
  final f = (format ?? '').trim().isEmpty ? meldungsformat : format!.trim();
  String z(int n) => n.toString().padLeft(2, '0');
  final werte = {
    'Datum': zeit == null ? '' : '${z(zeit.day)}.${z(zeit.month)}.${zeit.year}',
    'Zeit': zeit == null ? '' : '${z(zeit.hour)}:${z(zeit.minute)}',
    'Einsatztyp': typ.trim(),
    'Gruppen': gruppen.trim(),
    'Adresse': adresse.trim(),
  };
  final b = StringBuffer();
  for (final teil in RegExp('[^;,]+[;,]?|[;,]').allMatches(f)) {
    var alle = 0, voll = 0;
    final neu = teil[0]!.replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) {
      final w = werte[m[1]] ?? '';
      alle++;
      if (w.isNotEmpty) voll++;
      return w;
    });
    if (alle == 0 || voll > 0) b.write(neu);
  }
  var t = b.toString().trim();
  // Fiel der letzte Teil weg, bleibt kein Trennzeichen stehen, das im Format nur dazwischen steht
  if (!RegExp(r'[;,]$').hasMatch(f)) t = t.replaceFirst(RegExp(r'[;,]$'), '');
  return t.length > meldungMax ? t.substring(0, meldungMax) : t;
}
