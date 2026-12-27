// Suchgebiet entlang des Flusslaufs (Portierung von searchArea, riverNet, riverFollow, corridor, riverArea und overpassNet aus web/common.js).
// Das Gewässernetz kommt über die Route overpass (Cache des Servers); erreicht der Server Overpass nicht (502 mit query), fragt das Gerät
// die Server selbst in derselben Reihenfolge, lädt das Ergebnis über overpass/put hoch und meldet die Versuche über overpass/stat.
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../api.dart';
import 'see.dart';
import 'util.dart';

const bankM = 30.0; // Ufergebiet je Seite
const snapM = 300.0; // maximale Distanz PLS zum Gewässer
const waterM = 80.0; // so nahe an der Gewässerachse gilt als «auf dem Gewässer»

/// w (Issue #258): weiter laden, damit die ETA auch Positionen flussabwärts ausserhalb des Suchgebiets erreicht (netWant, wie in common.js)
int netRadius(double d, [double w = 0]) => ((math.min(math.max(math.max(5000, d * 1.3), w), 30000)) / 1000).ceil() * 1000;

/// Radius, den die Positionen far (max = höchstens so weit vom PLS, Standard 30 km) für die ETA brauchen; 1 km Reserve, 5-km-Schritte (netWant in common.js)
double netWant(LatLng s, List<({LatLng p, double max})> far) {
  var w = 0.0;
  for (final q in far) {
    final d = geoDist(s, q.p);
    if (d <= math.min(q.max, 30000)) w = math.max(w, d);
  }
  return w > 0 ? math.min(((w + 1000) / 5000).ceil() * 5000.0, 30000) : 0;
}

class Way {
  Way(this.id, this.nodes, this.geometry, this.name);
  final int id;
  final List<int> nodes;
  final List<LatLng> geometry;
  final String name;
  List<double>? cum; // Meter ab Wegbeginn je Punkt (wayCum, Issue #243)
}

class WayRef {
  WayRef(this.w, this.k);
  final Way w;
  final int k;
}

class RiverNet {
  RiverNet(this.ways, this.byNode);
  final List<Way> ways;
  final Map<int, List<WayRef>> byNode;
  // Zwischenspeicher der ETA (Issue #258, riverReach): Start und Posten je PLS, Distanz je Stelle
  final etaCtx = <String, _ReachCtx?>{};
  final etaD = <String, double?>{};
  // Geschwindigkeit je Abschnitt (relCtx), zwischengespeichert je Schlüssel
  RelCtx? rel;

  factory RiverNet.parse(J j) {
    final els = j['elements'];
    if (els is! List) throw Exception('ungültige Antwort');
    final ways = <Way>[];
    for (final e in els.whereType<Map>()) {
      final g = e['geometry'], n = e['nodes'];
      if (g is! List || n is! List) continue;
      final geo = g.whereType<Map>().map((p) => LatLng(jd(p['lat']) ?? 0, jd(p['lon']) ?? 0)).toList();
      final nodes = n.map((x) => ji(x) ?? 0).toList();
      if (geo.length != nodes.length || geo.isEmpty) continue;
      ways.add(Way(ji(e['id']) ?? 0, nodes, geo, js(jm(e['tags'])['name'])));
    }
    final by = <int, List<WayRef>>{};
    for (final w in ways) {
      for (var k = 0; k < w.nodes.length; k++) {
        (by[w.nodes[k]] ??= []).add(WayRef(w, k));
      }
    }
    return RiverNet(ways, by);
  }
}

/// Eintrag je PLS: geladenes Netz, laufende Abfrage oder Fehlschlag
class NetSlot {
  NetSlot({this.r = 0, this.net, this.loading = false, this.fail = false, this.err = '', this.retryAt = 0});
  int r;
  RiverNet? net;
  bool loading, fail;
  String err;
  int retryAt;
}

// Geschwindigkeit je Abschnitt (flow_area.reaches, relCtx/relOf in common.js): rel = Geschwindigkeit im Abschnitt ÷ Grundgeschwindigkeit;
// die Strecken zählen in «Grundmetern» (Länge ÷ rel), so endet das Suchgebiet nach derselben Zeit. Zuordnung zum nächsten Abschnitt (≤ relM).
const relM = 120.0;

class RelCtx {
  RelCtx(this.key, this.segs);
  final String key;
  final List<({LatLng a, LatLng b, double rel, double s, double n, double w, double e})> segs;
  final m = <String, double>{};
}

