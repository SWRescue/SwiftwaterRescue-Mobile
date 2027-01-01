// Fenster «Markierungen» der nativen Einsatz-App (Gegenstück zu renderPois, newPoi, startDraw, showPlace in web/index.html):
// Gruppen PLS (immer sichtbar), Lage (Markierungen, Bereiche und Linien der Einsatzleitung), Feste Standorte (nach Kategorie),
// alle Gruppen und Untergruppen zusammenklappbar (gemerkt in poifold_<Konto>, wie sw_poifold), je Eintrag und Gruppe ein-/ausblendbar (pro Gerät und Einsatz, Schlüssel wie sw_poihide_<id>: Markierung = ID, fester Standort = f<ID>).
// Ohne Einsatz nur die festen Standorte.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'area.dart' show SearchArea, bankM;
import 'cc.dart';
import 'ctx.dart';
import 'gefahrenkataster_regeln.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';
import '../disp.dart';

const _placeCol = '#1d7fd1'; // PLACE_COL

List<LatLng> _ptsOf(dynamic v) => v is List
    ? v.whereType<List>().where((q) => q.length >= 2 && jd(q[0]) != null && jd(q[1]) != null).map((q) => LatLng(jd(q[0])!, jd(q[1])!)).toList()
    : <LatLng>[];

/// Einsatzsymbol (Issue #146): Bild `img/sym/<Schlüssel>.svg` vom Server des Kontos (wie symImg in common.js)
Widget symPic(IncStore s, String k, {double size = 32}) => s.demo
    // Demo-Modus (Issue #74): kein Server, Symbole aus der App (assets/sym, Kopie von web/img/sym)
    ? SvgPicture.asset('assets/sym/$k.svg', width: size, height: size, placeholderBuilder: (_) => SizedBox(width: size, height: size, child: const Icon(Icons.place, size: 18)))
    : SvgPicture.network('${s.acc.base}img/sym/${Uri.encodeComponent(k)}.svg',
        width: size, height: size, placeholderBuilder: (_) => SizedBox(width: size, height: size, child: const Icon(Icons.place, size: 18)));

/// Eckpunkte eines Bereichs bzw. [Punkt] einer Markierung (pois.pts = [[lat, lon], …])
List<LatLng> poiPts(J p) => _ptsOf(p['pts']);

/// Bezeichnung der Art einer Markierung der Einsatzleitung
String poiKindName(J p) => switch (p['kind']) { 'area' => 'Bereich', 'line' => 'Linie', _ => 'Markierung' };

/// Kategorie im Fenster «Ansicht» (poiVk in common.js; Linien: Issue #150)
String poiVk(J p) => switch (p['kind']) { 'area' => 'ar', 'line' => 'ln', _ => 'pt' };

/// Punkt auf halber Länge einer Linie (lineMidLL in common.js)
LatLng _lineMid(List<LatLng> l) {
  final d = <double>[0];
  for (var i = 1; i < l.length; i++) {
    d.add(d[i - 1] + geoDist(l[i - 1], l[i]));
  }
  final h = d.last / 2;
  for (var i = 1; i < l.length; i++) {
    if (d[i] >= h) {
      final f = d[i] > d[i - 1] ? (h - d[i - 1]) / (d[i] - d[i - 1]) : 0.0;
      return LatLng(l[i - 1].latitude + (l[i].latitude - l[i - 1].latitude) * f, l[i - 1].longitude + (l[i].longitude - l[i - 1].longitude) * f);
    }
  }
  return l.first;
}

/// Mittelpunkt einer Markierung bzw. eines Bereichs (poiPt: Bereich = Mitte des umschliessenden Rechtecks, Linie = halbe Länge)
LatLng? poiPt(J p) {
  final l = poiPts(p);
  if (l.isEmpty) return null;
  if (p['kind'] == 'line') return _lineMid(l);
  if (p['kind'] != 'area') return l.first;
  final la = l.map((x) => x.latitude), lo = l.map((x) => x.longitude);
  return LatLng((la.reduce(math.min) + la.reduce(math.max)) / 2, (lo.reduce(math.min) + lo.reduce(math.max)) / 2);
}

/// feste Standorte: Eckpunkte eines Bereichs bzw. Punkte einer Linie (places.pts, NULL = Punkt) bzw. [Punkt]
List<LatLng> placePts(J p) {
  final l = _ptsOf(p['pts']);
  if (l.length >= (placeLine(p) ? 2 : 3)) return l;
  final c = llOf(p);
  return c == null ? [] : [c];
}

/// feste Linie (Issue #134, z. B. Fahrrinne): places.line = 1, pts mit mindestens 2 Punkten
bool placeLine(J f) => jb(f['line']) && _ptsOf(f['pts']).length >= 2;

/// fester Bereich (Fläche, mindestens 3 Eckpunkte)
bool placeArea(J f) => !placeLine(f) && _ptsOf(f['pts']).length >= 3;

/// Länge einer Linie in km (lineKm)
double _lineKm(List<LatLng> pts) {
  var m = 0.0;
  for (var j = 1; j < pts.length; j++) {
    m += geoDist(pts[j - 1], pts[j]);
  }
  return m / 1000;
}

/// Art eines festen Standorts mit pts (placeShape): «Linie, ca. X km» bzw. «Bereich»
String _placeShape(J f) {
  if (!placeLine(f)) return 'Bereich';
  final km = _lineKm(placePts(f));
  return 'Linie, ca. ${km.toStringAsFixed(km < 10 ? 2 : 1)} km';
}

