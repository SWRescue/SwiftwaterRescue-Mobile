// Fenster «Führung» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#213, Gegenstück zu fuehrung-fenster.ts der Web-App): Führungsuhr mit
// Restzeit bis zum nächsten Lagerapport, Formular des Rapports mit Vorschlag aus der Lage und die Pendenzen, je mit den passenden Aktionen.
// Nur für die Einsatzleitung. Regeln: fuehrungsuhr_regeln.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'anfahrt_regeln.dart' show treffVorschlaege;
import 'ctx.dart';
import 'fuehrungsuhr_regeln.dart';
import 'stellen_regeln.dart' show kennung;
import 'stellen.dart' show stelleOeffnen;
import 'kontrolle.dart' show kontrolleOeffnen;
import 'pois.dart';
import 'store.dart';
import 'suchqualitaet.dart' show Suchqualitaet;
import 'suchstrecken.dart';
import 'swept.dart' show SwSeg;
import 'tasks.dart';
import 'uebergabe_regeln.dart' show ueGeraet;
import 'util.dart';

const _farben = {'dringend': Color(0xFFC62828), 'faellig': Color(0xFFFFD23F)};
const _uferName = {'l': 'linkes Ufer', 'r': 'rechtes Ufer', 'w': 'im Wasser'};
const _uferSeite = {'l': 'links', 'r': 'rechts', 'w': 'wasser'};

/// Stand vom Server; null bei älterem Server, ausgeschalteter Funktion, ohne Leitungsrechte und nach dem Einsatz
J? fuhrVon(IncStore s) => s.inc != null && s.inc!['ended_at'] == null && s.canManage && s.st?['cmd'] is Map ? jm(s.st!['cmd']) : null;

/// Angefangener Rapport. Lebt ausserhalb des Fensters: Wer zwischendurch auf die Karte schaut, verliert nichts.
class _Entwurf {
  _Entwurf(this.inc, this.felder, this.naechster);
  final int? inc;
  final Map<String, TextEditingController> felder;

  /// Minuten bis zum nächsten Rapport, 0 = keiner
  int naechster;
  bool anAlle = false;
}

/// Merker je Konto: Entwurf und die Pendenzen zum letzten Stand (die Rechnung braucht jeder Aufbau der Karte)
class _Merker {
  _Entwurf? entwurf;
  J? st;
  List<SwSeg>? segs;
  Map<String, Map<String, Suchqualitaet>>? qual;
  List<Pendenz> liste = const [];
}

final _merker = Expando<_Merker>();
_Merker _von(IncStore s) => _merker[s] ??= _Merker();

/// Pendenzen vom Server, dazu was nur das Gerät rechnet
List<Pendenz> fuhrPendenzen(IncStore s) {
  final f = fuhrVon(s);
  if (f == null) return const [];
  final m = _von(s);
  if (identical(m.st, s.st) && identical(m.segs, s.swSegs) && identical(m.qual, s.swQual)) return m.liste;
  final q = s.swQual;
  // Zwischen zwei Schichten sucht niemand
  final geraet = !s.taskOn || jb(jm(f['clock'])['rest'])
      ? const <Pendenz>[]
      : geraetependenzen(plan: s.abfPlan()?.stellen, strecken: q == null ? const [] : suchstrecken(s.swSegs, q, _schwerpunkte(s)), segs: s.swSegs, auftraege: s.tasks);
  m
    ..st = s.st
    ..segs = s.swSegs
    ..qual = q;
  return m.liste = pendGeordnet([...jl(f['items']).map(Pendenz.vomServer), ...geraet]);
}

/// {LS} und Sichtungen: Dort lohnt sich eine zweite Suche mehr
List<LatLng> _schwerpunkte(IncStore s) => [
      for (final t in s.area?.parts ?? const []) t.at,
      for (final p in s.pois)
        if (p['sym'] == 'sichtung' && !jb(p['removed'])) ...poiPts(p).take(1),
    ];

