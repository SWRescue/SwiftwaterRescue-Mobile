// Seitenmenü (☰) der nativen Einsatz-App (Gegenstück zu draw() in web/index.html, Issue #129): Kopfzeile mit Profil, Meine Einsätze und
// Verwaltung; im Einsatz Kopf mit den wichtigsten Angaben und Reiter Ich/Lage/Werkzeuge/Leitung/Übung (SWRescue/SwiftwaterRescue#352); ohne Einsatz «… starten» je
// Einsatztyp (Startformular mit Aufgebot), vorbereitete Übungen und Werkzeuge. «Mein Standort» in LV95 und WGS84 Grad/Min/Sek steht im Einsatz unter «Ich», sonst unten.
// Parallele Einsätze (Issue #167): «Laufende Einsätze» (incSwitch) und «Weiteren Einsatz starten» (startMore) unter «Details» des Kopfs.
// MCard (ctx.dart) zeigt «buttons» unter «children»; die Reihenfolge der Argumente folgt der Anzeige.
// ignore_for_file: sort_child_properties_last
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../org.dart';
import '../ungelesen.dart';
import '../version.dart';
import 'abloesung.dart';
import 'cc.dart';
import 'checks.dart';
import 'ctx.dart';
import 'spaeter.dart';
import 'docs.dart';
import 'einsatzmenue.dart';
import 'kartenknoepfe.dart' show knoepfeAnpassen;
import 'einsatzort.dart';
import 'einsatzort_regeln.dart';
import 'flow.dart';
import 'fuehrungsuhr.dart';
import 'fuehrungsuhr_regeln.dart';
import 'gefahrenkataster.dart';
import 'hydro.dart';
import 'meteo.dart';
import 'pois.dart';
import 'skills.dart';
import 'fahrten.dart';
import 'mein_material.dart';
import 'massnahmen.dart';
import 'terminumfragen.dart';
import 'benachrichtigungen.dart';
import 'mitteilungen.dart';
import 'nachsorge.dart';
import 'rundgang.dart';
import 'notfallkontakte.dart';
import 'raenge.dart';
import 'reservationen.dart';
import 'schichten.dart';
import 'sicherheitsmeldung.dart';
import 'store.dart';
import 'tasks.dart';
import 'uebergabe.dart';
import 'util.dart';
import 'voice.dart';
import 'status.dart';
import 'wtime.dart';
import '../i18n.dart';
import '../disp.dart';

/// Rechte mit einem Bereich in der Verwaltung (ADMIN_PERMS in common.js)
const _adminPerms = ['users', 'uroles', 'groups', 'avail', 'cfg_inc', 'ex_plan', 'cfg_func', 'cfg_ai', 'cfg_map', 'stats', 'cfg_my', 'aar', 'aar_rel', 'aar_cfg', 'aar_arch', 'archive', 'legal', 'dsar', 'dsar_org', 'anon', 'cfg_conn', 'applog', 'versions', 'docs', 'concepts', 'checks', 'reach', 'masterdata'];

/// Arten der Übungselemente (EXK)
const _exk = {'pls': '{LS} des Einsatzes', 'res': 'Neuer Rettling', 'seen': 'Rettling gesichtet', 'ext': 'Neue externe Einsatzkraft', 'extdel': 'Externe Einsatzkraft entfernen'};

List<int> _ints(dynamic v) => v is List ? v.map(ji).whereType<int>().toList() : <int>[];

/// Zuletzt gewählter Reiter je Einsatz; das Menü baut sich bei jedem Öffnen neu auf
final _reiter = Expando<Map<int, String>>();

/// Zeile, die das Menü beim nächsten Öffnen zeigt und aufklappt (Kartenknopf einer Funktion ohne eigenes Fenster)
final _sprung = Expando<String>();
void menueSprung(IncStore s, String reiter, String zeile) {
  if (ji(s.inc?['id']) case final int id) (_reiter[s] ??= {})[id] = reiter;
  _sprung[s] = zeile;
}

bool _details = false; // Kopf aufgeklappt, für alle Einsätze gleich

class IncMenu extends StatefulWidget {
  const IncMenu({super.key, required this.s, required this.map, required this.openPrefs, required this.plsPick});
  final IncStore s;
  final MapCtl map;
  final VoidCallback openPrefs; // Profil öffnen
  final Future<void> Function(BuildContext c, {J? res}) plsPick; // PLS des Einsatzes setzen (aus res.dart, wird von der Karte übergeben)
  @override
  State<IncMenu> createState() => _IncMenuState();
}