/// Fläche in Hektaren (haOf)
double _ha(List<LatLng> pts) {
  if (pts.length < 3) return 0;
  final k = 111320 * math.cos(deg2rad(pts[0].latitude));
  var a = 0.0;
  for (var j = 0; j < pts.length; j++) {
    final p = pts[j], q = pts[(j + 1) % pts.length];
    a += p.longitude * k * q.latitude * 111320 - q.longitude * k * p.latitude * 111320;
  }
  return a.abs() / 2 / 1e4;
}

String _poiInfo(IncStore s, J p) {
  final c = poiPt(p);
  final pos = c == null ? '' : (p['kind'] != 'point' ? s.fcs(c.latitude, c.longitude, ' · Mitte ') : s.fcs(c.latitude, c.longitude));
  final km = p['kind'] == 'line' ? _lineKm(poiPts(p)) : 0.0;
  final what = switch (p['kind']) {
    'area' => 'Bereich, ca. ${_ha(poiPts(p)).toStringAsFixed(1)} ha',
    'line' => 'Linie, ca. ${km.toStringAsFixed(km < 10 ? 2 : 1)} km',
    _ => p['sym'] != null && js(p['sym_name']) != js(p['name']) ? js(p['sym_name']) : 'Markierung'
  };
  return '$what$pos · ${js(p['by_name'])} · ${fmtT(jn(p['created']))}';
}

/// Angaben zu einem festen Standort (placeInfo)
String placeInfo(IncStore s, J f) =>
    [js(f['descr']), placeArea(f) || placeLine(f) ? '${_placeShape(f)}${s.fcs(f['lat'], f['lon'], ', Mitte ', '')}' : s.fc(f['lat'], f['lon'])].where((x) => x.isNotEmpty).join(' · ');

/// Kategorie fester Standorte eingeblendet? Pro Person (me.place_view), sonst Standard der Verwaltung (def_on), ohne Kategorie an (pcOn)
bool pcOn(IncStore s, dynamic cid) {
  final k = '${ji(cid) ?? 0}', v = s.me?['place_view'];
  if (v is Map && v.containsKey(k)) return jb(v[k]);
  final c = s.placeCats.where((x) => ji(x['id']) == ji(cid)).firstOrNull;
  return c == null ? true : jb(c['def_on']);
}

/// Namen fester Standorte auf der Karte, pro Person (place_view.lbl, Standard an) (pcLbl)
bool pcLbl(IncStore s) {
  final v = s.me?['place_view'];
  return v is! Map || v['lbl'] != 0;
}

/// eigene Wahl der Kategorien gespeichert (Knopf «Standard der Verwaltung»)
bool pcOwn(IncStore s) {
  final v = s.me?['place_view'];
  return v is Map && v.keys.any((k) => k != 'lbl');
}

/// Kategorien fester Standorte sichtbar? Kategorie «place», Kategorie des Standorts und der Standort selbst (placeShown)
bool placeShown(IncStore s, J place) => s.vis('place') && pcOn(s, place['cat_id']) && !s.poiHide.contains('f${place['id']}');

/// eingeblendet nach Kategorie und Eintrag, ohne die Kategorie «place» des Fensters «Ansicht» (placeOn)
bool placeOn(IncStore s, J place) => pcOn(s, place['cat_id']) && !s.poiHide.contains('f${place['id']}');

/// Häkchen für einen Teil der Standorte (Abschnitte «Im/Ausserhalb des Einsatzgebiets» und deren Kategorien): wirkt nur über poiHide auf genau diese.
/// Ist eine Kategorie aus, wird sie eingeschaltet und ihre übrigen Standorte werden einzeln ausgeblendet, damit sie nicht mit erscheinen (placeSecSet).
void placeSecSet(IncStore s, Iterable<int> ids, bool on) {
  final set = ids.toSet(), fs = s.places;
  if (!on) return s.setPoiHidden(set.map((id) => 'f$id'), true);
  final off = {for (final f in fs) if (set.contains(ji(f['id'])) && !pcOn(s, f['cat_id'])) ji(f['cat_id']) ?? 0};
  final hide = [for (final f in fs) if (!set.contains(ji(f['id'])) && off.contains(ji(f['cat_id']) ?? 0)) 'f${f['id']}'];
  if (hide.isNotEmpty) s.setPoiHidden(hide, true);
  s.setPoiHidden(set.map((id) => 'f$id'), false);
  if (off.isNotEmpty) setPlaceCat(s, off.toList(), true);
  if (!s.vis('place')) s.setVis(['place'], true);
}

double _segDist(LatLng a, LatLng b, LatLng p) {
  const ky = 111320.0;
  final kx = ky * math.cos(p.latitude * math.pi / 180), ax = (a.longitude - p.longitude) * kx, ay = (a.latitude - p.latitude) * ky;
  final dx = (b.longitude - a.longitude) * kx, dy = (b.latitude - a.latitude) * ky, l = dx * dx + dy * dy;
  final t = l == 0 ? 0.0 : (-(ax * dx + ay * dy) / l).clamp(0.0, 1.0).toDouble(), ox = ax + t * dx, oy = ay + t * dy;
  return math.sqrt(ox * ox + oy * oy);
}

