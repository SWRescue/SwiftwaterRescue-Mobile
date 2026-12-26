// Suchqualität der Abschnitte (SWRescue/SwiftwaterRescue#215): Wie gut wurde gesucht, nicht nur ob. Gleiche Rechnung wie Server und Web-App,
// gemeinsame Testfälle in test/gemeinsam/suchqualitaet.json. Die Werte gibt jede Organisation vor; der Server liefert sie nur, wenn die App
// eine Bewertung zeigen darf (incident/state: suche.bewertung). Gezeigt wird immer die Stufe, nie der Prozentwert.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'swept.dart';
import 'util.dart';

const suchmethoden = ['fuss', 'boot', 'wasser', 'drohne'];
const suchsichten = ['gut', 'mittel', 'schlecht'];
const suchtempi = ['langsam', 'normal', 'schnell'];

/// So lange Pause trennt zwei Durchgänge ohne Auftrag; so lange gehört eine Spur nach dem Erledigen noch dazu (Sekunden)
const sqPauseS = 30 * 60;

/// Kürzere Spuren reichen nicht für einen Vorschlag des Tempos.
const _spurMinM = 100.0, _spurMinS = 60;

/// Längere Lücken zwischen zwei Punkten sind eine Pause und zählen nicht zum Tempo.
const _spurLueckeS = 5 * 60;

/// Freiwillige Angaben beim Erledigen eines Auftrags mit Abschnitt
class Suchangaben {
  const Suchangaben({this.methode, this.sicht, this.tempo, this.eingeschraenkt = false});
  final String? methode, sicht, tempo;

  /// Stellen waren nicht einsehbar: nur ein Hinweis, rechnet nicht mit
  final bool eingeschraenkt;

  static Suchangaben? ausJson(Object? j) => j is! Map ? null : Suchangaben(methode: j['methode'] as String?, sicht: j['sicht'] as String?, tempo: j['tempo'] as String?, eingeschraenkt: jb(j['eingeschraenkt']));

  bool get leer => methode == null && sicht == null && tempo == null && !eingeschraenkt;

  J toJson() => {'methode': methode, 'sicht': sicht, 'tempo': tempo, 'eingeschraenkt': eingeschraenkt};
}

/// Grenzen in m/s, mit denen die App das Tempo aus der Spur vorschlägt
class Tempogrenze {
  const Tempogrenze(this.methode, this.langsamBis, this.schnellAb);
  final String methode;
  final double langsamBis, schnellAb;

  static List<Tempogrenze> liste(Object? l) => [
        for (final t in jl(l))
          if (jd(t['langsamBis']) != null && jd(t['schnellAb']) != null) Tempogrenze(js(t['methode']), jd(t['langsamBis'])!, jd(t['schnellAb'])!),
      ];
}

/// Stufe der Organisation; Name und Farbe bestimmt sie selbst
class Suchstufe {
  const Suchstufe(this.name, this.farbe, this.ab);
  final String name, farbe;
  final num ab;
}

/// Werte der Organisation
class Suchbewertung {
  Suchbewertung({required this.richtwerte, required this.standard, required this.stufen, required this.bestaetigt});

  /// null, solange der Server keine Bewertung freigibt
  static Suchbewertung? ausJson(Object? j) {
    if (j is! Map) return null;
    final stufen = [for (final s in jl(j['stufen'])) Suchstufe(js(s['name']), js(s['farbe']), jn(s['ab']) ?? 0)];
    if (stufen.isEmpty) return null;
    return Suchbewertung(
        richtwerte: {for (final r in jl(j['richtwerte'])) (js(r['methode']), js(r['sicht']), js(r['tempo'])): jn(r['prozent']) ?? 0},
        standard: jn(j['standard']) ?? 0,
        stufen: stufen,
        bestaetigt: js(j['bestaetigt']).isNotEmpty);
  }

  final Map<(String, String, String), num> richtwerte;

  /// vorsichtiger Wert für Durchgänge ohne Angaben
  final num standard;
  final List<Suchstufe> stufen;
  final bool bestaetigt;