RelCtx? relCtx(RiverNet net, J? fa, double flow) {
  final rs = (fa?['reaches'] is List ? fa!['reaches'] as List : const []).whereType<Map>().where((r) => (jd(r['v']) ?? 0) > 0 && r['pts'] is List && (r['pts'] as List).length > 1).toList();
  if (rs.isEmpty || flow <= 0) return null;
  final key = '${jsonEncode(rs.map((r) => [r['id'], r['v']]).toList())}|$flow';
  if (net.rel?.key == key) return net.rel;
  final segs = <({LatLng a, LatLng b, double rel, double s, double n, double w, double e})>[];
  for (final r in rs) {
    final rel = jd(r['v'])! / flow, pts = (r['pts'] as List).whereType<List>().map((x) => LatLng(jd(x[0])!, jd(x[1])!)).toList();
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1], b = pts[i];
      const m = .002;
      segs.add((a: a, b: b, rel: rel, s: math.min(a.latitude, b.latitude) - m, n: math.max(a.latitude, b.latitude) + m, w: math.min(a.longitude, b.longitude) - m * 1.5, e: math.max(a.longitude, b.longitude) + m * 1.5));
    }
  }
  return net.rel = RelCtx(key, segs);
}

double _relOf(_Ctx ctx, Way w, int j) {
  final c = ctx.rel;
  if (c == null) return 1;
  final k = '${w.id}:$j', v0 = c.m[k];
  if (v0 != null) return v0;
  final a = w.geometry[j], b = w.geometry[j + 1], p = LatLng((a.latitude + b.latitude) / 2, (a.longitude + b.longitude) / 2);
  var bd = relM, v = 1.0;
  for (final q in c.segs) {
    if (p.latitude < q.s || p.latitude > q.n || p.longitude < q.w || p.longitude > q.e) continue;
    final d = _segProj(q.a, q.b, p).d;
    if (d < bd) {
      bd = d;
      v = q.rel;
    }
  }
  return c.m[k] = v;
}

class _Ctx {
  _Ctx(this.posts, this.segs, [this.rel]);
  RelCtx? rel;
  final List<({LatLng p, String cut, double r})> posts; // r = Radius in m (3 = auf den Wasserlauf gesetzt, _snapPost), cut = Text, wo das Gebiet endet («am Posten …», «an «Wehr» (Flusssperrung)»)
  final List<_Seg> segs; // Flusssperren als Linien bzw. Ränder von Bereichen (Issue #182)
  final done = <String, double>{};
  String? cut;
  Map<int, Cov>? cov; // abgesuchte Strecken (Issue #243): verfolgte Strecken je Weg
}

class _Seg {
  _Seg(this.a, this.b, this.cut);
  final LatLng a, b;
  final String cut;
}

/// Flusssperren (Issue #182, stops aus incident/state: name, why, lat, lon, pts, line): Punkte wie Posten, Linien und Ränder von Bereichen als Strecken (stopCtx in common.js)
({List<({LatLng p, String cut})> posts, List<_Seg> segs}) _stopCtx(List<J> stops) {
  final posts = <({LatLng p, String cut})>[], segs = <_Seg>[];
  for (final s in stops) {
    final nm = s['name'] is String ? s['name'] as String : '', why = s['why'] is String ? s['why'] as String : '';
    final cut = nm.isNotEmpty ? 'an «$nm»${why.isNotEmpty ? ' ($why)' : ''}' : 'an einer Flusssperre';
    final pts = s['pts'] is List ? (s['pts'] as List).whereType<List>().map((q) => LatLng(jd(q[0])!, jd(q[1])!)).toList() : <LatLng>[];
    if (pts.length < 2) {
      final la = jd(s['lat']), lo = jd(s['lon']);
      if (la != null && lo != null) posts.add((p: LatLng(la, lo), cut: cut));
      continue;
    }
    if (s['line'] != 1 && s['line'] != true) pts.add(pts.first);
    for (var i = 1; i < pts.length; i++) {
      segs.add(_Seg(pts[i - 1], pts[i], cut));
    }
  }
  return (posts: posts, segs: segs);
}

/// Posten und Punkt-Sperren auf den nächsten Wasserlauf setzen (r = 3 m, snapPost in common.js): sonst beendet ein Punkt nahe einer
/// Verzweigung beide Arme, er gilt aber nur für den Arm, an dem er steht. Weiter als 120 m von jedem Wasserlauf bleibt er, wie er ist.
({LatLng p, String cut, double r}) _snapPost(RiverNet net, LatLng q, String cut) {
  const ky = 111320.0;
  final kx = ky * math.cos(deg2rad(q.latitude));
  var bd = 120.0;
  LatLng? bp;
  for (final w in net.ways) {
    final g = w.geometry;
    for (var j = 1; j < g.length; j++) {
      final a = g[j - 1], b = g[j], ax = (a.longitude - q.longitude) * kx, ay = (a.latitude - q.latitude) * ky, dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
      final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0).toDouble(), ox = ax + t * dx, oy = ay + t * dy, d = math.sqrt(ox * ox + oy * oy);
      if (d < bd) {
        bd = d;
        bp = LatLng(a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t);
      }
    }
  }
  return bp == null ? (p: q, cut: cut, r: 120.0) : (p: bp, cut: cut, r: 3.0);
}

