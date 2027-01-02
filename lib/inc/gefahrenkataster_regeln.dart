// Gefahrenkataster (SWRescue/SwiftwaterRescue#402): Beurteilung einer Stelle beim jetzigen Messwert und was daraus für Karte,
// Flussdistanz und Abfangplan folgt. Server und Web-App rechnen gleich: Die gemeinsamen Testfälle stehen in
// test/gemeinsam/stellenbeurteilung.json. Das Gerät rechnet selbst, damit ein Messwert auch ohne Verbindung veraltet.
// Eine Stelle ist ein fester Standort mit «stelle» (Form der neuen API). «Ungefährlich» gibt es bewusst nicht.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'util.dart';

/// Ein älterer Messwert gilt als veraltet.
const stelleGueltig = Duration(minutes: 60);

/// So weit darf eine Messzeit wegen ungenauer Uhren in der Zukunft liegen.
const stelleUhrtoleranz = Duration(minutes: 5);

const stellengruppen = {'Gefahr': 'Gefahr', 'Zugang': 'Zugang'};

/// Arten je Gruppe, in der Reihenfolge der Auswahl
const stellenarten = {
  'Gefahr': {'wehr': 'Wehr', 'siphon': 'Siphon', 'verklausung': 'Verklausung', 'unterspuelung': 'Unterspülung', 'bauwerk': 'Bauwerk', 'andere': 'Andere Gefahr'},
  'Zugang': {'einstieg': 'Einstieg', 'ausstieg': 'Ausstieg', 'bootseinwasserung': 'Bootseinwasserung', 'sicherungsplatz': 'Sicherungsplatz'},
};
const stellenufer = {'Links': 'linkes Ufer', 'Rechts': 'rechtes Ufer', 'Beide': 'beide Ufer'};
const stellenurteile = {
  'NichtBeurteilt': 'nicht beurteilt',
  'Gefaehrlich': 'gefährlich',
  'Lebensgefaehrlich': 'lebensgefährlich',
  'Benutzbar': 'benutzbar',
  'Schwierig': 'schwierig',
  'NichtBenutzbar': 'nicht benutzbar',
};
const vorschlagszustaende = {'Vorgeschlagen': 'vorgeschlagen', 'Freigegeben': 'genehmigt', 'Abgelehnt': 'abgelehnt'};

const _strenge = {'NichtBeurteilt': 0, 'Gefaehrlich': 1, 'Lebensgefaehrlich': 2, 'Benutzbar': 1, 'Schwierig': 2, 'NichtBenutzbar': 3};

String stellenart(Object? gruppe, Object? art) => stellenarten[gruppe]?[art] ?? js(art);

/// So auffällig zeigt die Karte eine Stelle
enum Stellenton { info, gut, warnung, ernst }

class Stellenurteil {
  const Stellenurteil(this.beurteilung, this.grund, [this.ab]);
  final String beurteilung;

  /// Immer, Gemessen, Geschaetzt oder OhneMesswert
  final String grund;

  /// Untere Grenze der geltenden Stufe; null ohne Stufen, ohne Messwert oder unter der ersten Stufe
  final double? ab;

  Stellenton get ton => switch (beurteilung) {
        'Lebensgefaehrlich' || 'NichtBenutzbar' => Stellenton.ernst,
        'Gefaehrlich' || 'Schwierig' => Stellenton.warnung,
        'Benutzbar' => Stellenton.gut,
        _ => Stellenton.info,
      };
}

Stellenurteil stelleBeurteilen(J stelle, DateTime jetzt) {
  final stufen = [
    for (final x in jl(stelle['stufen']))
      if (jd(x['ab']) case final ab?) (ab: ab, beurteilung: js(x['beurteilung'])),
  ];
  if (stufen.isEmpty) return Stellenurteil(js(stelle['beurteilung']).isEmpty ? 'NichtBeurteilt' : js(stelle['beurteilung']), 'Immer');
  final m = jm(stelle['messwert']), wert = jd(m['wert']), zeit = DateTime.tryParse(js(m['zeit']));
  final alter = zeit == null ? null : jetzt.difference(zeit);
  if (wert == null || !wert.isFinite || alter == null || alter > stelleGueltig || alter < -stelleUhrtoleranz) {
    final streng = stufen.reduce((a, b) => (_strenge[b.beurteilung] ?? 0) > (_strenge[a.beurteilung] ?? 0) ? b : a);
    return Stellenurteil(streng.beurteilung, 'OhneMesswert');
  }
  // Unter der ersten Stufe ist die Stelle nicht beurteilt, nie «ungefährlich»
  ({double ab, String beurteilung})? gilt;
  for (final x in stufen) {
    if (x.ab <= wert && (gilt == null || x.ab > gilt.ab)) gilt = x;
  }
  return Stellenurteil(gilt?.beurteilung ?? 'NichtBeurteilt', jb(m['geschaetzt']) ? 'Geschaetzt' : 'Gemessen', gilt?.ab);
}

