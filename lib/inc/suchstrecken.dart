// Strecken der Suchqualität (SWRescue/SwiftwaterRescue#215, wie suchstrecken und streckenlinie in suchqualitaet.ts der Web-App), ohne
// Oberfläche: zusammenhängende Abschnitte derselben Stufe je Uferseite, die lohnendsten für eine zweite Suche zuerst.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'suchqualitaet.dart';
import 'swept.dart';
import 'util.dart';

/// Bis zu dieser Entfernung zählt die Nähe zu {LS} oder Sichtung mehr (m)
const _gewichtM = 500;

class Suchstrecke {
  const Suchstrecke({required this.seite, required this.stufe, required this.prozent, required this.meter, required this.segs, required this.mitte, this.gewicht = 1});

  /// l, r oder w
  final String seite;

  /// Index der Stufe; null = noch nie abgesucht
  final int? stufe;

  /// Durchschnitt nach Länge, nur zum Ordnen
  final double prozent;
  final double meter;
  final List<SwSeg> segs;
  final LatLng mitte;

  /// Nähe zu {LS} oder Sichtung, 1 bis 2
  final double gewicht;
}

LatLng _mitte(SwSeg s) => s.pts[s.pts.length ~/ 2];

/// Strecken je Seite; das Wasser nur dort, wo schon gesucht wurde
List<Suchstrecke> suchstrecken(List<SwSeg> segs, Map<String, Map<String, Suchqualitaet>> q, List<LatLng> schwerpunkte) {
  final by = {for (final s in segs) s.k: s}, r = <Suchstrecke>[];
  for (final u in swSides) {
    int? stufe(SwSeg s) => q[s.k]?[u]?.stufe;
    final par = {for (final s in segs) s.k: s.k};
    String f(String k) {
      while (par[k] != k) {
        par[k] = par[par[k]!]!;
        k = par[k]!;
      }
      return k;
    }

    for (final s in segs) {
      for (final n in s.next) {
        final t = by[n];
        if (t != null && stufe(t) == stufe(s)) par[f(s.k)] = f(n);
      }
    }
    final gruppen = <String, List<SwSeg>>{};
    for (final s in segs) {
      (gruppen[f(s.k)] ??= []).add(s);
    }
    for (final teile in gruppen.values) {
      final st = stufe(teile.first);
      if (u == 'w' && st == null) continue;
      final meter = teile.fold(0.0, (n, s) => n + s.len);
      var nah = double.infinity;
      for (final p in schwerpunkte) {
        for (final s in teile) {
          nah = math.min(nah, geoDist(p, _mitte(s)));
        }
      }
      r.add(Suchstrecke(
          seite: u,
          stufe: st,
          prozent: teile.fold(0.0, (n, s) => n + sqGesamt(q[s.k]?[u]?.durchgaenge ?? const []) * s.len) / (meter == 0 ? 1 : meter),
          meter: meter,
          segs: teile,
          mitte: _mitte(teile[teile.length ~/ 2]),
          gewicht: 1 + math.max(0, 1 - nah / _gewichtM)));
    }
  }
  double nutzen(Suchstrecke x) => (1 - x.prozent / 100) * x.gewicht;
  return r
    ..sort((a, b) {
      final c = nutzen(b).compareTo(nutzen(a));
      return c != 0 ? c : b.meter.compareTo(a.meter);
    });
}

/// Verlauf einer Strecke in Fliessrichtung für einen Auftrag. Die Abschnitte laufen selbst in Fliessrichtung; bei Verzweigungen gilt der
/// längste Zug.
({List<LatLng> linie, double meter}) streckenlinie(List<SwSeg> segs) {
  if (segs.isEmpty) return (linie: const [], meter: 0);
  final by = {for (final s in segs) s.k: s}, danach = {for (final s in segs) s.k: <SwSeg>[]};
  double luecke(SwSeg a, SwSeg b) => geoDist(a.pts.last, b.pts.first);
  for (final s in segs) {
    for (final n in s.next) {
      final t = by[n];
      if (t == null) continue;
      final (a, b) = luecke(s, t) <= luecke(t, s) ? (s, t) : (t, s);
      if (luecke(a, b) < segM) danach[a.k]!.add(b); // weiter auseinander: zwei Arme, die sich nur berühren
    }
  }
  final zug = <String, ({double meter, SwSeg? weiter})>{};
  // Ohne Rekursion: Ein langes Gewässer hat Tausende von Abschnitten
  for (final start in segs) {
    final stapel = [start];
    final offen = <String>{};
    while (stapel.isNotEmpty) {
      final s = stapel.last;
      if (zug.containsKey(s.k)) {
        stapel.removeLast();
        continue;
      }
      final fehlt = danach[s.k]!.where((n) => !zug.containsKey(n.k) && !offen.contains(n.k)).toList();
      if (offen.add(s.k) && fehlt.isNotEmpty) {
        stapel.addAll(fehlt);
        continue;
      }
      var best = 0.0;
      SwSeg? weiter;
      for (final n in danach[s.k]!) {
        final m = zug[n.k]?.meter ?? 0; // 0: Kreis, dort endet der Zug
        if (m > best) {
          best = m;
          weiter = n;
        }
      }
      zug[s.k] = (meter: s.len + best, weiter: weiter);
      stapel.removeLast();
    }
  }
  final start = segs.reduce((a, b) => zug[b.k]!.meter > zug[a.k]!.meter ? b : a);
  final linie = <LatLng>[], besucht = <String>{};
  for (SwSeg? s = start; s != null && besucht.add(s.k); s = zug[s.k]!.weiter) {
    for (final p in s.pts) {
      if (linie.isEmpty || geoDist(linie.last, p) > .5) linie.add(p);
    }
  }
  return (linie: linie, meter: zug[start.k]!.meter);
}