/// erste Strecke, die a → b schneidet, bzw. erster Posten (< 120 m) zwischen a und b: (t = Anteil auf a → b, cut)
({double t, String cut})? _hit(_Ctx ctx, LatLng a, LatLng b) {
  ({double t, String cut})? best;
  final dx = b.longitude - a.longitude, dy = b.latitude - a.latitude;
  for (final q in ctx.segs) {
    final ex = q.b.longitude - q.a.longitude, ey = q.b.latitude - q.a.latitude, den = dx * ey - dy * ex;
    if (den == 0) continue;
    final t = ((q.a.longitude - a.longitude) * ey - (q.a.latitude - a.latitude) * ex) / den, u = ((q.a.longitude - a.longitude) * dy - (q.a.latitude - a.latitude) * dx) / den;
    if (t > 1e-9 && t <= 1 && u >= 0 && u <= 1 && (best == null || t < best.t)) best = (t: t, cut: q.cut);
  }
  const ky = 111320.0;
  for (final q in ctx.posts) {
    final kx = ky * math.cos(deg2rad(q.p.latitude)), ax = (a.longitude - q.p.longitude) * kx, ay = (a.latitude - q.p.latitude) * ky, mx = dx * kx, my = dy * ky, l = mx * mx + my * my;
    if (l == 0) continue;
    final t = -(ax * mx + ay * my) / l;
    if (t <= 0 || t > 1) continue;
    final ox = ax + t * mx, oy = ay + t * my;
    if (math.sqrt(ox * ox + oy * oy) < q.r && (best == null || t < best.t)) best = (t: t, cut: q.cut);
  }
  return best;
}

List<List<LatLng>>? _follow(RiverNet net, Way w, int k, double rem, Set<int> seen, _Ctx ctx) {
  final key = '${w.id}:$k';
  if ((ctx.done[key] ?? -1) >= rem) return null;
  ctx.done[key] = rem;
  final pts = [w.geometry[k]], out = <List<LatLng>>[], last = w.geometry.length - 1;
  seen = {...seen, w.id};
  // abgesuchte Strecken (Issue #243): verfolgte Strecke des Weges in Metern ab Wegbeginn (ctx.cov)
  final cc = ctx.cov != null ? wayCum(w) : null;
  void cv(int j, double f) {
    if (cc != null) covAdd(ctx.cov!, w, cc[k], cc[j] + (cc[j + 1] - cc[j]) * f);
  }

  bool post(LatLng p) {
    for (final q in ctx.posts) {
      if (geoDist(p, q.p) < q.r) {
        ctx.cut = q.cut;
        return true;
      }
    }
    return false;
  }

  List<List<LatLng>> sub(WayRef e, double r) {
    final s = _follow(net, e.w, e.k, r, seen, ctx);
    return s == null ? [] : s.map((b) => [...pts, ...b.skip(1)]).toList();
  }

  if (post(pts[0])) return [pts];
  for (var j = k; j < last; j++) {
    for (final e in net.byNode[w.nodes[j]] ?? <WayRef>[]) {
      if (e.k == 0 && e.w != w && !seen.contains(e.w.id)) out.addAll(sub(e, rem));
    }
    final a = w.geometry[j], b = w.geometry[j + 1], d = geoDist(a, b) / _relOf(ctx, w, j), x = _hit(ctx, a, b);
    if (x != null && d * x.t < rem) {
      pts.add(LatLng(a.latitude + (b.latitude - a.latitude) * x.t, a.longitude + (b.longitude - a.longitude) * x.t));
      ctx.cut = x.cut;
      cv(j, x.t);
      return [pts, ...out];
    }
    if (d >= rem) {
      final f = d == 0 ? 0.0 : rem / d;
      pts.add(LatLng(a.latitude + (b.latitude - a.latitude) * f, a.longitude + (b.longitude - a.longitude) * f));
      cv(j, f);
      return [pts, ...out];
    }
    pts.add(b);
    rem -= d;
    if (post(b)) {
      cv(j, 1);
      return [pts, ...out];
    }
  }
  if (last > 0) cv(last - 1, 1);
  final nx = (net.byNode[w.nodes[last]] ?? <WayRef>[]).where((e) => !seen.contains(e.w.id) && e.k < e.w.geometry.length - 1).expand((e) => sub(e, rem)).toList();
  return nx.isNotEmpty ? [...nx, ...out] : [pts, ...out];
}

