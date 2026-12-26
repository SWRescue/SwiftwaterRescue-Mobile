// Abgesuchte Strecken im Suchgebiet (Issue #243, Portierung von sweptSegs, sweptCalc, sweptRuns und sweptSum aus web/common.js).
// Das Suchgebiet wird entlang der OSM-Wege in Abschnitte von segM geteilt; Schlüssel «Weg-ID:Nummer» (Nummer ab Wegbeginn), damit er stabil bleibt,
// wenn sich das Suchgebiet ausdehnt. searchArea (area.dart) liefert in cov je Weg die verfolgten Strecken (Meter ab Wegbeginn).
// Der Server liefert nur Standortraster und Markierungen der Einsatzleitung (incident/swept, store_swept.dart).
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'area.dart';
import 'util.dart';

const segM = 50.0;

/// Uferseiten in Fliessrichtung (SWRescue/SwiftwaterRescue#117): links, rechts, im Wasser. Markierungen der Einsatzleitung
/// tragen den Schlüssel «Weg:Nummer» (alle Seiten) oder «Weg:Nummer:l|r|w» (eine Seite).
const swSides = ['l', 'r', 'w'];
const swSideName = {'l': 'Linkes Ufer', 'r': 'Rechtes Ufer', 'w': 'Im Wasser'};

/// näher an der Gewässerachse lässt sich die Seite nicht unterscheiden: der Standort zählt für beide Ufer
const nearM = 8.0;

/// höchster Abstand eines Abschnitts von der Linie eines erledigten Auftrags, damit er dazugehört
const taskM = 15.0;

/// Stand einer Uferseite eines Abschnitts
class SwSide {
  num? at; // abgesucht um (null = offen)
  int? uid;
  bool man = false; // von der Einsatzleitung markiert oder durch einen erledigten Auftrag
  num? rst; // zurückgesetzt um
}

/// Erledigter Auftrag, dessen Abschnitt als abgesucht gilt
class SwTask {
  SwTask(this.line, this.sides, this.at, this.uid);
  final List<LatLng> line;
  final List<String> sides;
  final num at;
  final int? uid;
}

/// Seiten eines Auftrags («beide», «links», «rechts», «wasser», «alles») als Uferseiten
List<String> swSidesOf(Object? side) => switch (side) {
      'links' => const ['l'],
      'rechts' => const ['r'],
      'wasser' => const ['w'],
      'alles' => swSides,
      _ => const ['l', 'r'],
    };

class SwSeg {
  SwSeg(this.k, this.w, this.i, this.pts, this.len);
  final String k;
  final int w, i;
  final List<LatLng> pts;
  final double len;
  final next = <String>[]; // Nachbarn: nächster Abschnitt des Weges und Abschnitte anderer Wege am selben Knoten
  num? at; // beide Ufer abgesucht: Zeitpunkt des älteren Ufers (null = mindestens ein Ufer offen)
  int? uid;
  bool man = false; // beide Ufer von der Einsatzleitung markiert
  num? rst; // zurückgesetzt um (jüngste Rücksetzung eines Ufers)
  final sides = {for (final u in swSides) u: SwSide()}; // Stand je Uferseite; das Wasser zählt nicht zum Anteil

  /// Zustand der drei Seiten als Text, z. B. «100» = nur links abgesucht
  String get sideKey => swSides.map((u) => sides[u]!.at != null ? '1' : '0').join();
}

class SwRun {
  SwRun(this.on);
  final bool on;
  final keys = <String>[];
  final segs = <SwSeg>[];
  double len = 0;
  LatLng? mid;
}

/// Punkte des Weges zwischen s0 und s1 Metern ab Wegbeginn
List<LatLng> _wayCut(Way w, List<double> c, double s0, double s1) {
  final g = w.geometry;
  LatLng at(double s) {
    var j = 0;
    while (j < c.length - 2 && c[j + 1] < s) {
      j++;
    }
    final f = c[j + 1] > c[j] ? ((s - c[j]) / (c[j + 1] - c[j])).clamp(0.0, 1.0) : 0.0;
    return LatLng(g[j].latitude + (g[j + 1].latitude - g[j].latitude) * f, g[j].longitude + (g[j + 1].longitude - g[j].longitude) * f);
  }

  return [at(s0), for (var j = 0; j < c.length; j++) if (c[j] > s0 && c[j] < s1) g[j], at(s1)];
}

