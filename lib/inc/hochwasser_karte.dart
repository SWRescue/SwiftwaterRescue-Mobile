// Kartenebenen zum Hochwasser (SWRescue/SwiftwaterRescue#248, Gegenstück zu stellenkarte.ts, kontrollkarte.ts, flaechenkarte.ts,
// sperrenkarte.ts, gefahrenkarte.ts und pegelpunktkarte.ts der Web-App). Schilder, die sich überdecken würden, werden zusammengefasst.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'flaeche.dart' show tiefenText;
import 'gefahren.dart' show gefahrText;
import 'hochwasser_regeln.dart';
import 'kartenblatt.dart';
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
            () => g.length == 1 || k.zoom >= 18 ? _stelleBlatt(s, map, js(g.first['id'])) : map.fitPts([for (final x in g) punktVon(x)!]),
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
                        onTap: () => _gebietBlatt(s, map, js(g['id'])),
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
                        onTap: () => _hausBlatt(s, map, js(h['id'])),
                        child: Container(
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: hexColor(m.farbe), border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(7)),
                            child: Text(m.zeichen, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold))))),
    ]),
  ];
}

/// Fenster «Hochwasser» mit diesem Reiter öffnen
void hwOeffnen(IncStore s, MapCtl map, String reiter) {
  s.hwWahl.hw = reiter;
  map.openPanel('hw');
}

/// Gezeigter Stand gefüllt, die Annahme der Leitung gestrichelt und mit ihrer Zeit beschriftet; ein Entwurf verdrängt beide.
/// Nicht antippbar: Darunter liegen Karte, Stellen und Häuser.
List<Widget> flutEbene(IncStore s) {
  if (!s.flutAn || !s.vis('flut')) return const [];
  final entwurf = s.canManage ? s.hwWahl.entwurf : null, erwartet = entwurf == null ? s.flutErwartet : null, stand = s.flutGezeigt;
  final gefuellt = entwurf?.flaechen ?? (stand == null || stand['id'] == erwartet?['id'] ? const <J>[] : jl(stand['flaechen'])), annahme = jl(erwartet?['flaechen']);
  if (gefuellt.isEmpty && annahme.isEmpty) return const [];
  // flache zuerst, damit tiefe Stellen oben liegen
  List<(J, List<LatLng>)> geordnet(List<J> l) => [
        for (final f in [...l]..sort((a, b) => (ji(a['rang']) ?? 0) - (ji(b['rang']) ?? 0)))
          if (punkteVon(f['punkte']) case final p when p.length > 2) (f, p),
      ];
  final a = geordnet(annahme), g = geordnet(gefuellt);
  return [
    IgnorePointer(
        child: PolygonLayer(polygons: [
      for (final (f, p) in a)
        Polygon(points: p, color: hexColor(f['farbe']).withValues(alpha: .08), borderColor: hexColor(f['farbe']), borderStrokeWidth: 3, pattern: StrokePattern.dashed(segments: const [8, 7])),
      for (final (f, p) in g) Polygon(points: p, color: hexColor(f['farbe']).withValues(alpha: .45), borderColor: const Color(0xFF0B4AA2), borderStrokeWidth: 2),
    ])),
    MarkerLayer(markers: [
      if (a.isNotEmpty)
        if (LatLngBounds.fromPoints([for (final (_, p) in a) ...p]) case final r)
          hwText(LatLng(r.north, r.center.longitude), 'erwartet ${zeitText(zeitS(erwartet!['zeit']), s.now)}', key: const Key('flut-erwartet')),
      // am unteren Rand, damit die Mitte mit Stellen und Häusern frei bleibt
      for (final (f, p) in g) hwText(p.reduce((x, y) => y.latitude < x.latitude ? y : x), tiefenText(f), oben: false),
    ]),
  ];
}