/* ---------- ETA (Issue #258, riverReach/reachWalk in common.js) ---------- */
// Distanz entlang des Gewässers vom PLS bis zur Stelle, an der der Flusslauf flussabwärts an pt vorbeiführt (höchstens etaM daneben), mit denselben
// Regeln wie das Suchgebiet (alle Arme, endet an Posten und Flusssperren); null = nicht flussabwärts erreichbar bzw. ausserhalb des geladenen Netzes.
const etaM = 150.0, etaMax = 60000.0;

class _ReachCtx {
  _ReachCtx(this.best, this.ctx);
  final WayRef best;
  final _Ctx ctx;
}

class _Best {
  double? d;
}

({double t, double d}) _segProj(LatLng a, LatLng b, LatLng p) {
  const ky = 111320.0;
  final kx = ky * math.cos(deg2rad(p.latitude)), ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
  final dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
  final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0).toDouble(), ox = ax + t * dx, oy = ay + t * dy;
  return (t: t, d: math.sqrt(ox * ox + oy * oy));
}

double? riverReach(RiverNet net, LatLng i, LatLng pt, List<({LatLng p, String name})> posts, List<J> stops, String pk, [RelCtx? rel]) {
  final ck = '${srcKey(i.latitude, i.longitude)}|$pk';
  if (!net.etaCtx.containsKey(ck)) {
    WayRef? best;
    var bd = 1e12;
    for (final w in net.ways) {
      for (var k = 0; k < w.geometry.length; k++) {
        final x = geoDist(w.geometry[k], i);
        if (x < bd) {
          bd = x;
          best = WayRef(w, k);
        }
      }
    }
    final sc = _stopCtx(stops);
    net.etaCtx[ck] = best == null || bd > snapM
        ? null
        : _ReachCtx(best, _Ctx([...posts.map((q) => _snapPost(net, q.p, 'am Posten ${q.name}')), ...sc.posts.map((q) => _snapPost(net, q.p, q.cut))], sc.segs));
  }
  final x = net.etaCtx[ck];
  if (x == null) return null;
  final dk = '$ck|${pt.latitude.toStringAsFixed(5)},${pt.longitude.toStringAsFixed(5)}';
  if (net.etaD.containsKey(dk)) return net.etaD[dk];
  x.ctx.done.clear();
  x.ctx.rel = rel;
  final o = _Best();
  _reach(net, x.best.w, x.best.k, 0, {}, x.ctx, pt, o);
  return net.etaD[dk] = o.d;
}

/// wie _follow, aber mit zurückgelegter Distanz acc statt Restdistanz; o.d = kürzeste Distanz bis pt
void _reach(RiverNet net, Way w, int k, double acc, Set<int> seen, _Ctx ctx, LatLng pt, _Best o) {
  if (o.d != null && acc >= o.d!) return;
  final key = '${w.id}:$k';
  if ((ctx.done[key] ?? double.infinity) <= acc) return;
  ctx.done[key] = acc;
  seen = {...seen, w.id};
  final last = w.geometry.length - 1;
  void hit(double v) {
    if (o.d == null || v < o.d!) o.d = v;
  }

  bool post(LatLng p) => ctx.posts.any((q) => geoDist(p, q.p) < q.r);
  if (post(w.geometry[k])) {
    if (geoDist(w.geometry[k], pt) < etaM) hit(acc);
    return;
  }
  // c = nächste Stelle im Band etaM: erst wenn der Abstand wieder zunimmt (bzw. am Ende des Weges), gilt sie als Treffer
  ({double v, double m})? c;
  void done() {
    if (c != null) hit(c.v);
  }

  for (var j = k; j < last; j++) {
    for (final e in net.byNode[w.nodes[j]] ?? <WayRef>[]) {
      if (e.k == 0 && e.w != w && !seen.contains(e.w.id)) _reach(net, e.w, e.k, acc, seen, ctx, pt, o);
    }
    final a = w.geometry[j], b = w.geometry[j + 1], d = geoDist(a, b) / _relOf(ctx, w, j), x = _hit(ctx, a, b), pr = _segProj(a, b, pt);
    if (pr.d < etaM && (x == null || pr.t * d <= x.t * d + 50)) {
      // eine Stelle direkt am Posten bzw. an der Sperre zählt noch (z. B. der Posten selbst)
      if (c != null && pr.d >= c.m) return done();
      c = (v: acc + pr.t * d, m: pr.d);
    } else if (c != null) {
      return done();
    }
    if (x != null) return done();
    acc += d;
    if (acc > etaMax || (c == null && o.d != null && acc >= o.d!)) return done();
    if (post(b)) {
      final g = geoDist(b, pt);
      if (g < etaM && (c == null || g < c.m)) c = (v: acc, m: 0.0);
      return done();
    }
  }
  done();
  if (o.d != null && acc >= o.d!) return;
  for (final e in net.byNode[w.nodes[last]] ?? <WayRef>[]) {
    if (!seen.contains(e.w.id) && e.k < e.w.geometry.length - 1) _reach(net, e.w, e.k, acc, seen, ctx, pt, o);
  }
}