class _IncMenuState extends State<IncMenu> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  final _offen = <String>{}; // aufgeklappte Zeilen
  final _fl = TextEditingController();
  final _flFocus = FocusNode();
  String? _flSrv;
  final _busy = <String>{};
  bool _beendenFragt = false; // Rückfrage zum Beenden offen oder in Vorbereitung
  final _jm = TextEditingController(); // gemeinsamer Kanal (Issue #60)
  bool _updLater = true; // Hinweis «Bitte App aktualisieren» bis zur Prüfung von «Später» ausgeblendet (Issue #175)

  @override
  void initState() {
    super.initState();
    if (_sprung[s] case final z?) {
      _sprung[s] = null;
      _ziel = z;
      _offen.add(z);
      _hinrollen();
    }
    if (!s.demo && s.inc == null) unawaited(ungelesenLaden(ohne: s.acc.id, abstand: const Duration(seconds: 10)));
    updateLater().then((v) {
      if (mounted) setState(() => _updLater = v);
    });
  }

  @override
  void dispose() {
    _rolle.dispose();
    _fl.dispose();
    _jm.dispose();
    _flFocus.dispose();
    super.dispose();
  }

  String? _ziel;
  final _zielKey = GlobalKey(), _rolle = ScrollController();

  /// Zur Zeile des Kartenknopfs rollen; weiter unten entstehen die Zeilen erst beim Rollen
  void _hinrollen([int versuch = 0]) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_zielKey.currentContext case final c?) {
          Scrollable.ensureVisible(c, alignment: .2);
        } else if (_rolle.hasClients && versuch < 12) {
          final p = _rolle.position;
          p.jumpTo(math.min(p.pixels + p.viewportDimension * .8, p.maxScrollExtent));
          setState(() {});
          _hinrollen(versuch + 1);
        }
      });

  /// Aktion mit gesperrtem Knopf (b.disabled während der Anfrage)
  Future<J?> _run(String key, String route, [J? body, String? ok]) async {
    if (_busy.contains(key)) return null;
    setState(() => _busy.add(key));
    final r = await s.act(route, body, ok);
    if (mounted) setState(() => _busy.remove(key));
    return r;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: s, builder: (c, _) => _build(c));

  Widget _build(BuildContext c) {
    final st = s.st, i = s.inc;
    final List<Widget> top = [];
    if (s.offline) top.add(_offline(c));
    final abs = st?['my_abs'] is Map ? jm(st!['my_abs']) : null;
    if (abs != null) top.add(_absNote(c, abs));
    final sk = s.demo || i != null ? '' : skSumText(s.me?['skills']); // Ausbildung (Issue #117), nur ohne Einsatz
    if (sk.isNotEmpty) {
      top.add(MCard(children: [
        Row(children: [
          Expanded(child: Text('Ausbildung: $sk', style: const TextStyle(fontWeight: FontWeight.w600))),
          smallBtn('Ansehen', () {
            map.closeMenu();
            widget.openPrefs();
          }),
        ]),
      ]));
    }
    if (i == null && !s.demo) top.add(MitteilungenHinweis(s: s));
    // offene Feedback-Anfragen zum After Action Review (Issue #103), nur ohne Einsatz; Antwort in «Meine Einsätze» (WebView)
    final fbo = i == null && !s.demo ? (ji(st?['fb_open']) ?? 0) : 0;
    if (fbo > 0) top.add(_fbNote(c, fbo));
    final cko = i == null && !s.demo ? (ji(st?['chk_open']) ?? 0) : 0; // offene Checklisten (Issue #248)
    if (cko > 0) top.add(_chkNote(c, cko));
    if (i == null && !s.demo) top.add(NotfallHinweis(s: s));
    final un = _updLater ? null : updateNote(s.me?['version'] is Map ? jm(s.me!['version']) : null, js(s.me?['app_min']));
    if (un != null) top.add(_updNote(un));
    Widget body;
    if (st != null && jb(st['blocked'])) {
      body = ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        ...top,
        const MCard(title: 'Einsatz läuft', children: [
          Mut('Es läuft ein Einsatz, für den du nicht aufgeboten bist. Die Einsatzleitung kann allen den Beitritt erlauben oder dich nachbieten, wenn du einer dafür zugelassenen Einsatzgruppe angehörst.')
        ]),
        ?_tools(),
        _foot(c),
      ]);
    } else if (i == null) {
      body = ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [...top, ..._noInc(c), _foot(c)]);
    } else {
      body = _incView(c, i, top);
    }
    return Material(
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_titleBar(c), Expanded(child: body)]),
      ),
    );
  }

  // ---------- Kopfzeile ----------
  Widget _titleBar(BuildContext c) {
    final me = s.me;
    final adm = me != null && (_adminPerms.any(s.can) || [1, true].contains((me['docs'] as Map?)?['edit']));
    final my = me != null && js(me['my_runs']).isNotEmpty && me['my_runs'] != 'off';
    // Mit der Glocke stehen bis zu fünf Knöpfe neben dem Namen: auf schmalen Handys enger
    final eng = MediaQuery.sizeOf(c).width < 400;
    return IconButtonTheme(
      data: IconButtonThemeData(style: eng ? IconButton.styleFrom(visualDensity: VisualDensity.compact) : null),
      child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 4),
      child: Row(children: [
        // Servername antippen = zur Kontenliste (Auswahl der Backends); am iPhone gibt es keine Zurück-Taste
        // Ein Punkt sagt ohne Einsatz, dass in einer anderen Organisation etwas ungelesen ist
        Expanded(
            child: ValueListenableBuilder(valueListenable: ungelesenJeKonto, builder: (_, _, _) {
            final wartet = s.inc == null && !s.demo && ungelesenAnderswo(s.acc.id);
            return Tooltip(
                message: trn(wartet ? 'Konten / Server wechseln: Ungelesenes in einer anderen Organisation' : 'Konten / Server wechseln'),
                child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(c, rootNavigator: true).popUntil((r) => r.isFirst),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(children: [
                          if (!s.demo) Padding(padding: const EdgeInsets.only(right: 8), child: OrgLogo(s.acc.base, me?['org_info'])), // Issue #123
                          Flexible(
                              child: Text(s.acc.label.isEmpty ? 'Swiftwater Rescue' : s.acc.label,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(c).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                          const SizedBox(width: 4),
                          Badge(key: const Key('wechsel-punkt'), isLabelVisible: wartet, smallSize: 9, backgroundColor: glockenBlau, child: const Icon(Icons.swap_horiz, size: 18)),
                        ]))));
            })),
        if (s.inc != null && !jb(s.st?['blocked']))
          PopupMenuButton<VoidCallback>(
              key: const Key('menue-mehr'),
              tooltip: trn('Weitere Seiten'),
              icon: const Icon(Icons.more_horiz),
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                    if (Glocke.von(s).ungelesen case final n?)
                      PopupMenuItem(value: () => benachrichtigungenOeffnen(context, s), child: Text(n > 0 ? 'Benachrichtigungen ($n)' : 'Benachrichtigungen')),
                    PopupMenuItem(
                        value: () {
                          map.closeMenu();
                          widget.openPrefs();
                        },
                        child: const Text('Profil')),
                    if (my) PopupMenuItem(value: () => openWeb(context, s, 'admin.html#meine'), child: const Text('Meine Einsätze')),
                    // Im Einsatz nur hier: Dort zählen Notruf und Rückzug
                    if (meldungMoeglich(s)) PopupMenuItem(value: () => meldungOeffnen(context, s), child: const Text(meldungTitel)),
                    if (adm) PopupMenuItem(value: () => openWeb(context, s, 'admin.html'), child: const Text('Verwaltung')),
                    PopupMenuItem(value: () => openWeb(context, s, 'legal.html#impressum'), child: const Text('Impressum')),
                    PopupMenuItem(value: () => openWeb(context, s, 'legal.html#lizenzen'), child: const Text('Lizenzen')),
                    PopupMenuItem(value: () => openWeb(context, s, 'legal.html#datenschutz'), child: const Text('Datenschutz')),
                  ])
        else ...[
        GlockenKnopf(s: s, tippen: () => benachrichtigungenOeffnen(context, s)),
        IconButton(
            tooltip: trn('Profil${me != null ? ' (${js(me['name'])})' : ''}'),
            icon: const Icon(Icons.person),
            onPressed: () {
              map.closeMenu();
              widget.openPrefs();
            }),
        if (my) IconButton(tooltip: trn('Meine Einsätze'), icon: const Icon(Icons.assignment), onPressed: () => openWeb(context, s, 'admin.html#meine')),
        if (adm) IconButton(tooltip: trn('Verwaltung'), icon: const Icon(Icons.settings), onPressed: () => openWeb(context, s, 'admin.html')),
        ],
        IconButton(tooltip: trn('Menü schliessen'), icon: const Icon(Icons.close), onPressed: map.closeMenu),
      ]),
      ),
    );
  }

  Widget _offline(BuildContext c) {
    final at = s.offAt;
    return MCard(color: accOrange.withValues(alpha: .25), children: [
      Text('Keine Verbindung zum Server${at != null ? ' · letzte Verbindung ${fmtT(at / 1000)}' : ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
      const Mut('Angezeigt wird der zuletzt geladene Stand. Aktionen schlagen fehl, bis die Verbindung zurück ist.'),
    ]);
  }

  String _absTxt(J a) {
    final u = jn(a['until_at']) ?? jn(a['until']);
    return '${absWord(a)}${u == null ? (a['kind'] == 'rule' ? '' : ' bis auf Weiteres') : ' bis ${fmtDT(u)}'}';
  }

  // Hinweis für ältere Apps (Issue #175): Mindestversion des Servers bzw. höhere API-Stufe; «Später» blendet ihn 7 Tage aus
  Widget _updNote(String t) => MCard(color: accOrange.withValues(alpha: .25), children: [
        Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
      ], buttons: [
        smallBtn('Aktualisieren', openStore, primary: true),
        smallBtn('Später', () async {
          await setUpdateLater();
          if (mounted) setState(() => _updLater = true);
        }),
      ]);

  Widget _absNote(BuildContext c, J a) => MCard(children: [
        Row(children: [
          Expanded(child: Text('⏸ ${_absTxt(a)}${js(a['note']).isNotEmpty ? ' – ${js(a['note'])}' : ''}', style: const TextStyle(fontWeight: FontWeight.w600))),
          smallBtn('Ändern', () {
            map.closeMenu();
            widget.openPrefs();
          }),
        ]),
        const Mut('Du erhältst keine Aufgebote und keine Alarme.'),
      ]);

  Widget _chkNote(BuildContext c, int n) => MCard(children: [
        Row(children: [
          Expanded(child: Text('✅ Checklisten offen: ${n == 1 ? 'eine Checkliste' : '$n Checklisten'} nach Einsätzen oder zur Kontrolle fällig', style: const TextStyle(fontWeight: FontWeight.w600))),
          smallBtn('Ausfüllen', () => openWeb(context, s, 'admin.html#meine')),
        ]),
      ]);

  Widget _fbNote(BuildContext c, int n) => MCard(children: [
        Row(children: [
          Expanded(child: Text('📝 Feedback erbeten zu ${n == 1 ? 'einem beendeten Einsatz' : '$n beendeten Einsätzen'}', style: const TextStyle(fontWeight: FontWeight.w600))),
          smallBtn('Antworten', () => openWeb(context, s, 'admin.html#meine')),
        ]),
      ]);

  // Kalender (Issue #181): ohne Einsatz über dem Übungsplan, öffnet admin.html#kalender; nicht im Demo
  Widget? _calCard(BuildContext c) => s.demo
      ? null
      : MCard(title: 'Kalender', children: [
          const Mut('Abwesenheiten, regelmässige Einsatzzeiten, Einsätze, geplante Übungen und ablaufende Ausbildungen auf einen Blick.'),
        ], buttons: [
          OutlinedButton(onPressed: () => openWeb(c, s, 'admin.html#kalender'), child: const Text('📅 Kalender öffnen')),
        ]);

  // ---------- Werkzeuge und Fusszeile ----------
  Widget? _tools() {
    final rd = s.feat('rd');
    if (!rd && !s.ortOn) return null;
    final sp = (s.me?['rd_speeds'] is List ? s.me!['rd_speeds'] as List : const [10, 20, 30]).map(s.kmh).join(', ');
    return MCard(title: 'Werkzeuge', children: [
      if (rd) Mut('Distanz zwischen zwei Punkten entlang des Gewässers mit Treibzeit (Fliessgeschwindigkeit) und Fahrzeiten bei $sp.')
    ], buttons: [
      if (s.ortOn) OutlinedButton(onPressed: () => adresseSuchen(context, s, map), child: const Text('Adresse suchen')),
      if (rd) OutlinedButton(
          onPressed: () {
            map.closeMenu();
            map.openRd();
          },
          child: const Text('Flussdistanz messen')),
    ]);
  }

  String _roleNames() {
    final l = jl(s.me?['uroles']).map((r) => js(r['name'])).where((n) => n.isNotEmpty).join(', ');
    return l.isEmpty ? 'keine Benutzerrolle' : l;
  }

  List<(String, String)> _infoRows() {
    final me = s.me ?? {};
    final org = s.demo ? '' : js(jm(me['org_info'])['name']);
    return [
      if (org.isNotEmpty) ('Organisation', org), // Issue #123
      ('Angemeldet', '${js(me['name'])} (${js(me['username'])}) · ${_roleNames()}${jb(me['exercise_mode']) ? ' · Übungsmodus an' : ''}'),
      ('Server', s.acc.base.replaceFirst(RegExp(r'^https?://'), '')),
    ];
  }

  String _standort() {
    final p = s.selfAt;
    return p != null
        ? 'LV95 ${fmtC(p.latitude, p.longitude, 'lv95')} · WGS84 ${fmtC(p.latitude, p.longitude, 'wgs84dms')}${s.manualPos != null ? ' (manuell gesetzt)' : ''}'
        : (s.selfHidden ? 'wird bei dieser Einrückoption nicht ermittelt' : (s.locErr.isNotEmpty ? s.locErr : 'wird ermittelt …'));
  }

  Widget _foot(BuildContext c) {
    final rows = <(String, String)>[if (s.csys != 'none') ('Mein Standort', _standort())];
    if (s.inc == null) rows.addAll(_infoRows());
    final t = Theme.of(c);
    // Impressum, Lizenzen, Datenschutz wie in der Fusszeile der Verwaltung (Issue #123)
    Widget lk(String h, String l) => InkWell(onTap: () => openWeb(c, s, 'legal.html#$h'), child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(l, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary))));
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: rows
              .map<Widget>((r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1.5),
                  child: Text.rich(TextSpan(children: [TextSpan(text: '${r.$1}: ', style: const TextStyle(fontWeight: FontWeight.bold)), TextSpan(text: r.$2)]),
                      style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant))))
              .followedBy([
            Wrap(spacing: 14, children: [lk('impressum', 'Impressum'), lk('lizenzen', 'Lizenzen'), lk('datenschutz', 'Datenschutz')]),
          ]).toList()),
    );
  }

  // ---------- ohne Einsatz ----------
  List<J> _kindsNow() {
    final st = s.st;
    if (st != null && st['kinds'] is List) return jl(st['kinds']); // seit Issue #167 auch im Einsatz (weiteren starten)
    return jl(s.me?['kinds']);
  }

  List<Widget> _noInc(BuildContext c) {
    final ks = _kindsNow(), ka = ks.where((k) => jb(k['can'])).toList(), ng = ks.where((k) => jb(k['no_grp'])).toList();
    // Sekundäreinsätze (Issue #164): eigene Karte, starten ohne Alarm
    // Kategorie: 0 Primäreinsatz, 1 Sekundäreinsatz (ohne Alarm), 2 Freies Ereignis (Alarmstufe je Typ)
    int cat(J k) => ji(k['sec']) ?? 0;
    final nk = ka.where((k) => cat(k) == 0).toList(), sk = ka.where((k) => cat(k) == 1).toList(), fk = ka.where((k) => cat(k) == 2).toList();
    final planen = s.modul('planungen'), xps = planen ? jl(s.st?['ex_plans']) : const <J>[], led = planen ? jl(s.st?['ex_led']) : const <J>[];
    const xpk = ['Übung', 'Sekundäreinsatz, ohne Alarm', 'Freies Ereignis'];
    return [
      MCard(title: 'Kein aktiver Einsatz', children: [
        if (nk.isEmpty)
          Mut('Du darfst ${sk.isNotEmpty || fk.isNotEmpty ? 'keine Primäreinsätze' : 'keine Einsätze'} starten${ng.isNotEmpty || sk.isNotEmpty || fk.isNotEmpty ? '' : ' (Benutzerrolle)'}. Bei einem Alarm erscheint er hier.'),
        if (ng.isNotEmpty)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Mut('${ng.map((k) => '«${js(k['name'])}»').join(', ')}: Du bist in keiner Einsatzgruppe, die dafür aufbietbar ist.')),
      ], buttons: [
        for (var n = 0; n < nk.length; n++)
          n == 0
              ? FilledButton(onPressed: () => _startKind(c, nk[n]), child: Text('${js(nk[n]['name'])} starten'))
              : OutlinedButton(onPressed: () => _startKind(c, nk[n]), child: Text('${js(nk[n]['name'])} starten')),
      ]),
      if (sk.isNotEmpty)
        MCard(title: 'Sekundäreinsätze', children: [
          const Mut('Starten ohne Alarm: Die Aufgebotenen sehen den Einsatz in der App und treten selbst bei. Alle Funktionen stehen zur Verfügung.'),
        ], buttons: [
          for (final k in sk) OutlinedButton(onPressed: () => _startKind(c, k), child: Text('${js(k['name'])} starten')),
        ]),
      if (fk.isNotEmpty)
        MCard(title: 'Freie Ereignisse', children: const [], buttons: [
          for (final k in fk) OutlinedButton(onPressed: () => _startKind(c, k), child: Text('${js(k['name'])} starten')),
        ]),
      // Planungen (Issue #29, #164): vorbereitete Übungen, geplante Sekundäreinsätze und freie Ereignisse
      if (xps.isNotEmpty)
        MCard(title: 'Planungen (${xps.length})', children: [
          for (final p in xps)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${js(p['title'])} · ${xpk[(ji(p['sec']) ?? 0).clamp(0, 2)]}${p['at'] != null ? ' · ${fmtDT(jn(p['at']))}' : ''}')),
                  smallBtn('Starten', _busy.contains('xs${p['id']}') ? null : () => _exStart(c, p), primary: true),
                ])),
          const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Mut('Startet mit der vorbereiteten Meldung (Sekundäreinsätze ohne Alarm). Du leitest: du wirst nicht alarmiert und gibst die vorbereiteten Elemente frei. Teilnehmen kannst du zusätzlich.')),
        ]),
      // Selbst geleitete Planungen, die noch nicht fällig sind: ohne Startknopf
      if (led.isNotEmpty)
        MCard(title: 'Geplant, von dir geleitet (${led.length})', children: [
          for (final p in led)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${js(p['title'])} · ${tr(xpk[(ji(p['sec']) ?? 0).clamp(0, 2)])} · ${p['at'] != null ? fmtDT(jn(p['at'])) : tr('Datum noch offen')}')),
          const Mut('Starten kannst du sie hier kurz vor dem Beginn, in der Web-App jederzeit auf der Seite der Planung.'),
        ]),
      ?docCard(c, s, map), // Dokumente (Issue #229)
      ?katasterKarte(s, map), // SWRescue/SwiftwaterRescue#402
      ?_calCard(c),
      TerminumfragenKarte(s: s), // SWRescue/SwiftwaterRescue#411
      ?mitteilungenKarte(c, s),
      ?matCard(c, s), // Mein Material (SWRescue/SwiftwaterRescue#200)
      ?fahrtenKarte(c, s),
      ?reservationenKarte(c, s),
      ?schichtenKarte(c, s),
      MassnahmenKarte(s: s),
      RundgaengeKarte(s: s), // SWRescue/SwiftwaterRescue#403
      ?meldungKarte(c, s),
      UnterstuetzungKarte(s: s, openPrefs: widget.openPrefs),
      ?_sched(c),
      ?hydroCard(c, s, map, widget.openPrefs),
      ?_tools(),
    ];
  }

  /// Einsatzplan eines geplanten Sekundäreinsatzes (Feedback zu #164), für alle Teilnehmenden
  Widget _planCard(J p) {
    final d = p['doc'] is Map ? jm(p['doc']) : <String, dynamic>{}, ts = jl(d['tasks']);
    Widget h(String t) => Padding(padding: const EdgeInsets.only(top: 8, bottom: 2), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));
    final kv = <(String, String)>[if (d['at'] != null) ('Geplanter Beginn', fmtDT(jn(d['at']))), if (js(d['meet']).isNotEmpty) ('Treffpunkt', js(d['meet']))];
    final empty = kv.isEmpty && js(d['goal']).isEmpty && ts.isEmpty && js(d['info']).isEmpty;
    return MCard(title: 'Einsatzplan${js(p['title']).isNotEmpty ? ' «${js(p['title'])}»' : ''}', children: [
      if (kv.isNotEmpty) Mkv(kv),
      if (js(d['goal']).isNotEmpty) ...[h('Auftrag und Ziel'), SelectableText(js(d['goal']))],
      if (ts.isNotEmpty) ...[
        h('Aufträge'),
        for (final t in ts)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text.rich(TextSpan(children: [TextSpan(text: '${js(t['who'])}: ', style: const TextStyle(fontWeight: FontWeight.bold)), TextSpan(text: js(t['task']))]))),
      ],
      if (js(d['info']).isNotEmpty) ...[h('Weitere Angaben'), SelectableText(js(d['info']))],
      if (empty) const Mut('Kein Einsatzplan erfasst.'),
    ]);
  }

  // Übungsplan (Issue #169): wie schedCard in index.html, Daten aus ex_sched (ohne Einsatz)
  final Set<int> _schedOpen = {};
  String _schedWhen(J x) {
    if (x['at'] == null) return 'Datum noch offen';
    final a = tsDate(x['at'] as num), wd = const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'][a.weekday - 1];
    String p2(int v) => v.toString().padLeft(2, '0');
    var r = '$wd., ${p2(a.day)}.${p2(a.month)}.${a.year}, ${p2(a.hour)}:${p2(a.minute)}';
    if (x['end'] != null) {
      final e = tsDate(x['end'] as num);
      r += ' bis ${e.year == a.year && e.month == a.month && e.day == a.day ? fmtHM(x['end'] as num) : fmtDT(x['end'] as num)}';
    }
    return r;
  }

  Widget? _sched(BuildContext c) {
    final xs = jl(s.st?['ex_sched']);
    if (xs.isEmpty || !s.modul('planungen')) return null;
    final ws = <Widget>[];
    for (final x in xs) {
      final id = x['id'] as int, u = x['su'] is Map ? jm(x['su']) : null, m = u?['mine'] is Map ? jm(u!['mine']) : null, k = x['kind'] is Map ? jm(x['kind']) : null;
      final schichten = ji(x['shifts']) ?? 0;
      final list = schichten == 0 && u?['list'] is List ? jl(u!['list']) : null;
      if (ws.isNotEmpty) ws.add(const Divider(height: 16));
      ws.add(Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (k != null) Chip2(js(k['name']), color: hexColor(k['color'])),
        Text(js(x['title']), style: const TextStyle(fontWeight: FontWeight.w600)),
        if (jb(x['running'])) const Chip2('läuft', color: accRed),
        if (jb(x['cancelled'])) const Chip2('Abgesagt', color: accOrange),
      ]));
      ws.add(Mkv([
        ('Wann', _schedWhen(x)),
        ('Ort', js(x['loc'])),
        ('Leitung', (x['leads'] is List ? x['leads'] as List : const []).join(', ')),
        if (schichten > 0) ('Schichten', '$schichten') else if (u != null) ('Anmeldungen', '${u['yes']} nehmen teil${(u['no'] as int? ?? 0) > 0 ? ', ${u['no']} nicht' : ''}'),
      ]));
      if (js(x['info']).isNotEmpty) ws.add(Mut(js(x['info'])));
      if (list != null) {
        ws.add(InkWell(
            onTap: () => setState(() => _schedOpen.contains(id) ? _schedOpen.remove(id) : _schedOpen.add(id)),
            child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Mut('${_schedOpen.contains(id) ? '▾' : '▸'} Wer hat geantwortet?'))));
        if (_schedOpen.contains(id)) {
          ws.add(list.isEmpty
              ? const Mut('Noch niemand')
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (final r in list) Mut('${r['status'] == 'yes' ? '✓' : '✗'} ${js(r['name'])}${js(r['note']).isNotEmpty ? ' – ${js(r['note'])}' : ''}'),
                ]));
        }
      }
      if (jb(x['cancelled'])) continue;
      if (schichten > 0) {
        // Anmeldung je Schicht: eigene Seite, die einfache Antwort lehnt der Server ab
        if (!s.funktion('planungen.schichtplan')) continue;
        ws.add(Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Align(
                alignment: Alignment.centerLeft,
                child: smallBtn('Schichten ansehen',
                    () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => SchichtenSeite(s: s, planungId: js(x['guid']), titel: js(x['title'])))),
                    primary: true))));
        continue;
      }
      if (u == null) continue;
      if (!jb(u['may'])) {
        final gs = (u['groups'] is List ? u['groups'] as List : const []).join(', ');
        ws.add(Mut('Anmelden können nur Mitglieder von ${gs.isEmpty ? 'bestimmten Einsatzgruppen' : gs}.'));
        continue;
      }
      if (m != null) ws.add(Mut('Deine Antwort: ${m['status'] == 'yes' ? 'Ich nehme teil' : 'Ich nehme nicht teil'}${js(m['note']).isNotEmpty ? ' – ${js(m['note'])}' : ''}'));
      if (!jb(u['open'])) {
        ws.add(const Mut('Die Anmeldung ist geschlossen.'));
        continue;
      }
      final busy = _busy.contains('su$id');
      ws.add(Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 8, runSpacing: 6, children: [
            smallBtn('Ich nehme teil', busy ? null : () => _signup(c, id, 'yes'), primary: m?['status'] != 'yes'),
            smallBtn('Ich nehme nicht teil', busy ? null : () => _signup(c, id, 'no')),
            if (m != null) smallBtn('Zurückziehen', busy ? null : () => _signup(c, id, '')),
          ])));
      if (u['until'] != null) ws.add(Mut('Anmeldeschluss ${fmtDT(u['until'] as num)}'));
    }
    return MCard(title: 'Übungsplan (${xs.length})', children: ws);
  }

  Future<void> _signup(BuildContext c, int id, String v) async {
    var note = '';
    if (v.isNotEmpty) {
      final n = await inputDlg(c, v == 'yes' ? 'Ich nehme teil' : 'Ich nehme nicht teil', label: 'Bemerkung (optional)', hint: 'z. B. komme etwas später', ok: 'Senden');
      if (n == null) return;
      note = n.trim();
    }
    await _run('su$id', 'ex/signup', {'id': id, 'status': v, 'note': note}, v == 'yes' ? 'Angemeldet' : v == 'no' ? 'Abgemeldet' : 'Antwort zurückgezogen');
  }

  Future<void> _exStart(BuildContext c, J p) async {
    final sec = ji(p['sec']) == 1;
    if (!await confirmDlg(c, sec ? 'Sekundäreinsatz «${js(p['title'])}» jetzt starten? Niemand wird alarmiert.' : '«${js(p['title'])}» jetzt starten? ${jb(p['invited']) ? 'Die aufgebotenen Personen werden' : 'Alle werden'} gemäss Alarmstufe alarmiert.',
        ok: 'Starten')) {
      return;
    }
    final r = await _run('xs${p['id']}', 'ex/start', {'id': p['id']});
    if (r != null && ji(r['id']) != null) await s.setSel(ji(r['id'])!); // gestartete Planung anzeigen (Issue #167)
  }

  /// Startformular als eigene Seite; für Einsatzort oder LS auf der Karte schliesst sie sich kurz und öffnet sich danach wieder
  Future<void> _startKind(BuildContext c, J k) async {
    final nav = Navigator.of(c, rootNavigator: true);
    final d = _StartDraft(k);
    map.closeMenu();
    while (true) {
      final seite = MaterialPageRoute<String>(builder: (_) => _StartPage(s: s, d: d));
      final wahl = await nav.push(seite);
      if (wahl != 'pick' && wahl != 'ort') {
        unawaited(seite.completed.whenComplete(d.dispose)); // erst nach dem Ausblenden, die Textfelder sind so lange noch da
        return;
      }
      final p = await map.pickPoint(wahl == 'ort' ? 'Tippe auf die Karte, um den Einsatzort zu setzen.' : 'Tippe auf die Karte, um die {LS} zu setzen.');
      if (p != null && wahl == 'ort') d.ort = d.ort.mitPunkt(p);
      if (p != null && wahl == 'pick') d.pls.text = '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
    }
  }

  // ---------- im Einsatz ----------
  void _waehlen(String r) {
    if (ji(s.inc?['id']) case final int id) (_reiter[s] ??= {})[id] = r;
  }

  Widget _incView(BuildContext c, J i, List<Widget> top) {
    final st = s.st!;
    final inj = jl(st['ex_injects']), xOpen = uebungOffen(s);
    final z = reiterZahlen(s);
    final tabs = <(String, String, IconData, int)>[
      ('ich', 'Ich', Icons.person, 0),
      ('lage', 'Lage', Icons.map, z.lage),
      ('werkzeuge', 'Werkzeuge', Icons.build, z.werkzeuge),
      if (s.canManage) ('leitung', 'Leitung', Icons.flag, z.leitung),
      if (s.exLead || inj.isNotEmpty) ('uebung', 'Übung', Icons.school, xOpen),
    ];
    // Zuerst «Ich», danach der zuletzt gewählte Reiter dieses Einsatzes
    var tab = _reiter[s]?[ji(i['id'])] ?? 'ich';
    if (!tabs.any((t) => t.$1 == tab)) tab = 'ich';
    final content = switch (tab) {
      'lage' => _lage(c, i),
      'werkzeuge' => _werkzeuge(c, i),
      'leitung' => _lead(c, i),
      'uebung' => _ex(c, i, inj),
      _ => _ich(c, i),
    };
    return CustomScrollView(controller: _rolle, slivers: [
      SliverPadding(padding: const EdgeInsets.symmetric(horizontal: 12), sliver: SliverList.list(children: [...top, _head(c, i)])),
      SliverPersistentHeader(pinned: true, delegate: _TabsDelegate(_tabBar(c, tabs, tab), MediaQuery.textScalerOf(c).scale(12) + 48)),
      SliverPadding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 16), sliver: SliverList.list(children: content)),
    ]);
  }

  Widget _tabBar(BuildContext c, List<(String, String, IconData, int)> tabs, String tab) {
    final t = Theme.of(c);
    return Material(
      color: t.colorScheme.surface,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final x in tabs)
          Expanded(
              child: Semantics(
                  button: true,
                  selected: tab == x.$1,
                  child: InkWell(
                      key: Key('reiter-${x.$1}'),
                      onTap: () => setState(() => _waehlen(x.$1)),
                      child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(border: Border(bottom: BorderSide(width: 3, color: tab == x.$1 ? t.colorScheme.primary : t.dividerColor))),
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Stack(clipBehavior: Clip.none, children: [
                              Icon(x.$3, size: 22, color: tab == x.$1 ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant),
                              if (x.$4 > 0) Positioned(left: 14, top: -5, child: MZahl(x.$4)),
                            ]),
                            const SizedBox(height: 2),
                            Text(x.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: tab == x.$1 ? FontWeight.bold : null, color: tab == x.$1 ? t.colorScheme.primary : t.colorScheme.onSurfaceVariant)),
                          ]))))),
      ]),
    );
  }

  /// Zeile, die ein Fenster der Karte öffnet
  Widget _fenster(Einsatzfunktion f) => MZeile(f.name, f.bild, key: Key('zeile-${f.fenster}'), zahl: f.zahl, dringend: f.dringend, tippen: () {
        map.closeMenu();
        map.openPanel(f.fenster);
      });

  List<Widget> _fensterVon(MenuePlatz p) => [for (final f in einsatzfunktionen(s)) if (f.platz == p) _fenster(f)];

  /// Bestehende Karte als aufklappbare Zeile
  Widget? _klapp(String code, IconData bild, Widget? karte, {String? name, String stand = '', int zahl = 0}) {
    if (karte is! MCard) return null;
    final offen = _offen.contains(code);
    final z = MZeile(name ?? karte.title ?? '', Icon(bild), key: Key('zeile-$code'), stand: stand, zahl: zahl, offen: offen, tippen: () => setState(() => offen ? _offen.remove(code) : _offen.add(code)), inhalt: [
      ...karte.children,
      if (karte.buttons.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Wrap(spacing: 8, runSpacing: 6, children: karte.buttons)),
    ]);
    return code == _ziel ? KeyedSubtree(key: _zielKey, child: z) : z;
  }

  /// Kartenknöpfe auswählen und sortieren; braucht Netz und einen Server, der sie kennt
  Widget? _anpassen(BuildContext c) => !s.knoepfeDa
      ? null
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              child: MZeile('Kartenknöpfe anpassen', const Icon(Icons.edit), key: const Key('zeile-knoepfe'), stand: s.offline ? 'braucht Netz' : '', tippen: s.offline ? null : () => knoepfeAnpassen(c, s))));

  Widget _head(BuildContext c, J i) {
    final st = s.st!, k = s.kindOf(i), kind = jm(i['kind']);
    final secs = s.now - (jn(i['alarm_at']) ?? s.now), rec = ji(i['record']) ?? 0;
    final lvl = st['level'] == 'crit' && kind['alarm'] != 'crit' ? 'Kritisch (Übungsmodus)' : js(kind['alarm_name']);
    final pause = pauseText(i), ort = s.ort;
    final sec = ji(kind['sec']) == 1, free = ji(kind['sec']) == 2, par = i['parent'] is Map ? jm(i['parent']) : null; // Sekundäreinsatz, freies Ereignis, Folgeeinsatz (Issue #164)
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 2, children: [
          Chip2(k.name, color: hexColor(k.color)),
          Mut('${tr(sec ? 'Beginn' : 'Alarm')} ${fmtHM(jn(i['alarm_at']))} · ${tr('vor ${(secs / 60).round()} min')}${sec || lvl.isEmpty ? '' : ' · ${tr(lvl)}'}', size: 12),
        ])),
        TextButton.icon(
            key: const Key('kopf-details'),
            onPressed: () => setState(() => _details = !_details),
            iconAlignment: IconAlignment.end,
            icon: Icon(_details ? Icons.expand_less : Icons.expand_more, size: 18),
            label: const Text('Details')),
      ]),
      if (js(i['message']).isNotEmpty) Text(js(i['message']), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      if (ort != null)
        InkWell(
            key: const Key('kopf-ort'),
            onTap: () => setState(() => _offen.contains('ort') ? _offen.remove('ort') : _offen.add('ort')),
            child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(children: [
                  const Icon(Icons.home, size: 20, color: ortFarbe),
                  const SizedBox(width: 8),
                  Expanded(child: Text('${ortText(ort, s.csys)}${llOf(ort) == null ? ' · ⚠ ${tr('ohne Standort')}' : ''}')),
                  Icon(_offen.contains('ort') ? Icons.expand_less : Icons.expand_more, size: 20),
                ])))
      else if (s.ortOn && s.canManage)
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => ortAendern(c, s, map), icon: const Icon(Icons.add_home, size: 20), label: const Text('Einsatzort setzen'))),
      if (_offen.contains('ort')) ?ortKarte(c, s, map),
      if (pause != null) Padding(padding: const EdgeInsets.only(top: 6), child: Align(alignment: Alignment.centerLeft, child: Chip2(pause, color: accOrange))),
      if (rec != 0 || jb(i['public']) || meteoChip(s) != null || hydroChip(s) != null)
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(spacing: 6, runSpacing: 4, children: [
              ?hydroChip(s), // steigender Pegel oder Abfluss (Issue #246)
              ?meteoChip(s), // Unwetterwarnungen (Issue #247)
              if (rec == 1) const Chip2('● wird aufgezeichnet', color: accRed),
              if (rec == 2) const Chip2('❚❚ Aufzeichnung pausiert'),
              if (jb(i['public'])) Chip2('🌐 öffentlich sichtbar (${jb(i['public_anon']) ? 'ohne Namen' : 'mit Namen'})', color: const Color(0xFF1D7FD1)),
            ])),
      if (_details) ...[
        const SizedBox(height: 6),
        Mkv([
          (sec ? 'Beginn' : 'Alarm', fmtDT(jn(i['alarm_at']))),
          ('Art', free ? 'Freies Ereignis' : ''),
          sec ? ('Art', 'Sekundäreinsatz (ohne Alarm)') : ('Alarmstufe', lvl),
          ('Folgeeinsatz zu', par == null ? '' : '${js(par['kind_name'])} vom ${fmtDT(jn(par['alarm_at']))}${js(par['message']).isNotEmpty ? ': ${js(par['message'])}' : ''}'),
          ('{LS}', i['lat'] != null ? s.fc(i['lat'], i['lon']) : ''),
          ('Fliessgeschw.', s.spd(i['flow_ms'])),
        ]),
        if (!s.canManage) ?fueKarte(s, map), // wer führt (SWRescue/SwiftwaterRescue#217); die Leitung hat es im Reiter «Leitung»
        ?_incSwitch(c),
        ?_startMore(c),
      ],
    ]);
  }

  // ---------- Reiter «Ich» ----------
  List<Widget> _ich(BuildContext c, J i) {
    final st = s.st!, m = s.myPart, joined = s.joined;
    final out = <Widget>[];
    final act = s.iModes.where((x) => jb(x['active'])).toList();
    String mLabel(J x) => '${js(x['name'])}${jb(x['share_location']) ? '' : ' (ohne Standort)'}';
    // Nötiger Rang und nötige Ausbildung unter dem Namen; reicht es bei mir nicht, ist die Wahl gesperrt
    bool zu(J x) => s.wahlGesperrt('einrueckoption', x);
    String rang(J x) => switch (s.voraussetzung('einrueckoption', x)) { '' => '', final v => '\n${zu(x) ? '🔒 ' : ''}$v' };
    if (s.exLead) {
      final ks = (ji(jm(i['kind'])['sec']) ?? 0).clamp(0, 2);
      out.add(MCard(title: ks > 0 ? 'Leitung' : 'Übungsleitung', children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: 'Du leitest ${const ['diese Übung', 'diesen geplanten Sekundäreinsatz', 'dieses geplante freie Ereignis'][ks]}${js(st['ex_title']).isNotEmpty ? ' «${js(st['ex_title'])}»' : ''}. ', style: const TextStyle(fontWeight: FontWeight.bold)),
          TextSpan(
              text:
                  'Rechte der Einsatzleitung, du wirst nicht alarmiert. Die Elemente gibst du im Reiter «Übung» frei.${joined ? ' Du nimmst zusätzlich als Einsatzkraft teil.' : ' Du kannst zusätzlich als Einsatzkraft teilnehmen:'}'),
        ]), style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.onSurfaceVariant)),
      ], buttons: [
        if (!joined) for (final x in act) OutlinedButton(onPressed: _busy.contains('join') || zu(x) ? null : () => _join(x), child: Text('${tr('Zusätzlich teilnehmen\n${mLabel(x)}')}${rang(x)}', textAlign: TextAlign.center)),
      ]));
    } else if (!joined) {
      final abs = st['my_abs'] is Map ? jm(st['my_abs']) : null;
      out.add(MCard(title: 'Teilnahme', children: [
        if (jb(st['absent']))
          Mut('${abs != null ? '⏸ ${_absTxt(abs)}. ' : ''}Du bist abwesend gemeldet und wurdest nicht alarmiert, kannst aber trotzdem teilnehmen.')
        else if (st['alarm'] == false)
          Mut('Du bist für diesen Einsatz nicht aufgeboten, ${jb(jm(i['kind'])['open_all']) ? 'kannst aber trotzdem teilnehmen.' : 'die Einsatzleitung hat aber allen den Beitritt erlaubt.'}'),
        // eigene Rückmeldung auf das Aufgebot (Issue #180); doch kommen geht jederzeit über die Annahme
        if (_replyTxt() case final t?) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(t, key: const Key('menu-rueckmeldung'), style: const TextStyle(fontWeight: FontWeight.w600))),
        for (final t in s.gesperrtTexte('einrueckoption', act)) RangHinweis(t),
      ], buttons: [
        for (final x in act)
          FilledButton(
              onPressed: _busy.contains('join') || zu(x) ? null : () => _join(x),
              child: Text('${tr('${s.replyKind != null ? 'Doch kommen' : 'Einsatz annehmen'}\n${mLabel(x)}${s.modeCount(js(x['code'])) > 0 ? ' · ${s.modeCount(js(x['code']))}' : ''}')}${rang(x)}', textAlign: TextAlign.center)),
        if (s.canReply && s.replyKind != 'later') OutlinedButton(onPressed: _busy.contains('reply') ? null : _later, child: const Text('Komme später')),
        if (s.canReply && s.replyKind != 'no')
          OutlinedButton(onPressed: _busy.contains('reply') ? null : () => _run('reply', 'incident/decline', null, 'Du hast abgesagt.'), child: const Text('Komme nicht')),
        if (s.canReply && s.replyKind != null)
          TextButton(onPressed: _busy.contains('reply') ? null : () => _run('reply', 'incident/reply/undo', null, 'Rückmeldung zurückgenommen'), child: const Text('Rückmeldung zurücknehmen')),
      ]));
    }
    if (st['plan'] is Map) out.add(_planCard(jm(st['plan'])));
    if (joined || s.canManage) out.add(StCard(s, map, abloesung: false)); // Statusmeldungen (Issue #306)
    if (joined && m != null) {
      final meine = s.tasks.where((a) => jb(a['mine']) && taskRuns(a)).toList();
      out.add(MGruppe(meine.length == 1 ? 'Mein Auftrag' : 'Meine Aufträge', [
        for (final a in meine)
          MZeile('${js(a['code'])} ${js(a['title'])}'.trim(), const Icon(Icons.assignment_turned_in), key: ValueKey('mein-auftrag-${a['id']}'), stand: a['st'] == 'open' ? 'offen' : '', tippen: () {
            map.closeMenu();
            map.openPanel('task');
          }),
      ]));
      final sh = s.shares(js(m['mode'])), lm = s.leadMode(js(m['mode']));
      out.add(MGruppe('Meine Teilnahme', [
        Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Mkv([('Einrückoption', '${js(s.modeOf(js(m['mode']))['name'])}${lm ? ' (Rechte der Einsatzleitung, keine Spezialrolle)' : ''}')]),
              if (!lm)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: _roleSel(ji(m['role_id']), (v) => s.act('incident/role', {'role_id': v}), label: 'Meine Spezialrolle', eigene: true)),
              if (!lm) for (final t in s.gesperrtTexte('spezialrolle', s.iRoles)) RangHinweis(t),
            ])),
        ?_klapp(
            'standort',
            Icons.my_location,
            MCard(title: 'Standort', children: [
              Mut(sh ? (s.manualPos != null ? 'manuell gesetzt (Test)' : (s.locStatus.isNotEmpty ? s.locStatus : (s.locErr.isNotEmpty ? 'Standort ${s.locErr}' : 'Standort wird ermittelt …'))) : 'wird bei dieser Einrückoption nicht geteilt'),
              if (s.csys != 'none') SelectableText(tr(_standort()), style: const TextStyle(fontSize: 13)),
            ], buttons: [
              if (sh)
                OutlinedButton(
                    onPressed: () async {
                      if (s.manualPos != null) {
                        s.setManual(null);
                        return;
                      }
                      map.closeMenu();
                      final p = await map.pickPoint('Tippe auf die Karte, um deinen Standort zu setzen.');
                      if (p != null) s.setManual(p);
                    },
                    child: Text(s.manualPos != null ? 'GPS-Standort verwenden' : 'Standort manuell setzen (Test)')),
            ]),
            stand: !sh ? 'nicht geteilt' : (s.manualPos != null ? 'manuell gesetzt' : (s.locErr.isNotEmpty ? s.locErr : 'geteilt'))),
        if (ablAn(s)) ?_klapp('abloesung', Icons.swap_horiz, MCard(title: 'Meine Ablösung', children: [MeineAbloesung(s)])), // SWRescue/SwiftwaterRescue#216
        ?_klapp('rechte', Icons.key, _rechte(c, i)),
        MZeile('Einsatz verlassen', const Icon(Icons.logout),
            key: const Key('einsatz-verlassen'),
            farbe: Theme.of(c).colorScheme.error,
            tippen: _busy.contains('leave')
                ? null
                : () async {
                    if (!await fueVerlassen(c, s, map)) return;
                    s.selfLeft = true;
                    final r = await _run('leave', 'incident/leave');
                    if (r == null) s.selfLeft = false;
                    if (s.manualPos != null) s.setManual(null);
                  }),
      ]));
    } else {
      out.add(MGruppe('Meine Angaben', [?_klapp('rechte', Icons.key, _rechte(c, i))]));
    }
    // Schichten eines Sekundäreinsatzes: ablösen und eintreffen, während er läuft
    final sch = ji(jm(i['kind'])['sec']) == 1 ? schichtenKarte(c, s) : null;
    if (sch != null) out.insert(0, sch);
    out.add(UnterstuetzungKarte(s: s, openPrefs: widget.openPrefs));
    return out;
  }

  // ---------- Reiter «Lage» ----------
  List<Widget> _lage(BuildContext c, J i) {
    final marks = jl(s.st!['marks']), log = s.st!['log'] is List;
    return [
      MGruppe('Menschen', [
        ..._fensterVon(MenuePlatz.menschen),
        ?_klapp('partner', Icons.handshake, _jointCard(c)),
      ]),
      MGruppe('Ort und Suche', [
        ..._fensterVon(MenuePlatz.ort),
        if (s.joined && marks.isNotEmpty)
          ?_klapp(
              'marken',
              Icons.history,
              MCard(title: 'Frühere Rettling-Markierungen', children: [
                for (final x in marks)
                  Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Expanded(child: Text('${jb(x['manual']) ? 'Einsatzleitung (manuell)' : js(x['name'])} · ${fmtT(jn(x['ts']))}${s.fcs(x['lat'], x['lon'])}', style: const TextStyle(fontSize: 13))),
                        if (s.canManage || ji(x['user_id']) == s.uid) smallBtn('Entfernen', () => s.act('incident/mark/remove', {'id': x['id']})),
                      ])),
                const Mut('Neue Markierungen über den Kartenknopf «Rettlinge».'),
              ])),
      ]),
      MGruppe('Umwelt', [
        ..._fensterVon(MenuePlatz.umwelt),
        if (!s.hyBtn) ?_klapp('pegel', Icons.water, hydroCard(c, s, map, widget.openPrefs)), // Pegel & Abfluss (Issue #165)
        ?_klapp('unwetter', Icons.thunderstorm, meteoCard(c, s, map), zahl: s.mtInc.length), // Unwetterwarnungen (Issue #247)
      ]),
      MGruppe('Verlauf', [
        if (log)
          MZeile('Einsatzlog', const Icon(Icons.list),
              key: const Key('zeile-log'),
              tippen: () => logOeffnen(c, s)),
      ]),
      ?_anpassen(c),
    ];
  }

  // ---------- Reiter «Werkzeuge» ----------
  List<Widget> _werkzeuge(BuildContext c, J i) {
    final ai = jm(s.st!['ai']), aiSit = js(ai['sit']).isNotEmpty && ai['sit'] != 'off' && (s.joined || s.canManage || s.exLead);
    return [
      MGruppe('Im Einsatz', [
        ..._fensterVon(MenuePlatz.imEinsatz),
        ?_klapp('wasserzeit', Icons.pool, wtCard(c, s)), // Wasserzeit (Issue #241)
        ?_klapp('checklisten', Icons.checklist, chkCard(c, s)), // Checklisten (Issue #248)
      ]),
      MGruppe('Auf der Karte', [
        if (s.ortOn) MZeile('Adresse suchen', const Icon(Icons.search), key: const Key('zeile-adresse'), tippen: () => adresseSuchen(context, s, map)),
        ..._fensterVon(MenuePlatz.karte),
        if (jb(s.st!['can_flow']) && !s.amSee) ?_klapp('fliess', Icons.waves, _fliess(c, i), name: 'Fliessgeschwindigkeit', stand: fliessFehlt(s) ? 'fehlt' : s.spd(i['flow_ms']), zahl: fliessFehlt(s) ? 1 : 0),
      ]),
      MGruppe('Nachschlagen', [
        ..._fensterVon(MenuePlatz.nachschlagen),
        ?_klapp('unterlagen', Icons.menu_book, docCard(c, s, map), name: 'Unterlagen'), // Dokumente (Issue #229)
        if (aiSit) MZeile('Lagezusammenfassung', const Icon(Icons.auto_awesome), key: const Key('zeile-ki'), tippen: () => _aiSit(c, i)),
      ]),
      ?_anpassen(c),
    ];
  }

  MCard _fliess(BuildContext c, J i) {
    final srv = spdTo(jd(i['flow_ms']), s.spdU); // Eingabe in der Einheit der Person (Issue #259)
    if (_flSrv != srv && !_flFocus.hasFocus) {
      _flSrv = srv;
      _fl.text = srv;
    }
    final area = s.feat('area'), secs = s.now - (jn(i['alarm_at']) ?? s.now);
    return MCard(children: [
      if (!faSt(s)) // aus den Messstationen: keine Eingabe (Feedback zu PR #257)
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
              child: TextField(
                  controller: _fl,
                  focusNode: _flFocus,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: '${trn(faReaches(s).isNotEmpty ? 'Grundgeschwindigkeit' : 'Fliessgeschwindigkeit')} (${spdIn(s.spdU)})', isDense: true),
                  onSubmitted: (_) => _setFlow())),
          const SizedBox(width: 8),
          FilledButton(onPressed: _busy.contains('flow') ? null : _setFlow, child: Text(area ? 'Setzen & berechnen' : 'Setzen')),
        ]),
      const SizedBox(height: 6),
      Mut('${(s.area?.info ?? const <String>[]).join(' ')} Zeit seit Alarm: ${(secs / 60).round()} min.'.trim()),
      ...flowAreaWidgets(c, s, map), // Geschwindigkeit je Abschnitt, Zuschlag
      ...flowPredWidgets(c, s, (v, src) => s.act('incident/flow', {'flow_ms': v, 'src': src}, 'Fliessgeschwindigkeit übernommen')), // Issue #254
    ]);
  }

  /// Eigene Rückmeldung als Satz (Issue #180), null ohne Rückmeldung
  String? _replyTxt() => switch (s.replyKind) {
        'no' => 'Du hast abgesagt (${fmtHM(jn(s.reply['at']))}).',
        'later' => 'Du kommst später (ca. ${fmtHM(jn(s.reply['comes_at']))}).',
        _ => null,
      };

  /// «Komme später» aus dem Menü: Minuten wie im Alarm wählen
  Future<void> _later() async {
    final steps = [for (final x in (s.st?['later_steps'] as List? ?? const [15, 30, 60])) ji(x) ?? 0].where((x) => x > 0).toList();
    final m = await showModalBottomSheet<int>(context: context, isScrollControlled: true, builder: (c) => SpaeterBlatt(steps: steps, max: ji(s.st?['later_max']) ?? 240));
    if (m != null && mounted) await _run('reply', 'incident/later', {'minutes': m}, 'Rückmeldung gesendet');
  }

  Future<void> _join(J x) async {
    // Parallele Einsätze (Issue #167): man nimmt höchstens an einem teil, der Server verlässt den anderen
    final o = s.myInc, i = s.inc;
    if (o != null && i != null && ji(o['id']) != ji(i['id']) && !s.dienstVerbund(s.incOf(ji(o['id'])), i) &&
        !await confirmDlg(context, 'Du nimmst an «${js(o['kind_name'])}: ${js(o['message'])}» teil. Diesen Einsatz annehmen und den anderen verlassen?', ok: 'Annehmen')) {
      return;
    }
    final r = await _run('join', 'incident/join', {'mode': x['code']});
    if (r != null && mounted) {
      setState(() => _waehlen('ich'));
      map.focusArea(); // zurück aufs Einsatzgebiet
    }
  }

  // ---------- Parallele Einsätze (Issue #167) ----------
  /// Auswahl, sobald mehr als ein Einsatz läuft (incSwitch)
  Widget? _incSwitch(BuildContext c) {
    final il = s.incidents;
    if (il.length < 2) return null;
    final cur = ji(s.inc?['id']);
    return MCard(title: 'Laufende Einsätze (${il.length})', children: [
      for (final x in il)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(
                  child: Text.rich(TextSpan(children: [
                WidgetSpan(alignment: PlaceholderAlignment.middle, child: Chip2(js(x['kind_name']), color: hexColor(x['kind_color']))),
                TextSpan(text: ' ${js(x['message']).isEmpty ? '–' : js(x['message'])}', style: TextStyle(fontWeight: ji(x['id']) == cur ? FontWeight.w600 : null)),
                if (x['ort'] is Map) TextSpan(text: ' · ${ortText(jm(x['ort']), s.csys)}'),
                TextSpan(
                    text:
                        ' · ${fmtDT(jn(x['alarm_at']))}${pauseText(x) == null ? '' : ' · ${tr(pauseText(x)!)}'}${jb(x['mine']) ? ' · du nimmst teil' : jb(x['ex_lead']) ? ' · Übungsleitung' : x['reply'] == 'no' ? ' · ✕ abgesagt ${fmtHM(jn(x['reply_at']))}' : x['reply'] == 'later' ? ' · ⏱ kommst ca. ${fmtHM(jn(x['comes_at']))}' : jb(x['alarm']) && !jb(x['joined']) ? ' · alarmiert' : ''}',
                    style: TextStyle(fontSize: 12, color: Theme.of(c).colorScheme.onSurfaceVariant, fontWeight: jb(x['alarm']) && !jb(x['joined']) && !jb(x['mine']) ? FontWeight.bold : null)),
              ]))),
              const SizedBox(width: 6),
              ji(x['id']) == cur ? const Mut('angezeigt') : smallBtn('Anzeigen', () => s.setSel(ji(x['id'])!)),
            ])),
    ]);
  }

  /// Verknüpfter Einsatz mit Partnerorganisationen (Issue #60, jointCard in index.html): Partner, gemeinsame Konferenz, gemeinsamer Kanal
  Widget? _jointCard(BuildContext c) {
    final j = s.joint;
    if (j == null) return null;
    final vc = s.vx.confCh == VoiceStore.jointCh && s.vx.room != null, can = jb(j['can_msg']) && !jb(j['ended']);
    Future<void> send() async {
      final t = _jm.text.trim();
      if (t.isEmpty) return;
      final r = await _run('jm', 'incident/jmsg', {'text': t});
      if (r != null) _jm.clear();
    }

    final ms = s.jMsgs.length > 30 ? s.jMsgs.sublist(s.jMsgs.length - 30) : s.jMsgs;
    return MCard(title: 'Gemeinsamer Einsatz', children: [
      Mut('${jb(j['host']) ? 'Deine Organisation hat diesen Einsatz ausgelöst.' : 'Ausgelöst von einer Partnerorganisation.'} Jede Organisation führt ihren eigenen Einsatz mit eigenen Einstellungen; ihre Lage steht auf der Karte (Fenster «Ansicht», «Weitere Einsätze»).'),
      for (final p in jl(j['partners']))
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: js(p['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(
                  text: ' · ${jb(p['host']) ? 'hat ausgelöst' : 'verknüpft'}${js(p['kind_name']).isNotEmpty ? ' · ${js(p['kind_name'])}' : ''}${jb(p['down']) ? ' · nicht erreichbar' : jb(p['ended']) ? ' · beendet' : ''}',
                  style: TextStyle(fontSize: 12, color: Theme.of(c).colorScheme.onSurfaceVariant)),
            ]))),
      if (jb(j['conf']) && !jb(j['ended']))
        Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
                onPressed: s.vx.confState == 'connecting' ? null : () => vc ? s.vx.confLeave() : s.vx.confJoin(VoiceStore.jointCh),
                child: Text(vc ? 'Gemeinsame Konferenz verlassen' : 'Der gemeinsamen Konferenz beitreten'))),
      if (jb(j['msg'])) ...[
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('Gemeinsamer Kanal', style: Theme.of(c).textTheme.titleSmall)),
        if (ms.isEmpty) const Mut('Noch keine Nachrichten. Gemeinsame Nachrichten gehen ohne Benachrichtigung an alle beteiligten Organisationen und stehen in deren Einsatzlog.'),
        for (final m in ms)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text.rich(TextSpan(children: [
                TextSpan(text: '${fmtT(jn(m['at']))} ', style: TextStyle(color: Theme.of(c).colorScheme.onSurfaceVariant)),
                TextSpan(text: js(m['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
                TextSpan(text: ' ${js(m['org_name'])} ', style: TextStyle(fontSize: 12, color: Theme.of(c).colorScheme.onSurfaceVariant)),
                TextSpan(text: js(m['text'])),
              ]))),
        if (can)
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _jm,
                    maxLength: 2000,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => send(),
                    decoration: InputDecoration(hintText: trn('Nachricht an alle Organisationen'), counterText: '', isDense: true))),
            const SizedBox(width: 8),
            smallBtn('Senden', _busy.contains('jm') ? null : send),
          ]),
      ] else
        const Mut('Einen gemeinsamen Kanal gibt es nur, wenn alle Organisationen die Funktion «Nachrichten» eingeschaltet haben.'),
    ]);
  }

  /// im Einsatz: weiteren Einsatz bzw. eine Planung starten, läuft parallel (startMore)
  Widget? _startMore(BuildContext c) {
    if (s.demo || s.st?['start_plans'] == null) return null; // Demo und ältere Server: nur ein Einsatz
    final ka = _kindsNow().where((k) => jb(k['can'])).toList(), xp = jl(s.st?['start_plans']);
    if (ka.isEmpty && xp.isEmpty) return null;
    const xpk = ['Übung', 'Sekundäreinsatz, ohne Alarm', 'Freies Ereignis'];
    return MCard(title: 'Weiteren Einsatz starten', children: [
      const Mut('Läuft parallel zu den übrigen Einsätzen. Teilnehmen kann man nur an einem Einsatz gleichzeitig.'),
      for (final p in xp)
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(child: Text('${js(p['title'])} · ${xpk[(ji(p['sec']) ?? 0).clamp(0, 2)]}${p['at'] != null ? ' · ${fmtDT(jn(p['at']))}' : ''}')),
              smallBtn('Starten', _busy.contains('xs${p['id']}') ? null : () => _exStart(c, p)),
            ])),
    ], buttons: [
      for (final k in ka) OutlinedButton(onPressed: () => _startKind(c, k), child: Text('${js(k['name'])} starten')),
    ]);
  }

  void _setFlow() {
    final v = spdFrom(_fl.text, s.spdU);
    if (v == null || v < 0) {
      s.toast('Bitte eine Fliessgeschwindigkeit eingeben', 'err');
      return;
    }
    _flFocus.unfocus();
    _flSrv = null;
    _run('flow', 'incident/flow', {'flow_ms': v});
  }

  int _rolleStand = 0;

  /// Auswahl der Spezialrolle (roleSel), null = keine. eigene: Rollen, für die mir Rang oder Ausbildung fehlt, sind gesperrt, ausser der bisherigen;
  /// für andere fragt der Server nach. Bleibt alles unverändert, zeigt die Auswahl wieder den bisherigen Wert.
  Widget _roleSel(int? cur, Future<Object?> Function(int?) onChanged, {String? label, bool eigene = false}) {
    final ids = s.iRoles.map((r) => ji(r['id'])).toSet();
    return DropdownButtonFormField<int?>(
      key: ValueKey('rs$cur:$_rolleStand'),
      initialValue: ids.contains(cur) ? cur : null,
      isExpanded: true,
      decoration: InputDecoration(labelText: trn(label), isDense: true),
      items: [
        const DropdownMenuItem<int?>(value: null, child: Text('Keine Spezialrolle')),
        ...s.iRoles.map((r) {
          final zu = eigene && s.wahlGesperrt('spezialrolle', r), frei = !zu || ji(r['id']) == cur;
          return DropdownMenuItem<int?>(
              value: ji(r['id']),
              enabled: frei,
              child: Text('${zu ? '🔒 ' : ''}${tr(js(r['name']))}${s.mitVoraussetzung('spezialrolle', r)}',
                  overflow: TextOverflow.ellipsis, style: frei ? null : TextStyle(color: Theme.of(context).disabledColor)));
        }),
      ],
      onChanged: (v) async {
        if (v == cur) return;
        final r = await onChanged(v);
        if (r == null && mounted) setState(() => _rolleStand++);
      },
    );
  }

  // ---------- Reiter «Leitung» ----------
  String _invTxt(dynamic a0) {
    if (a0 is! Map || (jb(a0['all']) && jl(a0['ext']).isEmpty)) return 'Alle Personen${a0 is Map && (ji(a0['absent']) ?? 0) > 0 ? ', davon ${a0['absent']} abwesend (nicht alarmiert)' : ''}';
    final a = jm(a0), n = ji(a['n']) ?? 0, p = ji(a['persons']) ?? 0, ab = ji(a['absent']) ?? 0;
    final parts = [
      if (jb(a['all'])) 'Alle Personen',
      ...(a['groups'] is List ? (a['groups'] as List).map((e) => '$e') : const <String>[]),
      if (p > 0) '$p ${p == 1 ? 'Einzelperson' : 'Einzelpersonen'}',
      for (final x in jl(a['ext'])) '${x['groups'] is List ? (x['groups'] as List).join(', ') : ''} (${js(x['name'])})', // andere Organisationen (Issue #60)
    ];
    return '${parts.join(', ')} ($n ${n == 1 ? 'Person' : 'Personen'})${ab > 0 ? ', davon $ab abwesend (nicht alarmiert)' : ''}';
  }

  List<Widget> _lead(BuildContext c, J i) {
    if (!s.canManage) return const [];
    final st = s.st!, rec = ji(i['record']) ?? 0, recorded = jb(i['recorded']);
    final recS = switch (rec) {
      0 => (recorded ? 'Beendet. Bisherige Aufzeichnung bleibt für das Replay erhalten.' : 'Aus', [('start', recorded ? 'Wieder aufnehmen' : 'Aufzeichnung starten')]),
      1 => ('● Läuft', [('pause', 'Pausieren'), ('stop', 'Beenden')]),
      2 => ('❚❚ Pausiert', [('resume', 'Fortsetzen'), ('stop', 'Beenden')]),
      _ => ('?', <(String, String)>[]),
    };
    final act = s.participants.where((p) => p['mode'] != 'declined').toList();
    final hasPls = i['lat'] != null, pend = fuhrPendenzen(s), aufgebot = MCard(title: 'Aufgebot', children: [
        Mut(_invTxt(i['aufgebot'])),
        if (i['aufgebot'] != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: jb(i['open_join']),
            title: const Text('Beitritt für alle erlauben (auch nicht Aufgebotene sehen den Einsatz und können ihn annehmen, ohne Alarm)', style: TextStyle(fontSize: 14)),
            onChanged: (v) async {
              if (v == true && !await confirmDlg(c, 'Allen den Beitritt erlauben? Alle Personen sehen den Einsatz dann und können ihn annehmen (ohne Alarm).')) return;
              s.act('incident/open', {'on': v == true ? 1 : 0});
            },
          ),
      ], buttons: [
        if (i['aufgebot'] != null) OutlinedButton(onPressed: () => _invAdd(c, i), child: const Text('Nachbieten')),
      ]);
    return [
      if (pend.isNotEmpty || fliessFehlt(s))
        MGruppe('Jetzt zu tun', [
          if (fliessFehlt(s))
            MZeile('Fliessgeschwindigkeit fehlt', const Icon(Icons.priority_high, color: accRed),
                key: const Key('jetzt-fliess'),
                tippen: () => setState(() {
                      _offen.add('fliess');
                      _waehlen('werkzeuge');
                    })),
          for (final p in pend.take(3)) MZeile(pendTitel(p), const Icon(Icons.priority_high, color: accRed), key: ValueKey('jetzt-${p.id}'), stand: pendMarke(p, s.now), tippen: _fuehrung),
          if (pend.length > 3) MZeile('Alle ${pend.length} Pendenzen', const Icon(Icons.fact_check), tippen: _fuehrung),
        ]),
      MGruppe('Führen', [
        ?_klapp('einsatzleitung', Icons.flag, fueKarte(s, map)), // wer führt (SWRescue/SwiftwaterRescue#217)
        ..._fensterVon(MenuePlatz.fuehren),
        ?_klapp('aufgebot', Icons.campaign, aufgebot),
        ?_klapp('rollen', Icons.badge, MCard(title: 'Einsatzkräfte (${act.where((p) => p['left_at'] == null).length})', children: [
        if (act.isEmpty) const Mut('Noch niemand hat den Einsatz angenommen.'),
        for (final p in act) _crewRow(c, p),
      ], buttons: [
        OutlinedButton(
            onPressed: () {
              map.closeMenu();
              map.openPanel('people');
            },
            child: const Text('Einsatzkräfte auf der Karte')),
      ]), name: 'Rollen der Einsatzkräfte', stand: '${act.where((p) => p['left_at'] == null).length}'),
      ]),
      MGruppe('Suche leiten', [
        ?_klapp('ls', Icons.gps_fixed, MCard(title: '{LS} des Einsatzes', children: [
        Mut('${hasPls ? '${s.fc(i['lat'], i['lon']).isEmpty ? 'gesetzt' : s.fc(i['lat'], i['lon'])} · Drift ab ${fmtDT(jn(i['pls_at']))}' : 'Nicht gesetzt. Ohne {LS} des Einsatzes braucht jeder Rettling eine eigene {LS}.'} Gilt für alle Rettlinge ohne eigene {LS}.'),
      ], buttons: [
        OutlinedButton(onPressed: () => widget.plsPick(c), child: Text(hasPls ? '{LS} verschieben' : '{LS} setzen')),
        if (hasPls)
          OutlinedButton(
              onPressed: () async {
                if (await confirmDlg(c, '{LS} des Einsatzes entfernen? Rettlinge ohne eigene {LS} haben dann kein Suchgebiet mehr.', ok: 'Entfernen', danger: true)) {
                  s.act('incident/pls', {'clear': 1});
                }
              },
              child: const Text('{LS} entfernen')),
      ]), stand: hasPls ? 'gesetzt' : 'fehlt'),
        ?_klapp('konzepte', Icons.library_books, ccLeadCard(c, s, map)), // Einsatzkonzepte (Issue #260)
        ..._fensterVon(MenuePlatz.suche),
        // Flusssperren (Issue #182): feste Standorte mit Wirkung «begrenzt Suchgebiet»; einzelne nimmt man im Popup oder im Fenster «Markierungen» aus
        if (s.feat('area') && s.places.any((f) => placeEff(s, f, 'stop')))
          ?_klapp('sperren', Icons.block, MCard(title: 'Flusssperren', children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: jb(i['stop_on']),
            title: const Text('Flusssperren fester Standorte im Suchgebiet berücksichtigen', style: TextStyle(fontSize: 14)),
            onChanged: (v) => s.act('incident/stops', {'on': v == true ? 1 : 0}),
          ),
          Mut(s.places.where((f) => placeEff(s, f, 'stop')).map((f) => '${js(f['name'])}${(i['stop_off'] is List && (i['stop_off'] as List).contains(f['id'])) ? ' (ausgenommen)' : ''}').join(' · ')),
          const Mut('Das Suchgebiet endet dort wie bei einem Sicherungsposten. Einzelne Standorte nimmt man im Popup oder im Fenster «Markierungen» aus, z. B. wenn die Person ein Wehr passiert haben könnte.'),
        ]), stand: jb(i['stop_on']) ? 'an' : 'aus'),
      ]),
      MGruppe('Nach aussen', [
        // Lagebild als PDF (Issue #249): über die Web-Fassung lagebild.html, die Datei teilt die App über share_plus (swSave)
        if (s.feat('sitrep')) MZeile('Lagebild (PDF)', const Icon(Icons.picture_as_pdf), key: const Key('zeile-lagebild'), tippen: () => openWeb(c, s, 'lagebild.html?inc=${ji(i['id'])}')),
        if (s.feat('pub')) ?_klapp('oeffentlich', Icons.public, _pubSec(c, i), stand: jb(i['public']) ? 'an' : 'aus'),
        ?_klapp('extern', Icons.folder_shared, docExtCard(c, s), name: 'Dokumente für Externe'), // Issue #229
      ]),
      ?_anpassen(c),
      MGruppe('Einsatz steuern', [
        if (s.feat('rec')) ?_klapp('aufzeichnung', Icons.fiber_manual_record, MCard(title: 'Aufzeichnung', children: [
          Mkv([('Stand', recS.$1)]),
          const Mut('Gespeichert werden die Standortverläufe aller Teilnehmenden, solange die Aufzeichnung läuft (Replay in der Verwaltung).'),
        ], buttons: [
          for (final a in recS.$2) OutlinedButton(onPressed: _busy.contains('rec') ? null : () => _run('rec', 'incident/record', {'action': a.$1}), child: Text(a.$2)),
        ]), stand: const {1: 'läuft', 2: 'pausiert'}[rec] ?? 'aus'),
        if (st['air_inc'] != null) ?_klapp('helikopter', Icons.flight, MCard(title: 'Helikopter', children: [
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: jb(st['air_inc']),
            title: const Text('Helikopter auf der Karte (Luftlage aus ADS-B-Daten)', style: TextStyle(fontSize: 14)),
            onChanged: (v) => s.act('incident/air/set', {'on': v == true ? 1 : 0}),
          ),
          const Mut('Gilt für alle in diesem Einsatz. Wer sie sieht, legt die Verwaltung fest.'),
        ]), stand: jb(st['air_inc']) ? 'an' : 'aus'),
        // Funk (Issue #113)
        if (s.feat('voice')) for (final (n, k) in voiceLeadCards(c, s).indexed) ?_klapp('funk$n', Icons.settings_voice, k),
        MZeile('Einsatz beenden', const Icon(Icons.stop_circle_outlined),
            key: const Key('einsatz-beenden'),
            farbe: Theme.of(c).colorScheme.error,
            tippen: _busy.contains('end')
                ? null
                : () async {
                    if (_beendenFragt) return; // ein Doppeltipp öffnet keine zweite Rückfrage
                    _beendenFragt = true;
                    final daten = await beendenFrage(c, s, ji(i['id'])).whenComplete(() => _beendenFragt = false);
                    if (daten == null || !mounted) return;
                    final r = await _run('end', 'incident/end', daten);
                    if (r != null) map.closeMenu();
                  }),
      ]),
    ];
  }

  void _fuehrung() {
    map.closeMenu();
    map.openPanel('cmd');
  }

  Widget _crewRow(BuildContext c, J p) {
    final left = p['left_at'] != null, lm = s.leadMode(js(p['mode'])), uid = ji(p['user_id']);
    final roleName = js(s.roleOf(p['role_id'])?['name']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
            flex: 5,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(js(p['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
              Mut(left ? 'verlassen' : js(s.modeOf(js(p['mode']))['name']), size: 12),
            ])),
        const SizedBox(width: 6),
        Expanded(
            flex: 6,
            child: left
                ? Mut(roleName)
                : lm
                    ? const Mut('Rechte der Einsatzleitung', size: 12)
                    : _roleSel(ji(p['role_id']), (v) => s.act('incident/role/set', {'user_id': uid, 'role_id': v}))),
        SizedBox(
            width: 40,
            child: !left && uid != s.uid
                ? IconButton(
                    tooltip: trn('Aus dem Einsatz entfernen'),
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () async {
                      if (await confirmDlg(c, '${js(p['name'])} aus dem Einsatz entfernen?', ok: 'Entfernen', danger: true)) s.act('incident/kick', {'user_id': uid});
                    })
                : null),
      ]),
    );
  }

  Widget _pubSec(BuildContext c, J i) {
    final tok = js(i['public_token']), u = jb(i['public']) && tok.isNotEmpty ? '${s.acc.base}public.html?k=$tok' : '';
    final log = jb(i['public_log']);
    Widget cb(String t, bool v, void Function(bool) f) => CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        value: v,
        title: Text(t, style: const TextStyle(fontSize: 14)),
        onChanged: (x) => f(x == true));
    return MCard(title: 'Öffentliche Ansicht (ohne Login)', children: [
      cb('Zuschauen ohne Anmeldung erlauben', jb(i['public']), (v) async {
        if (v &&
            !await confirmDlg(
                c,
                'Öffentliche Ansicht einschalten?\n\nWer den Link hat, sieht ohne Anmeldung die Karte mit den Standorten der Einsatzkräfte, Markierungen, Bereichen und Rettlingen'
                '${log ? ', dazu das Einsatzprotokoll mit den Nachrichten' : ' (keine Nachrichten, kein Einsatzlog)'}.',
                ok: 'Einschalten')) {
          return;
        }
        s.act('incident/public', {'on': v});
      }),
      cb('Anonym: Namen ausblenden (nur Spezialrolle bzw. Einrückoption)', jb(i['public_anon']), (v) => s.act('incident/public', {'anon': v})),
      cb('Einsatzprotokoll zeigen (live, mit Nachrichten; anonym wie die Ansicht)', log, (v) => s.act('incident/public', {'log': v})),
      if (u.isNotEmpty) ...[
        const SizedBox(height: 4),
        SelectableText(u, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 4),
        Wrap(spacing: 8, children: [
          smallBtn('Link kopieren', () async {
            await Clipboard.setData(ClipboardData(text: u));
            s.toast('Link kopiert.');
          }),
          smallBtn('Öffnen', () async {
            try {
              await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
            } catch (_) {
              s.toast('Browser nicht verfügbar', 'err');
            }
          }),
        ]),
      ],
      const SizedBox(height: 4),
      Mut('Sichtbar sind Karte, Standorte, Markierungen, Bereiche und Rettlinge${log ? ', dazu das Einsatzprotokoll mit den Nachrichten' : ', keine Nachrichten und kein Einsatzlog'}. Ausschalten macht den Link ungültig.'),
    ]);
  }

  /// Nachbieten (invAdd): weitere Gruppen, bei Typen mit Einzelpersonen auch diese, oder alle; alarmiert nur die neu Aufgebotenen
  Future<void> _invAdd(BuildContext c, J i) async {
    final k = jm(i['kind']), kid = '${ji(i['kind_id']) ?? ji(k['id'])}';
    J o;
    try {
      o = await s.api.call('start/options', query: {'kind': kid, 'add': '1'});
    } catch (e) {
      s.fail(e);
      return;
    }
    final add = jm(o['add']), allowed = add[kid] == null ? null : _ints(add[kid]);
    if (jl(o['groups']).isEmpty && jl(o['ext']).isEmpty && !_nurPersonen(o, k, allowed)) {
      s.toast(allowed == null ? 'Es gibt keine Einsatzgruppen.' : 'Du darfst bei «${js(k['name'])}» keine Einsatzgruppe aufbieten.', 'info');
      return;
    }
    final v = _Inv();
    if (!c.mounted) return;
    final ok = await formDlg(
        c,
        'Nachbieten',
        (d, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const Mut('Alarmiert nur die neu aufgebotenen Personen. Bereits Aufgebotene erhalten keinen weiteren Alarm.'),
              const SizedBox(height: 6),
              _InvPick(o: o, k: k, allowed: allowed, v: v, ss: ss),
            ]),
        ok: 'Nachbieten', valid: () {
      final g = v.get();
      if (g['all'] == null && v.groups.isEmpty && v.persons.isEmpty && v.ext.isEmpty) {
        s.toast('Bitte mindestens eine Einsatzgruppe wählen', 'err');
        return false;
      }
      return true;
    });
    final body = v.get();
    v.dispose();
    if (ok) await s.act('incident/invite/add', body, 'Nachgeboten.');
  }

  // ---------- Reiter «Übung» ----------
  bool _rel(J j) => j['released'] != null && j['released'] != 0;
  String _rn(J x) => js(x['name']).isEmpty ? 'Unbekannter Rettling' : js(x['name']);

  String _exWhat(List<J> js0, J j) {
    final kind = js(j['kind']), ref = (kind == 'seen' || kind == 'extdel') ? js0.where((x) => x['id'] == j['ref_id']).firstOrNull : null;
    final ago = ji(j['ago']);
    final t = j['ago'] == null ? ', Zeitpunkt gibst du bei der Freigabe an' : ((ago ?? 0) > 0 ? ', Drift ab $ago min vor der Freigabe' : '');
    if (kind == 'ext') return 'Erfasst die externe Einsatzkraft «${js(j['name'])}» an diesem Standort.';
    if (kind == 'extdel') return 'Entfernt die externe Einsatzkraft «${ref != null ? js(ref['name']) : '?'}».';
    if (kind == 'pls') return 'Setzt die {LS} des Einsatzes$t.';
    if (kind == 'res') return 'Erfasst den Rettling «${js(j['name'])}» mit eigener {LS}$t.';
    return j['ref_id'] == null
        ? 'Meldet einen gesichteten Rettling und erfasst ihn als ${js(j['name']).isNotEmpty ? '«${js(j['name'])}»' : '«Unbekannter Rettling»'} mit {LS} hier$t.'
        : 'Meldet «${ref != null ? _rn(ref) : '?'}» gesichtet und setzt die {LS} neu$t.';
  }

  List<Widget> _ex(BuildContext c, J i, List<J> inj) {
    final open = inj.where((j) => !_rel(j)).length;
    return [
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text.rich(TextSpan(children: [
            const TextSpan(text: 'Elemente der Übung: ', style: TextStyle(fontWeight: FontWeight.bold)),
            TextSpan(text: '$open offen, ${inj.length - open} freigegeben.'),
          ]))),
      if (inj.isEmpty) const Mut('Keine vorbereiteten Elemente.'),
      for (final j in inj) _exCard(c, i, inj, j),
      const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Mut(
              'Nicht freigegebene Elemente sieht nur die Übungsleitung. Die Meldung geht bei der Freigabe als Nachricht an alle. Elemente mit ⏱ gibt der Server zur angegebenen Zeit selbst frei, du kannst sie auch früher freigeben.')),
    ];
  }

  Widget _exCard(BuildContext c, J i, List<J> inj, J j) {
    final kind = js(j['kind']), refd = kind == 'seen' || kind == 'extdel';
    final ref = refd ? inj.where((x) => x['id'] == j['ref_id']).firstOrNull : null;
    final blocked = refd && j['ref_id'] != null && !(ref != null && _rel(ref));
    final what = kind == 'res' || kind == 'ext'
        ? ': ${js(j['name'])}'
        : kind == 'extdel'
            ? ': ${ref != null ? js(ref['name']) : '?'}'
            : ref != null
                ? ': ${_rn(ref)}'
                : kind == 'seen'
                    ? (js(j['name']).isNotEmpty ? ': neu, ${js(j['name'])}' : ': unbekannt')
                    : '';
    final rel = _rel(j), key = 'xr${j['id']}';
    final auto = jn(j['auto']), at = jn(i['alarm_at']);
    return MCard(children: [
      Text.rich(TextSpan(children: [
        TextSpan(text: js(j['label']), style: const TextStyle(fontWeight: FontWeight.bold)),
        TextSpan(text: '  ${_exk[kind] ?? kind}$what${s.fcs(j['lat'], j['lon'])}', style: TextStyle(fontSize: 13, color: Theme.of(c).colorScheme.onSurfaceVariant)),
      ])),
      if (js(j['msg']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('Meldung: ${js(j['msg'])}')),
      if (rel) Padding(padding: const EdgeInsets.only(top: 4), child: Mut('✓ freigegeben ${fmtT(jn(j['released']))}${js(j['released_name']).isNotEmpty ? ' von ${js(j['released_name'])}' : ''}')),
      if (!rel && auto != null && at != null)
        Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Mut(
                '⏱ automatisch um ${fmtHM(at + 60 * auto)}${blocked ? (kind == 'extdel' ? ', sobald die externe Einsatzkraft freigegeben ist' : ', sobald der Rettling freigegeben ist') : ''}')),
      if (!rel && blocked) Padding(padding: const EdgeInsets.only(top: 4), child: Mut(kind == 'extdel' ? 'Zuerst die externe Einsatzkraft freigeben' : 'Zuerst den Rettling freigeben')),
    ], buttons: [
      if (!rel) FilledButton(onPressed: blocked || _busy.contains(key) ? null : () => _exRelease(c, inj, j), child: const Text('Freigeben')),
      if (llOf(j) != null)
        OutlinedButton(
            onPressed: () {
              map.follow(null);
              map.closeMenu();
              map.centerOn(llOf(j)!);
            },
            child: const Text('Zeigen')),
    ]);
  }

  Future<void> _exRelease(BuildContext c, List<J> inj, J j) async {
    final key = 'xr${j['id']}', what = _exWhat(inj, j), msg = js(j['msg']);
    if (j['ago'] != null) {
      if (await confirmDlg(c, '$what${msg.isNotEmpty ? '\nMeldung an alle: $msg' : ''}', title: '«${js(j['label'])}» freigeben?', ok: 'Freigeben')) {
        await _run(key, 'ex/release', {'id': j['id']});
      }
      return;
    }
    // kein vorbereiteter Zeitpunkt: die Übungsleitung gibt ihn jetzt an (exRelAt)
    final t = TextEditingController();
    int? ago;
    final ok = await formDlg(
        c,
        '«${js(j['label'])}» freigeben',
        (d, ss) {
          final a = _exAgo(t.text);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Mut('${what.replaceAll(', Zeitpunkt gibst du bei der Freigabe an', '')}${msg.isNotEmpty ? '\nMeldung an alle: $msg' : ''}'),
            const SizedBox(height: 8),
            TextField(
                controller: t,
                autofocus: true,
                keyboardType: TextInputType.datetime,
                decoration: InputDecoration(
                    labelText: trn('Zeitpunkt der {LS} (Beginn der Drift)'), hintText: trn('jetzt'), helperText: trn('leer = jetzt, Minuten vorher (z. B. 15) oder Uhrzeit (z. B. 14:20)'), helperMaxLines: 2),
                onChanged: (_) => ss(() {})),
            const SizedBox(height: 6),
            Mut(a == null || a > 1440
                ? 'Nicht erkannt'
                : '{LS} um ${fmtHM(DateTime.now().millisecondsSinceEpoch / 1000 - a * 60)}${a > 0 ? ' (vor $a min)' : ' (jetzt)'}'),
          ]);
        },
        ok: 'Freigeben',
        valid: () {
          final a = _exAgo(t.text);
          if (a == null || a > 1440) {
            s.toast('Zeitpunkt nicht erkannt: leer, Minuten (0 bis 1440) oder Uhrzeit wie 14:20', 'err');
            return false;
          }
          ago = a;
          return true;
        });
    t.dispose();
    if (ok && ago != null) await _run(key, 'ex/release', {'id': j['id'], 'ago': ago});
  }

  /// leer = jetzt, Zahl = Minuten vorher, HH:MM = Uhrzeit (liegt sie in der Zukunft, gilt der Vortag)
  int? _exAgo(String v0) {
    final v = v0.trim();
    if (v.isEmpty) return 0;
    if (RegExp(r'^\d+$').hasMatch(v)) return int.parse(v);
    final m = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(v);
    if (m == null) return null;
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2)!);
    if (h > 23 || mi > 59) return null;
    final n = DateTime.now();
    var t = DateTime(n.year, n.month, n.day, h, mi);
    if (t.difference(n).inSeconds > 60) t = t.subtract(const Duration(days: 1));
    final d = (n.difference(t).inSeconds / 60).round();
    return d < 0 ? 0 : d;
  }

  // ---------- Meine Rechte ----------
  String _leadWhy(J i, J? m, bool joined) {
    final why = <String>[], r = joined && m != null ? s.roleOf(m['role_id']) : null;
    if (joined && m != null && s.leadMode(js(m['mode']))) why.add('Einrückoption ${js(s.modeOf(js(m['mode']))['name'])}');
    if (r != null && jb(r['is_lead'])) why.add('Spezialrolle ${js(r['name'])}');
    if (s.can('inc_lead')) why.add('Benutzerrolle mit «Jeden Einsatz leiten»');
    if (ji(i['created_by']) == s.uid) why.add('hat den Einsatz gestartet');
    if (s.exLead) why.add('Übungsleitung');
    return why.isEmpty ? 'laut Server' : why.join(', ');
  }

  MCard _rechte(BuildContext c, J i) {
    final st = s.st!, m = s.myPart, joined = s.joined, r = joined && m != null ? s.roleOf(m['role_id']) : null, sh = s.sharing;
    final yes = <String>[], no = <String>[];
    void add(bool ok, String t) => (ok ? yes : no).add(t);
    final cm = s.canManage;
    for (final t in ['Einsatz verwalten und beenden', 'Spezialrollen setzen', 'Einsatzkräfte entfernen', 'Rettlinge entfernen', 'Markierungen und Bereiche setzen', 'Externe Einsatzkräfte erfassen', 'Öffentliche Ansicht steuern']) {
      add(cm, t);
    }
    add(jb(st['can_flow']), 'Fliessgeschwindigkeit setzen');
    add(jb(st['can_read_messages']), 'Nachrichten lesen');
    add(joined && jb(st['can_message']), 'Nachrichten senden');
    add(sh, 'Standort teilen');
    add(cm || joined, 'Rettlinge erfassen, Standort und «gerettet» markieren');
    if (r != null && jb(r['is_post']) && s.feat('area')) yes.add('Posten: Suchgebiet endet am eigenen Standort');
    Widget li(String t, bool ok) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ok ? '✓ ' : '✕ ', style: TextStyle(color: ok ? okGreen : Theme.of(c).colorScheme.onSurfaceVariant, fontWeight: FontWeight.bold)),
          Expanded(child: Text(t, style: TextStyle(color: ok ? null : Theme.of(c).colorScheme.onSurfaceVariant))),
        ]));
    final im = joined && m != null
        ? '${js(s.modeOf(js(m['mode']))['name'])}${s.leadMode(js(m['mode'])) ? ' (Rechte der Einsatzleitung)' : ''}${r != null ? ' · Spezialrolle ${js(r['name'])}' : ''}'
        : 'nicht angenommen';
    return MCard(title: 'Meine Rechte', children: [
      ...yes.map((t) => li(t, true)),
      ...no.map((t) => li(t, false)),
      const SizedBox(height: 8),
      Mkv([('Im Einsatz', im), if (cm) ('Einsatzleitung', _leadWhy(i, m, joined)), ..._infoRows()]),
    ]);
  }

  // ---------- AI-Assistent: Lagezusammenfassung ----------
  Future<void> _aiSit(BuildContext c, J i) async {
    await showDialog<void>(context: c, builder: (_) => _AiSitDlg(s: s, id: ji(i['id'])!));
  }
}