/// Sperren als rot-weisses Band und Tafel mit der Geltung
List<Widget> sperrenEbene(IncStore s, MapCtl map) {
  if (!s.flutAn || !s.vis('sperren')) return const [];
  final l = [for (final x in [...s.sperren, ...s.sperrenWartend]) if (punkteVon(x['punkte']) case final p when p.isNotEmpty) (x, p)];
  if (l.isEmpty) return const [];
  const rot = Color(0xFFC62828);
  return [
    PolylineLayer(polylines: [
      for (final (_, p) in l)
        if (p.length > 1) ...[
          Polyline(points: p, color: Colors.white, strokeWidth: 12, strokeCap: StrokeCap.butt),
          Polyline(points: p, color: rot, strokeWidth: 9, strokeCap: StrokeCap.butt, pattern: StrokePattern.dashed(segments: const [10, 8])),
        ],
    ]),
    MarkerLayer(markers: [
      for (final (x, p) in l)
        hwMarke(p[(p.length - 1) ~/ 2], hwSchild('⛔ ${tr(sperrTafel[x['fuer']] ?? 'gesperrt')}', rot), () => _sperreBlatt(s, map, js(x['id'])),
            breite: 170, alignment: p.length > 1 ? Alignment.bottomCenter : Alignment.center, key: Key('sperre-marke-${x['id']}')),
    ]),
  ];
}

/// Gefahren als Schilder, dazu der empfohlene Abstand als Kreis um den genauen Ort
List<Widget> gefahrenEbene(IncStore s, MapCtl map, MapCamera k) {
  final l = s.flutAn && s.vis('gefahren') ? [for (final g in [...s.gefahrstellen, ...s.gefahrstellenWartend]) if (punktVon(g) != null) g] : const <J>[];
  if (l.isEmpty) return const [];
  final farbe = hexColor(gefahrFarbe), marken = s.stellenOn && s.vis('stellen') ? [for (final b in stellenBuendel(s.stellen, hwPixel(k))) punktVon(b.first)!] : const <LatLng>[];
  return [
    IgnorePointer(
        child: CircleLayer(circles: [
      for (final g in l)
        if ((jn(g['abstandM']) ?? 0) > 0)
          CircleMarker(point: punktVon(g)!, radius: jn(g['abstandM'])!.toDouble(), useRadiusInMeter: true, color: farbe.withValues(alpha: .12), borderColor: farbe, borderStrokeWidth: 2),
    ])),
    MarkerLayer(markers: [
      for (final x in gefahrenschilder(l, marken, hwPixel(k)))
        if ({for (final g in x.gefahren) js(g['art'])} case final arten)
          Marker(
              key: Key('gefahr-marke-${x.gefahren.first['id']}'),
              point: x.punkt,
              width: 170,
              // unter der Marke der Stelle, damit deren Personenzahl sichtbar bleibt; der Rahmen reicht dazu weiter hinunter
              height: x.unterStelle ? 2 * _darunter + 32 : 32,
              child: Align(
                  alignment: x.unterStelle ? Alignment.bottomCenter : Alignment.center,
                  child: GestureDetector(
                      onTap: () => _gefahrBlatt(s, map, [for (final g in x.gefahren) js(g['id'])]),
                      child: Semantics(
                          label: [for (final g in x.gefahren) [trn(gefahrenArten[g['art']] ?? 'Gefahr'), if (js(g['bemerkung']).isNotEmpty) js(g['bemerkung'])].join(' · ')].join(', '),
                          child: hwSchild(arten.length == 1 ? gefahrText(arten.first) : arten.map(gefahrSymbol).join(' '), farbe))))),
    ]),
  ];
}

/// So viel tiefer (px) steht das Schild einer Gefahr bei einer Einsatzstelle
const _darunter = 26.0;

/// Eigene Pegelpunkte als «P1 +62 ▲», rot mit Warnung, orange bei überfälliger Ablesung
List<Widget> pegelEbene(IncStore s, MapCtl map) {
  final l = s.pegelAn && s.vis('pegelpunkte') ? s.pegelpunkte : const <J>[];
  return [
    if (l.isNotEmpty)
      MarkerLayer(markers: [
        for (final p in l)
          if (punktVon(p) case final x?)
            hwMarke(x, hwSchild('${js(p['kuerzel'])} ${vorzeichen(jn(p['zentimeter']))} ${pegelPfeil(p)}'.trim(), hexColor(pegelstand(p, s.now).farbe)), () => _pegelBlatt(s, map, js(p['id'])), key: Key('pegel-marke-${p['id']}')),
      ]),
  ];
}

