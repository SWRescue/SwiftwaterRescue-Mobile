// Native Einsatz-App: Info-Blatt, Personeninfo und Personenmarker. Teil von map_page.dart (Extension auf _IncPageState, Felder und Overrides bleiben in der Klasse).
part of 'map_page.dart';

extension _IncInfo on _IncPageState {
  bool get _picking => _pick != null || _draw != null;

  // ---------- Blatt zu einem Kartenelement (SWRescue/SwiftwaterRescue#344), Aufbau in kartenblatt.dart ----------
  Future<void> _blatt(Blatt? Function() bau) async {
    if (_picking) return;
    await blattZeigen(context, s, bau, karte: this);
  }

  /// Messstation der Windebene
  void _windBlatt(J x, String? zeit) {
    final boeen = jd(x['boeen']) ?? 0, mittel = jd(x['mittel']), r = jd(x['richtung']), hoehe = jd(x['hoeheM']);
    final farbe = hexColor(windfarbe(s.wetter.windstufen, boeen));
    _blatt(() => Blatt(
        titel: js(x['name']),
        art: 'Messstation Wind',
        farbe: farbe,
        zeichen: Windzeichen(boeen, r, farbe),
        werte: [(windText(boeen), 'Böen'), if (mittel != null) (windText(mittel), 'Mittelwind')],
        angaben: [('Wind aus', r == null ? '' : windrose(r)), ('Höhe', hoehe == null ? '' : tr('${hoehe.round()} m ü. M.'))],
        lat: jd(x['breite']),
        lon: jd(x['laenge']),
        navigieren: false,
        stand: zeit == null ? '' : 'Gemessen um ${wetterUhr(zeit)}'));
  }

  /// Angabe, wann das Suchgebiet diese Stelle erreicht (Issue #258); fällt weg, wenn unbekannt
  List<(String, String)> _etaZeile(Iterable<LatLng?> pts) => [('Suchgebiet', s.etaTxt(pts))];