const _r = 6378137.0;
math.Point<double> _proj(LatLng p) => math.Point(_r * deg2rad(p.longitude), _r * math.log(math.tan(math.pi / 4 + deg2rad(p.latitude) / 2)));
LatLng _unproj(double x, double y) => LatLng((2 * math.atan(math.exp(y / _r)) - math.pi / 2) * 180 / math.pi, x / _r * 180 / math.pi);

/// Band der Breite w (Meter) je Seite um eine Linie
List<LatLng> corridor(List<LatLng> pts, double w) {
  final k = w / math.cos(deg2rad(pts[0].latitude)), p = pts.map(_proj).toList(), a = <LatLng>[], b = <LatLng>[];
  for (var j = 0; j < p.length; j++) {
    final q = p[math.max(0, j - 1)], r = p[math.min(p.length - 1, j + 1)];
    var dx = r.x - q.x, dy = r.y - q.y;
    final n = math.sqrt(dx * dx + dy * dy);
    dx /= n == 0 ? 1 : n;
    dy /= n == 0 ? 1 : n;
    a.add(_unproj(p[j].x - dy * k, p[j].y + dx * k));
    b.add(_unproj(p[j].x + dy * k, p[j].y - dx * k));
  }
  return [...a, ...b.reversed];
}

/* ---------- Abgesuchte Strecken (Issue #243, wayCum/covAdd in common.js; Abschnitte in swept.dart) ---------- */
/// Meter ab Wegbeginn je Punkt des Weges (am Weg zwischengespeichert)
List<double> wayCum(Way w) {
  if (w.cum != null) return w.cum!;
  final c = <double>[];
  for (var j = 0; j < w.geometry.length; j++) {
    c.add(j == 0 ? 0 : c[j - 1] + geoDist(w.geometry[j - 1], w.geometry[j]));
  }
  return w.cum = c;
}

class Cov {
  Cov(this.w);
  final Way w;
  final r = <List<double>>[];
}

void covAdd(Map<int, Cov> cov, Way w, double a, double b) {
  if (!(b > a)) return;
  (cov[w.id] ??= Cov(w)).r.add([a, b]);
}

class RiverArea {
  final lines = <List<LatLng>>[];
  final polys = <List<LatLng>>[];
  String? cutBy;
  double maxLen = 0;
}

RiverArea? riverArea(RiverNet net, LatLng i, double d, List<({LatLng p, String name})> posts, [List<J> stops = const [], RelCtx? rel, Map<int, Cov>? cov]) {
  WayRef? best;
  var bd = 1e12;
  for (final w in net.ways) {
    for (var k = 0; k < w.geometry.length; k++) {
      final x = geoDist(w.geometry[k], i);
      if (x < bd) {
        bd = x;
        best = WayRef(w, k);
      }
    }
  }
  if (best == null || bd > snapM) return null;
  final sc = _stopCtx(stops), r = RiverArea(), ctx = _Ctx([...posts.map((q) => _snapPost(net, q.p, 'am Posten ${q.name}')), ...sc.posts.map((q) => _snapPost(net, q.p, q.cut))], sc.segs, rel)..cov = cov;
  for (final pts in _follow(net, best.w, best.k, d, {}, ctx) ?? <List<LatLng>>[]) {
    if (pts.length < 2) continue;
    var len = 0.0;
    for (var j = 1; j < pts.length; j++) {
      len += geoDist(pts[j - 1], pts[j]);
    }
    r.maxLen = math.max(r.maxLen, len);
    r.lines.add(pts);
    r.polys.add(corridor(pts, bankM));
  }
  r.cutBy = ctx.cut;
  return r;
}

String srcKey(double lat, double lon) => '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}';

/// Schlüssel eines Teilgebiets: PLS mit Zeitpunkt (partKey)
String partKey(double lat, double lon, num at) => '${lat.toStringAsFixed(6)},${lon.toStringAsFixed(6)}@$at';

class AreaPart {
  AreaPart(this.key, this.names, this.at, {this.t = 0, this.ids = const []});
  final String key;
  final num t; // Beginn der Drift (Unix-Zeit)
  final List<String> ids; // Kennungen der Rettlinge, leer beim PLS des Einsatzes (Abfangplan)
  bool reachable = false; // Gewässernetz da, Strecken lassen sich rechnen
  bool netOk = false; // … und es lädt kein grösseres nach
  final List<String> names;
  final LatLng at;
  final polys = <List<LatLng>>[];
  final circles = <({LatLng c, double r})>[];