/// fester Standort im Einsatzgebiet (placeInArea in web/index.html): ein Punkt (Standort, Eckpunkte, Navigationspunkte) höchstens nearKm
/// (place_near_km aus incident/state, Standard 10 km) vom Suchgebiet entlang des Gewässers bzw. vom Kreis, oder das Gewässer führt durch den Bereich
bool placeInArea(J f, SearchArea a, double nearKm) {
  final d = bankM + nearKm * 1000;
  final ps = <LatLng>[?llOf(f), ..._ptsOf(f['pts']), ...placeNav(f).map((q) => LatLng(q.lat, q.lon))];
  for (final q in ps) {
    if (a.circles.any((c) => geoDist(q, c.c) <= c.r + d - bankM)) return true;
    if (a.parts.any((p) => p.amSee && geoDist(q, p.at) <= p.radius! + d - bankM)) return true;
    for (final l in a.lines) {
      for (var j = 1; j < l.length; j++) {
        if (_segDist(l[j - 1], l[j], q) <= d) return true;
      }
    }
  }
  final pl = _ptsOf(f['pts']);
  if (pl.length < 3 || placeLine(f)) return false;
  return a.lines.any((l) => l.any((p) => inPoly(p, pl)));
}

/// vorkommende Kategorien (id, name, n), «Ohne Kategorie» (id 0) zuletzt (placeCatsUsed)
List<({int id, String name, int n})> placeCatsUsed(IncStore s) {
  final fs = s.places;
  final cs = s.placeCats
      .map((c) => (id: ji(c['id']) ?? 0, name: js(c['name']), n: fs.where((f) => ji(f['cat_id']) == ji(c['id'])).length))
      .where((c) => c.n > 0)
      .toList();
  final o = fs.where((f) => !cs.any((c) => c.id == ji(f['cat_id']))).length;
  return o > 0 ? [...cs, (id: 0, name: 'Ohne Kategorie', n: o)] : cs;
}

Timer? _pcSave;

/// Kategorien fester Standorte ein-/ausblenden, pro Person gespeichert (me/settings place_view, verzögert);
/// ids null = «Standard der Verwaltung» (behält die Wahl lbl der Namen); 'lbl' = Namen auf der Karte (setPlaceCat)
void setPlaceCat(IncStore s, List<Object>? ids, bool on) {
  final me = s.me;
  if (me == null) return;
  final old = me['place_view'];
  final om = old is Map ? old.cast<String, dynamic>() : <String, dynamic>{};
  final v = ids == null ? <String, dynamic>{if (om.containsKey('lbl')) 'lbl': om['lbl']} : {...om};
  for (final id in ids ?? const <int>[]) {
    v['$id'] = on ? 1 : 0;
  }
  me['place_view'] = v;
  s.setPoiHidden(const [], false); // nur neu zeichnen
  _pcSave?.cancel();
  _pcSave = Timer(const Duration(milliseconds: 400), () async {
    try {
      await s.api.call('me/settings', body: {'place_view': v});
    } catch (e) {
      me['place_view'] = old;
      s.fail(e);
      s.setPoiHidden(const [], false);
    }
  });
}


// ---------- Issue #182: Eigenschaften, Flusssperren und Navigationspunkte fester Standorte (wie placePropsOf, stopOn, placeNavBtn in index.html) ----------
/// Eigenschaften eines Standorts (place_props, effect none|warn|stop)
List<J> placePropsOf(IncStore s, J f) {
  final ps = jl(s.st?['place_props']);
  return (f['props'] is List ? f['props'] as List : const []).map((id) => ps.where((p) => ji(p['id']) == ji(id)).firstOrNull).whereType<J>().toList();
}

bool placeEff(IncStore s, J f, String e) => placePropsOf(s, f).any((p) => p['effect'] == e);

/// wirksame Flusssperre im laufenden Einsatz (stops aus incident/state)
bool stopOn(IncStore s, J f) => s.inc != null && jl(s.st?['stops']).any((x) => ji(x['id']) == ji(f['id']));

/// Stelle des Gefahrenkatasters, die jetzt gefährlich oder nicht benutzbar ist (SWRescue/SwiftwaterRescue#402)
bool _stelleWarnt(J f) {
  final u = stellenurteil(f);
  return jetztGefaehrlich(f, u) || u?.ton == Stellenton.ernst;
}

/// Zeichen vor dem Namen: ⛔ wirksame Sperre, ⚠ Warnung bzw. nicht berücksichtigte Sperre
/// Zeichen am Marker: ⛔ Flusssperre, ⚠ Warnung, 🌊 Schwallbetrieb (Issue #246)
String placeBadge(IncStore s, J f) => stopOn(s, f) ? '⛔ ' : (placeEff(s, f, 'warn') || placeEff(s, f, 'stop') || _stelleWarnt(f) ? '⚠ ' : (placeEff(s, f, 'surge') ? '🌊 ' : ''));

/// Eigenschaften als Text («⛔ Flusssperrung · 🛶 Einwasserung möglich»)
String placePropsText(IncStore s, J f) => placePropsOf(s, f).map((p) => '${js(p['icon'])} ${js(p['name'])}'.trim()).join(' · ');

/// Navigationspunkte (f.nav: lat, lon, note)
List<({double lat, double lon, String note})> placeNav(J f) => (f['nav'] is List ? f['nav'] as List : const [])
    .whereType<Map>()
    .map((n) => (lat: jd(n['lat']) ?? 0, lon: jd(n['lon']) ?? 0, note: js(n['note'])))
    .toList();