/// Register-Leiste, bleibt beim Scrollen oben (.mtabs)
class _TabsDelegate extends SliverPersistentHeaderDelegate {
  _TabsDelegate(this.child, this.hoehe);
  final Widget child;
  final double hoehe; // wächst mit der Schriftgrösse
  @override
  double get minExtent => hoehe;
  @override
  double get maxExtent => hoehe;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox.expand(child: child);
  @override
  bool shouldRebuild(_TabsDelegate old) => true;
}

/// Auswahl des Aufgebots (invPick): Gruppen, Einzelpersonen, alle
class _Inv {
  final groups = <int>{};
  final persons = <int>[];
  bool all = false;
  final ext = <String, Set<int>>{}; // Einsatzgruppen anderer Organisationen gemäss Vereinbarung (Issue #60): {Org-ID: Gruppen}
  final q = TextEditingController();

  /// Werte für incident/start bzw. incident/invite/add
  J get() {
    final x = {for (final e in ext.entries) if (e.value.isNotEmpty) e.key: e.value.toList()};
    return {...(all ? {'all': 1} : {'groups': groups.toList(), 'persons': persons}), if (x.isNotEmpty) 'ext': x};
  }
  void dispose() => q.dispose();
}

/// Keine Gruppe erlaubt, wohl aber Einzelpersonen (das Recht gilt am neuen Server nur für Gruppen)
bool _nurPersonen(J o, J k, List<int>? allowed) => allowed != null && jl(o['groups']).isEmpty && jb(k['persons']) && jl(o['people']).isNotEmpty;

