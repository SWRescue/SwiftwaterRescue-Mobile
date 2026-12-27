// Suche am See: letzte Sichtung aus Peilungen, Suchkreis auf der Wasserfläche und Suchfelder. Alles rechnet das Gerät, gleich wie die
// Web-App; gemeinsame Testfälle in test/gemeinsam/suche-am-see.json. Winddrift und Vorhersage rechnet niemand.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'suchqualitaet.dart';
import 'swept.dart';
import 'util.dart';

const _mJeGrad = 111320.0;

/// Distanz in Metern ohne Rundung, wie in der Web-App ([geoDist] rundet auf ganze Meter)
double seeDistanz(LatLng a, LatLng b) {
  final s1 = math.sin(deg2rad(b.latitude - a.latitude) / 2), s2 = math.sin(deg2rad(b.longitude - a.longitude) / 2);
  final x = s1 * s1 + math.cos(deg2rad(a.latitude)) * math.cos(deg2rad(b.latitude)) * s2 * s2;
  return 2 * 6371000 * math.atan2(math.sqrt(x), math.sqrt(1 - x));
}

// ---------- Peilungen ----------

/// So weit streut die gezeigte Richtung: Kompass des Handys und das Zielen aus dem Gedächtnis zusammen.
const seeStreuungGrad = 5.0;

/// Unter diesem Winkel gelten zwei Peilungen als fast parallel; ihr Schnitt wäre reines Raten.
const seeWinkelMin = 20.0;

/// Eine geschätzte Entfernung über Wasser liegt schnell um ein Drittel daneben.
const _entfernungFehler = .3;
const _standortFehler = 10.0;

/// Weiter weg erkennt niemand eine Person; so ein Schnittpunkt ist ein Rechenrest.
const _sichtMax = 5000.0;

/// Zeigt dieselbe Person nochmals vom selben Ort, gilt die neuere Richtung.
const _gleicherOrt = 20.0;

class Peilung {
  const Peilung({required this.id, required this.name, this.titel = '', required this.von, required this.richtung, this.entfernung, this.genauigkeit, required this.zeit, this.eigene = false});

  static Peilung? ausJson(J j) {
    final lat = jd(j['lat']), lon = jd(j['lon']), r = jd(j['r']);
    if (lat == null || lon == null || r == null) return null;
    final name = js(j['name']), posten = js(j['posten']);
    return Peilung(
        id: js(j['id']), name: name, titel: posten.isEmpty ? name : posten, von: LatLng(lat, lon), richtung: r, //
        entfernung: jd(j['d']), genauigkeit: jd(j['acc']), zeit: jn(j['at']) ?? 0, eigene: jb(j['mine']));
  }

  final String id, name, titel;
  final LatLng von;

  /// Grad ab Norden im Uhrzeigersinn
  final double richtung;

  /// Geschätzte Entfernung bzw. Genauigkeit des Standorts in Metern
  final double? entfernung, genauigkeit;
  final num zeit;
  final bool eigene;
}

enum SichtungArt { punkt, geschaetzt, eine, parallel, keinSchnitt }

class Sichtung {
  const Sichtung(this.art, this.aus, [this.punkt, this.genau]);
  final SichtungArt art;

  /// Kennungen der verwendeten Peilungen
  final List<String> aus;
  final LatLng? punkt;

  /// Genauigkeit in Metern, auf 5 aufgerundet
  final int? genau;
}

List<Peilung> geltendePeilungen(Iterable<Peilung> alle) {
  final l = alle.toList()..sort((a, b) => b.zeit.compareTo(a.zeit)), r = <Peilung>[];
  for (final (i, p) in l.indexed) {
    if (!l.take(i).any((q) => q.name == p.name && seeDistanz(q.von, p.von) <= _gleicherOrt)) r.add(p);
  }
  return r;
}