/// Abschnitte aus cov (SearchArea.cov)
List<SwSeg> sweptSegs(Map<int, Cov> cov) {
  final out = <String, SwSeg>{}, at = <int, List<String>>{};
  for (final e in cov.values) {
    final w = e.w, c = wayCum(w);
    if (c.length < 2) continue;
    final rs = [...e.r]..sort((a, b) => a[0].compareTo(b[0])), m = <List<double>>[];
    for (final x in rs) {
      if (m.isNotEmpty && x[0] <= m.last[1] + 1) {
        m.last[1] = math.max(m.last[1], x[1]);
      } else {
        m.add([...x]);
      }
    }
    for (final r in m) {
      final a = r[0], b = r[1];
      for (var i = (a / segM).floor(); i * segM < b; i++) {
        final s0 = math.max(a, i * segM), s1 = math.min(b, (i + 1) * segM), k = '${w.id}:$i';
        if (s1 - s0 < 1) continue;
        final o = out[k];
        if (o != null && o.len >= s1 - s0) continue;
        out[k] = SwSeg(k, w.id, i, _wayCut(w, c, s0, s1), s1 - s0);
      }
    }
  }
  // Knoten → Abschnitt je Weg (am Rand zweier Abschnitte der vorhandene), für die Verbindung an Verzweigungen und Zusammenflüssen
  for (final e in cov.values) {
    final w = e.w, c = wayCum(w);
    for (var j = 0; j < w.nodes.length; j++) {
      final i = (c[j] / segM).floor(), a = '${w.id}:$i', b = '${w.id}:${i - 1}';
      final k = out.containsKey(a) ? a : (out.containsKey(b) && c[j] - i * segM < 1 ? b : null);
      if (k != null) (at[w.nodes[j]] ??= []).add(k);
    }
  }
  for (final s in out.values) {
    final n = '${s.w}:${s.i + 1}';
    if (out.containsKey(n)) s.next.add(n);
  }
  for (final ks in at.values) {
    for (var j = 1; j < ks.length; j++) {
      if (ks[j] != ks[0] && !out[ks[0]]!.next.contains(ks[j])) out[ks[0]]!.next.add(ks[j]);
    }
  }
  return out.values.toList();
}

/// Lot von p auf die Strecke a → b (eben gerechnet): Abstand in Metern und Lage auf der Strecke von 0 (a) bis 1 (b)
({double d, double t}) sweptLot(LatLng a, LatLng b, LatLng p) {
  const ky = 111320.0;
  final kx = ky * math.cos(deg2rad(p.latitude)), ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
  final dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
  final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0);
  return (d: math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)), t: t);
}

/// Abstand von p zum Abschnitt (Meter)
double sweptDist(SwSeg s, LatLng p) {
  var d = double.infinity;
  for (var j = 1; j < s.pts.length; j++) {
    d = math.min(d, sweptLot(s.pts[j - 1], s.pts[j], p).d);
  }
  return d;
}

/// Abstand von p zur Linie und ob p in Laufrichtung links davon liegt
({double d, bool left}) sweptSide(List<LatLng> pts, LatLng p) {
  var d = double.infinity, left = true;
  const ky = 111320.0;
  final kx = ky * math.cos(deg2rad(p.latitude));
  for (var j = 1; j < pts.length; j++) {
    final a = pts[j - 1], b = pts[j], x = sweptLot(a, b, p).d;
    if (x < d) {
      d = x;
      final ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
      left = (b.latitude - a.latitude) * ky * ax - (b.longitude - a.longitude) * kx * ay > 0;
    }
  }
  return (d: d, left: left);
}

/// Linie seitlich versetzt; positive Meter = links in Laufrichtung (Darstellung der Uferseiten)
List<LatLng> sweptShift(List<LatLng> pts, double m) {
  const ky = 111320.0;
  return [
    for (var j = 0; j < pts.length; j++)
      () {
        final p = pts[j], a = pts[math.max(0, j - 1)], b = pts[math.min(pts.length - 1, j + 1)];
        final kx = ky * math.cos(deg2rad(p.latitude)), dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = math.sqrt(dx * dx + dy * dy);
        return l == 0 ? p : LatLng(p.latitude + dx / l * m / ky, p.longitude - dy / l * m / kx);
      }(),
  ];
}

