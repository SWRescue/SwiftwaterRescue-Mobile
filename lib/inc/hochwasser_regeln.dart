// Regeln zu überfluteter Fläche, Sperren, Gefahren und Pegelpunkten bei Hochwasser (SWRescue/SwiftwaterRescue#248), ohne Oberfläche;
// Gegenstück zu flaeche.ts, sperren.ts, gefahren.ts, gefahrenkarte.ts und pegelpunkte.ts der Web-App.
//
// Die Angaben bleiben in der Form des Servers: Kennungen sind GUIDs, Zeiten ISO 8601.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'stellen_regeln.dart';
import 'util.dart';

num _zeit(J x, String k) => zeitS(x[k]) ?? 0;

// ---------- Überflutete Fläche ----------

/// Tiefste Fläche am Punkt; bei gleicher Tiefe die mit Strömung
J? tiefste(J? stand, LatLng p) {
  final l = [for (final f in jl(stand?['flaechen'])) if (inPoly(p, punkteVon(f['punkte']))) f]
    ..sort((a, b) => ji(a['rang']) != ji(b['rang']) ? (ji(b['rang']) ?? 0) - (ji(a['rang']) ?? 0) : (jb(b['stroemung']) ? 1 : 0) - (jb(a['stroemung']) ? 1 : 0));
  return l.firstOrNull;
}

/// Beobachtete Stände, älteste zuerst
List<J> beobachtet(List<J> staende) => staende.where((s) => !jb(s['erwartet'])).toList()
  ..sort((a, b) => _zeit(a, 'zeit') != _zeit(b, 'zeit') ? _zeit(a, 'zeit').compareTo(_zeit(b, 'zeit')) : _zeit(a, 'erfasst').compareTo(_zeit(b, 'erfasst')));

/// Geltende Annahme: die zuletzt gezeichnete, solange ihre Zeit nicht vorbei ist
J? erwarteterStand(List<J> staende, num jetzt) {
  final l = staende.where((s) => jb(s['erwartet'])).toList()..sort((a, b) => _zeit(a, 'erfasst').compareTo(_zeit(b, 'erfasst')));
  return l.isNotEmpty && _zeit(l.last, 'zeit') > jetzt ? l.last : null;
}

/// Seit wann die Fläche bis zu diesem Stand ununterbrochen wächst oder zurückgeht
({bool waechst, num seit})? entwicklung(List<J> staende, Object? id) {
  final l = beobachtet(staende), ende = l.indexWhere((s) => s['id'] == id);
  double ha(int i) => jd(l[i]['hektaren']) ?? 0;
  if (ende < 1 || ha(ende) == ha(ende - 1)) return null;
  final richtung = (ha(ende) - ha(ende - 1)).sign;
  var i = ende - 1;
  while (i > 0 && (ha(i) - ha(i - 1)).sign == richtung) {
    i--;
  }
  return (waechst: richtung > 0, seit: _zeit(l[i], 'zeit'));
}

/// Hat das Wasser ein schon kontrolliertes Haus erst danach erreicht? Dann ist nochmals hinzugehen. Bei angetroffenen Personen steht
/// dafür die Einsatzstelle.
bool neuImWasser(J h, List<J> staende) {
  final p = punktVon(h), l = beobachtet(staende), k = zeitS(h['kontrolliert']);
  if (p == null || k == null || h['stand'] == 'personen' || l.isEmpty || tiefste(l.last, p) == null) return false;
  return _zeit(l.last, 'zeit') > k && tiefste(l.where((s) => _zeit(s, 'zeit') <= k).lastOrNull, p) == null;
}

// ---------- Sperren ----------

const sperrGruende = {'ueberflutet': 'überflutet', 'geschiebe': 'Geschiebe', 'bruecke': 'Brücke beschädigt', 'anderer': 'anderer Grund'};

/// «zu_fuss» = nur zu Fuss möglich, «fahrzeug» = nur mit geeignetem Fahrzeug
const sperrGeltung = {'alle': 'alle', 'zu_fuss': 'Fahrzeuge (zu Fuss möglich)', 'fahrzeug': 'ungeeignete Fahrzeuge'};
const sperrTafel = {'alle': 'gesperrt', 'zu_fuss': 'nur zu Fuss', 'fahrzeug': 'geeignetes Fahrzeug'};