/// Punkt in einer Richtung und Entfernung
LatLng seeZiel(LatLng von, double richtung, double meter) => LatLng(von.latitude + meter * math.cos(deg2rad(richtung)) / _mJeGrad,
    von.longitude + meter * math.sin(deg2rad(richtung)) / (_mJeGrad * math.cos(deg2rad(von.latitude))));

/// Winkel zwischen zwei Geraden, 0 bis 90 Grad
double _winkel(double a, double b) {
  final d = (a - b) % 180;
  return math.min(d, 180 - d);
}

double _hypot(double a, double b) => math.sqrt(a * a + b * b);

/// Letzte Sichtung: Punkt mit dem kleinsten gewichteten Abstand zu allen Richtungen. Näher Stehende zählen mehr, weil der Fehler der Richtung
/// mit der Entfernung wächst. Fast parallele Richtungen ergeben nur zusammen mit einer geschätzten Entfernung einen Punkt.
Sichtung? sichtungAus(Iterable<Peilung> alle) {
  final l = geltendePeilungen(alle);
  if (l.isEmpty) return null;
  final aus = [for (final p in l) p.id];
  var spreizung = 0.0;
  for (final (i, a) in l.indexed) {
    for (final b in l.skip(i + 1)) {
      spreizung = math.max(spreizung, _winkel(a.richtung, b.richtung));
    }
  }
  final parallel = spreizung < seeWinkelMin;
  final mitWeg = parallel ? [for (final p in l) if ((p.entfernung ?? 0) > 0) p] : const <Peilung>[];
  if (parallel && mitWeg.isEmpty) return Sichtung(l.length == 1 ? SichtungArt.eine : SichtungArt.parallel, aus);

  // Ebene in Metern um den ersten Standort
  final o = l.first.von, k = math.cos(deg2rad(o.latitude));
  final eben = [
    for (final p in l)
      (p: p, x: (p.von.longitude - o.longitude) * k * _mJeGrad, y: (p.von.latitude - o.latitude) * _mJeGrad, dx: math.sin(deg2rad(p.richtung)), dy: math.cos(deg2rad(p.richtung))),
  ];
  var px = 0.0, py = 0.0, ka = 0.0, kb = 0.0, kc = 0.0, rest = 0.0;
  // Die Entfernung bestimmt das Gewicht und umgekehrt; nach wenigen Durchgängen steht der Punkt still
  for (var runde = 0; runde < 6; runde++) {
    var a = 0.0, b = 0.0, c = 0.0, u = 0.0, v = 0.0;
    void zeile(double nx, double ny, double soll, double sigma) {
      final g = 1 / (sigma * sigma);
      a += g * nx * nx;
      b += g * nx * ny;
      c += g * ny * ny;
      u += g * nx * soll;
      v += g * ny * soll;
    }

    double quer(Peilung p, double x, double y) {
      final weg = runde > 0 ? _hypot(px - x, py - y) : (p.entfernung ?? mitWeg.firstOrNull?.entfernung ?? 200);
      return _hypot(p.genauigkeit ?? _standortFehler, weg * math.tan(deg2rad(seeStreuungGrad)));
    }

    for (final e in eben) {
      zeile(-e.dy, e.dx, -e.dy * e.x + e.dx * e.y, quer(e.p, e.x, e.y));
      if (mitWeg.contains(e.p)) {
        final weg = e.p.entfernung!;
        zeile(e.dx, e.dy, e.dx * e.x + e.dy * e.y + weg, math.max(_standortFehler, weg * _entfernungFehler));
      }
    }
    final det = a * c - b * b;
    if (!(det > 0)) return Sichtung(SichtungArt.parallel, aus);
    // Die Gewichte der Reste gelten für den Punkt dieses Durchgangs, darum erst nach dem Setzen rechnen
    px = (c * u - b * v) / det;
    py = (a * v - b * u) / det;
    ka = c / det;
    kb = -b / det;
    kc = a / det;
    rest = 0;
    for (final e in eben) {
      final q = (-e.dy * (px - e.x) + e.dx * (py - e.y)) / quer(e.p, e.x, e.y);
      rest += q * q;
    }
  }
  final vorne = eben.every((e) {
    final weg = (px - e.x) * e.dx + (py - e.y) * e.dy;
    return weg > 0 && weg <= _sichtMax;
  });
  if (!vorne) return Sichtung(SichtungArt.keinSchnitt, aus);
  // Längste Achse der Streuung; widersprechen sich drei oder mehr Richtungen, wird sie entsprechend grösser
  final s = (ka + kc) / 2, d = _hypot((ka - kc) / 2, kb);
  final streuung = math.sqrt(s + d) * math.sqrt(math.max(1, rest / math.max(1, eben.length - 2)));
  return Sichtung(parallel ? SichtungArt.geschaetzt : SichtungArt.punkt, aus, LatLng(o.latitude + py / _mJeGrad, o.longitude + px / (k * _mJeGrad)), ((streuung / 5) - 1e-9).ceil() * 5); // Rechenreste runden nicht auf
}

