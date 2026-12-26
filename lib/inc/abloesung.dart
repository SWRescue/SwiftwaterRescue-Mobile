// Ablösungsplanung der nativen Einsatz-App (SWRescue/SwiftwaterRescue#216, Gegenstück zu abloesung.ts, abloesungen-fenster.ts und
// meine-abloesung.ts der Web-App): eigene Meldung «Ich brauche eine Ablösung» und Fenster «Ablösungen» der Einsatzleitung.
// Den Stand rechnet der Server. Er liefert ihn nur der Einsatzleitung und der Person selbst: participants[].abl = {st, since, due, pause,
// wish, by, by_name, by_eta, ok, tasks, over, shift_to}, dazu lp (Leitungsposten) und rl (Spezialrolle mit Leitungsrechten).
import 'package:flutter/material.dart' hide Text;

import 'ctx.dart';
import 'ausbildungen.dart';
import 'raenge.dart';
import 'store.dart';
import 'util.dart';
import '../api.dart' show ApiError;
import '../i18n.dart';

/// Funktion «relief» des Einsatztyps an und Einsatz läuft. Nicht über feat(): Dort gilt eine Funktion, die ein älterer Server nicht
/// kennt, als eingeschaltet.
bool ablAn(IncStore s) => s.inc != null && s.inc!['ended_at'] == null && s.st?['features'] is Map && jb((s.st!['features'] as Map)['relief']);

/// Fenster «Ablösungen» nur für die Einsatzleitung
bool ablLeitung(IncStore s) => ablAn(s) && s.canManage;

J? ablVon(J? p) => p?['abl'] is Map ? jm(p!['abl']) : null;

/// 2 = fällig oder selbst gemeldet, 1 = bald, 0 = kein Handlungsbedarf
int ablDringend(J? a) => a == null ? 0 : (a['wish'] != null || a['st'] == 'faellig' ? 2 : (a['st'] == 'bald' ? 1 : 0));

/// Teilnehmende ohne Ausgetretene, dringendste zuerst, dann nach dem Zeitpunkt; ohne Richtwert am Schluss
List<J> ablListe(List<J> kraefte) {
  double zeit(J p) => jd(ablVon(p)?['due']) ?? double.infinity;
  return kraefte.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList()
    ..sort((a, b) {
      final d = ablDringend(ablVon(b)) - ablDringend(ablVon(a));
      if (d != 0) return d;
      final z = zeit(a).compareTo(zeit(b));
      return z != 0 ? z : js(a['name']).toLowerCase().compareTo(js(b['name']).toLowerCase());
    });
}

/// Zähler am Kartenknopf: braucht eine Entscheidung und ist noch nicht geplant
int ablOffen(List<J> kraefte) => ablListe(kraefte).where((p) => ablDringend(ablVon(p)) > 0 && ablVon(p)!['by'] == null).length;

/// Stand als Text; null ohne Aussage (kein Richtwert, noch nicht angekommen oder eine Stufe, die diese App nicht kennt)
String? ablText(J? a) {
  String? t(String vor, Object? zeit) => jn(zeit) == null ? null : '$vor ${fmtHM(jn(zeit))}';
  return switch (a?['st']) {
    'ok' => t('Ablösung um', a!['due']),
    'bald' => t('Ablösung bald:', a!['due']),
    'faellig' => t('Ablösung fällig seit', a!['due']),
    'pause' => t('In Pause seit', a!['pause']),
    'schicht' => t('Schicht endet um', a!['shift_to']),
    _ => null,
  };
}

/// Wer sonst ablösen kann: Teilnehmende, die nicht vorgeschlagen sind. Eine Spezialrolle mit Leitungsrechten ginge beim Ablösen verloren.
List<J> ablAndere(List<J> kraefte, int person, Iterable<int?> vorgeschlagen) =>
    ablListe(kraefte).where((p) => ji(p['user_id']) != person && !vorgeschlagen.contains(ji(p['user_id'])) && !jb(p['rl'])).toList()
      ..sort((a, b) => js(a['name']).toLowerCase().compareTo(js(b['name']).toLowerCase()));