/// Einsatzleitung: Sperre dieses Standorts im Einsatz aus- bzw. wieder einschalten (nur wenn die Sperren insgesamt gelten)
bool stopToggleOk(IncStore s, J f) => s.inc != null && jb(s.st?['can_manage']) && s.feat('area') && jb(s.inc?['stop_on']) && placeEff(s, f, 'stop');
Future<void> stopToggle(IncStore s, J f) => s.act('incident/stops', {'id': ji(f['id']), 'off': stopOn(s, f) ? 1 : 0});

/// 🧭 bei festen Standorten: ohne Navigationspunkt zum Standort, mit einem direkt dorthin, mit mehreren Auswahl (nach Luftlinie vom eigenen Standort)
Future<void> placeNavGo(BuildContext c, IncStore s, J f) async {
  final n = placeNav(f), nm = js(f['name']);
  if (n.isEmpty) return navGo(s, jd(f['lat'])!, jd(f['lon'])!, nm);
  if (n.length == 1) return navGo(s, n[0].lat, n[0].lon, n[0].note.isEmpty ? nm : '$nm – ${n[0].note}');
  final here = s.selfAt, at = LatLng(jd(f['lat']) ?? 0, jd(f['lon']) ?? 0);
  final l = [for (var i = 0; i < n.length; i++) (i: i, p: n[i], d: here == null ? null : geoDist(here, LatLng(n[i].lat, n[i].lon)))];
  if (here != null) l.sort((a, b) => a.d!.compareTo(b.d!));
  String km(double m) => m < 1000 ? '${m.round()} m' : '${(m / 1000).toStringAsFixed(m < 10000 ? 2 : 1)} km';
  await showModalBottomSheet(
      context: c,
      showDragHandle: true,
      builder: (bc) => SafeArea(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('Navigieren: $nm', style: Theme.of(bc).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            Mut('Navigationspunkt wählen${here != null ? ' (nach Luftlinie vom eigenen Standort)' : ''}:'),
            for (final x in l)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Text('🧭', style: TextStyle(fontSize: 20)),
                  title: Text(x.p.note.isEmpty ? 'Navigationspunkt ${x.i + 1}' : x.p.note),
                  subtitle: Text([if (x.d != null) '${km(x.d!)} von hier', '${km(geoDist(at, LatLng(x.p.lat, x.p.lon)))} vom Standort'].join(' · ')),
                  onTap: () {
                    Navigator.pop(bc);
                    navGo(s, x.p.lat, x.p.lon, x.p.note.isEmpty ? nm : '$nm – ${x.p.note}');
                  }),
          ])));
}

/// Knopf 🧭 für feste Standorte (ersetzt navBtn)
Widget? placeNavBtn(BuildContext c, IncStore s, J f, {String? label}) {
  if (!s.feat('nav') || jd(f['lat']) == null) return null;
  final n = placeNav(f).length;
  return label == null
      ? IconButton(tooltip: trn(n > 1 ? 'Navigationspunkt wählen' : 'Zu ${js(f['name'])} navigieren'), icon: const Icon(Icons.navigation), onPressed: () => placeNavGo(c, s, f), visualDensity: Disp.i.kompakt)
      : OutlinedButton(onPressed: () => placeNavGo(c, s, f), child: Text('🧭 $label'));
}

class PoisPanel extends StatefulWidget {
  const PoisPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<PoisPanel> createState() => _PoisPanelState();
}

