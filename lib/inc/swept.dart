// Abgesuchte Strecken im Suchgebiet (Issue #243, Portierung von sweptSegs, sweptCalc, sweptRuns und sweptSum aus web/common.js).
// Das Suchgebiet wird entlang der OSM-Wege in Abschnitte von segM geteilt; Schlüssel «Weg-ID:Nummer» (Nummer ab Wegbeginn), damit er stabil bleibt,
// wenn sich das Suchgebiet ausdehnt. searchArea (area.dart) liefert in cov je Weg die verfolgten Strecken (Meter ab Wegbeginn).
// Der Server liefert nur Standortraster und Markierungen der Einsatzleitung (incident/swept, store_swept.dart).
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'area.dart';
import 'util.dart';

const segM = 50.0;

class SwSeg {
  SwSeg(this.k, this.w, this.i, this.pts, this.len);
  final String k;
  final int w, i;
  final List<LatLng> pts;
  final double len;
  final next = <String>[]; // Nachbarn: nächster Abschnitt des Weges und Abschnitte anderer Wege am selben Knoten
  num? at; // abgesucht um (null = nie bzw. zurückgesetzt)
  int? uid;
  bool man = false; // von der Einsatzleitung markiert
  num? rst; // zurückgesetzt um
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

/// Abstand von p zur Strecke a → b in Metern (eben gerechnet)
double _segDist(LatLng a, LatLng b, LatLng p) {
  const ky = 111320.0;
  final kx = ky * math.cos(deg2rad(p.latitude)), ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
  final dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
  final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0);
  return math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2));
}

/// Abstand von p zum Abschnitt (Meter)
double sweptDist(SwSeg s, LatLng p) {
  var d = double.infinity;
  for (var j = 1; j < s.pts.length; j++) {
    d = math.min(d, _segDist(s.pts[j - 1], s.pts[j], p));
  }
  return d;
}

/// Abdeckung: pts = Standortraster [lat, lon, at, uid], mk = Markierungen je Schlüssel [at, v, uid] (incident/swept), m = Sichtweite über das Ufergebiet hinaus.
/// Ein Abschnitt gilt als abgesucht mit der letzten Standortmeldung höchstens bankM + m von der Gewässerachse; «abgesucht» der Einsatzleitung zählt mit
/// seinem Zeitpunkt, «nicht abgesucht» setzt zurück (Meldungen davor zählen nicht mehr).
List<SwSeg> sweptCalc(List<SwSeg> segs, Iterable<List<num?>> pts, Map<String, List<num?>> mk, double m) {
  final r = bankM + m;
  const g = 500;
  final cell = <String, List<List<num?>>>{};
  for (final p in pts) {
    (cell['${(p[0]! * g).floor()}:${(p[1]! * g).floor()}'] ??= []).add(p);
  }
  for (final s in segs) {
    final x = mk[s.k], rst = x != null && x[1] == 0 ? (x[0] ?? 0) : 0;
    num at = 0;
    int? uid;
    var man = false;
    final la = s.pts.map((p) => p.latitude), lo = s.pts.map((p) => p.longitude);
    final dy = r / 111320, dx = r / (111320 * math.cos(deg2rad(s.pts[0].latitude)));
    final y0 = ((la.reduce(math.min) - dy) * g).floor(), y1 = ((la.reduce(math.max) + dy) * g).floor();
    final x0 = ((lo.reduce(math.min) - dx) * g).floor(), x1 = ((lo.reduce(math.max) + dx) * g).floor();
    for (var y = y0; y <= y1; y++) {
      for (var xx = x0; xx <= x1; xx++) {
        for (final p in cell['$y:$xx'] ?? const <List<num?>>[]) {
          final t = p[2] ?? 0;
          if (t <= at || t < rst) continue;
          if (sweptDist(s, LatLng(p[0]!.toDouble(), p[1]!.toDouble())) <= r) {
            at = t;
            uid = p[3]?.toInt();
          }
        }
      }
    }
    if (x != null && x[1] == 1 && (x[0] ?? 0) >= at) {
      at = x[0] ?? 0;
      uid = x[2]?.toInt();
      man = true;
    }
    s.at = at > 0 ? at : null;
    s.uid = uid;
    s.man = man;
    s.rst = rst > 0 ? rst : null;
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

/// Kurzfassung für den Hinweis zum Suchgebiet: Anteil abgesucht (nach Länge) und grösste Lücke
({int pct, double on, double tot, SwRun? gap})? sweptSum(List<SwSeg> segs, Map<String, SwRun> runs) {
  var tot = 0.0, on = 0.0;
  for (final s in segs) {
    tot += s.len;
    if (s.at != null) on += s.len;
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