/// Zeile bei der Person im Fenster «Einsatzkräfte» (Einsatzleitung): nur bei Handlungsbedarf
Widget? ablZeile(IncStore s, J p) {
  final a = ablVon(p);
  if (!ablLeitung(s) || ablDringend(a) == 0) return null;
  final t = a!['wish'] != null ? '✋ ${tr('braucht Ablösung')}' : ablText(a);
  if (t == null) return null;
  return Padding(padding: const EdgeInsets.only(top: 2), child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)));
}

/// Eigene Ablösung mit «Ich brauche eine Ablösung»: in «Mein Status», ohne Statusmeldungen als eigene Karte
class MeineAbloesung extends StatefulWidget {
  const MeineAbloesung(this.s, {super.key});
  final IncStore s;
  @override
  State<MeineAbloesung> createState() => _MeineAbloesungState();
}

class _MeineAbloesungState extends State<MeineAbloesung> {
  bool _busy = false;

  Future<void> _melden(bool an) async {
    final s = widget.s;
    setState(() => _busy = true);
    await (an ? s.act('incident/relief/wish') : s.act('incident/relief/clear', {'user_id': s.uid}));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    if (!ablAn(s) || !s.joined) return const SizedBox.shrink();
    final a = ablVon(s.participants.where((p) => ji(p['user_id']) == s.uid).firstOrNull), t = ablText(a), wunsch = jn(a?['wish']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (t != null) Mut(t),
      if (js(a?['by_name']).isNotEmpty) _Geplant(js(a!['by_name'])),
      if (wunsch != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('✋ ${tr('Der Einsatzleitung gemeldet um ${fmtHM(wunsch)}')}')),
      const SizedBox(height: 4),
      OutlinedButton(
          key: const Key('abloesung-wunsch'),
          onPressed: _busy ? null : () => _melden(wunsch == null),
          child: Text(wunsch == null ? '✋ ${tr('Ich brauche eine Ablösung')}' : 'Zurücknehmen')),
    ]);
  }
}

/// «Ablösung geplant durch …», mit Zusätzen
class _Geplant extends StatelessWidget {
  const _Geplant(this.name, [this.zusatz = const []]);
  final String name;
  final List<String> zusatz;
  @override
  Widget build(BuildContext context) => Text.rich(TextSpan(children: [
        TextSpan(text: '${tr('Ablösung geplant durch')} '),
        TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.bold)),
        if (zusatz.isNotEmpty) TextSpan(text: ' · ${zusatz.join(' · ')}'),
      ]));
}

/// Seitenfenster «Ablösungen» der Einsatzleitung
class AblPanel extends StatefulWidget {
  const AblPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<AblPanel> createState() => _AblPanelState();
}

class _AblPanelState extends State<AblPanel> {
  IncStore get s => widget.s;
  int? _person, _durch; // wer abgelöst werden soll, und durch wen
  bool _auftraege = true, _busy = false;
  final _nach = <int>{}; // zum Nachbieten ausgewählt
  J? _v; // Vorschläge des Servers zu _person
  String? _fehler;

  String _hm(Object? z) => fmtHM(jn(z));

  Future<void> _waehlen(J p) async {
    final id = ji(p['user_id']), a = ablVon(p);
    if (_person == id) {
      setState(() => _person = null);
      return;
    }
    setState(() {
      _person = id;
      _durch = ji(a?['by']);
      _auftraege = a?['by'] == null || jb(a!['tasks']);
      _v = _fehler = null;
      _nach.clear();
    });
    try {
      final v = await s.api.call('incident/relief/options', body: {'user_id': id});
      if (mounted && _person == id) setState(() => _v = v);
    } catch (e) {
      if (mounted && _person == id) setState(() => _fehler = e is ApiError ? e.message : 'Unerwarteter Fehler');
    }
  }