class _PoisPanelState extends State<PoisPanel> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  Set<String> _fold = {}; // zugeklappte Gruppen: pls, lage, fix, lage:<Art>, fix:<Kategorie>, fix:in, fix:in:<Kategorie>, fix:out:<Kategorie>; fix:out+ = «Ausserhalb» geöffnet (sw_poifold)
  SharedPreferences? _sp;

  String get _fk => 'poifold_${s.acc.id}';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _sp = p;
        _fold = (p.getStringList(_fk) ?? []).toSet();
      });
    });
  }

  void _toggleFold(String k) {
    setState(() => _fold.contains(k) ? _fold.remove(k) : _fold.add(k));
    _sp?.setStringList(_fk, _fold.toList());
  }

  /// Gruppe (sub: Untergruppe, eingerückt) mit Häkchen rechts (null = keines), zusammenklappbar
  Widget _grp(String k, String t, int n, List<Widget> children, {bool? v, ValueChanged<bool>? on, bool sub = false}) => Padding(
      padding: EdgeInsets.only(left: sub ? 16 : 0),
      child: FoldGroup(
          title: t,
          count: n,
          open: !_fold.contains(k),
          onToggle: () => _toggleFold(k),
          trailing: v == null ? null : Checkbox(value: v, onChanged: on == null ? null : (x) => on(x == true)),
          children: sub ? children : [Padding(padding: const EdgeInsets.only(left: 8), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children))]));

  void _afterShow() {
    if (MediaQuery.sizeOf(context).width < 760) map.openPanel(null);
  }

  void _showPoi(J p) {
    map.follow(null);
    final id = '${p['id']}', vk = poiVk(p);
    if (s.poiHide.contains(id)) s.setPoiHidden([id], false);
    if (!s.vis(vk)) s.setVis([vk], true);
    final pts = poiPts(p);
    if (pts.isEmpty) return;
    p['kind'] != 'point' ? map.fitPts(pts) : map.centerOn(pts.first);
    _afterShow();
  }

  void _showPlace(J f) {
    map.follow(null);
    final k = 'f${f['id']}';
    if (s.poiHide.contains(k)) s.setPoiHidden([k], false);
    if (!pcOn(s, f['cat_id'])) setPlaceCat(s, [ji(f['cat_id']) ?? 0], true);
    if (!s.vis('place')) s.setVis(['place'], true);
    final pts = placePts(f);
    if (pts.isEmpty) return;
    pts.length > 1 ? map.fitPts(pts) : map.centerOn(pts.first);
    _afterShow();
  }

  Future<void> _remove(J p) async {
    if (!await confirmDlg(context, '${poiKindName(p)} «${js(p['name'])}» für alle entfernen?', ok: 'Entfernen', danger: true)) return;
    await s.act('incident/poi/remove', {'id': p['id']});
  }

  /// Neu (nur Einsatzleitung): Bezeichnung und Farbe, danach Punkt antippen bzw. Eckpunkte/Punkte der Linie zeichnen (newPoi, startDraw)
  /// Markierungen mit Einsatzsymbol (Issue #146, wie newPoi in index.html): Auswahl aus me.symbols, «Ohne Symbol» nur mit me.sym_free;
  /// ohne eigene Bezeichnung gilt der Name des Symbols.
  Future<void> _newPoi(String kind) async {
    final area = kind == 'area', line = kind == 'line';
    final n = TextEditingController(), q = TextEditingController();
    var color = poiColors.first.$1;
    final me = s.me ?? <String, dynamic>{}, syms = kind != 'point' ? <J>[] : ((me['symbols'] as List?) ?? []).map((x) => jm(x)).toList();
    final free = me['sym_free'] != 0, sets = jm(me['sym_sets']);
    String? sym;
    String symName(String? k) => js((syms.firstWhere((x) => x['k'] == k, orElse: () => {}))['name']);
    Widget grid(StateSetter ss) {
      final qq = q.text.trim().toLowerCase(), hit = syms.where((x) => qq.isEmpty || '${x['name']} ${x['cat']}'.toLowerCase().contains(qq)).toList();
      final multi = syms.map((x) => x['set']).toSet().length > 1, out = <Widget>[];
      Widget btn(String? k, Widget pic, String label) => SizedBox(
          width: 92,
          child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  side: BorderSide(color: sym == k ? Colors.white : Colors.white24, width: sym == k ? 2 : 1),
                  backgroundColor: sym == k ? const Color(0x331D7FD1) : null),
              onPressed: () => ss(() => sym = k),
              child: Column(mainAxisSize: MainAxisSize.min, children: [pic, const SizedBox(height: 3), Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11), maxLines: 3)])));
      if (free && qq.isEmpty) out.add(btn(null, const SizedBox(height: 32, child: Center(child: Text('⚑', style: TextStyle(fontSize: 22)))), 'Ohne Symbol'));
      String? last;
      for (final x in hit) {
        final h = '${multi ? '${js(sets[x['set']])} · ' : ''}${js(x['cat'])}';
        if (h != last) out.add(SizedBox(width: double.infinity, child: Padding(padding: const EdgeInsets.only(top: 6), child: Mut(h))));
        last = h;
        out.add(btn(js(x['k']), symPic(s, js(x['k'])), js(x['name'])));
      }
      if (out.isEmpty) out.add(const Mut('Kein Symbol gefunden'));
      return SizedBox(height: 260, child: SingleChildScrollView(child: Wrap(spacing: 6, runSpacing: 6, children: out)));
    }

    final ok = await formDlg(
        context,
        area ? 'Bereich markieren' : line ? 'Linie zeichnen' : 'Markierung setzen',
        (d, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              if (syms.isNotEmpty) ...[
                TextField(controller: q, onChanged: (_) => ss(() {}), decoration: InputDecoration(labelText: trn('Symbol suchen'), isDense: true)),
                const SizedBox(height: 6),
                grid(ss),
              ],
              TextField(
                  controller: n,
                  autofocus: syms.isEmpty,
                  maxLength: 80,
                  decoration: InputDecoration(
                      labelText: trn('Bezeichnung'), hintText: trn(sym != null ? symName(sym) : area ? 'z. B. Suchsektor Nord' : line ? 'z. B. Absperrung Uferweg' : 'z. B. Treffpunkt Boote'))),
              if (sym == null) ...[
                const Padding(padding: EdgeInsets.only(top: 6, bottom: 6), child: Mut('Farbe')),
                ColorPick(value: color, onChanged: (c) => ss(() => color = c)),
              ],
              Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Mut(area
                      ? 'Danach die Eckpunkte des Bereichs auf der Karte antippen.'
                      : line
                          ? 'Danach die Punkte der Linie der Reihe nach auf der Karte antippen.'
                          : '${syms.isNotEmpty ? 'Ohne eigene Bezeichnung gilt der Name des Symbols. ' : ''}Danach den Punkt auf der Karte antippen.')),
            ]),
        ok: 'Weiter', valid: () {
      if (syms.isNotEmpty && sym == null && !free) {
        s.toast('Bitte ein Symbol wählen.', 'err');
        return false;
      }
      if (n.text.trim().isNotEmpty || sym != null) return true;
      s.toast('Bitte eine Bezeichnung eingeben.', 'err');
      return false;
    });
    final name = n.text.trim().isNotEmpty ? n.text.trim() : symName(sym);
    n.dispose();
    q.dispose();
    if (!ok || name.isEmpty) return;
    List<List<double>>? pts;
    if (area || line) {
      final l = await map.drawArea(line ? 'Linie «$name»: Punkte antippen' : 'Bereich «$name»: Eckpunkte antippen', color: hexColor(color), line: line);
      if (l == null || l.length < (line ? 2 : 3)) return;
      pts = l.map((q) => [q.latitude, q.longitude]).toList();
    } else {
      final q = await map.pickPoint('Tippe auf die Karte, um «$name» zu setzen.');
      if (q == null) return;
      pts = [
        [q.latitude, q.longitude]
      ];
    }
    if (await s.act('incident/poi', {'kind': kind, 'name': name, 'color': color, 'sym': sym, 'pts': pts}) != null) map.openPanel('pois');
  }

  Widget _swatch(String c, {bool off = false, bool pls = false}) => Container(
      width: 14,
      height: 14,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
          color: pls ? accRed.withValues(alpha: off ? .35 : 1) : hexColor(c),
          shape: pls ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: pls ? null : BorderRadius.circular(3),
          border: pls ? Border.all(color: Colors.white, width: 2) : null));

  Widget _item({Widget? check, required Widget sw, required String name, required String info, required List<Widget> acts, bool faded = false, String eta = ''}) => Opacity(
      opacity: faded ? .6 : 1,
      child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            SizedBox(width: 40, child: check),
            sw,
            Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (info.isNotEmpty) Mut(info, size: 12),
              if (eta.isNotEmpty) Text(eta, style: const TextStyle(fontSize: 12, color: Color(0xFFFFB35C))), // Issue #258
            ])),
            ...acts,
          ])));

  List<Widget> _pls() {
    final pl = s.plsList();
    return [
      _grp('pls', 'Letzte Sichtung ({LS})', pl.length, [
        if (pl.isEmpty) const Padding(padding: EdgeInsets.only(left: 40), child: Mut('Keine {LS} gesetzt')),
        ...pl.map((p) => _item(
            sw: _swatch('', pls: true, off: !p.on),
            name: p.label,
            info: '${s.fcs(p.lat, p.lon, '', ' · ')}Drift ab ${fmtDT(p.at ?? jn(s.inc?['pls_at']))}${p.on ? '' : ' · zählt nicht fürs Suchgebiet'}',
            faded: !p.on,
            acts: [
              smallBtn('Zeigen', () {
                map.follow(null);
                map.centerOn(LatLng(p.lat, p.lon));
                _afterShow();
              }),
              ?navBtn(s, p.lat, p.lon, p.label),
            ])),
      ]),
    ];
  }

  Widget _placeRow(J f) => _item(
      check: Checkbox(value: !s.poiHide.contains('f${f['id']}'), onChanged: (v) => s.setPoiHidden(['f${f['id']}'], v != true)),
      sw: _swatch(js(f['color']).isEmpty ? _placeCol : js(f['color'])),
      name: '${placeBadge(s, f)}${js(f['name'])}',
      info: [if (stellenurteil(f) case final u?) urteilTexte(u).map(tr).join(' · '), placeInfo(s, f), placePropsText(s, f)].where((x) => x.isNotEmpty).join(' · '),
      eta: s.etaTxt([llOf(f), ...placePts(f)]),
      acts: [
        smallBtn('Zeigen', () => _showPlace(f)),
        if (stopToggleOk(s, f)) smallBtn(stopOn(s, f) ? '⛔ aus' : '⛔ an', () => stopToggle(s, f)),
        ?placeNavBtn(context, s, f),
      ]);

  List<Widget> _places() {
    final fs = s.places;
    if (fs.isEmpty) return [];
    final cs = placeCatsUsed(s), withCat = cs.any((c) => c.id != 0);
    // Aufteilung nach Einsatzgebiet (wie renderPois): priorisierte Kategorien (place_cats.prio) zuoberst und ganz (im Einsatzgebiet zuerst),
    // danach «Im Einsatzgebiet» und «Ausserhalb des Einsatzgebiets» (zuerst zugeklappt, offen = fix:out+), darin je Kategorie; ohne Suchgebiet keine Aufteilung
    final a = s.area, split = a != null && (a.lines.isNotEmpty || a.circles.isNotEmpty || a.parts.any((p) => p.amSee));
    final inA = <int>{if (split) for (final f in fs) if (placeInArea(f, a, jd(s.st?['place_near_km']) ?? 10)) ji(f['id']) ?? 0};
    final pr = {for (final c in s.placeCats) if (jb(c['prio'])) ji(c['id'])};
    int cOf(J f) {
      final c = ji(f['cat_id']);
      return pr.contains(c) || cs.any((x) => x.id != 0 && x.id == c) ? c! : 0;
    }

    bool isIn(J f) => inA.contains(ji(f['id']));
    // in «Im/Ausserhalb des Einsatzgebiets» (sec) gilt das Häkchen einer Kategorie nur für deren Standorte in diesem Abschnitt (placeSecSet), sonst für die ganze Kategorie
    bool secOn(List<J> l) => l.isNotEmpty && l.every((f) => placeOn(s, f));
    List<Widget> cats(String pre, List<J> list, {bool sec = false}) => withCat
        ? [
            for (final c in cs)
              if (list.any((f) => cOf(f) == c.id))
                _grp('$pre${c.id}', '${pr.contains(c.id) ? '★ ' : ''}${c.name}', list.where((f) => cOf(f) == c.id).length,
                    list.where((f) => cOf(f) == c.id).map(_placeRow).toList(),
                    v: sec ? secOn(list.where((f) => cOf(f) == c.id).toList()) : pcOn(s, c.id),
                    on: sec
                        ? (v) => placeSecSet(s, list.where((f) => cOf(f) == c.id).map((f) => ji(f['id']) ?? 0), v)
                        : (v) {
                            setPlaceCat(s, [c.id], v);
                            if (v && !s.vis('place')) s.setVis(['place'], true);
                          },
                    sub: true),
          ]
        : list.map(_placeRow).toList();
    final top = [...fs.where((f) => pr.contains(ji(f['cat_id'])) && isIn(f)), ...fs.where((f) => pr.contains(ji(f['cat_id'])) && !isIn(f))],
        rest = fs.where((f) => !pr.contains(ji(f['cat_id']))).toList();
    Widget sub(String k, String t, List<J> list, {bool inv = false}) {
      final key = inv ? '$k+' : k, open = inv ? _fold.contains(key) : !_fold.contains(key);
      return Padding(
          padding: const EdgeInsets.only(left: 16),
          child: FoldGroup(
              title: t,
              count: list.length,
              open: open,
              onToggle: () => _toggleFold(key),
              trailing: Checkbox(value: secOn(list), onChanged: list.isEmpty ? null : (v) => placeSecSet(s, list.map((f) => ji(f['id']) ?? 0), v == true)),
              children: list.isEmpty ? [const Padding(padding: EdgeInsets.all(8), child: Text('Keine'))] : cats('$k:', list, sec: true)));
    }

    return [
      _grp(
          'fix',
          'Feste Standorte',
          fs.length,
          split
              ? [...cats('fix:', top), sub('fix:in', 'Im Einsatzgebiet', rest.where(isIn).toList()), sub('fix:out', 'Ausserhalb des Einsatzgebiets', rest.where((f) => !isIn(f)).toList(), inv: true)]
              : cats('fix:', [...top, ...rest]),
          v: fs.every((f) => !s.poiHide.contains('f${f['id']}')),
          on: (v) => s.setPoiHidden(fs.map((f) => 'f${f['id']}'), !v)),
    ];
  }

  Widget _poiRow(J p) {
    final id = '${p['id']}', c = poiPt(p);
    return _item(
        check: Checkbox(value: !s.poiHide.contains(id), onChanged: (v) => s.setPoiHidden([id], v != true)),
        sw: p['sym'] != null ? Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: symPic(s, js(p['sym']), size: 24)) : _swatch(js(p['color'])),
        name: js(p['name']),
        info: [if (p['cc_role'] != null) ccPostTxt(s, p), _poiInfo(s, p)].where((t) => t.isNotEmpty).join(' · '),
        eta: s.etaTxt(p['kind'] == 'point' ? poiPts(p) : [c, ...poiPts(p)]),
        acts: [
          smallBtn('Zeigen', () => _showPoi(p)),
          if (c != null) ?navBtn(s, c.latitude, c.longitude, js(p['name'])),
          if (s.canManage)
            IconButton(
                tooltip: trn('Für alle entfernen'), visualDensity: Disp.i.kompakt, icon: const Icon(Icons.close, size: 20), onPressed: () => _remove(p)),
        ]);
  }

  /// Lage: Markierungen der Einsatzleitung während des Einsatzes, je Art eine Untergruppe
  List<Widget> _poiGroups() {
    final ps = s.pois, subs = <Widget>[];
    // Einsatzkonzepte (Issue #260): je geladenem Konzept eine eigene Untergruppe, die übrigen nach Art
    for (final cid in {for (final p in ps) if (p['cc_id'] != null) ji(p['cc_id'])!}) {
      final items = ps.where((p) => ji(p['cc_id']) == cid).toList();
      subs.add(_grp('lage:cc$cid', '${trn('Einsatzkonzept')} «${ccName(s, cid) ?? ''}»', items.length, items.map(_poiRow).toList(),
          v: items.every((p) => !s.poiHide.contains('${p['id']}')), on: (v) => s.setPoiHidden(items.map((p) => '${p['id']}'), !v), sub: true));
    }
    for (final (k, t) in [('point', 'Markierungen'), ('area', 'Bereiche'), ('line', 'Linien')]) {
      final items = ps.where((p) => p['cc_id'] == null && (p['kind'] == 'area' || p['kind'] == 'line' ? p['kind'] : 'point') == k).toList();
      subs.add(_grp(
          'lage:$k',
          t,
          items.length,
          items.isEmpty ? [const Padding(padding: EdgeInsets.only(left: 40), child: Mut('Keine'))] : items.map(_poiRow).toList(),
          v: items.isNotEmpty && items.every((p) => !s.poiHide.contains('${p['id']}')),
          on: items.isEmpty ? null : (v) => s.setPoiHidden(items.map((p) => '${p['id']}'), !v),
          sub: true));
    }
    return [
      _grp('lage', 'Lage', ps.length, subs,
          v: ps.isNotEmpty && ps.every((p) => !s.poiHide.contains('${p['id']}')), on: ps.isEmpty ? null : (v) => s.setPoiHidden(ps.map((p) => '${p['id']}'), !v)),
    ];
  }

  /// PLS und Lage der verknüpften Einsätze von Partnerorganisationen (Issue #60), nur lesend
  static const _kn = {'point': 'Markierung', 'area': 'Bereich', 'line': 'Linie'};
  List<Widget> _joint() => [
        for (final o in jointParts(s))
          () {
            final k = 'j:${js(o['k'])}', ps = jl(o['pois']), pl = jl(o['pls']), pf = jl(o['places']).where((f) => llOf(f) != null).toList(), down = jn(o['down']) == 1;
            final rows = <Widget>[
              for (final p in pl)
                jointRow(context, s, map, '{LS}${js(p['label']).isNotEmpty ? ' «${js(p['label'])}»' : ''}', '', jointPts([[p['lat'], p['lon']]]), btn: 'Zeigen'),
              for (final p in ps)
                () {
                  final kd = js(p['kind']), sn = js(p['sym_name']), nm = js(p['name']).isNotEmpty ? js(p['name']) : (sn.isNotEmpty ? sn : (_kn[kd] ?? ''));
                  final pts = jointPts(p['pts']);
                  return jointRow(context, s, map, nm, '${_kn[kd] ?? ''}${sn.isNotEmpty && sn != nm ? ' · $sn' : ''}', kd == 'point' ? pts.take(1).toList() : pts, btn: 'Zeigen');
                }(),
              // feste Standorte der Partnerorganisation (wie placeInfo: Art und Beschreibung)
              if (pf.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6, bottom: 2), child: Text('Feste Standorte (${pf.length})', style: Theme.of(context).textTheme.labelLarge)),
              for (final f in pf)
                jointRow(context, s, map, js(f['name']), [placeLine(f) || placeArea(f) ? _placeShape(f) : 'Punkt', if (js(f['descr']).isNotEmpty) js(f['descr'])].join(' · '), placePts(f),
                    btn: 'Zeigen'),
            ];
            return _grp(k, jointName(o), down ? 0 : ps.length + pl.length + pf.length,
                down ? const [jointDown] : (rows.isEmpty ? const [Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Mut('Keine'))] : rows));
          }(),
      ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final inc = s.inc != null, form = inc && s.canManage && s.feat('poi');
        final body = [
          if (inc) ..._pls(),
          if (inc && s.feat('poi')) ..._poiGroups(),
          if (inc) ..._joint(),
          ..._places(),
        ];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PanelHead(inc ? 'Markierungen' : 'Feste Standorte', onClose: () => map.openPanel(null)),
          Expanded(
              child: ListView(
                  padding: const EdgeInsets.fromLTRB(4, 0, 8, 12),
                  children: body.isEmpty ? [const Padding(padding: EdgeInsets.all(12), child: Mut('Keine Einträge.'))] : body)),
          if (form)
            Container(
                decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Wrap(spacing: 8, children: [
                  FilledButton(onPressed: () => _newPoi('point'), child: const Text('+ Markierung')),
                  FilledButton(onPressed: () => _newPoi('area'), child: const Text('+ Bereich')),
                  FilledButton(onPressed: () => _newPoi('line'), child: const Text('+ Linie')),
                ])),
        ]);
      });
}