  /// Am See: Suchkreis mit dem Radius der Leitung (0 = noch keiner) auf der Wasserfläche, je Fläche das Ufer und die Inseln darin.
  /// Er wächst nie von selbst. null = Suchgebiet am Fluss
  double? radius;
  List<List<List<LatLng>>> see = const [];
  List<Seeflaeche>? flaechen;
  bool get amSee => radius != null;
  String get label => names.isEmpty ? '{LS} des Einsatzes' : names.join(', ');
}

class SearchArea {
  final polys = <List<LatLng>>[];
  final lines = <List<LatLng>>[];
  final circles = <({LatLng c, double r})>[];
  final info = <String>[];
  final parts = <AreaPart>[];
  final cov = <int, Cov>{}; // abgesuchte Strecken (Issue #243): verfolgte Strecken je Weg (swept.dart)
  String? short;
  bool get empty => polys.isEmpty && circles.isEmpty;
  // ETA (Issue #258): Teilgebiete entlang des Gewässers mit Netz und Driftdistanz
  final _reachSrc = <({String key, LatLng c, num at, double d, RiverNet n, RelCtx? rel})>[];
  double _flow = 0, _fz = 1;
  List<({LatLng p, String name})> _posts = const [];
  List<J> _stops = const [];
  String _pk = '', _sk = '';

  /// wann das Suchgebiet entlang des Gewässers eine Stelle flussabwärts erreicht: at (Unix-Zeit), d = Meter bis dorthin; inside = schon erreicht; null = nicht (oder unbekannt)
  ({num at, double d, bool inside})? eta(LatLng p) {
    ({num at, double d, bool inside})? best;
    for (final q in _reachSrc) {
      final d = riverReach(q.n, q.c, p, _posts, _stops, _pk + (q.rel?.key ?? ''), q.rel);
      if (d == null) continue;
      if (d <= q.d) return (at: 0, d: 0.0, inside: true);
      final at = q.at + d / (_flow * _fz);
      if (best == null || at < best.at) best = (at: at, d: d - q.d, inside: false);
    }
    return best;
  }

  /// Strecke ab einer {LS} bis zu einer Stelle flussabwärts (Abfangplan): meter = Flussdistanz, d = in Metern der Grundgeschwindigkeit.
  /// Flusssperren beenden den Weg, besetzte Posten nicht. null = nicht erreichbar oder ohne Netz.
  ({double meter, double d})? reach(String key, LatLng p) {
    final q = _reachSrc.where((x) => x.key == key).firstOrNull;
    if (q == null) return null;
    final m = riverReach(q.n, q.c, p, const [], _stops, _sk);
    if (m == null) return null;
    final d = q.rel == null ? m : riverReach(q.n, q.c, p, const [], _stops, _sk + q.rel!.key, q.rel);
    return d == null ? null : (meter: m, d: d);
  }

  bool contains(LatLng p) => circles.any((c) => geoDist(p, c.c) <= c.r) || polys.any((pl) => inPoly(p, pl));
}