class _InvPick extends StatelessWidget {
  const _InvPick({required this.o, required this.k, required this.allowed, required this.v, required this.ss});
  final J o, k;
  final List<int>? allowed; // null = alle Gruppen, dann auch «Alle Personen»
  final _Inv v;
  final StateSetter ss;

  @override
  Widget build(BuildContext context) {
    final off = _ints(k['grp_off']);
    final gs = jl(o['groups']).where((g) => !off.contains(ji(g['id'])) && (allowed == null || allowed!.contains(ji(g['id'])))).toList();
    // Partnerorganisationen mit Vereinbarung für diesen Einsatztyp (Issue #60), nur wer alle Gruppen aufbieten darf
    final xo = allowed == null ? jl(o['ext']).where((x) => jm(x['kinds'])['${ji(k['id'])}'] != null).toList() : <J>[];
    final nurPersonen = _nurPersonen(o, k, allowed);
    if (jl(o['groups']).isEmpty && xo.isEmpty && !nurPersonen) return const SizedBox.shrink();
    final kid = '${ji(k['id'])}';
    final kpRaw = jm(o['kind_people'])[kid], kp = kpRaw == null ? null : _ints(kpRaw), na = ji(jm(o['kind_absent'])[kid]) ?? 0;
    final pp = jb(k['persons']) ? jl(o['people']).where((u) => kp == null || kp.contains(ji(u['id']))).toList() : <J>[];
    String pn(int id) => js(pp.where((u) => ji(u['id']) == id).firstOrNull?['name']).isEmpty ? '?' : js(pp.where((u) => ji(u['id']) == id).first['name']);
    final q = v.q.text.trim().toLowerCase();
    final match = pp.where((u) => !v.persons.contains(ji(u['id'])) && (q.isEmpty || js(u['name']).toLowerCase().contains(q))).toList();
    String zahl(J g) => '${g['n']} ${ji(g['n']) == 1 ? 'Person' : 'Personen'}${(ji(g['na']) ?? 0) > 0 ? ', davon ${g['na']} abwesend' : ''}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      const Padding(padding: EdgeInsets.only(top: 4, bottom: 2), child: Text('Aufgebot', style: TextStyle(fontWeight: FontWeight.bold))),
      // eigene Organisation und Partner getrennt (Issue #60, wie invPick in index.html)
      if (xo.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Eigene Organisation', style: TextStyle(fontWeight: FontWeight.w600))),
      if (allowed == null) ...[
        WahlKarte(jl(o['groups']).isNotEmpty ? 'Alle aufbietbaren Personen alarmieren' : 'Alle Personen dieser Organisation alarmieren', an: v.all, tippen: () => ss(() => v.all = !v.all)),
        if (na > 0) Mut('$na ${na == 1 ? 'Person ist' : 'Personen sind'} abwesend und ${na == 1 ? 'wird' : 'werden'} nicht alarmiert.'),
      ],
      Opacity(
        opacity: v.all ? .4 : 1,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          if (gs.isEmpty && (jl(o['groups']).isNotEmpty || nurPersonen)) Mut('Du darfst bei «${js(k['name'])}» keine Einsatzgruppe aufbieten.'),
          for (final g in gs)
            WahlKarte(js(g['name']),
                zusatz: zahl(g),
                farbe: hexColor(g['color']),
                an: v.groups.contains(ji(g['id'])),
                tippen: v.all ? null : () => ss(() => v.groups.remove(ji(g['id'])) || v.groups.add(ji(g['id'])!))),
          if (pp.isNotEmpty) ...[
            const SizedBox(height: 6),
            TextField(
                controller: v.q,
                enabled: !v.all,
                decoration: InputDecoration(labelText: trn('Einzelpersonen'), hintText: trn('Liste filtern: Name'), isDense: true, prefixIcon: Icon(Icons.search, size: 18)),
                onChanged: (_) => ss(() {}),
                onSubmitted: (_) {
                  if (match.isNotEmpty) ss(() => v.persons.add(ji(match.first['id'])!));
                }),
            if (v.persons.isNotEmpty)
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 4, children: [
                    for (final id in v.persons) InputChip(label: Text(pn(id)), onDeleted: v.all ? null : () => ss(() => v.persons.remove(id)), visualDensity: Disp.i.kompakt),
                  ])),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: match.isEmpty
                  ? Padding(padding: const EdgeInsets.only(top: 6), child: Mut(q.isNotEmpty ? 'Keine passende Person' : 'Alle ausgewählt'))
                  // kein ListView: Im Dialog «Nachbieten» fragt AlertDialog nach der Breite des Inhalts
                  : SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                      for (final u in match)
                        ListTile(
                            dense: true,
                            visualDensity: Disp.i.kompakt,
                            contentPadding: EdgeInsets.zero,
                            title: Text('+ ${js(u['name'])}${jb(u['absent']) ? ' (abwesend)' : ''}'),
                            enabled: !v.all,
                            onTap: () => ss(() => v.persons.add(ji(u['id'])!))),
                    ])),
            ),
          ],
        ]),
      ),
      if (jl(o['groups']).isEmpty && !nurPersonen)
        Mut(xo.isEmpty
            ? 'Ohne Auswahl werden alle Personen dieser Organisation alarmiert.'
            : 'Ohne Auswahl werden alle Personen dieser Organisation alarmiert, ausser es ist eine Partnerorganisation gewählt: dann nur diese.'),
      if (xo.isNotEmpty) ...[
        const Divider(height: 18),
        const Text('Partnerorganisationen', style: TextStyle(fontWeight: FontWeight.w600)),
        const Mut('Jede gewählte Partnerorganisation erhält einen eigenen, verknüpften Einsatz und alarmiert nur die gewählten Gruppen.'),
      ],
      for (final x in xo) ...[
        Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: Text.rich(TextSpan(children: [
              TextSpan(text: js(x['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
              TextSpan(text: '  Einsatztyp dort: ${js(jm(x['kinds'])['${ji(k['id'])}'])}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]))),
        for (final g in jl(x['groups']))
          WahlKarte(js(g['name']),
              zusatz: zahl(g),
              farbe: hexColor(g['color']),
              an: v.ext['${x['org']}']?.contains(ji(g['id'])) ?? false,
              tippen: () => ss(() {
                    final set = v.ext.putIfAbsent('${x['org']}', () => <int>{});
                    if (!set.remove(ji(g['id']))) set.add(ji(g['id'])!);
                  })),
      ],
      if (!v.all && v.groups.isEmpty && v.persons.isEmpty && v.ext.values.any((e) => e.isNotEmpty))
        const Mut('Aus der eigenen Organisation wird niemand alarmiert, nur die gewählten Partnerorganisationen.'),
    ]);
  }
}

/// Einsatzlog als eigene Seite, aus dem Menü und vom Kartenknopf
Future<void> logOeffnen(BuildContext c, IncStore s) => Navigator.of(c).push(MaterialPageRoute<void>(
    builder: (_) => ListenableBuilder(
        listenable: s, builder: (c, _) => Scaffold(appBar: AppBar(title: const Text('Einsatzlog')), body: SafeArea(child: ListView(padding: const EdgeInsets.all(12), children: _log(c, s)))))));

List<Widget> _log(BuildContext c, IncStore s) {
  final l = jl(s.st?['log']).toList()..sort((a, b) => ((jn(b['ts']) ?? 0).compareTo(jn(a['ts']) ?? 0)));
  if (l.isEmpty) return const [Padding(padding: EdgeInsets.only(top: 8), child: Mut('Noch keine Einträge.'))];
  final t = Theme.of(c);
  return [
    for (final x in l.take(300))
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
                child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${fmtT(jn(x['ts']))}  ', style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()])),
                      TextSpan(text: js(x['name']).isEmpty ? 'System' : js(x['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
                      TextSpan(text: ' ${js(x['text'])}'),
                    ]),
                    style: const TextStyle(fontSize: 13))),
            ?voiceLogBtn(s, x), // Durchsage abspielen (Funk, Issue #113)
          ])),
    if (l.length > 300) const Mut('Ältere Einträge im Log der Verwaltung.'),
  ];
}