// ---------- Blätter zu den Elementen (SWRescue/SwiftwaterRescue#344): kurz auf der Karte, bearbeitet wird im Fenster ----------

J? _mit(Iterable<J> l, String id) => l.where((x) => js(x['id']) == id).firstOrNull;

void _stelleBlatt(IncStore s, MapCtl map, String id) => blattZeigen(map.ctx, s, () {
      final x = _mit(s.stellen, id), p = x == null ? null : punktVon(x);
      if (x == null) return null;
      final farbe = hexColor(stellenFarbe(x)), name = stellenName(x, s.csys), alter = ((s.now - (zeitS(x['gemeldet']) ?? s.now)) / 60).floor().clamp(0, 1 << 30);
      return Blatt(
          titel: name,
          art: '${tr('Einsatzstelle')} ${js(x['kuerzel'])}',
          farbe: farbe,
          zeichen: blattSchild(js(x['kuerzel']), farbe),
          chips: [(dringlichkeiten[x['dringlichkeit']] ?? '', farbe), (stellenStand[x['stand']] ?? '', null)],
          warnung: stelleDringt(x, s.now) ? 'Seit $alter min ohne Auftrag' : '',
          angaben: [('Bedarf', stellenAnzahl(x)), ('Objekt', name == js(x['objekt']) ? '' : js(x['objekt'])), ('Zusatz', js(x['zusatz'])), ('Gemeldet', 'vor $alter min')],
          lat: p?.latitude,
          lon: p?.longitude,
          navName: name,
          aktionen: [BlattAktion('Einsatzstelle öffnen', () => stelleOeffnen(s, map, id), icon: Icons.open_in_full)]);
    }, karte: map);

void _gebietBlatt(IncStore s, MapCtl map, String id) => blattZeigen(map.ctx, s, () {
      final g = _mit(s.kontrollgebiete, id);
      if (g == null) return null;
      final h = s.haeuserIn(g['id']), farbe = hexColor(gebietsFarbe), l = punkteVon(g['flaeche']);
      return Blatt(
          titel: js(g['name']).isEmpty ? js(g['kuerzel']) : js(g['name']),
          art: '${tr('Kontrollgebiet')} ${js(g['kuerzel'])}',
          farbe: farbe,
          zeichen: blattSchild(js(g['kuerzel']), farbe),
          werte: [('${h.where((x) => x['stand'] != null).length} von ${h.length}', 'Häuser kontrolliert'), ('${h.where(nochmalsHin).length}', 'nochmals hin')],
          lat: l.isEmpty ? null : LatLngBounds.fromPoints(l).center.latitude,
          lon: l.isEmpty ? null : LatLngBounds.fromPoints(l).center.longitude,
          haupt: BlattAktion('Kontrolle öffnen', () => kontrolleOeffnen(s, map, id), icon: Icons.open_in_full));
    }, karte: map);

void _hausBlatt(IncStore s, MapCtl map, String id) => blattZeigen(map.ctx, s, () {
      final h = _mit(s.haeuser, id), p = h == null ? null : punktVon(h);
      if (h == null) return null;
      final m = hausMarke(h, s.stellen), farbe = hexColor(m.farbe), nochmals = zeitS(h['nochmalsUm']);
      return Blatt(
          titel: js(h['adresse']).isEmpty ? 'Gebäude ohne Adresse' : js(h['adresse']),
          art: '${tr('Kontrollgebiet')} ${js(_mit(s.kontrollgebiete, js(h['gebietId']))?['kuerzel'])}',
          farbe: farbe,
          zeichen: blattSchild(m.zeichen, farbe),
          chips: [(ergebnisVon(h['stand']).name, farbe)],
          warnung: nochmalsFaellig(h, s.now) ? 'Nochmals hin: jetzt fällig' : '',
          angaben: [('Nochmals hin', nochmals == null ? '' : zeitText(nochmals, s.now))],
          lat: p?.latitude,
          lon: p?.longitude,
          haupt: BlattAktion('Kontrolle öffnen', () => kontrolleOeffnen(s, map, js(h['gebietId']), id), icon: Icons.open_in_full));
    }, karte: map);