  /// abgesuchte Strecken (Issue #243, swPop in web/einsatz/abgesucht.js): Antippen eines Abschnitts im Ufergebiet zeigt Stand und, für die Einsatzleitung, Knöpfe
  /// Angaben der eingeblendeten Fachkarten an dieser Stelle (Issue #184): direkt bei geo.admin.ch, ohne Anmeldung und ohne
  /// Kennung des Geräts; still, wenn nichts getroffen oder keine Verbindung.
  Future<void> _fachTap(LatLng p) async {
    if (_fachBusy) return;
    final cam = mc.camera, b = cam.visibleBounds, lang = I18n.lang;
    final u = fachUri(s.fachSichtbar, p.latitude, p.longitude, (w: b.west, s: b.south, e: b.east, n: b.north),
        (x: cam.nonRotatedSize.width, y: cam.nonRotatedSize.height), lang, DateTime.now().year);
    if (u == null) return;
    _fachBusy = true;
    try {
      final r = await http.get(u, headers: {'User-Agent': appUa}).timeout(const Duration(seconds: 12));
      if (r.statusCode != 200 || !mounted) return;
      final t = fachTreffer(jsonDecode(utf8.decode(r.bodyBytes)), s.fachSichtbar, lang);
      if (t.isEmpty || !mounted) return;
      if (t.length == 1) {
        final (e, z) = t.first;
        await _blatt(() => Blatt(titel: e.name, art: 'Fachkarte', zeichen: _fachZeichen, angaben: [for (final (k, v) in z) (fachFelder[k] ?? k, v)], lat: p.latitude, lon: p.longitude, stand: e.attr));
        return;
      }
      await _blatt(() => Blatt(
          titel: 'Fachkarten (swisstopo)',
          art: '${t.length} Treffer an dieser Stelle',
          zeichen: _fachZeichen,
          lat: p.latitude,
          lon: p.longitude,
          weiteres: (c) => [
                for (final (e, z) in t) ...[
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600))),
                  for (final (k, v) in z)
                    Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text.rich(TextSpan(children: [TextSpan(text: '${fachFelder[k] ?? k}: ', style: const TextStyle(fontWeight: FontWeight.w500)), TextSpan(text: v)]))),
                  Mut(e.attr, size: 11),
                ],
              ]));
    } catch (_) {
      // ohne Verbindung oder bei einer Störung von geo.admin.ch keine Meldung, die Karte bleibt bedienbar
    } finally {
      _fachBusy = false;
    }
  }

  static const Widget _fachZeichen = Icon(Icons.layers_outlined, size: 32);

  /// true, wenn eine abgesuchte Strecke getroffen wurde (dann keine Abfrage der Fachkarten)
  bool _sweptTap(LatLng p) {
    if (s.area == null || !s.swOn || !s.vis('sw') || s.swSegs.isEmpty) return false;
    SwSeg? x;
    var bd = bankM;
    for (final q in s.swSegs) {
      final d = sweptDist(q, p);
      if (d <= bd) {
        bd = d;
        x = q;
      }
    }
    if (x == null) return false;
    _streckeBlatt(x, p);
    return true;
  }

  void _streckeBlatt(SwSeg seg, LatLng p) {
    final k = seg.k, g = s.swRuns[k], w = s.swWho(seg.uid);
    String tm(num t) => s.now - t > 72000 ? fmtDT(t) : fmtHM(t);
    // Stand je Uferseite in Fliessrichtung (SWRescue/SwiftwaterRescue#117)
    String sideTxt(String u) {
      final z = seg.sides[u]!, n = s.swWho(z.uid);
      return z.at != null ? '${tr('abgesucht')} ${tm(z.at!)}${n.isNotEmpty ? ' · $n' : ''}${z.man ? ' · ${tr('von Hand markiert')}' : ''}' : tr('offen');
    }
    final run = g != null && g.keys.length > 1;
    Future<void> mark(int v, bool all) async {
      final keys = all ? g!.keys : [k], len = all ? g!.len : seg.len;
      if (all &&
          len >= 500 &&
          !await confirmDlg(context,
              '${swKm(len)} ${v == 1 ? 'als abgesucht markieren' : 'auf «nicht abgesucht» zurücksetzen'}?\n\n${v == 1 ? 'Die Strecke gilt ab jetzt als abgesucht.' : 'Frühere Standortmeldungen zählen für diese Strecke nicht mehr; neue Meldungen markieren sie wieder.'}')) {
        return;
      }
      await s.sweptMark(keys, v, len);
    }

    Future<void> markSide(String u) async {
      await s.sweptMark([k], seg.sides[u]!.at != null ? 0 : 1, seg.len, u);
    }

    final ab = seg.at != null, wer = [if (w.isNotEmpty) w, if (seg.man) tr('von der Einsatzleitung markiert')].join(' · ');
    _blatt(() => Blatt(
        titel: 'Strecke ${swKm(seg.len)}',
        art: 'Abschnitt im Suchgebiet',
        farbe: ab ? const Color(0xFF16A34A) : const Color(0xFF8A8F98),
        zeichen: Icon(Icons.timeline, size: 32, color: ab ? const Color(0xFF16A34A) : const Color(0xFF8A8F98)),
        chips: [(ab ? 'Abgesucht' : 'Nicht abgesucht', ab ? const Color(0xFF16A34A) : const Color(0xFF8A8F98))],
        angaben: [
          if (ab) ('Zuletzt', '${tm(seg.at!)} (vor ${durS((s.now - seg.at!).toDouble())})'),
          if (ab) ('Abgesucht von', wer),
          if (!ab && seg.rst != null) ('Zurückgesetzt', tm(seg.rst!)),
          for (final u in swSides) (swSideName[u]!, sideTxt(u)),
          if (run) ('Zusammenhängend', '${swKm(g.len)} ${tr(g.on ? 'abgesucht' : 'nicht abgesucht')}'),
        ],
        weiteres: (c) => [
              if (s.swBewertung case final b?) if (s.swQual?[k] case final q? when q.values.any((x) => x.stufe != null)) ...stufenJeSeite(b, q),
            ],
        lat: p.latitude,
        lon: p.longitude,
        navName: 'Abschnitt im Suchgebiet',
        haupt: !s.canManage || ab ? null : BlattAktion('Abgesucht', () => mark(1, false), icon: Icons.check),
        aktionen: !s.canManage
            ? const []
            : [
                if (ab) BlattAktion('Nicht abgesucht', () => mark(0, false), icon: Icons.undo),
                if (!seg.man && ab) BlattAktion('Jetzt abgesucht', () => mark(1, false), icon: Icons.check),
                if (run) BlattAktion(g.on ? 'Ganze Strecke: nicht abgesucht' : 'Ganze Strecke: abgesucht', () => mark(g.on ? 0 : 1, true)),
                for (final u in swSides) BlattAktion('${tr(swSideName[u]!)}: ${tr(seg.sides[u]!.at != null ? 'zurücksetzen' : 'abgesucht')}', () => markSide(u)),
              ]));
  }

  // fester Standort (Issue #182): Eigenschaften, Quelle, Navigationspunkte (mehrere: Auswahl), Sperre für die Einsatzleitung
  void _placeSheet(J alt) => _blatt(() {
        final p = s.places.where((x) => ji(x['id']) == ji(alt['id'])).firstOrNull;
        if (p == null) return null;
        final n = placeNav(p), ll = llOf(p)!, col = hexColor(p['color']), flaeche = placeArea(p) || placeLine(p);
        final kat = s.placeCats.where((x) => ji(x['id']) == ji(p['cat_id'])).firstOrNull;
        final u = stellenurteil(p), stelle = jm(p['stelle']); // Gefahrenkataster (SWRescue/SwiftwaterRescue#402)
        return Blatt(
            titel: '${placeBadge(s, p)}${js(p['name'])}',
            art: js(kat?['name']).isEmpty ? 'Fester Standort' : js(kat!['name']),
            farbe: col,
            zeichen: flaeche ? Icon(placeLine(p) ? Icons.polyline : Icons.pentagon_outlined, size: 32, color: col) : _placeSchild(p, gross: true),
            chips: u == null ? const [] : stellenChips(stelle, u),
            warnung: [if (stopOn(s, p)) 'Gesperrt: Die Routen im Einsatz meiden diese Stelle.', stellenHinweis(u), stellenHochwasser(stelle)].where((x) => x.isNotEmpty).map(tr).join('\n'),
            texte: [js(p['descr'])],
            angaben: [if (u != null) ...stellenAngaben(stelle), ('Eigenschaften', placePropsText(s, p)), ..._etaZeile([ll, ...placePts(p)])],
            lat: n.length == 1 ? n[0].lat : ll.latitude,
            lon: n.length == 1 ? n[0].lon : ll.longitude,
            navName: n.length == 1 && n[0].note.isNotEmpty ? '${js(p['name'])} – ${n[0].note}' : js(p['name']),
            navigieren: n.length < 2,
            haupt: n.length > 1 && s.feat('nav') ? BlattAktion('Navigieren (${n.length} Ziele)', () => placeNavGo(context, s, p), icon: Icons.navigation_outlined) : null,
            aktionen: [if (stopToggleOk(s, p)) BlattAktion(stopOn(s, p) ? 'Sperre aufheben (Einsatz)' : 'Sperre wieder berücksichtigen', () => stopToggle(s, p), icon: Icons.block)],
            weiteres: (c) => [if (u != null) ...stellenTeile(s, p, u), ...placeDocsBox(context, c, s, p), ...placeCodesBox(context, c, s, p)], // Dokumente (Issue #229) und Codes (Issue #331) zum Standort
            stand: js(p['src_ref']).isNotEmpty ? '© OpenStreetMap-Mitwirkende' : '');
      });

  /// Schild eines festen Standorts: Piktogramm statt Kürzel, wie in der Web-App
  Widget _placeSchild(J p, {bool gross = false}) {
    final col = hexColor(p['color']);
    final schild = Container(
        width: gross ? 40 : 28,
        height: gross ? 32 : 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: col, borderRadius: BorderRadius.circular(5), border: Border.all(color: Colors.white, width: 2)),
        child: switch (standortSvg(p['pic'] as String?, fgOn(col))) {
          final bild? => svgBild(bild, width: gross ? 24 : 16, height: gross ? 24 : 16),
          _ => Text(js(p['abbr']).isEmpty ? '⌂' : js(p['abbr']), style: TextStyle(color: fgOn(col), fontSize: gross ? 13 : 10, fontWeight: FontWeight.bold)),
        });
    return stellenSchild(schild, stellenurteil(p));
  }

  /// Langer Druck auf die Karte ohne Einsatz: Stelle fürs Gefahrenkataster vorschlagen (SWRescue/SwiftwaterRescue#402)
  void _langerDruck(LatLng p) {
    if (_picking || !katasterAn(s)) return;
    _blatt(() => Blatt(
        titel: 'Ort auf der Karte',
        zeichen: const Icon(Icons.add_location_alt_outlined, size: 32),
        lat: p.latitude,
        lon: p.longitude,
        navName: 'Ort auf der Karte',
        haupt: BlattAktion('Stelle vorschlagen', () => unawaited(stelleVorschlagen(context, s, p)), icon: Icons.report_outlined)));
  }

  // Objekt der Geodaten-Ebene: Angaben, Quelle, 🧭; Einsatzleitung als Markierung, mit Recht geo als festen Standort übernehmen
  void _geoSheet(J it) {
    final k = geo.kindOf(js(it['kind'])), nm = geo.name(it), t = jm(it['tags']), pts = it['pts'] is List ? (it['pts'] as List) : null;
    _blatt(() => Blatt(
        titel: nm,
        art: js(k?['name']),
        farbe: const Color(0xFF5C677D),
        zeichen: blattSchild(js(k?['abbr']), const Color(0xFF5C677D)),
        angaben: [
          ('Gewässer', js(it['water'])),
          ('Betreiber', js(t['operator'])),
          ('Nummer', js(t['ref'])),
          ('Höhe', js(t['height'])),
        ],
        lat: jd(it['lat']),
        lon: jd(it['lon']),
        stand: 'Geodaten © OpenStreetMap-Mitwirkende, nicht geprüft',
        aktionen: [
          if (s.inc != null && jb(s.st?['can_manage']) && s.feat('poi'))
            BlattAktion(
                'Als Markierung übernehmen',
                () => s.act('incident/poi', {'kind': pts != null ? (jb(it['line']) ? 'line' : 'area') : 'point', 'name': nm, 'color': '#ff9f1c', 'pts': pts ?? [[it['lat'], it['lon']]]}, 'Übernommen'),
                icon: Icons.push_pin_outlined),
          if (s.can('geo'))
            BlattAktion('Als festen Standort übernehmen', () => s.act('geo/import', {'items': [{...it, 'name': nm}]}, 'Als festen Standort übernommen'), icon: Icons.add_location_alt_outlined),
        ]));
  }

  // ---------- Personeninfo (Issue #105, Funktion «pinfo», wie pinfo in index.html) ----------
  // Nicht blockierend: Karte als Marker über der Person, fährt bei jeder Aktualisierung mit, Karte und übrige Elemente bleiben bedienbar.
  // Schliesst über ✕, Antippen der leeren Karte und wenn die Person den Einsatz verlässt, ausgeblendet wird oder keinen Standort mehr hat.
  String _pinfoK(J p, bool ext) => p['jk'] != null ? js(p['jk']) : (ext ? 'x${ji(p['id'])}' : 'u${ji(p['user_id'])}');

  // Name mit Organisation für den Folgen-Chip (Partner)
  String _jName(String k) {
    final p = jointPerson(s, k);
    return p == null ? '' : '${js(p['name'])} (${js(p['org_name'])})';
  }

  void _pinfoOpen(List<(J, bool)> items) {
    if (_picking) return;
    _upd(() => _pinfo = items.map((x) => _pinfoK(x.$1, x.$2)).toList());
  }

  List<(J, bool)> _pinfoItems(List<String> keys) {
    final out = <(J, bool)>[];
    if (!s.feat('pinfo') || s.inc == null) return out;
    for (final k in keys) {
      if (k.startsWith('j')) {
        // Partnerorganisation (Issue #60): sichtbar, solange ihr Einsatz eingeblendet ist
        final p = jointPerson(s, k);
        if (p != null && llOf(p) != null) out.add((p, k.startsWith('jx')));
        continue;
      }
      final ext = k.startsWith('x');
      final p = ext
          ? (s.vis('ext') ? _exts.where((e) => _pinfoK(e, true) == k).firstOrNull : null)
          : (s.vis('app') ? _actParts.where((e) => _pinfoK(e, false) == k).firstOrNull : null);
      if (p != null) out.add((p, ext));
    }
    return out;
  }

  Widget _pinfoOne(J p, bool ext) {
    if (p['jk'] != null) return _pinfoJ(p, ext);
    final r = s.roleOf(p['role_id']), uid = ji(p['user_id']), f = !ext && uid != null && _follow == uid;
    final gs = jl(s.st?['groups']), gids = p['groups'] is List ? (p['groups'] as List).map(ji).toList() : const <int?>[];
    final g = ext ? <J>[] : gids.map((id) => gs.where((x) => ji(x['id']) == id).firstOrNull).whereType<J>().toList(); // alle Gruppen, unabhängig von «Farbe beim Namen»
    final sub = [r != null ? js(r['name']) : 'Ohne Spezialrolle', ext ? 'Externe Einsatzkraft' : js(s.modeOf(js(p['mode']))['name'])].where((x) => x.isNotEmpty).join(' · ');
    final tel = ext ? '' : telOf(s, p), ruf = tel.isNotEmpty && telBtn(s, p) != null;
    return BlattInhalt(
        s,
        Blatt(
            titel: js(p['name']),
            art: sub,
            zeichen: ext ? _personMk(p, ext: true) : avatar(p, r: 22, border: _roleCol(p)),
            chips: [if (r != null) (js(r['name']), hexColor(r['color'])), for (final x in g) (js(x['name']), hexColor(x['color']))], // Spezialrolle und alle Gruppen
            texte: [if (ext) js(p['descr'])],
            angaben: [
              ('Telefon', ext || telTxt(s, p) == null ? '' : tel),
              ('Standort', ext ? tr('Fester Standort') : agoS(s.now, jn(p['loc_at']) ?? s.now)),
              ..._etaZeile([llOf(p)]),
            ],
            weiteres: ext ? null : (c) => [?stLine(s, p), ?wtLine(s, p)], // Statusmeldungen (Issue #306), Wasserzeit (Issue #241)
            haupt: ext || uid == null ? null : BlattAktion(f ? 'Folgt' : 'Folgen', () => follow(f ? null : uid), icon: f ? Icons.gps_fixed : Icons.gps_not_fixed),
            aktionen: [if (ruf) BlattAktion('Anrufen', () => telAnruf(s, tel), icon: Icons.phone_outlined)],
            knoepfe: ext ? const [] : [?stBtn(context, s, this, p), ?wtBtn(context, s, p)],
            lat: jd(p['lat']),
            lon: jd(p['lon'])),
        key: ValueKey(_pinfoK(p, ext)),
        kompakt: true);
  }

  // Personeninfo einer Einsatzkraft bzw. Externen einer Partnerorganisation: Spezialrolle als Text, ohne Einsatzgruppen und Fahrzeug
  Widget _pinfoJ(J p, bool ext) {
    final k = js(p['jk']), f = _jfollow == k;
    final sub = [js(p['role']).isNotEmpty ? js(p['role']) : 'Ohne Spezialrolle', ext ? 'Externe Einsatzkraft' : js(p['mode']), js(p['org_name'])].where((x) => x.isNotEmpty).join(' · ');
    final tel = ext ? '' : telOf(s, p), ruf = tel.isNotEmpty && telBtn(s, p) != null;
    return BlattInhalt(
        s,
        Blatt(
            titel: js(p['name']),
            art: sub,
            zeichen: avatar(p, r: 22),
            texte: [if (ext) js(p['descr'])],
            angaben: [
              ('Telefon', ext || telTxt(s, p) == null ? '' : tel),
              ('Standort', ext ? tr('Fester Standort') : (jn(p['loc_at']) != null ? agoS(s.now, jn(p['loc_at'])!) : '')),
            ],
            haupt: BlattAktion(f ? 'Folgt' : 'Folgen', () => followJ(f ? null : k), icon: f ? Icons.gps_fixed : Icons.gps_not_fixed),
            aktionen: [if (ruf) BlattAktion('Anrufen', () => telAnruf(s, tel), icon: Icons.phone_outlined)],
            lat: jd(p['lat']),
            lon: jd(p['lon'])),
        key: ValueKey(k),
        kompakt: true);
  }

  /// Fenster über dem Marker; [rechts] = Breite des offenen Seitenfensters
  Widget? _pinfoFenster(double rechts) {
    final it = _pinfo == null ? <(J, bool)>[] : _pinfoItems(_pinfo!);
    if (it.isEmpty) {
      _pinfo = null;
      return null;
    }
    final parts = <Widget>[];
    for (final x in it) {
      if (parts.isNotEmpty) parts.add(const Divider(height: 16));
      parts.add(_pinfoOne(x.$1, x.$2));
    }
    final m = MediaQuery.of(context), p = llOf(it.first.$1)!;
    return Positioned(
        left: 0,
        top: 0,
        right: rechts,
        bottom: 0,
        child: SafeArea(
            child: StreamBuilder<MapEvent>(
                // fährt beim Verschieben und Zoomen der Karte mit
                stream: mc.mapEventStream,
                builder: (_, _) {
                  final o = mc.camera.latLngToScreenOffset(p), g = mc.camera.nonRotatedSize;
                  if (o.dx < 0 || o.dy < 0 || o.dx > g.width - rechts || o.dy > g.height) return const SizedBox.shrink();
                  return CustomSingleChildLayout(
                      delegate: PinfoLage(o - Offset(m.padding.left, m.padding.top)),
                      child: Material(
                          key: const Key('personeninfo'),
                          elevation: 6,
                          color: Theme.of(context).colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(10),
                          child: Stack(children: [
                            SingleChildScrollView(padding: const EdgeInsets.fromLTRB(10, 8, 40, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: parts)),
                            Positioned(
                                top: 0,
                                right: 0,
                                child: IconButton(
                                    tooltip: trn('Infofenster schliessen'),
                                    icon: const Icon(Icons.close, size: 20),
                                    visualDensity: Disp.i.kompakt,
                                    onPressed: () => _upd(() => _pinfo = null))),
                          ])));
                })));
  }

  // ---------- Ebenen ----------
  Color _roleCol(J p) {
    final r = s.roleOf(p['role_id']);
    if (r != null) return hexColor(r['color']);
    return js(p['color']).isNotEmpty ? hexColor(p['color']) : const Color(0xFF8FB0BD);
  }

  String _ini(J p, {bool ext = false}) {
    if (ext && js(p['abbr']).isNotEmpty) return js(p['abbr']);
    final n = js(p['name']).trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).map((x) => x[0]).join();
    return (n.length > 2 ? n.substring(0, 2) : n).toUpperCase();
  }

  Widget _personMk(J p, {bool ext = false}) {
    final col = _roleCol(p), fill = ext && js(p['color']).isNotEmpty ? hexColor(p['color']) : appBlue;
    final ph = js(p['photo']);
    if (!ext && ph.startsWith('data:image/')) return avatar(p, r: 16, border: col);
    final t = _ini(p, ext: ext);
    return Container(
        width: 36,
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: fill,
            shape: ext ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: ext ? BorderRadius.circular(6) : null,
            border: Border.all(color: col, width: 3),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 3)]),
        child: Text(t, style: TextStyle(color: fgOn(fill), fontWeight: FontWeight.bold, fontSize: t.length > 2 ? 10 : 13)));
  }

  /// Veralteter Standort: Marker grau und blass, Alter als Schild darunter; frisch unverändert
  Widget _altWrap(String? alter, Widget mk) {
    if (alter == null) return mk;
    return Semantics(
        label: '${tr('Standort veraltet')}: $alter',
        child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
          Opacity(
              opacity: .6,
              child: ColorFiltered(
                  colorFilter: const ColorFilter.matrix([.33, .59, .11, 0, 0, .33, .59, .11, 0, 0, .33, .59, .11, 0, 0, 0, 0, 0, 1, 0]), child: mk)),
          Positioned(
              bottom: -14,
              child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(color: const Color(0xFF424242), borderRadius: BorderRadius.circular(6)),
                  child: Text(alter, maxLines: 1, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)))),
        ]));
  }

  String _roleName(J p) => js(s.roleOf(p['role_id'])?['name']);

  Widget _peopleLayer(BuildContext c) {
    final cam = MapCamera.of(c);
    final act = <(J, bool)>[
      if (s.vis('app')) ..._actParts.where((p) => ji(p['user_id']) != s.uid).map((p) => (p, false)),
      if (s.vis('ext')) ..._exts.map((p) => (p, true)),
    ];
    final groups = <(Offset, List<(J, bool)>)>[];
    for (final a in act) {
      final o = cam.latLngToScreenOffset(llOf(a.$1)!);
      final g = groups.where((g) => (g.$1 - o).distance < 40).firstOrNull;
      g != null ? g.$2.add(a) : groups.add((o, [a]));
    }
    return MarkerLayer(
        markers: groups.map((g) {
      final a = g.$2.first.$1, ll = llOf(a)!;
      if (g.$2.length == 1) {
        final ext = g.$2.first.$2;
        return Marker(
            point: ll,
            width: 40,
            height: 40,
            child: GestureDetector(
                onTap: () => s.feat('pinfo')
                    ? _pinfoOpen(g.$2)
                    : _blatt(() => Blatt(
                        titel: js(a['name']),
                        art: [_roleName(a), if (ext) tr('Externe Einsatzkraft') else js(s.modeOf(js(a['mode']))['name'])].where((x) => x.isNotEmpty).join(' · '),
                        farbe: _roleCol(a),
                        zeichen: _personMk(a, ext: ext),
                        angaben: [if (!ext && a['loc_at'] != null) ('Standort', agoS(s.now, jn(a['loc_at'])!))],
                        lat: ll.latitude,
                        lon: ll.longitude)),
                child: Tooltip(
                    message: js(a['name']),
                    child: _altWrap(ext ? null : standortAlter(s.now, jn(a['loc_at'])),
                        wtWrap(ext ? _personMk(a, ext: ext) : stWrap(_personMk(a, ext: ext), stMk(s, [a])), ext ? null : wtMk(s, [a]))))));
      }
      final same = g.$2.every((x) => geoDist(llOf(x.$1)!, ll) <= 30);
      final names = g.$2.map((x) => js(x.$1['name'])).join(', ');
      return Marker(
          point: ll,
          width: 40,
          height: 40,
          child: GestureDetector(
              onTap: () => same ? (s.feat('pinfo') ? _pinfoOpen(g.$2) : _blatt(() => Blatt(titel: names, art: '${g.$2.length} Einsatzkräfte an dieser Stelle', farbe: appBlue, lat: ll.latitude, lon: ll.longitude))) : fitPts(g.$2.map((x) => llOf(x.$1)!).toList()),
              child: wtWrap(
                  stWrap(
                      Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: appBlue, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                          child: Text('${g.$2.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                      stMk(s, g.$2.where((x) => !x.$2).map((x) => x.$1).toList())),
                  wtMk(s, g.$2.where((x) => !x.$2).map((x) => x.$1).toList()))));
    }).toList());
  }
}