/// Nächste Markierung oder nächster fester Standort bis 300 m, damit der Abschnitt einen Namen hat
String? _stelle(IncStore s, LatLng mitte) {
  String? name;
  var nah = 300.0;
  void pruefen(J x, LatLng? p) {
    if (p == null || js(x['name']).isEmpty) return;
    final d = geoDist(mitte, p);
    if (d <= nah) (nah, name) = (d, js(x['name']));
  }

  for (final p in s.pois) {
    if (p['kind'] == 'point' && !jb(p['removed'])) pruefen(p, poiPts(p).firstOrNull);
  }
  for (final p in s.places) {
    pruefen(p, llOf(p));
  }
  return name;
}

/// Entwurf eines Auftrags zu einer Strecke: Abschnitt, Uferseite und nächster Treffpunkt
J streckenAuftrag(IncStore s, Suchstrecke x) {
  final (:linie, :meter) = streckenlinie(x.segs);
  final bei = _stelle(s, x.mitte), art = x.stufe == null ? 'Suche' : 'Zweitsuche', ufer = _uferName[x.seite]!;
  final titel = tr(bei == null ? '$art $ufer' : '$art $ufer bei $bei');
  final treff = s.anf == null
      ? null
      : treffVorschlaege([
          for (final f in s.places)
            for (final n in placeNav(f)) (name: [js(f['name']), n.note].where((x) => x.isNotEmpty).join(', '), p: LatLng(n.lat, n.lon)),
        ], linie).firstOrNull;
  return {
    'title': titel.length > 120 ? titel.substring(0, 120) : titel,
    'place': 'abschnitt',
    'line': [for (final p in linie) [p.latitude, p.longitude]],
    'len': meter,
    'side': _uferSeite[x.seite],
    'sweep': 1,
    if (treff != null) 'meet': {'lat': treff.p.latitude, 'lon': treff.p.longitude, 'name': treff.name},
  };
}

class FuehrungPanel extends StatefulWidget {
  const FuehrungPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<FuehrungPanel> createState() => _FuehrungPanelState();
}