/// Bis zu diesem Abstand von der Gewässerachse zählt ein Standort für das eigene bzw. das andere Ufer (m = Sichtweite über das Ufergebiet hinaus)
({double eigenes, double anderes}) sweptReach(double m) => (eigenes: bankM + m, anderes: math.max(nearM, m / 2));

/// Raster von rund 200 m über Punkte, damit ein Abschnitt nur die in seiner Nähe prüft
class SwGrid<T> {
  SwGrid(Iterable<T> l, LatLng Function(T) at) {
    for (final x in l) {
      final p = at(x);
      (_cell['${(p.latitude * _g).floor()}:${(p.longitude * _g).floor()}'] ??= []).add(x);
    }
  }
  static const _g = 500;
  final _cell = <String, List<T>>{};

  /// Punkte aus den Zellen bis r Meter um die Linie; den genauen Abstand prüft der Aufrufer
  Iterable<T> near(List<LatLng> pts, double r) sync* {
    final la = pts.map((p) => p.latitude), lo = pts.map((p) => p.longitude);
    final dy = r / 111320, dx = r / (111320 * math.cos(deg2rad(pts[0].latitude)));
    final y0 = ((la.reduce(math.min) - dy) * _g).floor(), y1 = ((la.reduce(math.max) + dy) * _g).floor();
    final x0 = ((lo.reduce(math.min) - dx) * _g).floor(), x1 = ((lo.reduce(math.max) + dx) * _g).floor();
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        yield* _cell['$y:$x'] ?? const [];
      }
    }
  }
}

/// Prüft, ob ein Abschnitt zur Linie eines Auftrags gehört (Mitte höchstens [taskM] daneben)
bool Function(SwSeg) sweptTaskHit(List<LatLng> line) {
  final la = line.map((p) => p.latitude), lo = line.map((p) => p.longitude);
  final s = la.reduce(math.min) - .001, n = la.reduce(math.max) + .001, w = lo.reduce(math.min) - .001, e = lo.reduce(math.max) + .001;
  return (seg) {
    final i = (seg.pts.length - 1) / 2, p0 = seg.pts[i.floor()], p1 = seg.pts[i.ceil()];
    final mid = LatLng((p0.latitude + p1.latitude) / 2, (p0.longitude + p1.longitude) / 2);
    return mid.latitude >= s && mid.latitude <= n && mid.longitude >= w && mid.longitude <= e && sweptSide(line, mid).d <= taskM;
  };
}

