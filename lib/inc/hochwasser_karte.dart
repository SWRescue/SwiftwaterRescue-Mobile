// Kartenebenen zum Hochwasser (SWRescue/SwiftwaterRescue#248, Gegenstück zu stellenkarte.ts, kontrollkarte.ts, flaechenkarte.ts,
// sperrenkarte.ts, gefahrenkarte.ts und pegelpunktkarte.ts der Web-App). Schilder, die sich überdecken würden, werden zusammengefasst.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'kontrolle.dart';
import 'kontrolle_regeln.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

/// Lage eines Punkts in Pixeln beim aktuellen Zoom
math.Point<double> Function(LatLng) hwPixel(MapCamera k) => (p) {
      final o = k.projectAtZoom(p);
      return math.Point(o.dx, o.dy);
    };

/// Schild mit weisser Schrift und weissem Rand
Widget hwSchild(String text, Color farbe) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: farbe, border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(color: Color(0x70000000), blurRadius: 4, offset: Offset(0, 1))]),
    child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)));

Marker hwMarke(LatLng p, Widget bild, VoidCallback onTap, {double breite = 120, double hoehe = 32, Alignment alignment = Alignment.center, Key? key}) => Marker(
    key: key, point: p, width: breite, height: hoehe, alignment: alignment, child: GestureDetector(onTap: onTap, behavior: HitTestBehavior.deferToChild, child: Center(child: bild)));

/// Einsatzstellen; beim Herauszoomen werden nahe Stellen zusammengefasst
List<Widget> stellenEbene(IncStore s, MapCtl map, MapCamera k) {
  if (!s.stellenOn || !s.vis('stellen')) return const [];
  return [
    MarkerLayer(markers: [
      // die dringendste zuletzt, damit sie zuoberst liegt
      for (final g in stellenBuendel(s.stellen, hwPixel(k)).reversed)
        hwMarke(punktVon(g.first)!, hwSchild(buendelMarke(g), hexColor(stellenFarbe(g.first))),
            () => g.length == 1 || k.zoom >= 18 ? stelleOeffnen(s, map, js(g.first['id'])) : map.fitPts([for (final x in g) punktVon(x)!]),
            key: Key('stelle-marke-${g.first['id']}')),
    ]),
  ];
}

/// Ab hier steht jedes Haus einzeln auf der Karte
const _hausZoom = 17;

/// Beschriftung einer Fläche: am oberen oder unteren Rand, damit sie nichts darin verdeckt
Marker hwText(LatLng p, String text, {bool oben = true, Key? key}) => Marker(
    key: key,
    point: p,
    width: 220,
    height: 24,
    alignment: oben ? Alignment.topCenter : Alignment.bottomCenter,
    child: IgnorePointer(
        child: Center(
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(color: const Color(0xE6FFFFFF), borderRadius: BorderRadius.circular(6)),
                child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF1C2A33), fontSize: 12, fontWeight: FontWeight.w600))))));

/// Kontrollgebiete gestrichelt mit Fortschritt; beim Heranzoomen dazu jedes Haus im Ausschnitt
List<Widget> kontrolleEbene(IncStore s, MapCtl map, MapCamera k) {
  final gebiete = s.kontrollgebiete;
  if (gebiete.isEmpty || !s.vis('stellen')) return const [];
  final rand = LatLngBounds.fromPoints([k.visibleBounds.northWest, k.visibleBounds.southEast]), stellen = s.stellen;
  final laufend = {for (final x in stellen) if (stelleLaeuft(x)) x['id']};
  return [
    PolygonLayer(polygons: [
      for (final g in gebiete)
        if (punkteVon(g['flaeche']) case final l when l.length > 2)
          Polygon(points: l, color: hexColor(gebietsFarbe).withValues(alpha: .08), borderColor: hexColor(gebietsFarbe), borderStrokeWidth: 3, pattern: StrokePattern.dashed(segments: const [9, 6])),
    ]),
    MarkerLayer(markers: [
      for (final g in gebiete)
        if (punkteVon(g['flaeche']) case final l when l.length > 2)
          if (s.haeuserIn(g['id']) case final h)
            Marker(
                key: Key('gebiet-marke-${g['id']}'),
                point: LatLng(l.map((p) => p.latitude).reduce(math.max), LatLngBounds.fromPoints(l).center.longitude),
                width: 160,
                height: 28,
                alignment: Alignment.topCenter,
                child: Center(
                    child: GestureDetector(
                        onTap: () => kontrolleOeffnen(s, map, js(g['id'])),
                        child: hwSchild('${js(g['kuerzel'])} · ${tr('${h.where((x) => x['stand'] != null).length} von ${h.length}')}', hexColor(gebietsFarbe))))),
      if (k.zoom >= _hausZoom)
        for (final h in s.haeuser)
          if (punktVon(h) case final p? when rand.contains(p))
            // Angetroffene Personen sind eine Einsatzstelle: Solange sie läuft, steht dort ihre Marke
            if (!jl(h['ergebnisse']).any((x) => laufend.contains(x['stelleId'])))
              if (hausMarke(h, stellen) case final m)
                Marker(
                    key: Key('haus-marke-${h['id']}'),
                    point: p,
                    width: 28,
                    height: 28,
                    child: GestureDetector(
                        onTap: () => kontrolleOeffnen(s, map, js(h['gebietId']), js(h['id'])),
                        child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: hexColor(m.farbe), border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(7)),
                            child: Text(m.zeichen, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold))))),
    ]),
  ];
}