/// srcs = sources des Servers ([{lat,lon,at,own,names}]), nets je PLS, get lädt das Netz, redraw nach dem Laden; rs = Rettlinge
SearchArea searchArea(List<J> srcs, Map<String, NetSlot> nets, double? flow, num now, List<({LatLng p, String name})> posts,
    Future<J> Function(LatLng s, int r) get, void Function() redraw, List<J> rs, [List<J> stops = const [], List<({LatLng p, double max})> far = const [], J? fa,
    Seestand? Function(LatLng q)? see, double? radius]) {
  final r = SearchArea();
  if (srcs.isEmpty) {
    final miss = rs.where((x) => x['rescued_at'] == null && x['lat'] == null).toList();
    r.info.add(rs.isEmpty
        ? 'Suchgebiet: Keine {LS} gesetzt.'
        : miss.isNotEmpty
            ? 'Suchgebiet: Keine {LS} für ${miss.map((x) => '«${x['name']}»').join(', ')}. {LS} des Einsatzes oder der Rettlinge setzen.'
            : 'Suchgebiet: Alle Rettlinge gefunden.');
    return r;
  }
  // Neben dem See kann ein Fluss liegen: Mit Fliessgeschwindigkeit geht er vor, ausser die {LS} liegt auf dem See
  final fliesst = flow != null && flow > 0;
  final amSee = {
    for (final s in srcs)
      s: switch (see?.call(LatLng(jd(s['lat'])!, jd(s['lon'])!))) { final q? when !fliesst || q.drin => q, _ => null },
  };
  if (!fliesst && amSee.values.every((q) => q == null)) {
    r.info.add('Suchgebiet: Fliessgeschwindigkeit fehlt.');
    return r;
  }
  flow = fliesst ? flow : 1;
  // fa = flow_area des Servers: pct = Zuschlag auf die Driftdistanz in %, reaches = Geschwindigkeit je Abschnitt (flow = Grundgeschwindigkeit)
  final pc = math.max(-90.0, jd(fa?['pct']) ?? 0), fz = 1 + pc / 100;
  var mx = 1.0;
  for (final x in (fa?['reaches'] is List ? fa!['reaches'] as List : const []).whereType<Map>()) {
    final v = jd(x['v']) ?? 0;
    if (v > 0) mx = math.max(mx, v / flow);
  }
  r._fz = fz;
  for (final s in srcs) {
    final lat = jd(s['lat'])!, lon = jd(s['lon'])!, at = jn(s['at']) ?? now, d = flow * fz * (now - at), k = srcKey(lat, lon);
    final names = (s['names'] is List ? (s['names'] as List).map((e) => '$e').toList() : <String>[]);
    final who = names.isNotEmpty ? ' «${names.join('», «')}»' : '';
    final lbl = srcs.length > 1 || who.isNotEmpty ? 'Suchgebiet ab {LS}$who (${fmtDT(at)}): ' : 'Suchgebiet: ';
    void seeteil(Seestand q) {
      final c = LatLng(lat, lon), p = AreaPart('${partKey(lat, lon, at)}@see', names, c, t: at, ids: [for (final x in (s['ids'] is List ? s['ids'] as List : const [])) '$x']);
      p.radius = radius ?? 0;
      p.flaechen = q.flaechen;
      if (p.radius! > 0) p.see = kreisAufWasser(c, p.radius!, q.flaechen);
      final aussen = [for (final f in p.see) f.first];
      p.polys.addAll(aussen);
      r.polys.addAll(aussen);
      r.parts.add(p);
      r.info.add(p.radius! > 0 ? '${lbl}Suchkreis ${p.radius!.round()} m am See' : '${lbl}am See, die Leitung setzt den Radius');
    }

    if (amSee[s] case final q?) {
      seeteil(q);
      continue;
    }
    if (!fliesst) {
      r.info.add('${lbl}Fliessgeschwindigkeit fehlt.');
      continue;
    }
    if (d <= 0) {
      r.info.add('${lbl}Der Zeitpunkt der {LS} liegt in der Zukunft.');
      continue;
    }
    final c = LatLng(lat, lon), p = AreaPart(partKey(lat, lon, at), names, c, t: at, ids: [for (final x in (s['ids'] is List ? s['ids'] as List : const [])) '$x']);
    r.parts.add(p);
    var n = nets[k];
    final now0 = DateTime.now().millisecondsSinceEpoch, w = netWant(c, far);
    if (n == null || (!n.loading && ((!n.fail && (n.r < d * mx * 1.1 || n.r < w) && n.r < 30000) || (n.fail && now0 > n.retryAt)))) {
      final rr = netRadius(d * mx, w), slot = NetSlot(r: n?.r ?? 0, net: n?.net, loading: true);
      nets[k] = slot;
      get(c, rr).then((j) => NetSlot(r: rr, net: RiverNet.parse(j))).catchError((e) => NetSlot(r: rr, fail: true, err: '$e', retryAt: DateTime.now().millisecondsSinceEpoch + 20000)).then((v) {
        if (nets[k] == slot) {
          nets[k] = v;
          redraw();
        }
      });
      n = slot;
    }
    void circle(String why) {
      final x = (c: c, r: d);
      r.circles.add(x);
      p.circles.add(x);
      r.info.add('$lbl$why Darstellung als Kreis, Radius ${d.round()} m.');
    }

    if (n.fail) {
      circle('Gewässernetz nicht verfügbar (${n.err}), neuer Versuch folgt.');
      continue;
    }
    if (n.net == null) {
      circle('Gewässernetz wird geladen.');
      continue;
    }
    final rel = relCtx(n.net!, fa, flow), a = riverArea(n.net!, c, d, posts, stops, rel, r.cov);
    if (a == null) {
      if (see?.call(c) case final q?) {
        r.parts.remove(p);
        seeteil(q);
        continue;
      }
      circle('Kein Gewässer nahe der {LS}.');
      continue;
    }
    p.reachable = true;
    p.netOk = !n.loading;
    r._reachSrc.add((key: p.key, c: c, at: at, d: d, n: n.net!, rel: rel));
    r.polys.addAll(a.polys);
    r.lines.addAll(a.lines);
    p.polys.addAll(a.polys);
    r.info.add('$lbl${(a.maxLen / 1000).toStringAsFixed(1)} km Flusslauf ab {LS} (Driftdistanz ${d.round()} m${pc != 0 ? ', Zuschlag ${pc > 0 ? '+' : ''}${pc.round()} %' : ''}${rel != null ? ', mit Geschwindigkeit je Abschnitt' : ''}), Ufergebiet ${bankM.round()} m je Seite${a.cutBy != null ? ', endet ${a.cutBy}.' : '.'}');
  }
  if (srcs.length > 1) {
    final sn = r.parts.where((p) => p.amSee).length, riv = r.parts.where((p) => !p.amSee && p.polys.isNotEmpty).length, circ = r.parts.length - riv - sn, none = srcs.length - r.parts.length;
    r.short = 'Suchgebiet aus ${srcs.length} {LS}: $riv entlang Gewässer${sn > 0 ? ', $sn am See' : ''}${circ > 0 ? ', $circ als Kreis' : ''}${none > 0 ? ', $none ohne Gebiet' : ''}';
  }
  r._flow = flow;
  r._posts = posts;
  r._stops = stops;
  r._sk = 'strecke${jsonEncode(stops.map((q) => [q['lat'], q['lon'], q['pts']]).toList())}';
  r._pk = jsonEncode([
    posts.map((q) => [q.p.latitude, q.p.longitude]).toList(),
    stops.map((q) => [q['lat'], q['lon'], q['pts']]).toList(),
    fz
  ]);
  return r;
}