/// Jetzige Beurteilung eines festen Standorts; null, wenn er nicht im Kataster steht
Stellenurteil? stellenurteil(J place, [DateTime? jetzt]) => place['stelle'] is Map ? stelleBeurteilen(jm(place['stelle']), jetzt ?? DateTime.now()) : null;

bool istGefahr(J place) => jm(place['stelle'])['gruppe'] == 'Gefahr';

/// Gefahr, die beim jetzigen Messwert als gefährlich oder lebensgefährlich gilt
bool jetztGefaehrlich(J place, Stellenurteil? u) => istGefahr(place) && u != null && u.beurteilung != 'NichtBeurteilt';

/// Kurzer Text einer Beurteilung; der Grund steht dabei, wenn sie nicht auf einer Messung beruht
List<String> urteilTexte(Stellenurteil u) => [
      stellenurteile[u.beurteilung] ?? u.beurteilung,
      if (u.grund == 'OhneMesswert') 'kein aktueller Messwert',
      if (u.grund == 'Geschaetzt') 'geschätzt',
    ];

/// Zahl ohne überflüssige Nullen, höchstens zwei Nachkommastellen
String _zahl(num v) {
  final t = v.toStringAsFixed(2);
  return t.replaceFirst(RegExp(r'\.?0+$'), '');
}

/// Messwert in der Messgrösse der Stufen; die drei Messgrössen lassen sich nicht umrechnen
String stellenwert(Object? messgroesse, num wert) => switch (messgroesse) {
      'Pegel' => '${_zahl(wert)} m',
      'PegelMeereshoehe' => '${_zahl(wert)} m ü. M.',
      _ => '${_zahl(wert)} m³/s',
    };

/// Höchster Abstand eines festen Standorts vom Weg, damit die Flussdistanz vor ihm warnt
const amWegM = 60.0;

/// Fester Standort am Weg. [wirkung]: Warnung oder Sperre der Verwaltung, null bei einer Gefahr des Katasters ohne sie.
class Wegwarnung {
  const Wegwarnung(this.place, this.wirkung, this.urteil);
  final J place;
  final String? wirkung;
  final Stellenurteil? urteil;
}

double _abstand(LatLng a, LatLng b, LatLng p) {
  const ky = 111320.0;
  final kx = ky * math.cos(p.latitude * math.pi / 180), ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
  final dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
  final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0), ox = ax + t * dx, oy = ay + t * dy;
  return math.sqrt(ox * ox + oy * oy);
}

/// Der Weg führt höchstens [amWegM] an [punkte] vorbei oder durch die Fläche
bool _amWeg(List<LatLng> punkte, bool flaeche, List<LatLng> weg) {
  bool nahe(List<LatLng> linie, List<LatLng> p) => p.any((q) {
        for (var j = 1; j < linie.length; j++) {
          if (_abstand(linie[j - 1], linie[j], q) < amWegM) return true;
        }
        return false;
      });
  return nahe(weg, punkte) || (punkte.length > 1 && nahe([...punkte, if (flaeche) punkte.first], weg)) || (flaeche && weg.any((p) => inPoly(p, punkte)));
}

/// Feste Standorte, die der Weg passiert: mit der Wirkung «Warnung» oder «Sperre» und Gefahren des Katasters, die beim jetzigen
/// Messwert gefährlich sind. In der Reihenfolge der Standorte.
List<Wegwarnung> warnungenAmWeg(List<J> places, List<LatLng> weg,
    {required String? Function(J) wirkung, required ({List<LatLng> punkte, bool flaeche}) Function(J) form, DateTime? jetzt}) {
  if (weg.length < 2) return const [];
  return [
    for (final f in places)
      if ((wirkung(f), stellenurteil(f, jetzt)) case (final w, final u) when w != null || jetztGefaehrlich(f, u))
        if (form(f) case final x when x.punkte.isNotEmpty && _amWeg(x.punkte, x.flaeche, weg)) Wegwarnung(f, w, u),
  ];
}