  /// Wert eines Durchgangs in Prozent: fehlt ein Teil der Angaben, die tiefste passende Kombination; ohne Richtwert und ohne Angaben der
  /// vorsichtige Wert.
  num durchgang(Suchangaben? a) {
    if (a == null || (a.methode == null && a.sicht == null && a.tempo == null)) return standard;
    num min = 100;
    for (final m in a.methode == null ? suchmethoden : [a.methode!]) {
      for (final s in a.sicht == null ? suchsichten : [a.sicht!]) {
        for (final t in a.tempo == null ? suchtempi : [a.tempo!]) {
          min = math.min(min, richtwerte[(m, s, t)] ?? standard);
        }
      }
    }
    return min;
  }

  /// Index der Stufe zum Wert
  int stufe(num prozent) {
    var r = 0;
    for (var i = 0; i < stufen.length; i++) {
      if (stufen[i].ab <= prozent) r = i;
    }
    return r;
  }
}

/// Mehrere Durchgänge zusammen: 1 − (1−p₁)(1−p₂)…, auf ganze Prozent gerundet
int sqGesamt(Iterable<num> durchgaenge) {
  final verpasst = durchgaenge.fold(1.0, (rest, p) => rest * (100 - p) / 100);
  // Erst auf Millionstel runden, damit Fliesskommareste keine halben Prozente verschieben
  return (((1 - verpasst) * 1e8).roundToDouble() / 1e6 + .5).floor();
}

/// Suche über einen Abschnitt mit einem Auftrag oder von Hand mit Angaben gemeldet; Zeiten in Unix-Sekunden
class Durchgang {
  const Durchgang({this.linie = const [], this.seiten = const [], required this.von, required this.zeit, this.suche});

  /// Von Hand mit Angaben gemeldet: ein Durchgang wie ein Auftrag, zu dem die Spuren der 30 Minuten davor gehören
  Durchgang.marke(this.zeit, this.suche)
      : linie = const [],
        seiten = const [],
        von = zeit - sqPauseS;

  final List<LatLng> linie;
  final List<String> seiten;
  final num von, zeit;
  final Suchangaben? suche;
}

/// Durchgänge an einer Stelle: Jeder Auftrag ist einer, ebenso jede Meldung von Hand mit Angaben. Spuren und Marken ohne Angaben während eines
/// solchen Durchgangs (bis 30 Minuten danach) gehören zu ihm, die übrigen zählen je zusammenhängende Zeit einmal mit dem vorsichtigen Wert.
List<num> sqDurchgaenge(Suchbewertung b, Iterable<Durchgang> auftraege, Iterable<num> zeiten, num? zurueckgesetzt) {
  final ab = zurueckgesetzt ?? double.negativeInfinity;
  final gueltig = auftraege.where((a) => a.zeit > ab).toList();
  final r = [for (final a in gueltig) b.durchgang(a.suche)];
  num letzte = double.negativeInfinity;
  for (final z in zeiten.toList()..sort()) {
    if (z <= ab || gueltig.any((a) => z >= a.von && z <= a.zeit + sqPauseS)) continue;
    if (z - letzte > sqPauseS) r.add(b.standard);
    letzte = z;
  }
  return r;
}

/// Rasterzelle mit der letzten Meldung und den Zeiten früherer Durchgänge
typedef SqPunkt = ({LatLng p, num zeit, List<num> frueher});

/// Markierung eines Abschnitts von Hand
class SqMarke {
  const SqMarke({required this.zeit, required this.abgesucht, this.frueher = const [], this.zurueckgesetzt, this.angaben = const []});
  final num zeit;
  final bool abgesucht;
  final List<num> frueher;
  final num? zurueckgesetzt;
  final List<Durchgang> angaben;
}

/// Bewertung einer Seite eines Abschnitts; ohne Durchgang ist sie offen
class Suchqualitaet {
  Suchqualitaet(this.durchgaenge, this.stufe);
  final List<num> durchgaenge;

  /// Index der Stufe; null = noch nicht abgesucht
  final int? stufe;
}