/// Ohne eigenen Standort zählen nur Sperren nahe am Ziel (m)
const _sperreNahe = 500;

/// So viel länger als die Luftlinie darf der Weg über die Sperre sein, damit sie als «auf dem Weg» gilt
const _umweg = 1.1, _umwegM = 200;

/// Punkte entlang der Linie, höchstens alle 50 m einer
List<LatLng> dicht(List<LatLng> l) => [
      for (var i = 0; i < l.length; i++)
        if (l[math.max(0, i - 1)] case final a)
          if ((geoDist(a, l[i]) / 50).ceil().clamp(1, 100) case final n)
            for (var j = 1; j <= n; j++) LatLng(a.latitude + (l[i].latitude - a.latitude) * j / n, a.longitude + (l[i].longitude - a.longitude) * j / n),
    ];

/// Sperren, die auf dem Weg liegen könnten: Google Maps und Co. kennen sie nicht
List<J> aufDemWeg(List<J> sperren, LatLng? von, LatLng ziel) {
  final erlaubt = von == null ? _sperreNahe : geoDist(von, ziel) * _umweg + _umwegM;
  return [
    for (final s in sperren)
      if (dicht(punkteVon(s['punkte'])).any((p) => (von == null ? 0 : geoDist(von, p)) + geoDist(p, ziel) <= erlaubt)) s,
  ];
}

/// Abstand eines Punkts zur Strecke von a nach b in Metern
double _lot(LatLng a, LatLng b, LatLng p) {
  final k = math.cos(p.latitudeInRad), ax = (a.longitude - p.longitude) * k, ay = a.latitude - p.latitude, dx = (b.longitude - a.longitude) * k, dy = b.latitude - a.latitude;
  final n = dx * dx + dy * dy, t = n == 0 ? 0.0 : (-(ax * dx + ay * dy) / n).clamp(0.0, 1.0);
  return geoDist(p, LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t));
}

/// Abstand eines Punkts zu einem Punkt oder einer Linie in Metern
double linienAbstand(List<LatLng> l, LatLng p) => l.isEmpty
    ? double.infinity
    : l.length == 1
        ? geoDist(l.first, p)
        : [for (var i = 1; i < l.length; i++) _lot(l[i - 1], l[i], p)].reduce(math.min);

typedef Treff = ({String name, LatLng p, int meter});

/// Treffpunkte, zu denen keine Sperre auf dem Weg liegt, die nächsten zum Ziel zuerst. Das Ziel selbst zählt nicht dazu.
List<Treff> treffpunkteAusserhalb(List<({String name, LatLng p})> punkte, List<J> sperren, LatLng? von, LatLng ziel) {
  final l = <Treff>[
    for (final x in punkte)
      if (geoDist(x.p, ziel).round() case final m when m > 20)
        if (von != null ? aufDemWeg(sperren, von, x.p).isEmpty : sperren.every((s) => linienAbstand(punkteVon(s['punkte']), x.p) > _umwegM)) (name: x.name, p: x.p, meter: m),
  ]..sort((a, b) => a.meter - b.meter);
  return l.take(3).toList();
}

// ---------- Gefahren ----------

const gefahrFarbe = '#b45309';
const gefahrenArten = {
  'strom': 'Strom', 'gas': 'Gas', 'oel_chemie': 'Heizöl oder Chemikalien', 'treibgut': 'Treibgut', 'unterspuelung': 'Unterspülung', 'damm': 'Damm', 'schmutzwasser': 'Verschmutztes Wasser', //
};
const _gefahrSymbole = {'strom': '⚡', 'gas': '🔥', 'oel_chemie': '🛢️', 'treibgut': '🪵', 'unterspuelung': '🕳️', 'damm': '🧱', 'schmutzwasser': '🦠'};
String gefahrSymbol(Object? art) => _gefahrSymbole[art] ?? '⚠️';

/// So nah (m) gelten Gefahr und Einsatzstelle als derselbe Ort.
const _gleicherOrt = 20;