/// Abstand zur nächsten Gewässerachse (Meter), unendlich ohne Daten (waterDist)
double waterDist(LatLng p, Iterable<RiverNet> nets) {
  final ky = 111320.0, kx = ky * math.cos(deg2rad(p.latitude));
  var best = double.infinity;
  for (final n in nets) {
    for (final w in n.ways) {
      final g = w.geometry;
      for (var j = 1; j < g.length; j++) {
        final ax = (g[j - 1].longitude - p.longitude) * kx, ay = (g[j - 1].latitude - p.latitude) * ky;
        final dx = (g[j].longitude - g[j - 1].longitude) * kx, dy = (g[j].latitude - g[j - 1].latitude) * ky, l = dx * dx + dy * dy;
        final t = l == 0 ? 0.0 : math.max(0.0, math.min(1.0, -(ax * dx + ay * dy) / l));
        best = math.min(best, math.sqrt(math.pow(ax + t * dx, 2) + math.pow(ay + t * dy, 2)));
      }
    }
  }
  return best;
}

/// Gewässernetz über den Server, Rückfall im Gerät (overpassNet). put: Route zum Hochladen (overpass/put), null = nicht hochladen.
Future<J> overpassNet(Api api, J body, {String route = 'overpass', String? put = 'overpass/put'}) async {
  try {
    return await api.call(route, body: body, timeout: const Duration(seconds: 70));
  } on ApiError catch (e) {
    final q = e.data?['query'];
    if (q is! String) rethrow;
    final tries = <J>[];
    void stat() {
      if (put != null && tries.isNotEmpty) api.call('overpass/stat', body: {'results': tries}).catchError((_) => <String, dynamic>{});
    }

    for (final url in (e.data?['servers'] is List ? e.data!['servers'] as List : const [])) {
      final t = DateTime.now().millisecondsSinceEpoch;
      void bad(String err) => tries.add({'url': '$url', 'ok': 0, 'ms': DateTime.now().millisecondsSinceEpoch - t, 'err': err});
      try {
        final res = await http.post(Uri.parse('$url'), body: {'data': q}, headers: {'User-Agent': appUa}).timeout(const Duration(seconds: 30));
        if (res.statusCode != 200) {
          bad('HTTP ${res.statusCode}');
          continue;
        }
        final j = jsonDecode(utf8.decode(res.bodyBytes));
        if (j is! Map || j['elements'] is! List) {
          bad('Ungültige Antwort');
          continue;
        }
        tries.add({'url': '$url', 'ok': 1, 'ms': DateTime.now().millisecondsSinceEpoch - t});
        stat();
        if (put != null) {
          final els = (j['elements'] as List).whereType<Map>().map((x) {
            final tg = jm(x['tags']);
            return {'type': x['type'], 'id': x['id'], 'nodes': x['nodes'], 'geometry': x['geometry'], 'tags': {'waterway': tg['waterway'], 'name': tg['name']}};
          }).toList();
          api.call(put, body: {...body, 'elements': els}, timeout: const Duration(seconds: 60)).catchError((_) => <String, dynamic>{});
        }
        return j.cast<String, dynamic>();
      } on TimeoutException {
        bad('Zeitüberschreitung');
      } on FormatException {
        bad('Ungültige Antwort');
      } catch (_) {
        bad('Keine Antwort');
      }
    }
    stat();
    rethrow;
  }
}