/// Abdeckung je Uferseite: pts = Standortraster [lat, lon, at, uid], mk = Markierungen je Schlüssel [at, v, uid] (incident/swept),
/// m = Sichtweite über das Ufergebiet hinaus, tasks = erledigte Aufträge, deren Abschnitt als abgesucht gilt.
/// Ein Standort höchstens bankM + m von der Gewässerachse zählt für das Ufer, auf dem er liegt; für das andere Ufer nur, wenn er
/// höchstens die halbe Sichtweite (mindestens nearM) von der Achse entfernt ist. «Abgesucht» der Einsatzleitung und erledigte
/// Aufträge zählen mit ihrem Zeitpunkt für ihre Seiten, «nicht abgesucht» setzt zurück (Meldungen davor zählen nicht mehr).
/// Das Wasser wird nur von Hand oder durch Aufträge gesetzt.
List<SwSeg> sweptCalc(List<SwSeg> segs, Iterable<List<num?>> pts, Map<String, List<num?>> mk, double m, {List<SwTask> tasks = const []}) {
  final (eigenes: r, anderes: opp) = sweptReach(m);
  LatLng at(List<num?> p) => LatLng(p[0]!.toDouble(), p[1]!.toDouble());
  final grid = SwGrid(pts, at);
  // neuere der beiden Marken [at, v, uid]
  List<num?>? newer(List<num?>? x, List<num?>? y) => x == null ? y : (y == null ? x : ((y[0] ?? 0) >= (x[0] ?? 0) ? y : x));
  final ts = [for (final t in tasks) if (t.line.length > 1) (t: t, hit: sweptTaskHit(t.line))];
  for (final s in segs) {
    // Marke je Seite: die neuere von «alle Seiten», «diese Seite» und den erledigten Aufträgen
    final mark = <String, List<num?>?>{for (final u in swSides) u: newer(mk[s.k], mk['${s.k}:$u'])};
    for (final x in ts) {
      if (!x.hit(s)) continue;
      for (final u in x.t.sides) {
        mark[u] = newer(mark[u], [x.t.at, 1, x.t.uid]);
      }
    }
    num rst(String u) => mark[u] != null && mark[u]![1] == 0 ? (mark[u]![0] ?? 0) : 0;
    final st = {for (final u in swSides) u: SwSide()};
    for (final p in grid.near(s.pts, r)) {
      final t = p[2] ?? 0;
      if (t <= math.min(st['l']!.at ?? 0, st['r']!.at ?? 0)) continue;
      final q = sweptSide(s.pts, at(p));
      if (q.d > r) continue;
      for (final u in const ['l', 'r']) {
        final own = (u == 'l') == q.left;
        if ((own || q.d <= opp) && t > (st[u]!.at ?? 0) && t >= rst(u)) {
          st[u]!
            ..at = t
            ..uid = p[3]?.toInt()
            ..man = false;
        }
      }
    }
    for (final u in swSides) {
      final x = mark[u], z = st[u]!;
      if (x != null && x[1] == 1 && (x[0] ?? 0) >= (z.at ?? 0)) {
        z
          ..at = x[0] ?? 0
          ..uid = x[2]?.toInt()
          ..man = true;
      }
      if (z.at != null && z.at! <= 0) z.at = null;
      z.rst = rst(u) > 0 ? rst(u) : null;
      s.sides[u]!
        ..at = z.at
        ..uid = z.uid
        ..man = z.man
        ..rst = z.rst;
    }
    final l = s.sides['l']!, rr = s.sides['r']!, both = l.at != null && rr.at != null, old = both && l.at! <= rr.at! ? l : rr;
    s.at = both ? old.at : null;
    s.uid = both ? old.uid : null;
    s.man = both && l.man && rr.man;
    final zr = math.max(l.rst ?? 0, rr.rst ?? 0);
    s.rst = zr > 0 ? zr : null;
  }
  return segs;
}

/// zusammenhängende Strecken mit demselben Zustand (abgesucht ja/nein) über die Nachbarn; Ergebnis Schlüssel → Gruppe
Map<String, SwRun> sweptRuns(List<SwSeg> segs) {
  final by = {for (final s in segs) s.k: s}, par = {for (final s in segs) s.k: s.k};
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
      if (t != null && (t.at != null) == (s.at != null)) par[f(s.k)] = f(n);
    }
  }
  final g = <String, SwRun>{}, r = <String, SwRun>{};
  for (final s in segs) {
    final x = g[f(s.k)] ??= SwRun(s.at != null);
    x.keys.add(s.k);
    x.segs.add(s);
    x.len += s.len;
    r[s.k] = x;
  }
  for (final x in g.values) {
    final s = x.segs[x.segs.length ~/ 2];
    x.mid = s.pts[s.pts.length ~/ 2];
  }
  return r;
}

/// Kurzfassung für den Hinweis zum Suchgebiet: Anteil abgesucht (nach Länge, je Ufer die Hälfte) und grösste Lücke, in der mindestens ein Ufer offen ist
({int pct, double on, double tot, SwRun? gap})? sweptSum(List<SwSeg> segs, Map<String, SwRun> runs) {
  var tot = 0.0, on = 0.0;
  for (final s in segs) {
    tot += s.len;
    on += s.len * ((s.sides['l']!.at != null ? 1 : 0) + (s.sides['r']!.at != null ? 1 : 0)) / 2; // je Ufer die Hälfte
  }
  if (tot == 0) return null;
  SwRun? gap;
  for (final x in runs.values.toSet()) {
    if (!x.on && (gap == null || x.len > gap.len)) gap = x;
  }
  return (pct: (on / tot * 100).round(), on: on, tot: tot, gap: gap);
}

/// Länge für die Anzeige (swKm)
String swKm(double m) => m >= 1000 ? '${(m / 1000).toStringAsFixed(1)} km' : '${(m / 10).round() * 10} m';