// ---------- Suchkreis ----------

/// Auswahl für den Radius in Metern; andere Werte gibt die Leitung ein.
const seeRadien = [50, 100, 150, 300];
const seeRadiusMin = 10, seeRadiusMax = 10000;

/// So nah am Ufer gilt eine Stelle noch als am See
const _uferM = 30.0;

class Seeflaeche {
  const Seeflaeche(this.name, this.ringe);
  final String? name;

  /// Der erste Ring ist das Ufer, weitere sind Inseln.
  final List<List<LatLng>> ringe;

  static List<Seeflaeche> liste(Object? l) => [
        for (final f in jl(l)) Seeflaeche(js(f['name']).isEmpty ? null : js(f['name']), [for (final r in (f['ringe'] as List? ?? const [])) seeRing(r)]),
      ];

  bool enthaelt(LatLng p) => ringe.isNotEmpty && inPoly(p, ringe.first) && !ringe.skip(1).any((insel) => inPoly(p, insel));

  /// Abstand zur Fläche in Metern; 0 = auf dem Wasser
  double abstand(LatLng p) {
    if (enthaelt(p)) return 0;
    var best = double.infinity;
    for (final r in ringe) {
      for (var i = 0; i < r.length; i++) {
        best = math.min(best, sweptLot(r[i], r[(i + 1) % r.length], p).d);
      }
    }
    return best;
  }
}