/// Einsatzstelle, zu der eine Gefahr gehört: die nächste am selben Ort
J? stelleBei(J g, List<J> stellen) {
  final p = punktVon(g), l = [
    for (final s in stellen)
      if (p != null && punktVon(s) != null) (s, geoDist(punktVon(s)!, p)),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return l.isNotEmpty && l.first.$2 <= _gleicherOrt ? l.first.$1 : null;
}

/// Arten, die an diesem Ort schon gemeldet sind: nicht nochmals melden
Set<String> artenAmOrt(List<J> gefahren, LatLng? ort) => {
      if (ort != null)
        for (final g in gefahren)
          if (punktVon(g) case final p? when geoDist(ort, p) <= _gleicherOrt) js(g['art']),
    };

bool abstandGueltig(int? m) => m == null || (m >= 5 && m <= 2000);

typedef Orthinweise = ({List<(J, int)> gefahren, J? wasser, List<J> sperren});

/// So nah (m) zählt eine Gefahr oder Sperre zum Ort, eine Gefahr mit grösserem Abstand entsprechend weiter.
const _ortNahe = 100, _ortReserve = 50;

/// Was Zugeteilte zu diesen Orten wissen müssen; sperrt nie etwas. Orte sind Punkte, Strecken oder Gebiete. null = nichts in der Nähe
Orthinweise? orthinweise(List<({List<LatLng> punkte, bool gebiet})> orte, List<J> gefahren, List<J> sperren, J? stand) {
  final o = [
    for (final x in orte)
      if (x.punkte.isNotEmpty) (gebiet: x.gebiet, ecken: x.punkte, rand: x.gebiet ? [...x.punkte, x.punkte.first] : x.punkte),
  ];
  if (o.isEmpty) return null;
  double meter(LatLng p) => [for (final x in o) x.gebiet && inPoly(p, x.ecken) ? 0.0 : linienAbstand(x.rand, p)].reduce(math.min);
  final nahe = <(J, int)>[
    for (final g in gefahren)
      if (punktVon(g) case final p?)
        if (meter(p).round() case final m when m <= math.max(_ortNahe, (ji(g['abstandM']) ?? 0) + _ortReserve)) (g, m),
  ]..sort((a, b) => a.$2 - b.$2);
  // Bis zur ersten Tiefenklasse ohne Strömung ist es kein tiefes Wasser
  final wasser = <J>[
    for (final x in o) ...[
      for (final p in dicht(x.rand)) ?tiefste(stand, p),
      if (x.gebiet)
        for (final f in jl(stand?['flaechen']))
          if (punkteVon(f['punkte']).any((p) => inPoly(p, x.ecken))) f,
    ],
  ].where((f) => (ji(f['rang']) ?? 0) > 0 || jb(f['stroemung'])).toList()
    ..sort((a, b) => (ji(b['rang']) ?? 0) - (ji(a['rang']) ?? 0));
  final zu = [for (final s in sperren) if (dicht(punkteVon(s['punkte'])).any((p) => meter(p) <= _ortNahe)) s];
  return nahe.isEmpty && wasser.isEmpty && zu.isEmpty ? null : (gefahren: nahe, wasser: wasser.firstOrNull, sperren: zu);
}

/// Näher beieinander würden sich Schilder überdecken (Pixel)
const _schildBreite = 110.0, _schildHoehe = 28.0;

typedef Gefahrenschild = ({LatLng punkt, bool unterStelle, List<J> gefahren});

/// Ein Schild je Ort: Gefahren, die sich überdecken würden, zusammen; bei einer Einsatzstelle unter deren Marke, damit ihre
/// Personenzahl sichtbar bleibt.
List<Gefahrenschild> gefahrenschilder(List<J> gefahren, List<LatLng> stellen, math.Point<double> Function(LatLng) pixel) {
  final marken = [for (final p in stellen) (punkt: p, px: pixel(p), liste: <J>[])], frei = <J>[];
  for (final g in gefahren) {
    if (punktVon(g) == null) continue;
    final p = pixel(punktVon(g)!);
    final nah = marken.where((m) => (m.px.x - p.x).abs() < _schildBreite && (m.px.y - p.y).abs() < _schildHoehe).toList()
      ..sort((a, b) => a.px.squaredDistanceTo(p).compareTo(b.px.squaredDistanceTo(p)));
    nah.isEmpty ? frei.add(g) : nah.first.liste.add(g);
  }
  // `buendeln` nimmt in der Höhe den halben Abstand
  math.Point<double> gedehnt(J g) {
    final p = pixel(punktVon(g)!);
    return math.Point(p.x, p.y * _schildBreite / (2 * _schildHoehe));
  }

  return [
    for (final m in marken)
      if (m.liste.isNotEmpty) (punkt: m.punkt, unterStelle: true, gefahren: m.liste),
    for (final l in buendeln(frei, gedehnt, _schildBreite)) (punkt: punktVon(l.first)!, unterStelle: false, gefahren: l),
  ];
}

// ---------- Eigene Pegelpunkte ----------

/// Wert in cm gegenüber der ersten Ablesung: «+62», «0», «−5»
String vorzeichen(num? cm) {
  final n = (cm ?? 0).round();
  return n > 0 ? '+$n' : (n < 0 ? '−${-n}' : '0');
}

/// Anstieg in cm je Stunde wie auf dem Server: über die letzte Stunde, sonst seit der vorherigen Ablesung
double? pegelAnstieg(List<J> ablesungen) {
  final l = [...ablesungen]..sort((a, b) => _zeit(a, 'zeit').compareTo(_zeit(b, 'zeit')));
  if (l.isEmpty) return null;
  final t = _zeit(l.last, 'zeit'), frueher = l.where((a) => _zeit(a, 'zeit') <= t - 300).toList();
  final bezug = frueher.where((a) => _zeit(a, 'zeit') >= t - 3600).firstOrNull ?? frueher.lastOrNull;
  return bezug == null ? null : ((jn(l.last['zentimeter'])! - jn(bezug['zentimeter'])!) * 36000 / (t - _zeit(bezug, 'zeit'))).round() / 10;
}

/// Punkt nach Ablesungen, die noch auf das Netz warten: neuster Wert, Anstieg, Fälligkeit und Warnung
J mitAblesungen(J p, List<J> neue) {
  final da = {for (final a in jl(p['ablesungen'])) a['id']}, dazu = neue.where((a) => !da.contains(a['id'])).toList();
  if (dazu.isEmpty) return p;
  final l = [...jl(p['ablesungen']), ...dazu]..sort((a, b) => _zeit(a, 'zeit').compareTo(_zeit(b, 'zeit')));
  final letzte = l.last, proStunde = pegelAnstieg(l), schwelle = jn(p['schwelleCm']), grenze = jn(p['anstiegCmProStunde']);
  final warnung = schwelle != null && jn(letzte['zentimeter'])! >= schwelle ? 'schwelle' : (grenze != null && (proStunde ?? 0) >= grenze ? 'anstieg' : null);
  return {
    ...p,
    'ablesungen': l,
    'zentimeter': letzte['zentimeter'],
    'zeit': letzte['zeit'],
    'cmProStunde': proStunde,
    'faellig': tsDate(_zeit(letzte, 'zeit') + (ji(p['intervallMinuten']) ?? 0) * 60).toUtc().toIso8601String(),
    'warnung': warnung,
    'warnungSeit': warnung == null ? null : (warnung == p['warnung'] ? p['warnungSeit'] : letzte['zeit']),
  };
}

enum Pegelstand {
  warnung('#c62828'),
  faellig('#b45309'),
  gut('#1f7a4a');

  const Pegelstand(this.farbe);
  final String farbe;
}

Pegelstand pegelstand(J p, num jetzt) => p['warnung'] != null ? Pegelstand.warnung : (_zeit(p, 'faellig') < jetzt ? Pegelstand.faellig : Pegelstand.gut);

/// Mit Warnung zuerst, dann überfällige; darin nach Nummer
List<J> pegelfolge(List<J> punkte, num jetzt) => [
      for (final s in Pegelstand.values)
        for (final p in punkte)
          if (pegelstand(p, jetzt) == s) p,
    ];

/// «▲», wenn das Wasser steigt, «▼», wenn es sinkt
String pegelPfeil(J p) => switch (jn(p['cmProStunde']) ?? 0) { > 0 => '▲', < 0 => '▼', _ => '' };