/// Antippbare Karte einer Auswahl (Aufgebot, Kartenknöpfe): Farbe oder Bild, Name, Zusatz, Haken
class WahlKarte extends StatelessWidget {
  const WahlKarte(this.name, {super.key, required this.an, required this.tippen, this.zusatz = '', this.farbe, this.bild});
  final String name, zusatz;
  final Color? farbe;
  final Widget? bild;
  final bool an;
  final VoidCallback? tippen; // null = gesperrt
  @override
  Widget build(BuildContext context) {
    final f = Theme.of(context).colorScheme;
    return Semantics(
        checked: an,
        enabled: tippen != null,
        child: Card(
            margin: const EdgeInsets.symmetric(vertical: 3),
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            color: an ? f.primaryContainer : f.surfaceContainerHighest,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: an ? f.primary : f.outlineVariant, width: an ? 2 : 1)),
            child: InkWell(
                onTap: tippen,
                child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 52),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(children: [
                          if (farbe != null) Container(width: 14, height: 14, margin: const EdgeInsets.only(right: 10), decoration: BoxDecoration(color: farbe, shape: BoxShape.circle)),
                          if (bild != null) Container(width: 26, margin: const EdgeInsets.only(right: 10), alignment: Alignment.center, child: IconTheme.merge(data: IconThemeData(size: 20, color: an ? f.onPrimaryContainer : f.onSurfaceVariant), child: bild!)),
                          Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(name, style: TextStyle(fontWeight: FontWeight.w600, color: an ? f.onPrimaryContainer : null)),
                            if (zusatz.isNotEmpty) Text(zusatz, style: TextStyle(fontSize: 12, color: an ? f.onPrimaryContainer : f.onSurfaceVariant)),
                          ])),
                          const SizedBox(width: 8),
                          Icon(an ? Icons.check_circle : Icons.circle_outlined, color: an ? f.primary : f.outline),
                        ]))))));
  }
}

