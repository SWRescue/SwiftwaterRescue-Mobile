// Native Einsatz-App: Fenster «Ansicht», Kartenknöpfe, Kopfzeile, Hinweise und Seitenfenster. Teil von map_page.dart (Extension auf _IncPageState, Felder und Overrides bleiben in der Klasse).
part of 'map_page.dart';

extension _IncBar on _IncPageState {
  // ---------- Fenster «Ansicht» ----------
  void _viewBox() {
    showModalBottomSheet(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (c) => ListenableBuilder(
            listenable: Listenable.merge([s, Disp.i]),
            builder: (c, _) {
              // ohne Einsatz (homeCats): feste Standorte, persönliche Messstationen und Geodaten-Ebene (Issue #182)
              final cats = s.inc != null
                  ? s.viewCats()
                  : s.viewCats().where((v) => (v.$1 == 'place' && s.places.isNotEmpty) || (v.$1 == 'hydro' && s.hyMine.isNotEmpty) || (v.$1 == 'flow' && s.flowMapInfo != null) || v.$1 == 'cone' || v.$1 == 'geo' || v.$1 == 'meteo' || (v.$1 == 'veh' && vehList(s).any((x) => llOf(x) != null))).toList();
              return SafeArea(
                  child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * .75),
                      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                        // Handschuh- und Nachtmodus direkt umschalten (Issue #310), wie 🧤 im Fenster «Ansicht» im Web; Auswahl «nachts automatisch» in den Einstellungen
                        Wrap(spacing: 8, runSpacing: 4, children: [
                          FilterChip(label: const Text('🧤 Handschuhmodus'), selected: Disp.i.glove, onSelected: (v) => Disp.i.set(glove: v)),
                          FilterChip(label: const Text('🌙 Nachtmodus'), selected: Disp.i.nightNow, onSelected: (v) => Disp.i.set(night: v ? 'on' : '')),
                        ]),
                        const SizedBox(height: 8),
                        Text('Grundkarte', style: Theme.of(c).textTheme.titleSmall),
                        RadioGroup<String>(
                            groupValue: s.base,
                            onChanged: (v) => v == null ? null : s.setBase(v),
                            child: Column(
                                children: s.maps.map((m) => RadioListTile<String>(dense: true, value: m.k, title: Text(m.label))).toList())),
                        // Fachkarten von geo.admin.ch (Issue #184), mehrere über der Grundkarte
                        if (s.fach.isNotEmpty) ...[const Divider(), ..._viewFach(c)],
                        if (cats.isNotEmpty) ...[
                          const Divider(),
                          Text('Auf der Karte', style: Theme.of(c).textTheme.titleSmall),
                          for (final v in cats) ...() {
                            // Unterliste der Gruppe, zusammenklappbar (standardmässig zu, s.viewOpen)
                            final sub = v.$1 == 'place'
                                ? _viewPlaceCats()
                                : v.$1 == 'geo'
                                    ? _viewGeoKinds()
                                    : v.$1 == 'meteo'
                                        ? _viewMeteoTypes()
                                        : v.$1 == 'flow' && s.flowMapInfo != null
                                            ? _viewFlowAll()
                                            : <Widget>[];
                            final open = s.viewOpen.contains(v.$1);
                            final tile = CheckboxListTile(dense: true, value: s.vis(v.$1), onChanged: (x) => s.setVis([v.$1], x == true), title: Text(v.$2));
                            return [
                              if (sub.isEmpty)
                                tile
                              else
                                Row(children: [
                                  Expanded(child: tile),
                                  IconButton(
                                      tooltip: open ? 'Zuklappen' : 'Aufklappen',
                                      icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                                      onPressed: () => s.toggleViewOpen(v.$1)),
                                ]),
                              if (open) ...sub,
                            ];
                          }(),
                          if (cats.length > 1)
                            Wrap(spacing: 8, children: [
                              OutlinedButton(onPressed: () => s.setVis(cats.map((v) => v.$1), true), child: const Text('Alle einblenden')),
                              OutlinedButton(onPressed: () => s.setVis(cats.map((v) => v.$1), false), child: const Text('Alle ausblenden')),
                            ]),
                        ],
                        // übrige laufende Einsätze (Issue #167, othView), je Einsatz ein-/ausblendbar
                        if (s.others.isNotEmpty) ...[
                          const Divider(),
                          Text('Weitere Einsätze', style: Theme.of(c).textTheme.titleSmall),
                          for (final o in s.others)
                            Builder(builder: (_) {
                              final x = jb(o['joint']) ? o : (s.incOf(ji(o['id'])) ?? {});
                              return CheckboxListTile(
                                  dense: true,
                                  value: !s.othHide.contains(IncStore.othK(o)),
                                  onChanged: (v) => s.setOthHide(IncStore.othK(o), v != true),
                                  title: Text.rich(TextSpan(children: [
                                    if (jb(o['joint'])) TextSpan(text: '${js(o['org_name'])} ', style: const TextStyle(fontWeight: FontWeight.w600)),
                                    WidgetSpan(alignment: PlaceholderAlignment.middle, child: Chip2(js(x['kind_name']), color: hexColor(x['kind_color']))),
                                    TextSpan(text: ' ${js(x['message'])}${jb(o['down']) ? ' (nicht erreichbar)' : ''}'),
                                  ])));
                            }),
                        ],
                        if (_airOn) Padding(padding: const EdgeInsets.only(top: 8), child: Mut(_airInfo(), size: 12)),
                      ])));
            }));
  }

  /// unter «Fliessgeschwindigkeit je Abschnitt»: «Ganzer Flusslauf» mit Legende der Farben (viewFlowAll)
  List<Widget> _viewFlowAll() {
    Widget sub(Widget w) => Padding(padding: const EdgeInsets.only(left: 24), child: w);
    return [
      sub(CheckboxListTile(dense: true, value: s.flAll, onChanged: (x) => s.setFlAll(x == true), title: Text('Ganzer Flusslauf (alle ${ji(s.flowMapInfo?['n']) ?? 0} Abschnitte)'))),
      sub(Wrap(spacing: 10, children: [
        for (final k in ['stau', 'schwellen', 'eng', 'frei'])
          Text.rich(TextSpan(children: [TextSpan(text: '■ ', style: TextStyle(color: flkOf(k).$2)), TextSpan(text: flkOf(k).$1)]), style: const TextStyle(fontSize: 12)),
      ])),
    ];
  }

  /// Abschnitt «Fachkarten (swisstopo)»: Gruppen mit Häkchen (alle an/aus) und aufklappbarer Liste, Deckkraft, Legende
  List<Widget> _viewFach(BuildContext c) {
    Widget sub(Widget w) => Padding(padding: const EdgeInsets.only(left: 24), child: w);
    final an = s.fachSichtbar, lang = I18n.lang;
    return [
      Text('Fachkarten (swisstopo)', style: Theme.of(c).textTheme.titleSmall),
      const Mut('Über der Grundkarte, mehrere möglich', size: 12),
      for (final (g, titel) in [...fachGruppen, ...{for (final e in s.fach) e.gruppe}.where((g) => !fachGruppen.any((x) => x.$1 == g)).map((g) => (g, g))])
        ...() {
          final l = s.fach.where((e) => e.gruppe == g).toList();
          if (l.isEmpty) return <Widget>[];
          final n = l.where((e) => s.fachAn.contains(e.k)).length, open = s.viewOpen.contains('fk_$g');
          return [
            Row(children: [
              Expanded(
                  child: CheckboxListTile(
                      dense: true,
                      tristate: true,
                      value: n == 0 ? false : (n == l.length ? true : null),
                      onChanged: (_) => s.setFach(l.map((e) => e.k), n < l.length),
                      title: Text.rich(TextSpan(children: [TextSpan(text: titel), TextSpan(text: n > 0 ? ' ($n/${l.length})' : '')])))),
              IconButton(tooltip: open ? tr('Zuklappen') : tr('Aufklappen'), icon: Icon(open ? Icons.expand_less : Icons.expand_more), onPressed: () => s.toggleViewOpen('fk_$g')),
            ]),
            if (open)
              for (final e in l) sub(CheckboxListTile(dense: true, value: s.fachAn.contains(e.k), onChanged: (x) => s.setFach([e.k], x == true), title: Text(e.name))),
          ];
        }(),
      if (an.isNotEmpty) ...[
        Row(children: [
          const Text('Deckkraft'),
          Expanded(child: Slider(min: 20, max: 100, divisions: 16, value: s.fachDeck.toDouble(), label: '${s.fachDeck} %', onChanged: s.setFachDeck)),
          Text('${s.fachDeck} %'),
        ]),
        if (an.any((e) => e.abfragbar)) const Mut('Karte antippen zeigt Angaben zur Stelle (Abfrage bei geo.admin.ch).', size: 12),
        ExpansionTile(
            dense: true,
            tilePadding: EdgeInsets.zero,
            title: const Text('Legende der Fachkarten'),
            children: [
              for (final e in an)
                if (e.legendeIn(lang) case final u?)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Image.network(u, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                      ])),
            ]),
      ],
    ];
  }

  /// unter «Geodaten»: je Objektart ein Häkchen (pro Gerät) und der Stand (viewGeoKinds, Issue #182)
  List<Widget> _viewGeoKinds() {
    Widget sub(Widget w) => Padding(padding: const EdgeInsets.only(left: 24), child: w);
    return [
      if (s.vis('geo'))
        for (final k in s.geoKinds)
          sub(CheckboxListTile(dense: true, value: !s.geoOff.contains(js(k['k'])), onChanged: (x) => s.setGeoOff(js(k['k']), x != true), title: Text('${js(k['icon'])} ${js(k['name'])}'.trim()))),
      sub(Mut(geo.info(mc.camera), size: 12)),
    ];
  }

  /// unter «Unwetterwarnungen»: je eingeschalteten Gefahrentyp ein Häkchen mit der Anzahl aktueller Warnungen, auch ohne Warnung schaltbar (viewMeteoTypes)
  List<Widget> _viewMeteoTypes() {
    Widget sub(Widget w) => Padding(padding: const EdgeInsets.only(left: 24), child: w);
    final ws = s.vis('meteo') && s.mtData != null ? jl(s.mtData!['warn']) : null;
    return [
      for (final t in (s.st?['meteo_types'] as List? ?? const []))
        if (t is List && t.length == 2)
          sub(CheckboxListTile(
              dense: true,
              value: !s.mtOff.contains('${t[0]}'),
              onChanged: (x) {
                s.setMtOff('${t[0]}', x != true);
                if (x == true && !s.vis('meteo')) s.setVis(['meteo'], true);
              },
              title: Text('${t[1]}${ws != null ? ' (${ws.where((w) => js(w['type']) == '${t[0]}').length})' : ''}'))),
    ];
  }

  /// unter «Feste Standorte»: Kategorien (nur wenn ein Standort eine hat) und «Namen auf der Karte» (viewPlaceCats, Issue #151)
  List<Widget> _viewPlaceCats() {
    final cs = placeCatsUsed(s);
    if (cs.isEmpty) return [];
    Widget sub(Widget w) => Padding(padding: const EdgeInsets.only(left: 24), child: w);
    return [
      if (cs.any((c) => c.id != 0))
        for (final c in cs)
          sub(CheckboxListTile(
              dense: true,
              value: pcOn(s, c.id),
              onChanged: (x) {
                setPlaceCat(s, [c.id], x == true);
                if (x == true && !s.vis('place')) s.setVis(['place'], true);
              },
              title: Text('${c.name} (${c.n})'))),
      sub(CheckboxListTile(dense: true, value: pcLbl(s), onChanged: (x) => setPlaceCat(s, ['lbl'], x == true), title: const Text('Namen auf der Karte'))),
      if (pcOwn(s)) sub(Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => setPlaceCat(s, null, true), child: const Text('Standard der Verwaltung')))),
    ];
  }

  String _airInfo() {
    if (!s.vis('air')) return 'Helikopter ausgeblendet.';
    final d = _air;
    if (d == null) return 'Luftlage wird geladen …';
    if (d['err'] != null) return '⚠ ${d['err']}';
    if (d['info'] != null) return js(d['info']);
    final n = jl(d['air']).length;
    return 'Helikopter: ${n > 0 ? '$n im Umkreis' : 'keine im Umkreis'} von ${js(d['radius_km'])} km um Einsatz und Suchgebiet'
        '${d['src'] is Map ? ' · Quelle ${js(jm(d['src'])['name'])}' : ''}${d['at'] != null ? ' · Stand ${fmtT(jn(d['at']))}' : ''}. Tief fliegende Helikopter können fehlen.';
  }

  // ---------- Kartenknöpfe ----------
  /// Kartenknopf: klein, im Handschuhmodus (Issue #310) normal gross
  Widget _fabOf({required Object heroTag, required String? tooltip, required Color backgroundColor, required VoidCallback onPressed, required Widget child}) => Disp.i.glove
      ? FloatingActionButton(heroTag: heroTag, tooltip: tooltip, backgroundColor: backgroundColor, foregroundColor: Colors.white, onPressed: onPressed, child: child)
      : FloatingActionButton.small(heroTag: heroTag, tooltip: tooltip, backgroundColor: backgroundColor, foregroundColor: Colors.white, onPressed: onPressed, child: child);

  Widget _fab(String tip, Widget icon, VoidCallback onTap, {int? count, Color? countCol, bool active = false}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Stack(clipBehavior: Clip.none, children: [
        _fabOf(
            heroTag: tip,
            tooltip: trn(tip),
            backgroundColor: active ? const Color(0xFF1D7FD1) : appBlue,
            onPressed: onTap,
            child: icon),
        if (count != null && count > 0)
          Positioned(
              right: -4,
              top: -4,
              child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(color: countCol ?? accRed, borderRadius: BorderRadius.circular(10)),
                  child: Text('$count', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)))),
      ]));

  int get _pplCount => s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined' && jb(s.modeOf(js(p['mode']))['counts'])).length;
  int get _resCount => s.rescuees.where((r) => r['rescued_at'] == null && r['removed'] != 1 && r['removed'] != true).length;

  /// Höhe eines Kartenknopfs mit Abstand; im Handschuhmodus grösser
  double get _fabH => Disp.i.glove ? 64 : 56;

  /// Fest über den Kartenknöpfen: Norden, «Anfahrt» und Einklappen
  int get _knopfFest => (_rot.abs() > .5 ? 1 : 0) + (s.anfDa && !s.anfZeigen ? 1 : 0) + 1;

  /// Platz der Kartenknöpfe unter «Ansicht» (SWRescue/SwiftwaterRescue#267): Reicht die Höhe nicht, stehen sie auf breiten
  /// Bildschirmen in bis zu drei Spalten; was dann noch fehlt, erreicht man durch Rollen.
  ({int spalten, double hoehe}) _knopfPlatz(int n) {
    final m = MediaQuery.of(context), w = m.size.width;
    final frei = w - m.padding.horizontal - (_panel != null && w >= 760 ? 400 : 0);
    final hoehe = math.max(_fabH, m.size.height - m.padding.vertical - 24 - 8 - _fabH - _knopfFest * _fabH);
    if (_fold) return (spalten: 1, hoehe: hoehe);
    // links Menü und Notruf, dazwischen bleiben mindestens 240 für die Meldungen
    final platz = ((frei - 72 - 240) / _fabH).floor().clamp(1, 3);
    return (spalten: (n / (hoehe / _fabH).floor()).ceil().clamp(1, platz), hoehe: hoehe);
  }

  /// Breite der Kartenknöpfe samt Rand, damit Meldungen und Hinweise daneben enden
  double get _knopfBreite => _knopfPlatz(_knoepfe().length).spalten * _fabH + 6;

  List<Widget> _knoepfe() {
    final i = s.inc;
    return <Widget>[
      if (i != null) _fab('Kamerafokus', const Icon(Icons.center_focus_strong), () => _upd(() => _camOpen = !_camOpen), active: s.autoView),
      if (i != null) _fab('Einsatzkräfte', const Icon(Icons.groups), () => _togglePanel('people'), count: _pplCount, countCol: const Color(0xFF546E7A), active: _panel == 'people'),
      // ohne Einsatz: Fahrzeuge im selben Fenster (Issue #177)
      if (i == null && vehList(s).isNotEmpty) _fab('Fahrzeuge', const Icon(Icons.directions_car), () => _togglePanel('people'), active: _panel == 'people'),
      if (i != null && s.feat('res')) _fab('Rettlinge', const Text('R', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)), () => _togglePanel('res'), count: _resCount, active: _panel == 'res'),
      if (s.taskOn) _fab('Aufträge', const Icon(Icons.assignment_turned_in), () => _togglePanel('task'), count: taskMineOpen(s.tasks).length, active: _panel == 'task'), // SWRescue/SwiftwaterRescue#117
      if (s.stellenOn) _fab('Einsatzstellen', const Icon(Icons.home_work), () => _togglePanel('stellen'), count: stellenZahl(s), active: _panel == 'stellen'), // SWRescue/SwiftwaterRescue#248
      if (s.hwOn) _fab('Hochwasser', const Icon(Icons.flood), () => _togglePanel('hw'), count: s.hwZahl, active: _panel == 'hw'),
      if (fuhrVon(s) != null) _fab('Führung', const Icon(Icons.fact_check), () => _togglePanel('cmd'), count: fuhrPendenzen(s).length, active: _panel == 'cmd'), // SWRescue/SwiftwaterRescue#213
      if (s.dienst != null) _fab('Posten', const Icon(Icons.shield), () => _togglePanel('dienst'), count: dOffen(s.dienst), active: _panel == 'dienst'), // Sicherungsdienst
      if (s.seeAn) _fab('Suche am See', const Icon(Icons.sailing), () => _togglePanel('see'), count: s.peilungen.length, active: _panel == 'see'),
      if (s.rzLeitung) _fab('Rückzug', const Icon(Icons.logout), () => _togglePanel('rz'), count: s.rz == null ? null : rzFehlen(s.rz!), active: _panel == 'rz'),
      if (s.abf != null) _fab('Abfangplan', const Icon(Icons.timer_outlined), () => _togglePanel('abf'), active: _panel == 'abf'), // SWRescue/SwiftwaterRescue#212
      if (ablLeitung(s)) _fab('Ablösungen', const Icon(Icons.swap_horiz), () => _togglePanel('abl'), count: ablOffen(s.participants), active: _panel == 'abl'), // SWRescue/SwiftwaterRescue#216
      if (matOn(s)) _fab('Material', const Icon(Icons.inventory_2), () => _togglePanel('mat'), active: _panel == 'mat'), // SWRescue/SwiftwaterRescue#200
      if (i != null && s.feat('msg')) _fab('Nachrichten', const Icon(Icons.chat), () => _togglePanel('msgs'), count: s.unread, active: _panel == 'msgs'),
      if (s.vx.on) _fab('Funk', const Icon(Icons.mic), () => _togglePanel('vx'), count: s.vx.unheard(null), active: _panel == 'vx'),
      if ((i != null && s.feat('poi')) || s.places.isNotEmpty)
        _fab(i == null ? 'Feste Standorte' : 'Markierungen', const Icon(Icons.place), () => _togglePanel('pois'), active: _panel == 'pois'),
      if (i != null && s.phOn) _fab('Fotos', const Icon(Icons.photo_camera), () => _togglePanel('photos'), count: s.phNew == 0 ? null : s.phNew, active: _panel == 'photos'), // Fotos (Issue #305)
      if (docBtn(s)) _fab('Dokumente', const Text('📚', style: TextStyle(fontSize: 16)), () => _togglePanel('docs'), count: docAcks(s).isEmpty ? null : docAcks(s).length, active: _panel == 'docs'), // Dokumente (Issue #229)
      if (s.hyBtn) _fab('Messstationen', const Text('💧', style: TextStyle(fontSize: 16)), () => _togglePanel('hyd'), active: _panel == 'hyd'),
      if (i != null && s.feat('rd')) _fab('Flussdistanz', const Icon(Icons.straighten), () => _togglePanel('rd'), active: _panel == 'rd'),
    ];
  }

  Widget _buttons() {
    final btns = _knoepfe(), platz = _knopfPlatz(btns.length);
    // Ansicht «Anfahrt»: immer sichtbar, auch bei eingeklappten Knöpfen
    final anf = s.anfDa && !s.anfZeigen ? _fab('Ansicht «Anfahrt» öffnen', const Icon(Icons.directions_car_filled), s.anfInGebrauch ? () => s.anfZurKarte(false) : s.anfOeffnen, active: s.anfInGebrauch) : null;
    final foldN = _fold ? _resCount + s.unread : 0;
    // gleicher Rand wie in KnopfRolle, damit alles in einer Linie steht
    Widget fest(Widget w) => Padding(padding: const EdgeInsets.only(right: 4), child: w);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
      if (_rot.abs() > .5)
        fest(_fab('Nach Norden ausrichten', Transform.rotate(angle: deg2rad(_rot), child: const Icon(Icons.navigation, color: accRed)), () {
          mc.rotate(0);
          _upd(() => _rot = 0);
        })),
      if (anf != null) fest(anf),
      if (btns.length > 1) fest(_fab(_fold ? 'Kartenknöpfe einblenden' : 'Kartenknöpfe ausblenden', Text(_fold ? '«' : '»', style: const TextStyle(fontSize: 18)), () => _upd(() {
            _fold = !_fold;
            _camOpen = false;
          }), count: foldN)),
      if (!_fold || btns.length <= 1) KnopfRolle(hoehe: platz.hoehe, spalten: platz.spalten, knoepfe: btns),
    ]);
  }

  Widget _camMenu() {
    final a = s.area, parts = a?.parts.where((p) => p.polys.isNotEmpty || p.circles.isNotEmpty).toList() ?? [];
    Widget it(String t, VoidCallback f, {bool on = false}) => ListTile(
        dense: true,
        title: Text(t),
        trailing: on ? const Icon(Icons.check, size: 18) : null,
        onTap: () {
          _upd(() => _camOpen = false);
          f();
        });
    return Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(10),
        child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 260, maxHeight: math.max(120, MediaQuery.of(context).size.height - MediaQuery.of(context).padding.vertical - 100)),
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (s.feat('area') && a != null && !a.empty) it('Suchgebiet', () => fitArea()),
              if (parts.length > 1) ...parts.map((p) => it('Suchgebiet «${p.label}»', () => fitArea(p.key))),
              it('Einsatzkräfte', () {
                final pts = [..._actParts.map((p) => llOf(p)!), ..._exts.map((p) => llOf(p)!)];
                if (pts.isEmpty) {
                  s.toast('Keine Einsatzkräfte mit Standort', 'info');
                } else {
                  fitPts(pts);
                }
              }),
              it('Auto-Übersicht', () {
                final on = !s.autoView;
                _follow = null;
                _jfollow = null;
                s.setAuto(on);
                _autoKey = '';
                if (on) _autoFit();
              }, on: s.autoView),
            ]))));
  }

  Widget _topBar() {
    final i = s.inc, k = i != null ? s.kindOf(i) : null;
    final t = s.offline
        ? 'Offline · zuletzt verbunden ${s.offAt != null ? fmtHM(s.offAt! / 1000) : '?'}'
        : (i != null ? '${k!.name}${stOn(s) ? ' (${stSum(s, short: true)})' : ''}: ${js(i['message']).isEmpty ? 'läuft' : js(i['message'])}' : widget.account.label);
    return SafeArea(
        child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Column(children: [
                _fabOf(heroTag: 'menu', tooltip: trn('Menü'), backgroundColor: appBlue, onPressed: () => _sk.currentState?.openDrawer(), child: const Icon(Icons.menu)),
                if (s.demo) Padding(padding: const EdgeInsets.only(top: 6), child: DemoBadge(onChanged: _demoChanged)), // Demo-Modus (Issue #74)
                // Notruf (Issue #240), mit Abstand zum Menü; vorgemerkt auch, wenn der Stand ihn noch nicht erlaubt
                if (sosMay(s) || s.sosWartet) Padding(padding: const EdgeInsets.only(top: 20), child: SosButton(s: s)),
              ]),
              const SizedBox(width: 8),
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                GestureDetector(
                    onTap: () => _sk.currentState?.openDrawer(),
                    child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                            color: s.offline ? const Color(0xFF8A6D00) : (k != null ? hexColor(k.color) : appBlue).withValues(alpha: .92), borderRadius: BorderRadius.circular(16)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(t, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          // Funkloch: vorgemerkte Meldungen gehen hinaus, sobald Netz da ist
                          if (s.ausgangN > 0)
                            Text('${s.ausgangN} Meldungen warten auf Netz',
                                key: const Key('ausgang-anzahl'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                        ]))),
                ?_joinBan(),
                if (s.ready && s.inc == null && s.api.neu && !s.demo) Vorwarnungen(api: s.api, onOeffnen: _vorwarnungen),
                ?rzBand(context, s, this, _panel),
                ?dienstBand(context, s, this, _panel),
                ?windAnzeige(s, this, deg2rad(_rot)),
                ?sosBar(context, s, this),
                ?dmBar(context, s, this), // Totmann (Issue #242)
                ?(fueBanner(s, this, _panel) ?? ccBanner(context, s, this, _panel)), // Führung (SWRescue/SwiftwaterRescue#217) vor Einsatzkonzepten (Issue #260)
                if (_follow != null || _jfollow != null || s.autoView)
                  Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: InputChip(
                          label: Text(_follow != null
                              ? 'Folgen: ${js(s.participants.where((p) => ji(p['user_id']) == _follow).firstOrNull?['name'])}'
                              : _jfollow != null
                                  ? 'Folgen: ${_jName(_jfollow!)}'
                                  : 'Auto-Übersicht'),
                          onDeleted: _stopFollow)),
                ?wtSelfChip(s), // eigene Wasserzeit (Issue #241)
              ])),
              // Platz für weitere Spalten der Kartenknöpfe
              SizedBox(width: 8 + math.max(0, _knopfBreite - _fabH - 6)),
              _fabOf(heroTag: 'view', tooltip: trn('Ansicht'), backgroundColor: appBlue, onPressed: _viewBox, child: const Icon(Icons.layers)),
            ])));
  }

  /// Hinweis, solange ein Einsatz läuft, den man sehen darf, aber nicht angenommen hat (Issue #155, joinBan in index.html;
  /// nicht für die Übungsleitung, sie wird nicht alarmiert). Antippen öffnet das Menü mit der Auswahl der Einrückoption.
  Widget? _joinBan() {
    final st = s.st, m = s.myPart;
    if (s.inc == null || st == null || jb(st['blocked']) || s.exLead || s.joined || !s.iModes.any((x) => jb(x['active']))) return null;
    // nach einer Rückmeldung auf das Aufgebot (Issue #180) steht sie im Band; Antippen bietet «Doch kommen» an
    final t = switch (s.replyKind) {
      'no' => 'Du hast abgesagt (${fmtHM(jn(s.reply['at']))}).',
      'later' => 'Du kommst später (ca. ${fmtHM(jn(s.reply['comes_at']))}).',
      _ => m != null && m['left_at'] != null ? 'Du nimmst nicht mehr an diesem Einsatz teil.' : 'Einsatz noch nicht angenommen.',
    };
    return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Material(
            color: const Color(0xFFFFD23F),
            elevation: 3,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () {
                  if (_panel != null) openPanel(null);
                  _sk.currentState?.openDrawer();
                },
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Row(children: [
                      const Icon(Icons.warning_amber_rounded, color: Color(0xFF231400), size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(t, style: const TextStyle(color: Color(0xFF231400), fontWeight: FontWeight.w600)),
                        const Text('Antippen, um die Einrückoption zu wählen.', style: TextStyle(color: Color(0xFF231400), fontSize: 12)),
                      ])),
                    ])))));
  }

  /// Legende der Suchqualität, solange die Karte nach Stufen färbt (SWRescue/SwiftwaterRescue#215)
  Widget? _stufenLegende() {
    final b = s.swBewertung;
    return b == null || s.area == null || !s.swOn || !s.vis('sw') || (s.swSegs.isEmpty && !s.seeFelder.any((f) => f.stufe != null)) ? null : StufenLegende(b: b);
  }

  Widget? _note() {
    if (_pickHint != null) {
      return Material(
          color: const Color(0xFF1D7FD1),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              child: Row(children: [
                Expanded(child: Text(_draw != null ? '$_pickHint (${_drawPts.length} ${_drawLine ? 'Punkte' : 'Eckpunkte'})' : _pickHint!, style: const TextStyle(color: Colors.white))),
                if (_draw != null) ...[
                  IconButton(tooltip: trn('Rückgängig'), color: Colors.white, onPressed: _drawPts.isEmpty ? null : () => _upd(() => _drawPts.removeLast()), icon: const Icon(Icons.undo)),
                  IconButton(tooltip: trn('Fertig'), color: Colors.white, onPressed: _finishDraw, icon: const Icon(Icons.check)),
                ],
                IconButton(tooltip: trn('Abbrechen'), color: Colors.white, onPressed: _cancelPick, icon: const Icon(Icons.close)),
              ])));
    }
    final a = s.area;
    if (s.inc == null || a == null || a.info.isEmpty || !s.vis('area')) return null;
    final more = (a.short ?? '').isNotEmpty;
    return GestureDetector(
        onTap: more ? () => _upd(() => _noteOpen = !_noteOpen) : null,
        child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(10)),
            child: Text(
                !more ? a.info.join(' ') : (_noteOpen ? '${a.info.join('\n')}\n▴ weniger' : '${a.short} ▸ Details'),
                style: const TextStyle(color: Colors.white, fontSize: 12))));
  }

  Widget? _panelWidget() => switch (_panel) {
        'people' => PeoplePanel(s: s, map: this),
        'msgs' => MsgsPanel(s: s, map: this),
        'res' => ResPanel(s: s, map: this),
        'task' => s.taskOn ? TaskPanel(s: s, map: this) : null,
        'stellen' => s.stellenOn ? StellenPanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#248
        'hw' => s.hwOn ? HochwasserPanel(s: s, map: this) : null,
        'cmd' => fuhrVon(s) != null ? FuehrungPanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#213
        'abf' => s.abf != null ? AbfangPanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#212
        'fue' => fueFenster(s) ? FuePanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#217
        'dienst' => s.dienst != null ? DienstPanel(s: s, map: this) : null,
        'see' => s.seeAn ? SeePanel(s: s, map: this) : null,
        'rz' => s.rzLeitung ? RueckzugPanel(s: s, map: this) : null,
        'abl' => ablLeitung(s) ? AblPanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#216
        'mat' => matOn(s) ? MatPanel(s: s, map: this) : null, // SWRescue/SwiftwaterRescue#200
        'pois' => PoisPanel(s: s, map: this),
        'rd' => RdPanel(s: s, map: this, rd: rd),
        'docs' => docBtn(s) ? DocsPanel(s: s, map: this) : null,
        'photos' => s.phOn ? PhotosPanel(s: s, map: this) : null, // Fotos (Issue #305)
        'hyd' => s.hyBtn ? HydPanel(s: s, map: this, openPrefs: _openPrefs) : null,
        'vx' => s.vx.on ? VoicePanel(s: s, map: this) : null,
        'cc' => ccLead(s) ? CcPanel(s: s, map: this) : null, // Einsatzkonzepte (Issue #260)
        _ => null,
      };
}