// ---------- Codes an festen Standorten (Issue #331, wie placeCodeBtn/codeShow im Web) ----------
/// Bezeichnungen der Codes eines Standorts (place_codes nur mit Recht codes oder codes_admin), ohne den Code selbst
List<J> placeCodes(IncStore s, J p) => jl(s.st?['place_codes']).where((k) => ji(k['place_id']) == ji(p['id'])).toList();

/// Codes im Info-Blatt eines festen Standorts; Antippen ruft den Code beim Server ab (protokolliert). c = Kontext der Karte, sc = Kontext des Blatts
List<Widget> placeCodesBox(BuildContext c, BuildContext sc, IncStore s, J p) {
  final ks = placeCodes(s, p);
  if (ks.isEmpty) return [];
  return [
    const Padding(padding: EdgeInsets.only(top: 12), child: Divider(height: 1)),
    const Padding(padding: EdgeInsets.only(top: 8, bottom: 2), child: Mut('🔑 Codes (Abruf wird protokolliert)')),
    for (final k in ks)
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(alignment: Alignment.centerLeft, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
          onPressed: () {
            Navigator.pop(sc);
            codeShow(c, s, ji(k['id'])!);
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(js(k['label'])),
            if (js(k['note']).isNotEmpty) Mut(js(k['note']), size: 12),
          ]),
        ),
      ),
  ];
}