/// Eingaben des Startformulars, bleiben erhalten, während Einsatzort oder LS auf der Karte gewählt wird
class _StartDraft {
  _StartDraft(this.k) : rec = jb(k['rec']), air = jb(k['air']);
  final J k;
  final msg = TextEditingController(), pls = TextEditingController();
  bool rec, air;
  Ort ort = const Ort(); // Einsatzort (SWRescue/SwiftwaterRescue#246)
  LsWahl? ls; // eigene Wahl der LS, null = Vorgabe
  bool eigen = false; // Meldung selbst geschrieben, sonst folgt sie dem Standardformat
  DateTime? at; // Alarmeingang, null = jetzt
  int? parent; // Sekundäreinsatz (Issue #164): Folgeeinsatz zu, null = kein Bezug
  final take = <String>{'pls', 'flow', 'res'};
  J? opts; // start/options
  bool optsLoaded = false;
  final inv = _Inv();
  void dispose() {
    msg.dispose();
    pls.dispose();
    inv.dispose();
  }
}

class _StartPage extends StatefulWidget {
  const _StartPage({required this.s, required this.d});
  final IncStore s;
  final _StartDraft d;
  @override
  State<_StartPage> createState() => _StartPageState();
}

class _StartPageState extends State<_StartPage> {
  _StartDraft get d => widget.d;
  IncStore get s => widget.s;
  bool _busy = false;
  // Auslösen kann dauern (Partnerorganisationen, auf IIS auch die Pushes): der Knopf zählt die Sekunden wie in der Web-App (btnWait)
  int _secs = 0;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _vorschlag();
    if (!d.optsLoaded) _load();
  }

  /// Jede Änderung im Formular führt auch die vorgeschlagene Meldung nach
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _vorschlag();
  }

  bool get _ortMoeglich => jm(d.k['features'])['ort'] == 1;
  LsWahl get _ls => lsWahl(d.ls, ort: _ortMoeglich, bezug: d.parent != null);

  /// Meldung im Standardformat des Einsatztyps bzw. der Organisation, bis man sie selbst ändert; ältere Server haben kein Format
  void _vorschlag() {
    final fmt = d.k['fmt'];
    if (d.eigen || fmt == null) return;
    final gruppen = jl(d.opts?['groups']).where((g) => d.inv.groups.contains(ji(g['id']))).map((g) => js(g['name']));
    final t = standardmeldung(js(fmt),
        zeit: d.at ?? DateTime.now(), typ: js(d.k['name']), gruppen: d.inv.all ? tr('Alle') : gruppen.join(', '), adresse: _ortMoeglich ? d.ort.adr : '');
    if (d.msg.text != t) d.msg.text = t;
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final o = await s.api.call('start/options', query: {'kind': '${ji(d.k['id'])}'});
      d.optsLoaded = true;
      d.opts = o;
      final kid = ji(d.k['id']);
      final f = jl(o['kinds']).where((x) => ji(x['id']) == kid).firstOrNull ?? d.k;
      d.inv.groups.addAll(_ints(f['grp_def']));
      if (jb(o['start_all'])) d.inv.all = true;
      if (mounted) setState(() {});
    } catch (_) {}
  }

  J get _kf {
    final kid = ji(d.k['id']);
    return jl(d.opts?['kinds']).where((x) => ji(x['id']) == kid).firstOrNull ?? d.k;
  }

  Future<void> _pickAt() async {
    final n = DateTime.now(), cur = d.at ?? n;
    final day = await showDatePicker(context: context, initialDate: cur, firstDate: n.subtract(const Duration(days: 7)), lastDate: n);
    if (day == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(cur));
    if (t == null || !mounted) return;
    setState(() => d.at = DateTime(day.year, day.month, day.day, t.hour, t.minute));
  }

  Future<void> _go() async {
    final k = d.k, kid = ji(k['id']);
    _vorschlag(); // Datum und Zeit von jetzt
    if (d.msg.text.trim().isEmpty) {
      s.toast('Die Meldung ist Pflicht', 'err');
      return;
    }
    final pt = d.pls.text.trim(), p = switch (_ls) { LsWahl.ort => d.ort.p, LsWahl.ohne => null, LsWahl.eigen => pt.isEmpty ? null : parseC(pt) };
    if (_ls == LsWahl.eigen && pt.isNotEmpty && p == null) {
      s.toast('{LS} nicht erkannt: LV95, LV03 oder WGS84 dezimal', 'err');
      return;
    }
    final body = <String, dynamic>{
      'kind_id': kid,
      'record': d.rec && _recOn ? 1 : 0,
      if (k['air'] != null) 'air': d.air ? 1 : 0,
      'message': d.msg.text,
      if (p != null) ...{'lat': p.latitude, 'lon': p.longitude},
      if (_ortMoeglich) 'ort': ?d.ort.inhalt,
      if (d.at != null) 'alarm_at': d.at!.millisecondsSinceEpoch ~/ 1000,
      if (d.parent != null) ...{'parent_id': d.parent, for (final t in _takes) 'take_$t': 1},
    };
    final st = jm(d.opts?['start'])['$kid'], allowed = st == null ? null : _ints(st), nurPersonen = d.opts != null && _nurPersonen(d.opts!, _kf, allowed);
    if (d.opts != null && (jl(d.opts!['groups']).isNotEmpty || jl(d.opts!['ext']).isNotEmpty || nurPersonen)) {
      final v = d.inv.get(), off = _ints(_kf['grp_off']);
      final waehlbar = nurPersonen || jl(d.opts!['groups']).any((g) => !off.contains(ji(g['id'])) && (allowed == null || allowed.contains(ji(g['id']))));
      // Ohne Auswahl alarmiert der neue Server alle: nie stillschweigend
      if (waehlbar && v['all'] == null && v['ext'] == null && d.inv.groups.isEmpty && d.inv.persons.isEmpty) {
        s.toast('Bitte mindestens eine Einsatzgruppe wählen', 'err');
        return;
      }
      if (v['all'] != null) {
        body['invite_all'] = 1;
        if (v['ext'] != null) body['ext'] = v['ext'];
      } else {
        body.addAll(v);
      }
    }
    setState(() {
      _busy = true;
      _secs = 0;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _secs++);
    });
    try {
      final r = await s.api.call('incident/start', body: body);
      // neuen Einsatz anzeigen (parallele Einsätze, Issue #167)
      if (ji(r['id']) != null && !s.demo) {
        await s.setSel(ji(r['id'])!);
      } else {
        await s.poll();
      }
      if (mounted) Navigator.pop(context, 'ok');
    } catch (e) {
      s.fail(e);
      if (mounted) setState(() => _busy = false);
    } finally {
      _tick?.cancel();
    }
  }

  bool get _recOn => jm(d.k['features'])['rec'] != 0;

  J? get _par => d.parent == null ? null : jl(d.opts?['parents']).where((p) => ji(p['id']) == d.parent).firstOrNull;
  List<(String, String)> get _takeOpts {
    final p = _par;
    if (p == null) return [];
    final n = ji(p['missing']) ?? 0;
    return [
      if (jb(p['pls'])) ('pls', '{LS} übernehmen (mit dem ursprünglichen Zeitpunkt, falls unten keiner eingegeben ist)'),
      if (jb(p['flow'])) ('flow', 'Fliessgeschwindigkeit übernehmen'),
      if (n > 0) ('res', n == 1 ? 'Den vermissten Rettling übernehmen' : 'Die $n vermissten Rettlinge übernehmen'),
    ];
  }

  Iterable<String> get _takes => _takeOpts.map((t) => t.$1).where(d.take.contains);

  /// Folgeeinsatz zu einem beendeten Einsatz der letzten 30 Tage (start/options liefert parents)
  List<Widget> _parPick() {
    final ps = jl(d.opts?['parents']), ref = ji(d.k['ref']) ?? 1; // 0 kein Bezug, 1 optional, 2 Pflicht
    if (!jb(d.k['sec']) || ref == 0) return [];
    if (ps.isEmpty) return ref == 2 ? [const SizedBox(height: 10), const Mut('Dieser Einsatztyp verlangt einen Bezug, es gibt aber keinen früheren Einsatz der letzten 30 Tage.')] : [];
    if (ref == 2 && d.parent == null) d.parent = ji(ps.first['id']);
    return [
      const SizedBox(height: 10),
      DropdownButtonFormField<int?>(
          isExpanded: true,
          initialValue: d.parent,
          decoration: InputDecoration(labelText: trn(ref == 2 ? 'Folgeeinsatz zu' : 'Folgeeinsatz zu (optional)'), isDense: true),
          items: [
            if (ref != 2) const DropdownMenuItem<int?>(value: null, child: Text('– kein Bezug –')),
            for (final p in ps)
              DropdownMenuItem<int?>(
                  value: ji(p['id']),
                  child: Text('${js(p['kind_name'])} vom ${fmtDT(jn(p['alarm_at']))}: ${js(p['message'])}', overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => d.parent = v)),
      if (_par != null && _takeOpts.isEmpty) const Padding(padding: EdgeInsets.only(top: 4), child: Mut('Nichts zu übernehmen (keine {LS}, keine vermissten Rettlinge).')),
      for (final t in _takeOpts)
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: d.take.contains(t.$1),
            onChanged: (v) => setState(() => v == true ? d.take.add(t.$1) : d.take.remove(t.$1)),
            title: Text(t.$2)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final k = d.k, sec = ji(k['sec']) == 1, alarm = sec ? 'none' : js(k['alarm']);
    final o = d.opts, kid = '${ji(k['id'])}';
    final st = jm(o?['start']), allowed = st[kid] == null ? null : _ints(st[kid]);
    return Scaffold(
      appBar: AppBar(title: Text('${js(k['name'])} starten')),
      body: StatefulBuilder(
        // Alle Felder bleiben aufgebaut, damit beim Scrollen keine Eingabe und keine laufende Adresssuche verloren geht
        builder: (c, ss) => SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Mut(sec
              ? 'Sekundäreinsatz ohne Alarm: Die Aufgebotenen werden nicht alarmiert, sehen den Einsatz aber in der App und treten selbst bei.'
              : 'Alarmstufe ${js(k['alarm_name'])}${jb(k['mode_up']) && alarm != 'crit' ? ' (kritisch bei Personen mit Übungsmodus)' : ''}.'),
          ..._parPick(),
          if (_ortMoeglich) ...[
            _titel('Einsatzort (freiwillig)'),
            OrtEingabe(s: s, wert: d.ort, onChanged: (o) => setState(() => d.ort = o), onKarte: () => Navigator.pop(context, 'ort')),
          ],
          ..._lsFelder(),
          if (o != null) ...[const SizedBox(height: 8), _InvPick(o: o, k: _kf, allowed: allowed, v: d.inv, ss: (f) => setState(f))],
          const SizedBox(height: 8),
          _weitere(sec),
          const SizedBox(height: 8),
          TextField(
              controller: d.msg,
              minLines: 2,
              maxLines: 5,
              maxLength: meldungMax,
              decoration: InputDecoration(labelText: trn('Meldung'), counterText: '', border: const OutlineInputBorder()),
              onChanged: (_) {
                if (!d.eigen) setState(() => d.eigen = true);
              }),
          if (d.eigen && k['fmt'] != null)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton(onPressed: () => setState(() => d.eigen = false), child: const Text('Standardmeldung wiederherstellen'))),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(
                child: FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: alarm == 'none' ? null : accRed, padding: const EdgeInsets.symmetric(vertical: 14)),
                    onPressed: _busy ? null : _go,
                    child: Text(_busy
                        ? '${alarm == 'none' ? 'Wird gestartet' : 'Alarm wird ausgelöst'} … $_secs s'
                        : alarm == 'none'
                            ? 'Starten'
                            : 'Alarm auslösen'))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Abbrechen')),
          ]),
        ])),
      ),
    );
  }

  Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 8), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

  /// LS: am Einsatzort (Vorgabe), an anderer Stelle oder keine; ohne die Funktion «Einsatzort» wie bisher ein eigener Punkt
  List<Widget> _lsFelder() => [
        if (_ortMoeglich) ...[
          const SizedBox(height: 4),
          DropdownButtonFormField<LsWahl>(
              key: ValueKey(_ls),
              initialValue: _ls,
              isExpanded: true,
              decoration: InputDecoration(labelText: trn('{LS}'), border: const OutlineInputBorder(), isDense: true),
              items: [
                const DropdownMenuItem(value: LsWahl.ort, child: Text('Wie Einsatzort')),
                const DropdownMenuItem(value: LsWahl.eigen, child: Text('An anderer Stelle')),
                DropdownMenuItem(value: LsWahl.ohne, child: Text(d.parent == null ? 'Keine' : 'Vom Bezug')),
              ],
              onChanged: (v) => setState(() => d.ls = v)),
        ],
        if (_ls == LsWahl.eigen) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: d.pls,
                    decoration: InputDecoration(labelText: trn('{LS} (optional)'), hintText: trn('LV95, LV03 oder WGS84'), isDense: true))),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: () => Navigator.pop(context, 'pick'), child: const Text('Karte')),
          ]),
          const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Mut('{LS} (optional): auf der Karte wählen oder Koordinaten eingeben. Ohne {LS} entsteht das Suchgebiet erst mit der {LS} eines Rettlings.')),
        ],
      ];

  /// Selten Geändertes eingeklappt: Alarmeingang, Aufzeichnung, Helikopter. Der Stand steht auch zugeklappt da.
  Widget _weitere(bool sec) {
    final air = d.k['air'] != null, zeit = d.at == null ? tr('jetzt (Standard)') : fmtDT(d.at!.millisecondsSinceEpoch / 1000);
    return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        title: const Text('Weitere Angaben'),
        subtitle: Mut(['${tr(sec ? 'Beginn' : 'Alarmeingang')}: $zeit', if (_recOn && d.rec) tr('mit Aufzeichnung'), if (air && d.air) tr('mit Helikoptern')].join(' · ')),
        children: [
          Row(children: [
            Expanded(
                child: Text.rich(TextSpan(children: [
              TextSpan(text: sec ? 'Beginn: ' : 'Alarmeingang: ', style: const TextStyle(fontWeight: FontWeight.w600)),
              TextSpan(text: zeit),
            ]))),
            TextButton(onPressed: _pickAt, child: const Text('Ändern')),
            if (d.at != null) TextButton(onPressed: () => setState(() => d.at = null), child: const Text('Jetzt')),
          ]),
          if (_recOn)
            CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: d.rec,
                onChanged: (v) => setState(() => d.rec = v == true),
                title: const Text('Aufzeichnen (Replay in der Verwaltung)'),
                subtitle: const Text('Speichert die Standortverläufe aller Teilnehmenden für die spätere Auswertung.')),
          if (air)
            CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: d.air,
                onChanged: (v) => setState(() => d.air = v == true),
                title: const Text('Helikopter auf der Karte (Luftlage aus ADS-B-Daten)')),
        ]);
  }
}