  Future<void> _tun(String route, J body, [String? ok]) async {
    setState(() => _busy = true);
    final r = await s.act(route, body, ok);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r != null) _person = null;
    });
  }

  Future<void> _abloesen(int id, bool jetzt) => _tun('incident/relief/set', {'user_id': id, 'by': _durch, 'now': jetzt ? 1 : 0, 'tasks': _auftraege && s.taskOn ? 1 : 0},
      jetzt ? 'Abgelöst.' : 'Ablösung geplant.');

  Future<void> _nachbieten() => _tun('incident/invite/add', {'groups': const <int>[], 'persons': _nach.toList()}, 'Nachgeboten.');

  Widget _warn(String t) => Padding(padding: const EdgeInsets.only(top: 3), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)));

  String _grund(J p) => [
        ?switch (p['why']) {
          'schicht' => tr(p['from'] == null ? 'nächste Schicht' : 'nächste Schicht ab ${_hm(p['from'])}'),
          'rolle' => tr('kennt die Rolle'),
          'faehigkeit' => tr('hat die Ausbildung'),
          _ => null, // unbekannter Grund eines neueren Servers: nie den Schlüssel zeigen
        },
        if (p['eta'] != null) tr('trifft um ${_hm(p['eta'])} ein'),
        if (p['ok'] == false) tr('trifft erst nach dem Ablauf ein'),
        if (jb(p['over'])) tr('über der Höchstdauer'),
        if (p['shift_to'] != null) tr('Schicht bis ${_hm(p['shift_to'])}'),
      ].join(' · ');

  /// Auswahl: wer ablöst, jetzt oder geplant, und wen man nachbietet
  Widget _wahl(J k) {
    final v = _v, id = ji(k['user_id'])!, a = ablVon(k);
    if (_fehler != null) return _warn(_fehler!);
    if (v == null) return const Padding(padding: EdgeInsets.all(8), child: Center(child: CircularProgressIndicator()));
    if (jb(v['lead'])) return const Mut('Einsatzleitung bitte übergeben.');
    final personen = jl(v['people']), andere = ablAndere(s.participants, id, personen.map((p) => ji(p['id'])));
    final dabei = _durch != null && ablListe(s.participants).any((p) => ji(p['user_id']) == _durch);
    final ausbildung = (v['skills'] as List? ?? const []).join(', '), frei = jl(v['avail']), nach = jl(v['invite']), einzeln = jb(v['single']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Divider(),
      if (ausbildung.isNotEmpty) Mut('${tr('Nötige Ausbildung')}: $ausbildung'),
      const Text('Ablösen durch', style: TextStyle(fontWeight: FontWeight.bold)),
      if (personen.isEmpty) const Mut('Keine passende Person frei.'),
      RadioGroup<int>(
          groupValue: _durch,
          onChanged: (x) => setState(() => _durch = x),
          child: Column(children: [
            for (final p in personen)
              if (ji(p['id']) case final int pid)
                RadioListTile<int>(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: pid,
                    title: Text(s.mitRang(pid, js(p['name']))),
                    subtitle: switch ([_grund(p), ...s.ausbildungen.von(pid)].where((x) => x.isNotEmpty)) { final l when l.isEmpty => null, final l => Text(l.join(' · ')) }),
          ])),
      if (andere.isNotEmpty)
        InputDecorator(
            decoration: InputDecoration(labelText: tr('Andere Person')),
            child: DropdownButtonHideUnderline(
                child: DropdownButton<int?>(
                    key: const Key('abloesung-andere'),
                    isExpanded: true,
                    isDense: true,
                    value: andere.any((p) => ji(p['user_id']) == _durch) ? _durch : null,
                    items: [
                      const DropdownMenuItem(value: null, child: Text('–')),
                      for (final p in andere) DropdownMenuItem(value: ji(p['user_id']), child: Text(s.mitRang(p['user_id'], js(p['name'])), overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (x) => setState(() => _durch = x)))),
      if (_durch != null)
        if (s.raenge.fehltFuer('spezialrolle', k['role_id'], _durch, s.inc?['kind_id']) case final r?) RangHinweis(rangNoetig(r)),
      if (s.ausbildungHinweis('spezialrolle', k['role_id'], _durch, s.inc?['kind_id']) case final t?) RangHinweis(t),
      if (s.taskOn)
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _auftraege,
            title: const Text('Laufende Aufträge mitgeben'),
            onChanged: (x) => setState(() => _auftraege = x == true)),
      const SizedBox(height: 6),
      Wrap(spacing: 6, runSpacing: 4, children: [
        smallBtn('Jetzt ablösen', _busy || !dabei ? null : () => _abloesen(id, true), primary: true),
        smallBtn('Planen', _busy || _durch == null ? null : () => _abloesen(id, false)),
        if (a?['by'] != null || a?['wish'] != null)
          smallBtn(a!['by'] != null ? 'Planung absagen' : 'Meldung entfernen', _busy ? null : () => _tun('incident/relief/clear', {'user_id': id})),
      ]),
      if (frei.isNotEmpty) ...[
        const SizedBox(height: 10),
        const Text('Passende nachbieten', style: TextStyle(fontWeight: FontWeight.bold)),
        for (final f in frei) Mut('nächste ${ji(f['h'])} h: ${ji(f['n'])} verfügbar'),
        if (nach.isEmpty) const Mut('Niemand Passendes verfügbar.'),
        for (final p in nach)
          if (ji(p['id']) case final int pid)
            CheckboxListTile(
                key: ValueKey('nachbieten-$pid'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                value: _nach.contains(pid),
                title: Text(js(p['name'])),
                subtitle: !jb(p['invited']) && p['shift_to'] == null
                    ? null
                    : Text([
                        if (jb(p['invited'])) tr('schon aufgeboten'),
                        if (p['shift_to'] != null) tr('Schicht bis ${_hm(p['shift_to'])}'),
                      ].join(' · ')),
                onChanged: _busy || !einzeln || jb(p['invited']) ? null : (x) => setState(() => x == true ? _nach.add(pid) : _nach.remove(pid))),
        if (nach.isNotEmpty && einzeln)
          Align(alignment: Alignment.centerLeft, child: smallBtn('Ausgewählte nachbieten', _busy || _nach.isEmpty ? null : _nachbieten)),
        if (nach.isNotEmpty && !einzeln) const Mut('Bei diesem Einsatztyp lassen sich nur Gruppen nachbieten: Reiter «Leitung», Karte «Aufgebot».'),
      ],
    ]);
  }

  Widget _karte(J k) {
    final a = ablVon(k), id = ji(k['user_id']), leitung = jb(k['lp']), rolle = js(s.roleOf(k['role_id'])?['name']), stand = ablText(a), d = ablDringend(a);
    return Card(
        key: ValueKey('abloesung-$id'),
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12), side: d == 0 ? BorderSide.none : BorderSide(color: d == 2 ? accRed : const Color(0xFFFFD23F), width: 2)),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                    child: Text.rich(TextSpan(children: [
                  TextSpan(text: '${js(k['name'])}${id == s.uid ? ' ${tr('(du)')}' : ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (s.raenge.von(id) case final r?) TextSpan(text: ' (${r.name})'),
                  if (rolle.isNotEmpty) TextSpan(text: ' · $rolle'),
                ]))),
                if (!leitung) smallBtn('Ablösen …', _busy ? null : () => _waehlen(k)),
              ]),
              ...ausbildungZeilen(k),
              if (a?['wish'] != null) _warn('✋ ${tr('Bittet seit ${_hm(a!['wish'])} um Ablösung')}'),
              Mut(stand == null ? 'Ohne Richtwert' : [tr(stand), if (a!['since'] != null) tr('im Dienst seit ${_hm(a['since'])}')].join(' · ')),
              if (leitung) const Mut('Einsatzleitung bitte übergeben.'),
              if (jb(a?['over'])) _warn('⚠ ${tr('über der Höchstdauer')}'),
              if (a?['by'] != null)
                _Geplant(js(a!['by_name']), [
                  if (a['by_eta'] != null) tr('trifft um ${_hm(a['by_eta'])} ein'),
                  if (a['ok'] == false) tr('trifft erst nach dem Ablauf ein'),
                ]),
              if (!leitung && _person == id) _wahl(k),
            ])));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PanelHead('Ablösungen', onClose: () => widget.map.openPanel(null)),
            Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
              const Mut('Richtwerte deiner Organisation, gezählt ab der Ankunft oder seit der letzten Pause. Die Entscheidung bleibt bei dir.'),
              for (final k in ablListe(s.participants)) _karte(k),
            ])),
          ]));
}