class _FuehrungPanelState extends State<FuehrungPanel> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  Timer? _takt;
  bool _busy = false;

  /// Eigene Pendenz: Formular offen, Text und Termin
  bool _notiz = false;
  final _notizText = TextEditingController();
  num? _notizTermin;

  @override
  void initState() {
    super.initState();
    // Restzeit im Sekundentakt
    _takt = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _takt?.cancel();
    _notizText.dispose();
    super.dispose();
  }

  /// Zeit des Servers, damit alle dieselbe Restzeit sehen
  num get _jetzt => DateTime.now().millisecondsSinceEpoch / 1000 + s.wtSkew;

  Future<bool> _tun(String route, J body, [String? ok]) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final r = await s.act(route, body, ok);
    if (mounted) setState(() => _busy = false);
    return r != null;
  }

  // ---------- Führungsuhr ----------
  Widget _uhr(J u) {
    final an = jb(u['on']), ruht = jb(u['rest']), takt = ji(u['every']) ?? 20, bis = jn(u['next']), n = ji(u['n']) ?? 0;
    Future<bool> stellen(String was, [int? min]) => _tun('incident/cmd/clock', {'do': was, 'min': min});
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (ruht)
                const Text('Die Führungsuhr ruht, solange der Einsatz unterbrochen ist.')
              else if (an) ...[
                Mut('Nächster Lagerapport (alle $takt min)'),
                if (bis != null)
                  Text(restzeit(bis, _jetzt),
                      key: const Key('cmd-rest'),
                      style: TextStyle(fontSize: 36, height: 1.15, fontWeight: FontWeight.bold, fontFeatures: const [FontFeature.tabularFigures()], color: bis < _jetzt ? accRed : null)),
              ] else
                const Text('Die Führungsuhr ist aus.'),
              if (n > 0 && u['last'] != null) Mut('Lagerapport $n um ${fmtHM(jn(u['last']))}', size: 12),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                if (_entwurf == null) smallBtn('Rapport jetzt', _rapportBeginnen, primary: true, key: const Key('cmd-rapport')),
                if (!ruht && an) ...[
                  smallBtn('+ $fuhrPlusMin min', _busy ? null : () => stellen('move', fuhrPlusMin), key: const Key('cmd-plus')),
                  smallBtn('Uhr ausschalten', _busy ? null : () => stellen('off'), key: const Key('cmd-aus')),
                ],
                if (!ruht && !an)
                  for (final m in rapportTakte(takt)) smallBtn('Alle $m min', _busy ? null : () => stellen('on', m), key: Key('cmd-an-$m')),
              ]),
            ])));
  }

  // ---------- Lagerapport ----------
  _Entwurf? get _entwurf {
    final e = _von(s).entwurf;
    return e != null && e.inc == ji(s.inc?['id']) ? e : null;
  }

  void _rapportBeginnen() {
    final f = fuhrVon(s);
    if (f == null) return;
    final u = jm(f['clock']);
    final v = rapportVorschlag(
        meldung: js(s.inc?['message']),
        rettlinge: s.rescuees,
        geraet: ueGeraet(s.swSegs, null, s.seeFelder),
        auftraege: s.tasks,
        an: (a) => taskTo(s, a),
        kraefte: s.participants,
        externe: s.externals.length,
        fahrzeuge: [for (final x in s.taskVehs) js(x['name'])]);
    setState(() => _von(s).entwurf = _Entwurf(ji(s.inc?['id']), {
          for (final x in jl(f['fields']))
            if (x['id'] != feldNaechster) js(x['id']): TextEditingController(text: v[x['id']] ?? ''),
        }, jb(u['on']) ? ji(u['every']) ?? 20 : 0));
  }

  Future<void> _rapportSpeichern(J f, _Entwurf e) async {
    final u = jm(f['clock']), felder = jl(f['fields']), takt = ji(u['every']) ?? 20;
    if (!e.felder.values.any((c) => c.text.trim().isNotEmpty)) return s.toast('Der Lagerapport ist leer.', 'err');
    final ok = await _tun(
        'incident/cmd/report',
        {
          'fields': [
            for (final x in felder) {'id': x['id'], 'name': rapportFeldName(x), 'text': e.felder[x['id']]?.text.trim() ?? ''},
          ],
          // Unverändert gilt der Takt der Uhr; ohne das Feld bleibt die Uhr, wie sie ist
          'next': !felder.any((x) => x['id'] == feldNaechster) || (jb(u['on']) && e.naechster == takt) ? null : e.naechster,
          'all': e.anAlle ? 1 : 0,
          'title': '${tr('Lagerapport')} {nummer}',
        },
        'Der Lagerapport steht im Einsatzlog.');
    if (ok) _verwerfen();
  }

  void _verwerfen() {
    _von(s).entwurf = null;
    if (mounted) setState(() {});
  }

  Widget _rapport(J f, _Entwurf e) => Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Lagerapport ${(ji(jm(f['clock'])['n']) ?? 0) + 1}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            const Mut('Vorausgefüllt aus der Lage. Ergänzen, vorlesen, speichern.'),
            for (final x in jl(f['fields']))
              if (x['id'] == feldNaechster) ...[
                Padding(padding: const EdgeInsets.only(top: 10, bottom: 2), child: Mut(rapportFeldName(x))),
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final m in [...rapportTakte(ji(jm(f['clock'])['every']) ?? 20), 0])
                    ChoiceChip(key: Key('cmd-naechster-$m'), label: Text(m == 0 ? 'Keiner' : '$m min'), selected: e.naechster == m, onSelected: (_) => setState(() => e.naechster = m)),
                ]),
              ] else
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextField(
                        key: Key('cmd-feld-${x['id']}'),
                        controller: e.felder[js(x['id'])] ??= TextEditingController(),
                        maxLength: rapportFeldMax,
                        minLines: 2,
                        maxLines: 8,
                        decoration: InputDecoration(labelText: rapportFeldName(x), counterText: ''))),
            CheckboxListTile(
                key: const Key('cmd-alle'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: e.anAlle,
                onChanged: (v) => setState(() => e.anAlle = v == true),
                title: const Text('Auch als Nachricht an alle')),
            const SizedBox(height: 4),
            FilledButton(
                key: const Key('cmd-speichern'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: _busy ? null : () => _rapportSpeichern(f, e),
                child: const Text('Speichern und ins Log')),
            TextButton(onPressed: _busy ? null : _verwerfen, child: const Text('Abbrechen')),
          ])));

  // ---------- Pendenzen ----------
  void _zeigen(List<LatLng> pts) {
    if (pts.isEmpty) return;
    map.follow(null);
    pts.length == 1 ? map.centerOn(pts.first) : map.fitPts(pts);
    if (MediaQuery.sizeOf(context).width < 760) map.openPanel(null); // am Handy deckt das Fenster die Karte ab
  }

  void _schreiben(Pendenz p) {
    s.msgAn = ji(p.personen.firstOrNull?['id']);
    map.openPanel('msgs');
  }

  /// Fenster einer Pendenz öffnen, beim Hochwasser gleich bei der Stelle, dem Gebiet oder dem Pegelpunkt
  void _oeffnen(Pendenz p, String fenster) {
    J? mit(List<J> l) => l.where((x) => p.bezug != null && kennung(x['id']) == p.bezug).firstOrNull;
    switch (p.art) {
      case 'stelle_sofort' || 'nachfragen':
        if (mit(s.stellen) case final x?) return stelleOeffnen(s, map, js(x['id']));
      case 'kontrolle_nochmals':
        if (mit(s.kontrollgebiete) case final x?) return kontrolleOeffnen(s, map, js(x['id']));
      case 'pegel_ablesung':
        s.hwWahl
          ..hw = 'pegel'
          ..punkt = mit(s.pegelpunkte)?['id'] as String?;
    }
    map.openPanel(fenster);
  }

  List<Widget> _knoepfe(Pendenz p) {
    final auftrag = p.bezug == null ? null : s.tasks.where((a) => ji(a['id']) == p.bezug).firstOrNull;
    void umteilen(J a) => unawaited(taskEdit(context, s, map, a));
    Widget k(String was, String t, VoidCallback f, {bool primary = false}) => smallBtn(t, _busy ? null : f, primary: primary, key: Key('pend-$was-${p.id}'));
    final x = p.strecke, fenster = pendFenster(p);
    // Laufender Auftrag mit dem gesperrten Fahrzeug: Dort lässt sich ein Ersatz wählen
    final mitFahrzeug = p.art != 'fahrzeug' ? null : s.tasks.where((a) => taskRuns(a) && (a['vehs'] as List? ?? const []).any((v) => ji(v) == p.bezug)).firstOrNull;
    return [
      for (final m in p.personen)
        if (s.participants.where((y) => ji(y['user_id']) == ji(m['id'])).firstOrNull case final J q)
          if (telBtn(s, q) case final Widget b) ...[if (p.personen.length > 1) Text(js(m['name']), style: const TextStyle(fontSize: 12)), b],
      ...switch (p.art) {
        'auftrag_offen' => [
            k('erneut', 'Erneut senden', () => _tun('incident/task/status', {'id': p.bezug, 'action': 'erinnern'}, 'Erinnerung gesendet.')),
            if (auftrag != null) ...[
              k('umteilen', 'Umteilen', () => umteilen(auftrag)),
              if (taskPts(s, auftrag) case final pts when pts.isNotEmpty) k('zeigen', 'Zeigen', () => _zeigen(pts)),
            ],
          ],
        'bereit_bis' => [if (auftrag != null) k('umteilen', 'Umteilen oder Frist ändern', () => umteilen(auftrag))],
        'antwort' => [
            k('erneut', 'Erneut senden', () => _tun('incident/message/answer', {'id': p.bezug}, 'Nachricht erneut gesendet.')),
            k('genuegt', 'Antwort erhalten', () => _tun('incident/message/answer', {'id': p.bezug, 'done': 1})),
          ],
        'an_leitung' => [if (s.feat('msg')) k('antworten', 'Antworten', () => _schreiben(p), primary: true)],
        'lebenszeichen' || 'verbindung' || 'eintreffen' => [if (s.feat('msg')) k('nachricht', 'Nachricht', () => _schreiben(p))],
        'fahrzeug' => [if (mitFahrzeug != null) k('ersatz', 'Ersatz wählen', () => umteilen(mitFahrzeug))],
        'notiz' => [
            k('erledigt', 'Erledigt', () => _tun('incident/cmd/note/set', {'id': p.bezug, 'done': 1}), primary: true),
            k('plus', '+ $notizPlusMin min', () => _tun('incident/cmd/note/set', {'id': p.bezug, 'due': notizVerschoben(p.faellig, _jetzt)})),
          ],
        _ => const <Widget>[],
      },
      if (x != null) ...[
        k('auftrag', x.stufe == null ? 'Auftrag: Suche' : 'Auftrag: Zweitsuche', () => unawaited(taskEdit(context, s, map, null, streckenAuftrag(s, x), 'cmd'))),
        k('zeigen', 'Zeigen', () => _zeigen(streckenlinie(x.segs).linie)),
      ],
      if (fenster != null) k('fenster', fenster.$2, () => _oeffnen(p, fenster.$1)),
    ];
  }

  Widget _karte(Pendenz p) {
    final t = Theme.of(context), detail = pendDetail(p), wer = pendPersonen(p), knoepfe = _knoepfe(p);
    Widget klein(String x) => Padding(padding: const EdgeInsets.only(top: 3), child: Text(x, style: TextStyle(fontSize: 12, color: t.colorScheme.onSurfaceVariant)));
    return Card(
        key: ValueKey('pend-${p.id}'),
        margin: const EdgeInsets.symmetric(vertical: 4),
        clipBehavior: Clip.antiAlias,
        child: Container(
            decoration: BoxDecoration(border: Border(left: BorderSide(color: _farben[p.stufe] ?? const Color(0xFF64748B), width: 6))),
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(pendTitel(p), style: const TextStyle(fontWeight: FontWeight.bold))),
                const SizedBox(width: 8),
                Text(pendMarke(p, _jetzt), style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
              ]),
              if (detail.isNotEmpty) klein(detail),
              if (wer.isNotEmpty) klein(wer),
              if (knoepfe.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: knoepfe)),
            ])));
  }

  // ---------- eigene Pendenz ----------
  Future<void> _notizSpeichern() async {
    final t = _notizText.text.trim();
    if (t.isEmpty) return;
    if (!await _tun('incident/cmd/note', {'text': t, 'due': _notizTermin}) || !mounted) return;
    _notizZu();
  }

  void _notizZu() => setState(() {
        _notiz = false;
        _notizText.clear();
        _notizTermin = null;
      });

  Widget _notizForm() => Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
                key: const Key('cmd-notiz-text'),
                controller: _notizText,
                autofocus: true,
                maxLength: notizMax,
                minLines: 1,
                maxLines: 4,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(labelText: tr('Woran willst du denken?'))),
            const Mut('Erinnern um (freiwillig)'),
            const SizedBox(height: 2),
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (_notizTermin != null) Text(fmtHM(_notizTermin), key: const Key('cmd-notiz-termin'), style: const TextStyle(fontWeight: FontWeight.bold)),
              for (final m in const [10, 30, 60]) smallBtn('in $m min', () => setState(() => _notizTermin = _jetzt + m * 60)),
              smallBtn('Uhrzeit wählen', () async {
                final t = await showTimePicker(context: context, initialTime: TimeOfDay.now());
                if (t != null && mounted) setState(() => _notizTermin = notizTermin(t.hour, t.minute, DateTime.now()).millisecondsSinceEpoch / 1000);
              }),
              if (_notizTermin != null) smallBtn('Entfernen', () => setState(() => _notizTermin = null)),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              FilledButton(key: const Key('cmd-notiz-speichern'), onPressed: _busy || _notizText.text.trim().isEmpty ? null : _notizSpeichern, child: const Text('Speichern')),
              TextButton(onPressed: _notizZu, child: const Text('Abbrechen')),
            ]),
          ])));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final f = fuhrVon(s), head = PanelHead('Führung', onClose: () => map.openPanel(null));
        if (f == null) return Column(children: [head]);
        final l = fuhrPendenzen(s), e = _entwurf;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head,
          // SingleChildScrollView statt ListView: Eingaben ausserhalb des Bildes behalten den Fokus
          Expanded(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _uhr(jm(f['clock'])),
                    if (e != null) _rapport(f, e),
                    Padding(padding: const EdgeInsets.only(top: 10, bottom: 2), child: Text('Pendenzen (${l.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
                    if (l.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Mut('Nichts liegen geblieben.')),
                    for (final p in l) _karte(p),
                    const SizedBox(height: 6),
                    if (_notiz) _notizForm() else OutlinedButton(key: const Key('cmd-notiz'), onPressed: () => setState(() => _notiz = true), child: const Text('+ Pendenz notieren')),
                  ]))),
        ]);
      });
}