/// Lagezusammenfassung des AI-Assistenten (ai/ask mit fn sit), mit zusätzlichem Wunsch, Kopieren und «↻ Neu»
class _AiSitDlg extends StatefulWidget {
  const _AiSitDlg({required this.s, required this.id});
  final IncStore s;
  final int id;
  @override
  State<_AiSitDlg> createState() => _AiSitDlgState();
}

class _AiSitDlgState extends State<_AiSitDlg> {
  final _q = TextEditingController();
  J? _res;
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ask(false);
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _ask(bool fresh) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      final r = await widget.s.api.call('ai/ask',
          body: {'fn': 'sit', 'id': widget.id, if (fresh) 'fresh': 1, if (_q.text.trim().isNotEmpty) 'q': _q.text.trim()}, timeout: const Duration(seconds: 120));
      if (mounted) setState(() => _res = r);
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  String _meta(J r) {
    final tk = ji(r['tokens']);
    return '${jb(r['cached']) ? 'Gespeicherter Vorschlag vom ' : 'Erstellt '}${fmtDT(jn(r['ts']))}${tk != null && tk > 0 ? ' · $tk Tokens' : ''}${jb(r['anon']) ? ' · Namen ersetzt durch Bezeichnungen' : ''}';
  }

  @override
  Widget build(BuildContext context) {
    final r = _res;
    return AlertDialog(
      title: const Text('✨ Lagezusammenfassung'),
      scrollable: true,
      content: SizedBox(
        width: 520,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: _q,
              minLines: 1,
              maxLines: 3,
              maxLength: 2000,
              decoration: InputDecoration(labelText: trn('Zusätzlicher Wunsch (optional)'), hintText: trn('z. B. kürzer, mehr zur Alarmierung'), isDense: true)),
          const Mut('Vorschlag des AI-Assistenten: bitte prüfen, bevor du ihn übernimmst. Es gehen nur die Daten dieser Ansicht an den Anbieter.', size: 12),
          const SizedBox(height: 8),
          if (_busy)
            const Mut('✨ Der AI-Assistent schreibt …')
          else if (_err != null)
            Text(_err!, style: const TextStyle(color: accRed))
          else if (r != null) ...[
            SelectableText(js(r['text']).replaceAll(RegExp(r'\*\*([^*\n]+)\*\*'), r'$1').replaceAllMapped(RegExp(r'^#{1,6}\s*', multiLine: true), (_) => '')),
            const SizedBox(height: 6),
            Mut(_meta(r), size: 12),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => _ask(true), child: const Text('↻ Neu')),
        TextButton(
            onPressed: r == null || _busy
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: js(r['text'])));
                    widget.s.toast('In die Zwischenablage kopiert.');
                  },
            child: const Text('Kopieren')),
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Schliessen')),
      ],
    );
  }
}
