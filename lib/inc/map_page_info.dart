// Native Einsatz-App: Info-Blatt, Personeninfo und Personenmarker. Teil von map_page.dart (Extension auf _IncPageState, Felder und Overrides bleiben in der Klasse).
part of 'map_page.dart';

extension _IncInfo on _IncPageState {
  bool get _picking => _pick != null || _draw != null;

  // ---------- Info-Blatt (statt Popup) ----------
  Future<void> _sheet(String title, List<String> lines, {double? lat, double? lon, String? navName, String eta = '', List<Widget> Function(BuildContext)? actions, List<Widget> Function(BuildContext)? extra}) async {
    if (_picking) return;
    await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        // im Querformat höher als die halbe Seite, sonst rollt der Inhalt
        isScrollControlled: true,
        builder: (c) => SafeArea(
            child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(title, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  ...lines.where((l) => l.isNotEmpty).map((l) => Padding(padding: const EdgeInsets.only(top: 2), child: Text(l))),
                  if (lat != null && lon != null && s.fc(lat, lon).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Mut(s.fc(lat, lon))),
                  if (eta.isNotEmpty) // wann das Suchgebiet diese Stelle erreicht (Issue #258)
                    Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(children: [
                          const Icon(Icons.timer_outlined, size: 16, color: Color(0xFFE07B00)),
                          const SizedBox(width: 4),
                          Expanded(child: Text(eta, style: const TextStyle(color: Color(0xFFE07B00), fontWeight: FontWeight.w600))),
                        ])),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    if (lat != null && lon != null && s.feat('nav'))
                      FilledButton(
                          onPressed: () {
                            Navigator.pop(c);
                            navGo(s, lat, lon, navName ?? title);
                          },
                          child: Text('🧭 Mit ${navApps[navApp(s)]} navigieren')),
                    ...?actions?.call(c),
                  ]),
                  ...?extra?.call(c),
                ]))));
  }

  void _navAsk(double lat, double lon, String name, [List<String> lines = const []]) => _sheet(name, lines, lat: lat, lon: lon);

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
      await _sheet(t.length == 1 ? t.first.$1.name : 'Fachkarten (swisstopo)', [], extra: (c) => [
            for (final (e, z) in t) ...[
              if (t.length > 1) Padding(padding: const EdgeInsets.only(top: 8), child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600))),
              for (final (k, v) in z)
                Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text.rich(TextSpan(children: [TextSpan(text: '${fachFelder[k] ?? k}: ', style: const TextStyle(fontWeight: FontWeight.w500)), TextSpan(text: v)]))),
              Mut(e.attr, size: 11),
            ],
          ]);
    } catch (_) {
      // ohne Verbindung oder bei einer Störung von geo.admin.ch keine Meldung, die Karte bleibt bedienbar
    } finally {
      _fachBusy = false;
    }
  }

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
    final seg = x, k = seg.k, g = s.swRuns[k], w = s.swWho(seg.uid);
    String tm(num t) => s.now - t > 72000 ? fmtDT(t) : fmtHM(t);
    final t = seg.at != null
        ? 'Abgesucht ${tm(seg.at!)} (vor ${durS((s.now - seg.at!).toDouble())})${w.isNotEmpty ? ' · $w' : ''}${seg.man ? ' · von der Einsatzleitung markiert' : ''}'
        : 'Nicht abgesucht${seg.rst != null ? ' (zurückgesetzt ${tm(seg.rst!)})' : ''}';
    // Stand je Uferseite in Fliessrichtung (SWRescue/SwiftwaterRescue#117)
    String sideTxt(String u) {
      final z = seg.sides[u]!, n = s.swWho(z.uid);
      return '${tr(swSideName[u]!)}: ${z.at != null ? '${tr('abgesucht')} ${tm(z.at!)}${n.isNotEmpty ? ' · $n' : ''}${z.man ? ' · ${tr('von Hand markiert')}' : ''}' : tr('offen')}';
    }
    final run = g != null && g.keys.length > 1;
    Future<void> mark(BuildContext c, int v, bool all) async {
      final keys = all ? g!.keys : [k], len = all ? g!.len : seg.len;
      Navigator.pop(c);
      if (all &&
          len >= 500 &&
          !await confirmDlg(context,
              '${swKm(len)} ${v == 1 ? 'als abgesucht markieren' : 'auf «nicht abgesucht» zurücksetzen'}?\n\n${v == 1 ? 'Die Strecke gilt ab jetzt als abgesucht.' : 'Frühere Standortmeldungen zählen für diese Strecke nicht mehr; neue Meldungen markieren sie wieder.'}')) {
        return;
      }
      await s.sweptMark(keys, v, len);
    }

    Future<void> markSide(BuildContext c, String u) async {
      Navigator.pop(c);
      await s.sweptMark([k], seg.sides[u]!.at != null ? 0 : 1, seg.len, u);
    }

    _sheet('Abschnitt im Suchgebiet', [
      t,
      for (final u in swSides) sideTxt(u),
      '${swKm(seg.len)}${run ? ' · zusammenhängend ${g.on ? 'abgesucht' : 'nicht abgesucht'}: ${swKm(g.len)}' : ''}',
    ], extra: (c) => [
          if (s.swBewertung case final b?) if (s.swQual?[k] case final q? when q.values.any((x) => x.stufe != null)) ...stufenJeSeite(b, q),
        ],
        actions: !s.canManage
        ? null
        : (c) => [
              if (seg.at != null)
                OutlinedButton(onPressed: () => mark(c, 0, false), child: const Text('Nicht abgesucht'))
              else
                FilledButton(onPressed: () => mark(c, 1, false), child: const Text('Abgesucht')),
              if (!seg.man && seg.at != null) OutlinedButton(onPressed: () => mark(c, 1, false), child: const Text('Jetzt abgesucht')),
              if (run) OutlinedButton(onPressed: () => mark(c, g.on ? 0 : 1, true), child: Text(g.on ? 'Ganze Strecke: nicht abgesucht' : 'Ganze Strecke: abgesucht')),
              for (final u in swSides) OutlinedButton(onPressed: () => markSide(c, u), child: Text('${tr(swSideName[u]!)}: ${tr(seg.sides[u]!.at != null ? 'zurücksetzen' : 'abgesucht')}')),
            ]);
    return true;
  }

  // fester Standort (Issue #182): Eigenschaften, Quelle, Navigationspunkte (mehrere: Auswahl), Sperre für die Einsatzleitung
  void _placeSheet(J p) {
    final n = placeNav(p), ll = llOf(p)!;
    _sheet('${placeBadge(s, p)}${js(p['name'])}', [js(p['descr']), placeInfo(s, p), placePropsText(s, p), if (js(p['src_ref']).isNotEmpty) '© OpenStreetMap-Mitwirkende'],
        lat: n.length > 1 ? null : (n.isEmpty ? ll.latitude : n[0].lat),
        lon: n.length > 1 ? null : (n.isEmpty ? ll.longitude : n[0].lon),
        navName: n.length == 1 && n[0].note.isNotEmpty ? '${js(p['name'])} – ${n[0].note}' : js(p['name']),
        eta: s.etaTxt([ll, ...placePts(p)]),
        actions: (c) => [
              if (n.length > 1 && s.feat('nav'))
                FilledButton(
                    onPressed: () {
                      Navigator.pop(c);
                      placeNavGo(context, s, p);
                    },
                    child: Text('🧭 Navigieren (${n.length} Ziele)')),
              if (stopToggleOk(s, p))
                OutlinedButton(
                    onPressed: () {
                      Navigator.pop(c);
                      stopToggle(s, p);
                    },
                    child: Text(stopOn(s, p) ? '⛔ Sperre aufheben (Einsatz)' : '⛔ Sperre wieder berücksichtigen')),
            ],
        extra: (c) => [...placeDocsBox(context, c, s, p), ...placeCodesBox(context, c, s, p)]); // Dokumente (Issue #229) und Codes (Issue #331) zum Standort
  }

  // Objekt der Geodaten-Ebene: Angaben, Quelle, 🧭; Einsatzleitung als Markierung, mit Recht geo als festen Standort übernehmen
  void _geoSheet(J it) {
    final k = geo.kindOf(js(it['kind'])), nm = geo.name(it), t = jm(it['tags']), pts = it['pts'] is List ? (it['pts'] as List) : null;
    final tg = [if (js(t['operator']).isNotEmpty) 'Betreiber: ${js(t['operator'])}', if (js(t['ref']).isNotEmpty) 'Nr. ${js(t['ref'])}', if (js(t['height']).isNotEmpty) 'Höhe: ${js(t['height'])}'].join(' · ');
    _sheet(nm, ['${js(k?['name'])}${js(it['water']).isNotEmpty ? ' · ${js(it['water'])}' : ''}', tg, 'Geodaten © OpenStreetMap-Mitwirkende, nicht geprüft'],
        lat: jd(it['lat']),
        lon: jd(it['lon']),
        actions: (c) => [
              if (s.inc != null && jb(s.st?['can_manage']) && s.feat('poi'))
                OutlinedButton(
                    onPressed: () {
                      Navigator.pop(c);
                      s.act('incident/poi', {'kind': pts != null ? (jb(it['line']) ? 'line' : 'area') : 'point', 'name': nm, 'color': '#ff9f1c', 'pts': pts ?? [[it['lat'], it['lon']]]}, 'Übernommen');
                    },
                    child: const Text('Als Markierung übernehmen')),
              if (s.can('geo'))
                OutlinedButton(
                    onPressed: () {
                      Navigator.pop(c);
                      s.act('geo/import', {'items': [{...it, 'name': nm}]}, 'Als festen Standort übernommen');
                    },
                    child: const Text('Als festen Standort übernehmen')),
            ]);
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
    final loc = [ext ? 'Fester Standort' : 'Standort ${agoS(s.now, jn(p['loc_at']) ?? s.now)}', s.fc(p['lat'], p['lon'])].where((x) => x.isNotEmpty).join(' · ');
    final nav = navBtn(s, p['lat'], p['lon'], js(p['name'])), tel = ext ? null : telBtn(s, p), telT = ext ? null : telTxt(s, p);
    final eta = s.etaTxt([llOf(p)]); // wann das Suchgebiet diese Stelle erreicht (Issue #258)
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        ext ? _personMk(p, ext: true) : avatar(p, r: 22, border: _roleCol(p)),
        const SizedBox(width: 8),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(js(p['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
          Row(children: [
            if (r != null) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.circle, size: 10, color: hexColor(r['color']))),
            Expanded(child: Mut(sub)),
          ]),
        ])),
      ]),
      if (g.isNotEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: g
                    .map((x) => Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(999), border: Border.all(color: Colors.white24)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(width: 10, height: 10, decoration: BoxDecoration(color: hexColor(x['color']), shape: BoxShape.circle, border: Border.all(color: Colors.black38))),
                          const SizedBox(width: 4),
                          Text(js(x['name']), style: const TextStyle(fontSize: 12)),
                        ])))
                    .toList())),
      if (ext && js(p['descr']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(js(p['descr']))),
      if (telT != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(telT)),
      if (!ext) ?stLine(s, p), // Statusmeldungen (Issue #306)
      if (!ext) ?wtLine(s, p), // Wasserzeit (Issue #241)
      Padding(padding: const EdgeInsets.only(top: 4), child: Mut(loc)),
      if (eta.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(eta, style: const TextStyle(fontSize: 12, color: Color(0xFFFFB35C)))), // Issue #258
      if (!ext || nav != null)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              if (!ext && uid != null) smallBtn(f ? 'Folgt' : 'Folgen', () => follow(f ? null : uid), primary: f),
              ?nav,
              ?tel,
              if (!ext) ?stBtn(context, s, this, p),
              if (!ext) ?wtBtn(context, s, p),
            ])),
    ]);
  }

  // Personeninfo einer Einsatzkraft bzw. Externen einer Partnerorganisation: Spezialrolle als Text, ohne Einsatzgruppen und Fahrzeug
  Widget _pinfoJ(J p, bool ext) {
    final k = js(p['jk']), f = _jfollow == k;
    final sub = [js(p['role']).isNotEmpty ? js(p['role']) : 'Ohne Spezialrolle', ext ? 'Externe Einsatzkraft' : js(p['mode']), js(p['org_name'])].where((x) => x.isNotEmpty).join(' · ');
    final loc = [ext ? 'Fester Standort' : (jn(p['loc_at']) != null ? 'Standort ${agoS(s.now, jn(p['loc_at'])!)}' : 'Standort'), s.fc(p['lat'], p['lon'])].where((x) => x.isNotEmpty).join(' · ');
    final nav = navBtn(s, p['lat'], p['lon'], js(p['name'])), tel = ext ? null : telBtn(s, p), telT = ext ? null : telTxt(s, p);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        avatar(p, r: 22),
        const SizedBox(width: 8),
        Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(js(p['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
          Mut(sub),
        ])),
      ]),
      if (ext && js(p['descr']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(js(p['descr']))),
      if (telT != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(telT)),
      Padding(padding: const EdgeInsets.only(top: 4), child: Mut(loc)),
      Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            smallBtn(f ? 'Folgt' : 'Folgen', () => followJ(f ? null : k), primary: f),
            ?nav,
            ?tel,
          ])),
    ]);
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
                    : _navAsk(ll.latitude, ll.longitude, js(a['name']), [
                        [_roleName(a), if (ext) 'Externe Einsatzkraft' else js(s.modeOf(js(a['mode']))['name'])].where((x) => x.isNotEmpty).join(' · '),
                        if (!ext && a['loc_at'] != null) 'Standort ${agoS(s.now, jn(a['loc_at'])!)}',
                      ]),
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
              onTap: () => same ? (s.feat('pinfo') ? _pinfoOpen(g.$2) : _navAsk(ll.latitude, ll.longitude, names)) : fitPts(g.$2.map((x) => llOf(x.$1)!).toList()),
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