/// Code abrufen und höchstens 60 Sekunden zeigen; «Kopieren» kopiert und schliesst
Future<void> codeShow(BuildContext c, IncStore s, int id) async {
  J r;
  try {
    r = await s.api.call('place/code/show', body: {'id': id, 'inc': ji(s.inc?['id']) ?? 0});
  } catch (e) {
    s.fail(e);
    return;
  }
  if (!c.mounted) return;
  final code = js(r['code']);
  Timer? t;
  await showDialog(
      context: c,
      builder: (dc) {
        t ??= Timer(const Duration(seconds: 60), () {
          if (dc.mounted) Navigator.of(dc).pop();
        });
        return AlertDialog(
          title: Text('🔑 ${js(r['label'])}'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(border: Border.all(color: Theme.of(dc).dividerColor), borderRadius: BorderRadius.circular(8)),
              child: SelectableText(code, textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, fontFamily: 'monospace', letterSpacing: 4)),
            ),
            if (js(r['note']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Mut(js(r['note']))),
            const Padding(padding: EdgeInsets.only(top: 8), child: Mut('Dein Abruf wurde mit Name und Zeit protokolliert. Das Fenster schliesst sich nach 60 Sekunden.', size: 12)),
          ]),
          actions: [
            TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  Navigator.pop(dc);
                  s.toast('Kopiert.');
                },
                child: const Text('Kopieren')),
            FilledButton(onPressed: () => Navigator.pop(dc), child: const Text('Schliessen')),
          ],
        );
      });
  t?.cancel();
}