void _sperreBlatt(IncStore s, MapCtl map, String id) => blattZeigen(map.ctx, s, () {
      final x = _mit([...s.sperren, ...s.sperrenWartend], id), l = punkteVon(x?['punkte']);
      if (x == null || l.isEmpty) return null;
      const rot = Color(0xFFC62828);
      final p = l[(l.length - 1) ~/ 2];
      return Blatt(
          titel: js(x['bemerkung']).isEmpty ? (sperrGruende[x['grund']] ?? 'Gesperrte Strasse') : js(x['bemerkung']),
          art: 'Gesperrte Strasse',
          farbe: rot,
          zeichen: blattSchild('⛔', rot),
          chips: [(sperrTafel[x['fuer']] ?? 'gesperrt', rot)],
          angaben: [('Grund', sperrGruende[x['grund']] ?? ''), ('Gesperrt für', sperrGeltung[x['fuer']] ?? '')],
          lat: p.latitude,
          lon: p.longitude,
          navigieren: false,
          aktionen: [BlattAktion('Sperren öffnen', () => hwOeffnen(s, map, 'sperren'), icon: Icons.open_in_full)]);
    }, karte: map);

void _gefahrBlatt(IncStore s, MapCtl map, List<String> ids) => blattZeigen(map.ctx, s, () {
      final l = [for (final g in [...s.gefahrstellen, ...s.gefahrstellenWartend]) if (ids.contains(js(g['id']))) g];
      if (l.isEmpty) return null;
      final farbe = hexColor(gefahrFarbe), p = punktVon(l.first), eine = l.length == 1;
      return Blatt(
          titel: {for (final g in l) tr(gefahrenArten[g['art']] ?? 'Gefahr')}.join(', '),
          art: eine ? 'Gefahr' : '${l.length} Gefahren an dieser Stelle',
          farbe: farbe,
          zeichen: blattSchild(gefahrSymbol(l.first['art']), farbe),
          angaben: [
            for (final g in l) ...[
              (eine ? 'Bemerkung' : (gefahrenArten[g['art']] ?? 'Gefahr'), js(g['bemerkung'])),
              if ((ji(g['abstandM']) ?? 0) > 0) ('Abstand halten', '${ji(g['abstandM'])} m'),
              ('Gemeldet', zeitText(zeitS(g['gemeldet']), s.now)),
            ],
          ],
          lat: p?.latitude,
          lon: p?.longitude,
          navigieren: false,
          aktionen: [BlattAktion('Gefahren öffnen', () => hwOeffnen(s, map, 'gefahren'), icon: Icons.open_in_full)]);
    }, karte: map);

void _pegelBlatt(IncStore s, MapCtl map, String id) => blattZeigen(map.ctx, s, () {
      final x = _mit(s.pegelpunkte, id), p = x == null ? null : punktVon(x);
      if (x == null) return null;
      final stand = pegelstand(x, s.now), farbe = hexColor(stand.farbe), trend = jn(x['cmProStunde']);
      return Blatt(
          titel: js(x['name']),
          art: '${tr('Eigener Pegelpunkt')} ${js(x['kuerzel'])}',
          farbe: farbe,
          zeichen: blattSchild(js(x['kuerzel']), farbe),
          warnung: x['warnung'] == null ? '' : (x['warnung'] == 'schwelle' ? 'Schwelle erreicht' : 'Wasser steigt rasch'),
          werte: [
            ('${vorzeichen(jn(x['zentimeter']))} cm ${pegelPfeil(x)}'.trim(), 'seit der ersten Ablesung'),
            if (trend != null) ('${vorzeichen(trend.round())} cm/h', 'Trend'),
          ],
          lat: p?.latitude,
          lon: p?.longitude,
          haupt: BlattAktion('Pegelpunkt öffnen', () {
            s.hwWahl.punkt = id;
            hwOeffnen(s, map, 'pegel');
          }, icon: Icons.open_in_full),
          stand: x['zeit'] == null ? '' : tr('abgelesen ${zeitText(zeitS(x['zeit']), s.now)}'));
    }, karte: map);
