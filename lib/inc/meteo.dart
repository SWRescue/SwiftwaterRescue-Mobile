// Unwetterwarnungen von MeteoSchweiz in der nativen Einsatz-App (Issue #247, Gegenstück zu web/einsatz/meteo.js): Warngebiete auf der Karte
// (Kategorie meteo, eingefärbt nach der höchsten Stufe, künftige gestrichelt, ⚠ in der Mitte mit den Warnungen), Chip im Kopf des Menüs und Karte
// «Unwetterwarnungen» im Register «Einsatz» mit den Warnungen, die PLS oder Einsatzkräfte betreffen. Texte unverändert von MeteoSchweiz.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

const mtCol = {2: Color(0xFFE6B800), 3: Color(0xFFF08A00), 4: Color(0xFFD0021B), 5: Color(0xFF7A0010)};
Color mtColor(int l) => mtCol[l.clamp(2, 5)]!;

/// Texte in der Sprache der App, sonst Deutsch
J mtT(J w) {
  final t = jm(w['t']);
  return jm(t[I18n.lang] ?? t['de'] ?? (t.values.isNotEmpty ? t.values.first : null));
}

String mtName(IncStore s, J w) {
  final e = js(mtT(w)['ev']);
  return e.isNotEmpty ? e : js(jm(s.mtData?['types'])[js(w['type'])] ?? w['type']);
}

bool mtFut(J w) => jn(w['from']) != null && jn(w['from'])! * 1000 > DateTime.now().millisecondsSinceEpoch;

String mtWhen(J w) => [if (mtFut(w)) 'ab ${fmtDT(jn(w['from']))}', if (jn(w['to']) != null) 'bis ${fmtDT(jn(w['to']))}'].join(' ');

const mtSrc = 'Quelle: MeteoSchweiz (über MeteoAlarm). Massgebend sind die Warnungen von MeteoSchweiz.';

/// Chip im Kopf des Menüs: höchste Warnung, die den Einsatz betrifft (+ weitere)
Widget? meteoChip(IncStore s) {
  final w = s.mtInc;
  if (w.isEmpty) return null;
  final l = ji(w[0]['lvl']) ?? 2, to = jn(w[0]['to']);
  final when = to == null ? '' : ' bis ${to - DateTime.now().millisecondsSinceEpoch / 1000 < 86400 ? fmtT(to) : fmtDT(to)}';
  return Chip2('⚠ ${mtName(s, w[0])} Stufe $l$when${w.length > 1 ? ' +${w.length - 1}' : ''}', color: mtColor(l));
}

/// eine Warnung mit Stufe, Gültigkeit, Gebiet und aufklappbaren Details
Widget mtRow(IncStore s, J w) {
  final t = mtT(w), l = ji(w['lvl']) ?? 2, ds = js(t['ds']), ins = js(t['in']);
  final det = [if (ds.isNotEmpty) ds, if (ins.isNotEmpty && !ds.contains(ins)) ins].join('\n');
  return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: mtColor(l), borderRadius: BorderRadius.circular(4)),
            child: Text('$l', style: TextStyle(color: fgOn(mtColor(l)), fontWeight: FontWeight.bold))),
        const SizedBox(width: 8),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(mtName(s, w), style: const TextStyle(fontWeight: FontWeight.bold)),
          Mut([mtWhen(w), js(w['area'])].where((x) => x.isNotEmpty).join(' · ')),
          if (det.isNotEmpty)
            ExpansionTile(
                dense: true,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 6),
                expandedAlignment: Alignment.centerLeft,
                title: const Text('Details', style: TextStyle(fontSize: 13)),
                children: [Text(det, style: const TextStyle(fontSize: 13))]),
        ])),
      ]));
}

/// Karte «Unwetterwarnungen» im Register «Einsatz» (meteoCard)
Widget? meteoCard(BuildContext c, IncStore s) {
  if (s.inc == null || !s.feat('meteo') || s.st?['meteo'] is! Map) return null;
  final m = jm(s.st!['meteo']), w = s.mtInc;
  return MCard(title: 'Unwetterwarnungen', children: [
    if (w.isEmpty) Mut(m['err'] != null ? '⚠ ${js(m['err'])}' : 'Keine Warnung für PLS und Einsatzkräfte.'),
    ...w.map((x) => mtRow(s, x)),
    CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: s.vis('meteo'),
        title: const Text('Alle Warnungen auf der Karte zeigen'),
        onChanged: (v) => s.setVis(['meteo'], v == true)),
    const Mut(mtSrc, size: 11),
    if (jn(m['at']) != null) Mut('Stand ${fmtT(jn(m['at']))}', size: 11),
  ]);
}

/// Warngebiete und ⚠-Marker (drawMeteo); onTap mit Gebietsname und Warnungen
List<Widget> meteoLayers(IncStore s, void Function(String area, List<J> ws) onTap) {
  final d = s.mtData;
  if (!s.mtOn || !s.vis('meteo') || d == null) return const [];
  final areas = jm(d['areas']), by = <String, List<J>>{};
  for (final w in jl(d['warn']).where((w) => !s.mtOff.contains(js(w['type'])))) {
    for (final a in (w['ak'] as List? ?? const [])) {
      by.putIfAbsent('$a', () => []).add(w);
    }
  }
  int top(List<J> ws) => ws.map((w) => ji(w['lvl']) ?? 2).reduce(math.max);
  final keys = by.keys.where((k) => areas[k] is Map).toList()..sort((a, b) => top(by[a]!) - top(by[b]!));
  final pg = <Polygon>[], mk = <Marker>[];
  for (final k in keys) {
    final ar = jm(areas[k]), ws = by[k]!, l = top(ws).clamp(2, 5), now = ws.any((w) => !mtFut(w)), col = mtColor(l);
    for (final r in (ar['poly'] as List? ?? const [])) {
      final pts = (r as List).map((p) => LatLng(((p as List)[0] as num).toDouble(), (p[1] as num).toDouble())).toList();
      if (pts.length < 3) continue;
      pg.add(Polygon(
          points: pts,
          color: col.withValues(alpha: now ? .16 : .06),
          borderColor: col,
          borderStrokeWidth: 1.5,
          pattern: now ? const StrokePattern.solid() : StrokePattern.dashed(segments: const [6, 5])));
    }
    final bb = (ar['bb'] as List? ?? const []).map((x) => (x as num).toDouble()).toList();
    if (bb.length != 4) continue;
    final sorted = [...ws]..sort((a, b) => (ji(b['lvl']) ?? 0) - (ji(a['lvl']) ?? 0));
    mk.add(Marker(
        point: LatLng((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2),
        width: 24,
        height: 24,
        child: GestureDetector(
            onTap: () => onTap(js(ar['name']), sorted),
            child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: col, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 4)]),
                child: Text('⚠', style: TextStyle(fontSize: 12, color: fgOn(col)))))));
  }
  return [if (pg.isNotEmpty) PolygonLayer(polygons: pg), if (mk.isNotEmpty) MarkerLayer(markers: mk)];
}

/// Zeilen fürs Info-Blatt eines Gebiets
List<String> mtPopLines(IncStore s, List<J> ws) => [
      for (final w in ws) 'Stufe ${ji(w['lvl'])} · ${mtName(s, w)}${mtWhen(w).isNotEmpty ? ' · ${mtWhen(w)}' : ''}${js(mtT(w)['hd']).isNotEmpty && js(mtT(w)['hd']) != mtName(s, w) ? '\n${js(mtT(w)['hd'])}' : ''}',
      mtSrc,
    ];