/// Suchqualität je Abschnitt (Schlüssel) und Seite (l, r, w). Die Nähe von Standorten und Aufträgen gilt wie bei [sweptCalc].
Map<String, Map<String, Suchqualitaet>> sqRechnen(List<SwSeg> segs, Iterable<SqPunkt> punkte, Map<String, SqMarke> marken, Iterable<Durchgang> auftraege, double sicht, Suchbewertung b) {
  final (:eigenes, :anderes) = sweptReach(sicht);
  final raster = SwGrid(punkte, (x) => x.p);
  final mitLinie = [for (final a in auftraege) if (a.linie.length > 1) (a: a, trifft: sweptTaskHit(a.linie))];
  final r = <String, Map<String, Suchqualitaet>>{};
  for (final s in segs) {
    final zeiten = {for (final u in swSides) u: <num>[]};
    for (final p in raster.near(s.pts, eigenes)) {
      final q = sweptSide(s.pts, p.p);
      if (q.d > eigenes) continue;
      for (final u in const ['l', 'r']) {
        if ((u == 'l') == q.left || q.d <= anderes) zeiten[u]!.addAll([p.zeit, ...p.frueher]);
      }
    }
    final treffer = [for (final x in mitLinie) if (x.trifft(s)) x.a];
    r[s.k] = {
      for (final u in swSides)
        u: () {
          num? zurueck;
          final gemeldet = <Durchgang>[];
          for (final m in [marken[s.k], marken['${s.k}:$u']]) {
            if (m == null) continue;
            final reset = m.abgesucht ? m.zurueckgesetzt : m.zeit;
            if (reset != null) zurueck = math.max(zurueck ?? 0, reset);
            if (m.abgesucht) {
              zeiten[u]!.addAll([m.zeit, ...m.frueher]);
              gemeldet.addAll(m.angaben);
            }
          }
          final d = sqDurchgaenge(b, [...treffer.where((a) => a.seiten.contains(u)), ...gemeldet], zeiten[u]!, zurueck);
          return Suchqualitaet(d, d.isEmpty ? null : b.stufe(sqGesamt(d)));
        }(),
    };
  }
  return r;
}

/// Tempo zur Methode nach den Grenzen der Organisation; null ohne Grenzen
String? tempoStufe(List<Tempogrenze> grenzen, String? methode, double ms) {
  final g = grenzen.where((x) => x.methode == methode).firstOrNull;
  return g == null ? null : (ms <= g.langsamBis ? 'langsam' : (ms >= g.schnellAb ? 'schnell' : 'normal'));
}

/// Grosskreisdistanz ohne Rundung, wie in der Web-App ([geoDist] rundet auf ganze Meter)
double _distanz(LatLng a, LatLng b) {
  final s1 = math.sin(deg2rad(b.latitude - a.latitude) / 2), s2 = math.sin(deg2rad(b.longitude - a.longitude) / 2);
  final x = s1 * s1 + math.cos(deg2rad(a.latitude)) * math.cos(deg2rad(b.latitude)) * s2 * s2;
  return 2 * 6371000 * math.atan2(math.sqrt(x), math.sqrt(1 - x));
}

/// Tempo in m/s entlang des Abschnitts aus den eigenen Standorten seit [von]; null, wenn sie nicht reichen
double? tempoAusSpur(List<LatLng> linie, Iterable<({LatLng p, num zeit})> punkte, num von, double abstand) {
  final auf = <({num zeit, double m})>[];
  for (final p in punkte) {
    if (p.zeit < von) continue;
    var m = 0.0, d = double.infinity, bei = 0.0;
    for (var j = 1; j < linie.length; j++) {
      final l = _distanz(linie[j - 1], linie[j]), x = sweptLot(linie[j - 1], linie[j], p.p);
      if (x.d < d) {
        d = x.d;
        bei = m + x.t * l;
      }
      m += l;
    }
    if (d <= abstand) auf.add((zeit: p.zeit, m: bei));
  }
  auf.sort((a, b) => a.zeit.compareTo(b.zeit));
  var meter = 0.0;
  num sekunden = 0;
  for (var j = 1; j < auf.length; j++) {
    final dt = auf[j].zeit - auf[j - 1].zeit;
    if (dt <= _spurLueckeS) {
      meter += (auf[j].m - auf[j - 1].m).abs();
      sekunden += dt;
    }
  }
  return meter >= _spurMinM && sekunden >= _spurMinS ? meter / sekunden : null;
}