/// Punkte [[Breite, Länge], …]
List<LatLng> seeRing(Object? l) => [
      for (final p in (l is List ? l : const []).whereType<List>())
        if (p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

List<LatLng> kreisring(LatLng m, double radius, [int ecken = 72]) => [for (var i = 0; i < ecken; i++) seeZiel(m, 360 * i / ecken, radius)];

/// Ring auf einen konvexen Ring beschnitten (Sutherland–Hodgman); leer, wenn nichts übrig bleibt
List<LatLng> beschneiden(List<LatLng> ring, List<LatLng> konvex) {
  var r = ring;
  // Umlaufsinn des Schnittrings, damit «innen» unabhängig davon stimmt
  var flaeche = 0.0;
  for (var i = 0; i < konvex.length; i++) {
    final a = konvex[i], b = konvex[(i + 1) % konvex.length];
    flaeche += a.longitude * b.latitude - b.longitude * a.latitude;
  }
  for (var i = 0; i < konvex.length && r.isNotEmpty; i++) {
    final a = konvex[i], b = konvex[(i + 1) % konvex.length], neu = <LatLng>[];
    double seite(LatLng p) => flaeche.sign * ((b.longitude - a.longitude) * (p.latitude - a.latitude) - (b.latitude - a.latitude) * (p.longitude - a.longitude));
    for (var j = 0; j < r.length; j++) {
      final p = r[j], q = r[(j + 1) % r.length], sp = seite(p), sq = seite(q);
      if (sp >= 0) neu.add(p);
      if ((sp >= 0) != (sq >= 0)) {
        final t = sp / (sp - sq);
        neu.add(LatLng(p.latitude + t * (q.latitude - p.latitude), p.longitude + t * (q.longitude - p.longitude)));
      }
    }
    r = neu;
  }
  return r;
}

/// Suchkreis nur auf dem Wasser: je Fläche das Ufer und die Inseln darin; ohne bekannte Fläche der ganze Kreis
List<List<List<LatLng>>> kreisAufWasser(LatLng m, double radius, List<Seeflaeche>? flaechen) {
  final kreis = kreisring(m, radius);
  if (flaechen == null || flaechen.isEmpty) return [[kreis]];
  return [
    for (final f in flaechen)
      if ([for (final r in f.ringe) beschneiden(r, kreis)] case final r when r.isNotEmpty && r.first.length >= 3) [for (final x in r) if (x.length >= 3) x],
  ];
}

// ---------- Suchfelder ----------

const seeFeldM = 50.0;

/// So viele Felder trägt die Karte; ein grösserer Kreis ist keine Absuche in Feldern mehr.
const seeFelderMax = 2500;
const _dLat = seeFeldM / _mJeGrad;
double _dLon(int zeile) => seeFeldM / (_mJeGrad * math.cos(deg2rad((zeile + .5) * _dLat)));

/// Schlüssel des Felds an einer Stelle: ein festes Raster, damit alle Geräte dieselben Felder meinen, auch wenn die {LS} wandert
String feldschluessel(LatLng p) {
  final zeile = (p.latitude / _dLat).floor();
  return 'f:$zeile:${(p.longitude / _dLon(zeile)).floor()}';
}

class Suchfeld {
  Suchfeld(this.k, this.mitte, this.ecken);
  final String k;
  final LatLng mitte;
  final List<LatLng> ecken;

  /// Zeit der letzten Suche (Unix-Sekunden); null = offen
  num? at;

  /// Index der Stufe; null = offen oder ohne Bewertung
  int? stufe;
}

Suchfeld _feld(int zeile, int spalte) {
  final b = _dLon(zeile), s = zeile * _dLat, w = spalte * b;
  return Suchfeld('f:$zeile:$spalte', LatLng(s + _dLat / 2, w + b / 2), [LatLng(s, w), LatLng(s, w + b), LatLng(s + _dLat, w + b), LatLng(s + _dLat, w)]);
}

/// Suchkreis am See mit den Flächen, auf denen er gilt
typedef Seekreis = ({LatLng mitte, double radius, List<Seeflaeche>? flaechen});

/// Felder, deren Mitte im Kreis und auf dem Wasser liegt; null bei zu vielen
List<Suchfeld>? felderIm(Iterable<Seekreis> kreise) {
  final r = <String, Suchfeld>{};
  for (final (mitte: m, :radius, :flaechen) in kreise) {
    if (math.pi * radius * radius / (seeFeldM * seeFeldM) > seeFelderMax) return null;
    final n = (radius / seeFeldM).ceil() + 1, z0 = (m.latitude / _dLat).floor();
    for (var z = z0 - n; z <= z0 + n; z++) {
      final s0 = (m.longitude / _dLon(z)).floor();
      for (var s = s0 - n; s <= s0 + n; s++) {
        final f = _feld(z, s);
        if (!r.containsKey(f.k) && seeDistanz(f.mitte, m) <= radius && (flaechen == null || flaechen.isEmpty || flaechen.any((w) => w.enthaelt(f.mitte)))) r[f.k] = f;
      }
    }
  }
  return r.values.toList();
}

/// Stand der Felder: abgesucht durch die Spur auf dem Wasser, einen erledigten Auftrag im Wasser oder von Hand. Ein Punkt am Ufer zählt nicht,
/// von dort sieht man nicht unter die Oberfläche. Die Suchqualität rechnet wie an den Ufern.
void suchfelderRechnen(List<Suchfeld> felder, Iterable<SqPunkt> punkte, Map<String, SqMarke> marken, Iterable<Durchgang> auftraege, double sicht, Suchbewertung? b, List<Seeflaeche>? flaechen) {
  final umkreis = math.max(seeFeldM / 2, sicht);
  final raster = SwGrid<SqPunkt>(flaechen == null || flaechen.isEmpty ? punkte : punkte.where((p) => flaechen.any((f) => f.enthaelt(p.p))), (x) => x.p);
  final imWasser = [for (final a in auftraege) if (a.linie.length > 1 && a.seiten.contains('w')) a];
  bool trifft(Durchgang a, LatLng m) {
    for (var i = 1; i < a.linie.length; i++) {
      if (sweptLot(a.linie[i - 1], a.linie[i], m).d <= umkreis) return true;
    }
    return false;
  }

  for (final f in felder) {
    final marke = marken[f.k], reset = marke == null ? null : (marke.abgesucht ? marke.zurueckgesetzt : marke.zeit);
    final nahe = [for (final p in raster.near([f.mitte], umkreis)) if (seeDistanz(p.p, f.mitte) <= umkreis) p];
    final treffer = [for (final a in imWasser) if (trifft(a, f.mitte)) a];
    final an = marke != null && marke.abgesucht;
    final zuletzt = [for (final p in nahe) p.zeit, for (final a in treffer) a.zeit, if (an) marke.zeit].where((t) => reset == null || t > reset);
    f.at = zuletzt.isEmpty ? null : zuletzt.reduce(math.max);
    final werte = b == null
        ? const <num>[]
        : sqDurchgaenge(b, [...treffer, if (an) ...marke.angaben], [for (final p in nahe) ...[p.zeit, ...p.frueher], if (an) ...[marke.zeit, ...marke.frueher]], reset);
    f.stufe = werte.isEmpty ? null : b!.stufe(sqGesamt(werte));
  }
}

({int abgesucht, int gesamt, int prozent})? felderstand(List<Suchfeld> felder) {
  if (felder.isEmpty) return null;
  final n = felder.where((f) => f.at != null).length;
  return (abgesucht: n, gesamt: felder.length, prozent: (100 * n / felder.length).round());
}

// ---------- Lage am See ----------

/// Seeflächen um eine Stelle am See; [flaechen] null, wenn keine bekannt ist, [drin], wenn die Stelle auf dem Wasser liegt
typedef Seestand = ({List<Seeflaeche>? flaechen, bool drin});

/// Ob eine Stelle am See liegt: zuerst das von Hand gezeichnete Wassergebiet, dann die geladenen Flächen, zuletzt die Angabe des Dienstes.
/// Ein Dienst am Fluss rechnet nie mit dem See.
Seestand? seestand(LatLng q, J? dienst, List<Seeflaeche>? geladen) {
  if (dienst != null && dienst['gew'] != 'see') return null;
  final gebiet = seeRing(jm(dienst?['karte'] ?? const {})['gebiet']);
  for (final l in [if (gebiet.length >= 3) [Seeflaeche(null, [gebiet])], geladen ?? const <Seeflaeche>[]]) {
    final d = l.fold(double.infinity, (m, f) => math.min(m, f.abstand(q)));
    if (d <= _uferM) return (flaechen: l, drin: d == 0);
  }
  return dienst == null ? null : (flaechen: null, drin: true);
}

/// Ausschnitt für die Abfrage der Seeflächen, auf ein grobes Raster gelegt, damit eine wandernde {LS} nicht jedes Mal neu lädt
({double sued, double west, double nord, double ost}) seeausschnitt(LatLng q) {
  const raster = .05, rand = .03;
  double r2(double x) => (x * 100).round() / 100;
  double ab(double x) => r2((x / raster).floor() * raster);
  double auf(double x) => r2((x / raster).ceil() * raster);
  return (sued: ab(q.latitude - rand), west: ab(q.longitude - rand), nord: auf(q.latitude + rand), ost: auf(q.longitude + rand));
}
