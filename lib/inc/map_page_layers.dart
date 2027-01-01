// Native Einsatz-App: Kartenebenen (Lage, Markierungen, Rettlinge, Helikopter, weitere Einsätze). Teil von map_page.dart (Extension auf _IncPageState, Felder und Overrides bleiben in der Klasse).
part of 'map_page.dart';

extension _IncLayers on _IncPageState {
  Widget _label(String t, {Color? bg}) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(color: (bg ?? Colors.black).withValues(alpha: .65), borderRadius: BorderRadius.circular(4)),
      child: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11)));

  // Bereiche und Linien (Issue #176): kein Symbol in der Mitte wie in der Web-App, nur die Bezeichnung; unsichtbare Fläche zum Antippen
  static const Widget _noDot = SizedBox(width: 24, height: 18);

  Marker _dotMk(LatLng p, Widget dot, String? label, VoidCallback onTap, {double w = 120}) => Marker(
      point: p,
      width: w,
      height: 76, // Platz für die Beschriftung unter dem Symbol, auch bei grosser Schrift (SWRescue/SwiftwaterRescue#278)
      alignment: Alignment.center,
      child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.translucent,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 20),
            dot,
            if (label != null && label.isNotEmpty) _label(label),
          ])));

  Marker _ortMk(LatLng p, Widget bild, VoidCallback onTap) => Marker(point: p, width: 34, height: 34, child: GestureDetector(onTap: onTap, behavior: HitTestBehavior.translucent, child: Center(child: bild)));

  /// Markierung mit Einsatzsymbol (Issue #146): Symbol mit der Mitte bzw. dem unteren Rand (sym_foot, z. B. Einsatzleitung) auf dem Punkt, Name darunter
  Marker _symMk(LatLng p, J m, VoidCallback onTap) {
    const sz = 32.0, h = 96.0;
    final foot = m['sym_foot'] == 1, label = js(m['label']).isEmpty ? js(m['name']) : js(m['label']);
    return Marker(
        point: p,
        width: 130,
        height: h,
        alignment: Alignment.center,
        child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.translucent,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(height: foot ? h / 2 - sz : h / 2 - sz / 2),
              symPic(s, js(m['sym']), size: sz),
              if (label.isNotEmpty) _label(label),
            ])));
  }

  List<Widget> _layers(BuildContext c) {
    final i = s.inc, out = <Widget>[];
    Widget? placeMks; // Marker der festen Standorte, erst nach den Fahrzeugen eingefügt (sonst verdeckt)
    // Unwetterwarnungen (Issue #247): Warngebiete zuunterst, ⚠ öffnet die Warnungen des Gebiets
    out.addAll(meteoLayers(s, (name, ws) => _blatt(() => Blatt(titel: name, art: 'Unwetterwarnung', zeichen: const Icon(Icons.warning_amber, size: 32, color: Color(0xFFE07B00)), weiteres: (c) => ws.map((w) => mtRow(s, w)).toList(), stand: mtSrc))));
    if (i != null) out.addAll(flutEbene(s)); // SWRescue/SwiftwaterRescue#248
    // feste Standorte
    if (s.vis('place')) {
      final pl = s.places.where((p) => placeShown(s, p) && !s.poiHide.contains('f${p['id']}')).toList();
      final lbl = pcLbl(s);
      final areas = pl.where(placeArea).toList(), lines = pl.where(placeLine).toList();
      // Stellen des Gefahrenkatasters: Was jetzt gefährlich ist, in der Farbe der Beurteilung, nicht Beurteiltes blass
      Color farbe(J p) => switch (stellenurteil(p)?.ton) {
            Stellenton.warnung => stellenfarbe(Stellenton.warnung),
            Stellenton.ernst => stellenfarbe(Stellenton.ernst),
            Stellenton.info => hexColor(p['color']).withValues(alpha: .55),
            _ => hexColor(p['color']),
          };
      // feste Linien (Issue #134, z. B. Fahrrinnen): breiter gestrichelter Strich, Marker und Navigation auf halber Länge
      if (lines.isNotEmpty) {
        out.add(PolylineLayer(
            polylines: lines
                .map((p) =>
                    Polyline(points: placePts(p), color: farbe(p), strokeWidth: 4, pattern: StrokePattern.dashed(segments: const [14, 7])))
                .toList()));
      }
      if (areas.isNotEmpty) {
        out.add(PolygonLayer(
            polygons: areas
                .map((p) => Polygon(
                    points: placePts(p),
                    color: farbe(p).withValues(alpha: .15),
                    borderColor: farbe(p),
                    borderStrokeWidth: 2,
                    pattern: StrokePattern.dashed(segments: const [8, 6])))
                .toList()));
      }
      placeMks = MarkerLayer(
          markers: pl.map((p) {
        final ll = llOf(p)!, area = placeArea(p), line = placeLine(p);
        return _dotMk(
            ll,
            area || line
                ? _noDot
                : _placeSchild(p),
            lbl ? '${placeBadge(s, p)}${js(p['name'])}' : null,
            () => _placeSheet(p));
      }).toList());
    }
    // Geodaten-Ebene (Issue #182): grau, gestrichelt, Kürzel der Objektart
    // mc.camera erst nach onMapReady: beim ersten Aufbau ist die Karte noch nicht gezeichnet, der Zugriff wirft und die Seite bleibt grau
    final gi = _mapReady ? geo.items(mc.camera) : const <J>[];
    if (gi.isNotEmpty) {
      const gc = Color(0xFF5C677D);
      final gl = gi.where((it) => it['pts'] is List && jb(it['line'])).toList(), ga = gi.where((it) => it['pts'] is List && !jb(it['line'])).toList();
      List<LatLng> pts(J it) => (it['pts'] as List).whereType<List>().map((q) => LatLng(jd(q[0])!, jd(q[1])!)).toList();
      if (gl.isNotEmpty) out.add(PolylineLayer(polylines: gl.map((it) => Polyline(points: pts(it), color: gc, strokeWidth: 2, pattern: StrokePattern.dashed(segments: const [3, 5]))).toList()));
      if (ga.isNotEmpty) {
        out.add(PolygonLayer(
            polygons: ga.map((it) => Polygon(points: pts(it), color: gc.withValues(alpha: .08), borderColor: gc, borderStrokeWidth: 2, pattern: StrokePattern.dashed(segments: const [3, 5]))).toList()));
      }
      out.add(MarkerLayer(
          markers: gi
              .map((it) => _dotMk(
                  LatLng(jd(it['lat'])!, jd(it['lon'])!),
                  Container(
                      width: 24,
                      height: 18,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: gc.withValues(alpha: .85), borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.white, width: 1.5)),
                      child: Text(js(geo.kindOf(js(it['kind']))?['abbr']), style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.bold))),
                  null,
                  () => _geoSheet(it)))
              .toList()));
    }
    // Messstationen Pegel & Abfluss (Issue #165), auch ohne Einsatz (persönliche)
    final hy = hydroLayer(s, (id) {
      _blatt(() {
        final st = s.hyStation(id);
        if (st == null) return null;
        final v = s.hyData[id], g = ji(v?['danger']), f = s.hyFlow[id], fq = hyFqLine(s, id);
        final abfluss = jd(v?['flow']), pegel = jd(v?['height']) ?? jd(v?['level']), temp = jd(v?['temp']);
        return Blatt(
            titel: hyName(st),
            art: 'Messstation BAFU $id',
            farbe: hyColor(g),
            zeichen: svgBild(stationSvg(g), width: 30, height: 40),
            chips: [if (g != null) ('Gefahrenstufe $g', hyColor(g)), if (js(v?['cls']).isNotEmpty) (js(v!['cls']), null)],
            warnung: v == null ? hyNow(s, id) : '',
            werte: [
              if (f != null) (s.spd(f['v']), 'Fliessgeschwindigkeit'),
              if (abfluss != null) ('${abfluss.toStringAsFixed(abfluss < 1 ? 3 : (abfluss < 10 ? 2 : 1))} m³/s', 'Abfluss'),
              if (pegel != null) ('${pegel.toStringAsFixed(2)} ${jd(v?['height']) != null ? 'm ü. M.' : 'm'}', 'Pegel'),
              if (temp != null) ('${temp.toStringAsFixed(1)} °C', 'Wassertemperatur'),
            ],
            angaben: [
              ('Entfernung', hyDist(s, id)),
            ],
            texte: [?fq, ...hyPh(s, id)],
            lat: jd(st['lat']),
            lon: jd(st['lon']),
            navName: hyName(st),
            aktionen: [
              BlattAktion('Stationsseite BAFU', () => hyOpenBafu(id), icon: Icons.open_in_new),
              if (f != null && !s.demo) BlattAktion('Kennlinie', () => openWeb(context, s, 'kennlinie.html?st=$id'), icon: Icons.show_chart),
            ],
            weiteres: (c) => hyFpExtra(c, s, id, hyName(st), (v, src) => s.act('incident/flow', {'flow_ms': v, 'src': src}, 'Fliessgeschwindigkeit übernommen')),
            stand: v?['at'] == null ? '' : 'Messung ${fmtT(jn(v!['at']))} · BAFU');
      });
    });
    out.addAll(flowLayers(s)); // Fliessgeschwindigkeit je Abschnitt (Issue #254), unter den Stationen
    if (hy != null) out.add(hy);
    // Fahrzeuge (Issue #177): je Kette ein Marker beim obersten Fahrzeug, auch ohne Einsatz (Sichtbarkeit bestimmt der Server)
    if (s.vis('veh') && vehOf(s) != null) {
      out.add(MarkerLayer(
          markers: vehGroups(s).map((g) {
        // getrennt am selben Ort stehende Ketten untereinander in einem Marker
        final r = g.first, cs = [for (final x in g) (x, vehKids(s, ji(x['id'])))], all = [for (final c in cs) ...[c.$1, ...c.$2]];
        final n = cs.map((c) => 1 + c.$2.length).reduce((a, b) => a > b ? a : b);
        return Marker(
            point: llOf(r)!,
            width: 60.0 + 70 * n,
            height: 14.0 + 28 * g.length,
            alignment: Alignment.topCenter, // Spitze unten am Standort
            child: GestureDetector(
                onTap: () => _fahrzeugBlatt([for (final v in all) ji(v['id'])], g.length > 1),
                child: Align(alignment: Alignment.bottomCenter, child: vehGroupChip(s, g))));
      }).toList()));
    }
    if (placeMks != null) out.add(placeMks); // feste Standorte über den Fahrzeugen
    if (i == null) {
      _selfLayer(out);
      return out;
    }
    _othLayers(out); // übrige laufende Einsätze (Issue #167), unter der Lage des angezeigten
    // Suchgebiet
    final a = s.area;
    if (a != null && s.vis('area')) {
      if (a.circles.isNotEmpty) {
        out.add(CircleLayer(
            circles: a.circles
                .map((x) => CircleMarker(
                    point: x.c, radius: x.r, useRadiusInMeter: true, color: accRed.withValues(alpha: .12), borderColor: accRed, borderStrokeWidth: 2))
                .toList()));
      }
      final fluss = [for (final p in a.parts) if (!p.amSee) ...p.polys]; // die Suchkreise am See zeichnet seeLayers
      if (fluss.isNotEmpty) {
        out.add(PolygonLayer(
            polygons: fluss.map((pl) => Polygon(points: pl, color: accRed.withValues(alpha: .28), borderColor: accRed, borderStrokeWidth: 1)).toList()));
      }
      if (a.lines.isNotEmpty) out.add(PolylineLayer(polylines: a.lines.map((l) => Polyline(points: l, color: accRed, strokeWidth: 3)).toList()));
    }
    out.addAll(seeLayers(s));
    // abgesuchte Strecken (Issue #243): grün = abgesucht (verblasst über st.swept.h Stunden), grau gestrichelt = nie bzw. zurückgesetzt; Antippen in _onTap
    // Mit Bewertung des Servers gilt die Farbe der Stufe, ohne Verblassen (SWRescue/SwiftwaterRescue#215)
    if (a != null && s.swOn && s.vis('sw') && s.swSegs.isNotEmpty) {
      final fade = s.swFade;
      // je Ufer das halbe Band neben der Gewässerachse (links und rechts in Fliessrichtung), das Wasser auf der Achse, nur wenn abgesucht
      Polygon half(SwSeg x, String u) {
        final z = x.sides[u]!, pts = [...x.pts, ...sweptShift(x.pts, u == 'l' ? bankM : -bankM).reversed];
        if (z.at == null) {
          return Polygon(
              points: pts,
              color: const Color(0xFF8A8F98).withValues(alpha: .3),
              borderColor: const Color(0xCC8A8F98),
              borderStrokeWidth: 1,
              pattern: StrokePattern.dashed(segments: const [4, 4]));
        }
        if (s.swStufe(x.k, u) case final st?) {
          final c = stufenfarbe(st);
          return Polygon(points: pts, color: c.withValues(alpha: .6), borderColor: c.withValues(alpha: .95), borderStrokeWidth: 1);
        }
        final f = ((s.now - z.at!) / fade).clamp(0.0, 1.0);
        return Polygon(points: pts, color: const Color(0xFF22C55E).withValues(alpha: .6 - .42 * f), borderColor: const Color(0xFF16A34A).withValues(alpha: .9 - .6 * f), borderStrokeWidth: 1);
      }

      out.add(PolygonLayer(polygons: [for (final x in s.swSegs) ...[half(x, 'l'), half(x, 'r')]]));
      final wet = s.swSegs.where((x) => x.sides['w']!.at != null).toList();
      if (wet.isNotEmpty) {
        out.add(PolylineLayer(polylines: [
          for (final x in wet)
            Polyline(
                points: x.pts,
                color: switch (s.swStufe(x.k, 'w')) {
                  final st? => stufenfarbe(st).withValues(alpha: .95),
                  _ => const Color(0xFF0EA5E9).withValues(alpha: .95 - .6 * ((s.now - x.sides['w']!.at!) / fade).clamp(0.0, 1.0)),
                },
                strokeWidth: 4),
        ]));
      }
    }
    // Abfangplan (SWRescue/SwiftwaterRescue#212): Stellen in der Farbe der Ampel, solange das Fenster offen ist
    if (_panel == 'abf' && s.abf != null) {
      out.add(MarkerLayer(markers: [
        for (final z in s.abfPlan()?.stellen ?? const <AbfZeile>[])
          Marker(
              point: z.w.s.p,
              width: 170,
              height: 44,
              alignment: Alignment.topCenter,
              child: IgnorePointer(
                  child: Center(
                      child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(color: abfColor(z.ampel), border: Border.all(color: Colors.white, width: 2), borderRadius: BorderRadius.circular(6)),
                          child: Text(z.ampel == null ? z.w.s.name : '${z.w.s.name} · ${tr(abfAmpelName[z.ampel]!)}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: abfFg(z.ampel), fontSize: 12, fontWeight: FontWeight.bold)))))),
      ]));
    }
    // Bereiche und Markierungen
    final ps = s.pois.where((p) => p['removed'] != 1 && p['removed'] != true && !s.poiHide.contains('${p['id']}')).toList();
    final ars = ps.where((p) => js(p['kind']) == 'area' && s.vis('ar')).toList(), pts = ps.where((p) => js(p['kind']) == 'point' && s.vis('pt')).toList();
    // Linien der Einsatzleitung (Issue #150): durchgezogen (feste Linien gestrichelt), Marker und Navigation auf halber Länge
    final lns = ps.where((p) => js(p['kind']) == 'line' && s.vis('ln')).toList();
    if (lns.isNotEmpty) {
      out.add(PolylineLayer(polylines: lns.map((p) => Polyline(points: poiPts(p), color: hexColor(p['color']), strokeWidth: 4)).toList()));
    }
    // Aufträge der Einsatzleitung (SWRescue/SwiftwaterRescue#117): laufende Abschnitte in der Farbe des Auftrags, Kürzel auf halber Länge
    if (s.taskOn && s.vis('task')) {
      final ts = [for (final a in s.tasks) if (taskRuns(a) && a['place'] == 'abschnitt' && taskLine(a).length > 1) a];
      if (ts.isNotEmpty) {
        out.add(PolylineLayer(polylines: [
          for (final a in ts)
            Polyline(
                points: taskLine(a),
                color: hexColor(a['color'], hexColor(taskColor)).withValues(alpha: .85),
                strokeWidth: 7,
                borderColor: Colors.white,
                borderStrokeWidth: 1.5,
                pattern: a['st'] == 'open' ? StrokePattern.dashed(segments: const [14, 8]) : const StrokePattern.solid()),
        ]));
        out.add(MarkerLayer(markers: [
          for (final a in ts)
            Marker(
                point: taskMid(taskLine(a))!,
                width: 64,
                height: 26,
                child: GestureDetector(
                    onTap: () => _auftragBlatt(js(a['id'])),
                    child: Center(
                        child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                                color: hexColor(a['color'], hexColor(taskColor)),
                                border: Border.all(color: Colors.white, width: 2),
                                borderRadius: BorderRadius.circular(6),
                                boxShadow: const [BoxShadow(color: Color(0x70000000), blurRadius: 4, offset: Offset(0, 1))]),
                            child: Text(js(a['code']), maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)))))),
        ]));
      }
    }
    if (ars.isNotEmpty) {
      out.add(PolygonLayer(
          polygons: ars
              .map((p) => Polygon(points: poiPts(p), color: hexColor(p['color']).withValues(alpha: .25), borderColor: hexColor(p['color']), borderStrokeWidth: 2))
              .toList()));
    }
    out.add(MarkerLayer(markers: [
      ...ars.map((p) {
        final ll = poiPt(p)!;
        return _dotMk(ll, _noDot, js(p['label']).isEmpty ? js(p['name']) : js(p['label']),
            () => _poiSheet(p, ll));
      }),
      ...lns.map((p) {
        final ll = poiPt(p)!;
        return _dotMk(ll, _noDot, js(p['label']).isEmpty ? js(p['name']) : js(p['label']), () => _poiSheet(p, ll));
      }),
      ...pts.where((p) => p['sym'] != null).map((p) => _symMk(poiPt(p)!, p, () => _poiSheet(p, poiPt(p)!))),
      ...pts.where((p) => p['sym'] == null).map((p) {
        final ll = poiPt(p)!, col = hexColor(p['color']);
        return _dotMk(
            ll,
            Container(width: 18, height: 18, decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3))),
            js(p['label']).isEmpty ? js(p['name']) : js(p['label']),
            () => _poiSheet(p, ll));
      }),
    ]));
    out.addAll(photoLayers(s, this)); // Fotos (Issue #305): Vorschaubild und Blickkegel
    // PLS
    if (s.vis('pls')) {
      out.add(MarkerLayer(
          markers: s
              .plsList()
              .map((p) => Marker(
                  point: LatLng(p.lat, p.lon),
                  width: 26,
                  height: 26,
                  child: GestureDetector(
                      onTap: () => _blatt(() => Blatt(
                          titel: p.label,
                          art: 'Letzte Sichtung',
                          farbe: accRed,
                          zeichen: blattSchild('✕', accRed, rund: true),
                          chips: [if (!p.on) ('zählt nicht fürs Suchgebiet', null)],
                          angaben: [('Beginn der Drift', fmtDT(p.at ?? jn(i['alarm_at'])))],
                          lat: p.lat,
                          lon: p.lon)),
                      child: Opacity(
                          opacity: p.on ? 1 : .45,
                          child: Container(
                              decoration: BoxDecoration(
                                  color: accRed, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3), boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 3)]),
                              child: const Center(child: Icon(Icons.close, size: 14, color: Colors.white)))))))
              .toList()));
    }
    // Einsatzort und mit «Adresse suchen» gefundener Punkt
    if (s.vis('ort')) {
      if (llOf(s.ort) case final p?) {
        out.add(MarkerLayer(markers: [
          _ortMk(p, svgBild(einsatzortSvg(ortFarbe), width: 32, height: 32), () => _blatt(() {
                final o = s.ort, p = llOf(o);
                if (p == null) return null;
                return Blatt(
                    titel: ortText(o, s.csys),
                    art: 'Einsatzort',
                    farbe: ortFarbe,
                    zeichen: svgBild(einsatzortSvg(ortFarbe), width: 36, height: 36),
                    texte: [ortRest(o, s.csys)],
                    lat: p.latitude,
                    lon: p.longitude,
                    navigieren: false,
                    haupt: s.feat('nav') ? BlattAktion('Navigieren', () => ortNavigieren(s, p), icon: Icons.navigation_outlined) : null,
                    aktionen: [if (s.canManage) BlattAktion('Ändern', () => ortAendern(context, s, this), icon: Icons.edit_outlined)]);
              })),
        ]));
      }
    }
    if (s.gesucht case final g? when g.p != null) {
      final p = g.p!;
      out.add(MarkerLayer(markers: [
        _ortMk(p, const Icon(Icons.location_searching, size: 32, color: ortFarbe, shadows: [Shadow(color: Colors.white, blurRadius: 4)]), () => _blatt(() => Blatt(
            titel: g.adr,
            art: 'Gesuchte Adresse',
            farbe: ortFarbe,
            zeichen: const Icon(Icons.location_searching, size: 32, color: ortFarbe),
            lat: p.latitude,
            lon: p.longitude,
            aktionen: [
              if (s.ortOn && s.canManage)
                BlattAktion('Als Einsatzort übernehmen', () {
                  s.setGesucht(null);
                  ortAendern(context, s, this, vorlage: g);
                }, icon: Icons.flag_outlined),
              BlattAktion('Marke entfernen', () => s.setGesucht(null), icon: Icons.close),
            ]))),
      ]));
    }
    // Rettlinge und frühere Rettling-Markierungen
    if (s.vis('res') && s.feat('res')) {
      out.add(MarkerLayer(markers: [
        ...s.rescuees.where((r) => r['lat'] != null).map((r) {
          final ok = r['rescued_at'] != null, ll = llOf(r)!;
          return _dotMk(
              ll,
              Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: ok ? okGreen : accOrange, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                  child: Text(ok ? '✓' : 'R', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              js(r['name']),
              () => _blatt(() {
                    final x = s.rescuees.where((x) => ji(x['id']) == ji(r['id'])).firstOrNull, ll = llOf(x);
                    if (x == null || ll == null) return null;
                    final ok = x['rescued_at'] != null;
                    return Blatt(
                        titel: js(x['name']),
                        art: 'Rettling',
                        farbe: ok ? okGreen : accOrange,
                        zeichen: blattSchild(ok ? '✓' : 'R', ok ? okGreen : accOrange, rund: true),
                        chips: [(ok ? 'Gerettet' : 'Standort bekannt', ok ? okGreen : accOrange)],
                        texte: [js(x['description'])],
                        angaben: [if (ok) ('Gerettet', fmtT(jn(x['rescued_at'])))],
                        lat: ll.latitude,
                        lon: ll.longitude,
                        aktionen: [BlattAktion('Rettlinge', () => openPanel('res'), icon: Icons.list)]);
                  }),
              w: 130);
        }),
        ...jl(s.st?['marks']).where((x) => x['lat'] != null).map((x) {
          final ll = llOf(x)!;
          return _dotMk(
              ll,
              Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: accRed, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                  child: const Text('R', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              null,
              () => _blatt(() => Blatt(
                  titel: 'Rettling',
                  art: 'Markierung',
                  farbe: accRed,
                  zeichen: blattSchild('R', accRed, rund: true),
                  angaben: [('Gemeldet von', jb(x['manual']) ? tr('manuell (Einsatzleitung)') : js(x['name'])), ('Zeit', fmtT(jn(x['ts'])))],
                  lat: ll.latitude,
                  lon: ll.longitude)));
        }),
      ]));
    }
    // Nachrichten-Markierungen
    if (s.vis('mm') && s.feat('msg')) {
      out.add(MarkerLayer(
          markers: jl(s.st?['msg_marks'])
              .map((x) => Marker(
                  point: llOf(x)!,
                  width: 30,
                  height: 30,
                  child: GestureDetector(
                      onTap: () => _blatt(() => jl(s.st?['msg_marks']).every((y) => y['id'] != x['id'])
                          ? null
                          : Blatt(
                              titel: js(x['from_name']),
                              art: 'Nachricht · ${fmtT(jn(x['created']))}',
                              farbe: const Color(0xFF1D7FD1),
                              zeichen: blattSchild('✉', const Color(0xFF1D7FD1)),
                              texte: [js(x['text'])],
                              lat: jd(x['lat']),
                              lon: jd(x['lon']),
                              navName: 'Markierung von ${js(x['from_name'])}',
                              aktionen: [
                                BlattAktion('Nachrichten', () => openPanel('msgs'), icon: Icons.chat_outlined),
                                if (ji(x['from_user']) == s.uid || s.canManage) BlattAktion('Kartenmarkierung entfernen', () => s.act('incident/message/unmark', {'id': x['id']}), gefahr: true),
                              ])),
                      child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: const Color(0xFF1D7FD1), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.white, width: 2)),
                          child: const Text('✉', style: TextStyle(color: Colors.white))))))
              .toList()));
    }
    if (_mapReady) out.addAll([...sperrenEbene(s, this), ...kontrolleEbene(s, this, mc.camera), ...pegelEbene(s, this), ...gefahrenEbene(s, this, mc.camera), ...stellenEbene(s, this, mc.camera)]); // SWRescue/SwiftwaterRescue#248
    // Einsatzkräfte und Externe (gruppiert)
    out.add(Builder(builder: _peopleLayer));
    // Helikopter
    if (_airOn && s.vis('air') && _air != null) {
      final now = jn(_air!['now']) ?? s.now;
      out.add(MarkerLayer(
          markers: jl(_air!['air']).where((x) => x['lat'] != null).map((x) {
        final resc = js(x['rescue']).isNotEmpty, heli = resc || x['cat'] == 'A7';
        final col = resc ? const Color(0xFFE30613) : (heli ? const Color(0xFFFFD23F) : const Color(0xFF7FC8FF));
        final name = resc ? '${js(x['rescue'])}${js(x['cs']).isNotEmpty ? ' ${js(x['cs'])}' : ''}' : (js(x['cs']).isNotEmpty ? js(x['cs']) : (js(x['reg']).isNotEmpty ? js(x['reg']) : js(x['hex']).toUpperCase()));
        final alt = jb(x['gnd']) ? 'am Boden' : (x['alt'] == null ? 'Höhe ?' : '${((jd(x['alt']) ?? 0) * .3048).round()} m');
        final old = now - (jn(x['at']) ?? now) > 20;
        return Marker(
            point: llOf(x)!,
            width: 120,
            height: 50,
            child: GestureDetector(
                onTap: () => _blatt(() => Blatt(
                    titel: name,
                    art: resc ? 'Rettungshelikopter' : (heli ? 'Helikopter' : 'Luftfahrzeug'),
                    farbe: col,
                    zeichen: Icon(heli ? Icons.navigation : Icons.flight, color: col, size: 32),
                    chips: [if (old) ('Standort veraltet', null)],
                    werte: [(alt, 'Höhe'), if (x['gs'] != null) (s.kmh(((jd(x['gs']) ?? 0) * 1.852).round()), 'Geschwindigkeit')],
                    angaben: [('Typ', js(x['type'])), ('Kennzeichen', js(x['reg']))],
                    lat: jd(x['lat']),
                    lon: jd(x['lon']),
                    navigieren: false,
                    stand: x['at'] == null ? '' : 'Stand ${fmtT(jn(x['at']))}')),
                child: Opacity(
                    opacity: old ? .5 : 1,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Transform.rotate(
                          angle: deg2rad((jd(x['trk']) ?? 0)),
                          child: Icon(heli ? Icons.navigation : Icons.flight, color: col, size: 26, shadows: const [Shadow(color: Colors.black, blurRadius: 3)])),
                      _label('$name · $alt'),
                    ]))));
      }).toList()));
    }
    // Flussdistanz
    if (_panel == 'rd' || rd.a != null) out.addAll(rdLayers(rd));
    out.addAll(ccPreviewLayers(s, _panel)); // Vorschau eines Einsatzkonzepts (Issue #260)
    // Bereich zeichnen
    if (_draw != null && _drawPts.isNotEmpty) {
      out.add(PolylineLayer(polylines: [Polyline(points: [..._drawPts, if (_drawPts.length > 2 && !_drawLine) _drawPts.first], color: _drawCol, strokeWidth: 3)]));
      out.add(CircleLayer(circles: _drawPts.map((p) => CircleMarker(point: p, radius: 6, color: _drawCol, borderColor: Colors.white, borderStrokeWidth: 2)).toList()));
    }
    out.addAll(dienstLayers(s, this));
    out.addAll(peilungLayers(s));
    _selfLayer(out);
    final dm = dmLayer(s); // Totmann (Issue #242)
    if (dm != null) out.add(dm);
    final so = sosLayer(s); // Notruf (Issue #240) zuoberst
    if (so != null) out.add(so);
    return out;
  }

  /// eigener Standort (blauer Punkt, Issue #118), auch ohne Einsatz (Issue #172: stand bisher hinter dem Abbruch ohne Einsatz)
  void _selfLayer(List<Widget> out) {
    final me = s.selfAt;
    // Richtungskegel (Issue #317) unter dem Punkt; Kompass erst nach dem Zeichnen ein- bzw. ausschalten
    final cone = s.vis('cone');
    WidgetsBinding.instance.addPostFrameCallback((_) => headingWatch(cone && mounted && s.selfAt != null));
    if (me == null) return;
    final acc = s.manualPos == null ? s.devPos?.accuracy : null;
    if (cone) out.add(MarkerLayer(markers: [coneMarker(me, s.manualPos == null ? s.devPos : null)]));
    out.add(CircleLayer(circles: [
      if (acc != null && acc > 5) CircleMarker(point: me, radius: acc, useRadiusInMeter: true, color: const Color(0x332196F3), borderColor: const Color(0x662196F3), borderStrokeWidth: 1),
      CircleMarker(point: me, radius: 8, color: const Color(0xFF2196F3), borderColor: Colors.white, borderStrokeWidth: 3),
    ]));
  }

  void _poiSheet(J alt, LatLng _) => _blatt(() {
        final p = s.pois.where((x) => '${x['id']}' == '${alt['id']}' && !jb(x['removed'])).firstOrNull, ll = p == null ? null : poiPt(p);
        if (p == null || ll == null) return null;
        final what = p['sym'] != null ? js(p['sym_name']) : poiKindName(p), col = hexColor(p['color']); // Einsatzsymbol (Issue #146): Name des Symbols
        return Blatt(
            titel: js(p['label']).isEmpty ? js(p['name']) : js(p['label']),
            art: what,
            farbe: col,
            zeichen: p['sym'] != null
                ? symPic(s, js(p['sym']), size: 36)
                : Icon(switch (js(p['kind'])) { 'area' => Icons.pentagon_outlined, 'line' => Icons.polyline, _ => Icons.circle }, size: 32, color: col),
            angaben: [('Von', js(p['by_name'])), ('Erstellt', p['created'] == null ? '' : fmtT(jn(p['created']))), ..._etaZeile(p['kind'] == 'point' ? poiPts(p) : [poiPt(p), ...poiPts(p)])],
            lat: ll.latitude,
            lon: ll.longitude,
            aktionen: [if (s.canManage) BlattAktion('Entfernen', () => s.act('incident/poi/remove', {'id': p['id']}), gefahr: true)]);
      });

  void _fahrzeugBlatt(List<int?> ids, bool getrennt) => _blatt(() {
        final alle = [for (final id in ids) ?vehById(s, id)], r = alle.firstOrNull;
        if (r == null) return null;
        final acc = jd(r['acc']), col = js(r['color']).isEmpty ? const Color(0xFF335C67) : hexColor(r['color']);
        return Blatt(
            titel: alle.map((v) => js(v['name'])).join(' + '),
            art: alle.length == 1 ? js(vehKind(s, r)['name']) : '${alle.length} Fahrzeuge an dieser Stelle',
            farbe: col,
            zeichen: blattSchild(js(r['abbr']).isEmpty ? js(vehKind(s, r)['sym']) : js(r['abbr']), col),
            warnung: [for (final v in alle) for (final w in vehWarn(v)) alle.length == 1 ? w : '${js(v['name'])}: $w'].join('\n'),
            angaben: [
              for (final v in alle) ...[
                (alle.length == 1 ? 'Stand' : js(v['name']), vehInfo(s, v)),
                ('Beschreibung', js(v['descr'])),
                ('An Bord', vehCrew(s, v).join(', ')),
              ],
              if (getrennt) ('Hinweis', tr('Getrennt am selben Ort')),
              if (acc != null && acc > 50) ('Genauigkeit', 'ca. ${acc.round()} m'),
            ],
            weiteres: (c) => [
                  for (final v in alle)
                    if (vehBtns(context, s, v, before: () => Navigator.pop(c)) case final k when k.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [if (alle.length > 1) Mut(js(v['name'])), ...k])),
                ],
            lat: jd(r['lat']),
            lon: jd(r['lon']));
      });

  void _auftragBlatt(String id) => _blatt(() {
        final a = s.tasks.where((x) => js(x['id']) == id).firstOrNull;
        if (a == null) return null;
        final col = hexColor(a['color'], hexColor(taskColor)), z = taskZiel(s, a);
        return Blatt(
            titel: js(a['title']),
            art: 'Auftrag ${js(a['code'])}',
            farbe: col,
            zeichen: blattSchild(js(a['code']), col),
            chips: [(taskStName[a['st']] ?? '', col)],
            texte: [js(a['note'])],
            angaben: [('An', taskTo(s, a)), ('Ort', taskPlaceTxt(s, a))],
            lat: z?.p.latitude,
            lon: z?.p.longitude,
            navName: z?.name,
            aktionen: [BlattAktion('Aufträge', () => openPanel('task'), icon: Icons.assignment_outlined)]);
      });

  // ---------- Parallele Einsätze (Issue #167, drawOthers in index.html) ----------
  /// Lage der übrigen laufenden Einsätze: blass, Rand in der Farbe des Einsatztyps; Antippen → «Diesen Einsatz anzeigen»
  void _othLayers(List<Widget> out) {
    final os = s.others.where((o) => !jb(o['down']) && !s.othHide.contains(IncStore.othK(o))).toList();
    if (os.isEmpty) return;
    final polys = <Polygon>[], lines = <Polyline>[], mks = <Marker>[];
    String ini(dynamic n) {
      final t = js(n).trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).map((w) => w[0]).take(3).join().toUpperCase();
      return t.isEmpty ? '?' : t;
    }
    for (final o in os) {
      // verknüpfter Einsatz einer Partnerorganisation (Issue #60): Angaben stehen im Eintrag selbst, nicht in incidents
      final jt = jb(o['joint']), id = ji(o['id'])!, x = jt ? o : (s.incOf(id) ?? {}), col = hexColor(js(x['kind_color']).isEmpty ? '#888888' : x['kind_color']);
      final nm = '${jt ? '${js(o['org_name'])} · ' : ''}${js(x['kind_name']).isEmpty ? 'Einsatz' : js(x['kind_name'])}${js(x['message']).isNotEmpty ? ': ${js(x['message'])}' : ''}';
      void tap(String t, LatLng p) => _blatt(() => Blatt(
          titel: t,
          art: jt ? 'Partnerorganisation (eigener verknüpfter Einsatz)' : 'Weiterer laufender Einsatz',
          farbe: col,
          zeichen: blattSchild('⚑', col),
          texte: [nm],
          lat: p.latitude,
          lon: p.longitude,
          aktionen: [if (!jt) BlattAktion('Diesen Einsatz anzeigen', () => s.setSel(id), icon: Icons.swap_horiz)]));
      Widget chip(String t, {bool sq = false, Widget? bild}) => Opacity(
          opacity: .8,
          child: Container(
              constraints: const BoxConstraints(minWidth: 22),
              height: 22,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(sq ? 3 : 11), border: Border.all(color: col, width: 3)),
              child: bild ?? Text(t, style: const TextStyle(color: Color(0xFF333333), fontSize: 10, fontWeight: FontWeight.bold))));
      void mk(LatLng p, Widget w, String t) => mks.add(Marker(point: p, width: 44, height: 26, child: GestureDetector(onTap: () => tap(t, p), child: Center(child: w))));
      for (final p in jl(o['pls'])) {
        final ll = llOf(p);
        if (ll == null) continue;
        mk(
            ll,
            Opacity(
                opacity: .6,
                child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                    child: const Center(child: Icon(Icons.close, size: 12, color: Colors.white)))),
            '{LS}');
      }
      for (final p in jl(o['pois'])) {
        final pts = poiPts(p), k = js(p['kind']), name = js(p['name']).isNotEmpty ? js(p['name']) : (js(p['sym_name']).isNotEmpty ? js(p['sym_name']) : 'Markierung');
        if (pts.isEmpty) continue;
        if (k == 'area' && pts.length > 2) {
          polys.add(Polygon(points: pts, color: col.withValues(alpha: .06), borderColor: col, borderStrokeWidth: 2, pattern: StrokePattern.dashed(segments: const [4, 4])));
          final c = poiPt(p);
          if (c != null) mks.add(Marker(point: c, width: 30, height: 30, child: GestureDetector(onTap: () => tap(name, c), behavior: HitTestBehavior.translucent, child: const SizedBox())));
        } else if (k == 'line' && pts.length > 1) {
          lines.add(Polyline(points: pts, color: col.withValues(alpha: .7), strokeWidth: 3, pattern: StrokePattern.dashed(segments: const [4, 6])));
          final c = poiPt(p);
          if (c != null) mks.add(Marker(point: c, width: 30, height: 30, child: GestureDetector(onTap: () => tap(name, c), behavior: HitTestBehavior.translucent, child: const SizedBox())));
        } else {
          mk(pts.first, chip('⚑'), name);
        }
      }
      for (final r in jl(o['res'])) {
        final ll = llOf(r);
        if (ll != null) mk(ll, chip(jb(r['rescued']) ? '✓' : 'R'), 'Rettling ${js(r['name'])}');
      }
      // Einsatzkräfte und Externe der Partner: Antippen öffnet wie bei den eigenen die Personeninfo (Folgen, 🧭, Anruf)
      void pk(LatLng p, Widget w, String t, J e) => mks.add(Marker(
          point: p,
          width: 44,
          height: 26,
          child: GestureDetector(onTap: () => s.feat('pinfo') ? _pinfoOpen([(e, e['ext'] != null)]) : tap(t, p), child: Center(child: w))));
      final jp = jt ? jointPpl(o) : <J>[];
      for (final r in jl(o['ext'])) {
        final ll = llOf(r);
        if (ll == null) continue;
        final w = chip(js(r['abbr']).isNotEmpty ? js(r['abbr']) : ini(r['name']), sq: true), t = '${js(r['name'])} (extern)';
        final e = jp.where((x) => x['ext'] != null && ji(x['id']) == ji(r['id'])).firstOrNull;
        e != null ? pk(ll, w, t, e) : mk(ll, w, t);
      }
      for (final p in jl(o['ppl'])) {
        final ll = llOf(p);
        if (ll == null) continue;
        final w = chip(ini(p['name'])), t = '${js(p['name'])}${js(p['role']).isNotEmpty ? ' (${js(p['role'])})' : ''}';
        final e = jp.where((x) => x['ext'] == null && ji(x['id']) == ji(p['id'])).firstOrNull;
        e != null ? pk(ll, w, t, e) : mk(ll, w, t);
      }
      // Fahrzeuge der Partnerorganisation (Issue #60)
      final vl = o['veh'] is Map ? jl(o['veh']['list']) : jl(o['veh']);
      for (final v in vl.where((v) => v['carrier_id'] == null)) {
        final ll = llOf(v);
        if (ll != null) mk(ll, chip(js(v['abbr']), sq: true, bild: js(v['abbr']).isEmpty ? svgBild(fahrzeugSvg(const Color(0xFF333333)), width: 18, height: 12) : null), '${js(v['name'])} (Fahrzeug)');
      }
      // feste Standorte der Partnerorganisation (Issue #60), nach den Fahrzeugen, damit diese sie nicht verdecken
      for (final f in jl(o['places'])) {
        final pts = poiPts(f);
        final c = llOf(f), fc = js(f['color']).isNotEmpty ? hexColor(f['color']) : col, name = js(f['name']);
        if (pts.length > 1 && jb(f['line'])) {
          lines.add(Polyline(points: pts, color: fc.withValues(alpha: .7), strokeWidth: 3, pattern: StrokePattern.dashed(segments: const [12, 6])));
          if (c != null) mks.add(Marker(point: c, width: 30, height: 30, child: GestureDetector(onTap: () => tap(name, c), behavior: HitTestBehavior.translucent, child: const SizedBox())));
        } else if (pts.length > 2) {
          polys.add(Polygon(points: pts, color: fc.withValues(alpha: .06), borderColor: fc, borderStrokeWidth: 2, pattern: StrokePattern.dashed(segments: const [12, 6])));
          if (c != null) mks.add(Marker(point: c, width: 30, height: 30, child: GestureDetector(onTap: () => tap(name, c), behavior: HitTestBehavior.translucent, child: const SizedBox())));
        } else if (c != null) {
          mk(c, chip(js(f['abbr']).isNotEmpty ? js(f['abbr']) : ini(name), sq: true), name);
        }
      }
    }
    if (lines.isNotEmpty) out.add(PolylineLayer(polylines: lines));
    if (polys.isNotEmpty) out.add(PolygonLayer(polygons: polys));
    if (mks.isNotEmpty) out.add(MarkerLayer(markers: mks));
  }
}
