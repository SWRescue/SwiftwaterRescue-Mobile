// Stellvertretung (nur neuer Server, nicht im Demo; SWRescue/SwiftwaterRescue#410): Wer für Fahrzeuge, Materialkategorien oder
// Budgetpositionen verantwortlich ist, wählt beim Erfassen der Abwesenheit eine Vertretung. Die gefragte Person sagt im Profil oder nach dem
// Antippen der Meldung zu oder ab. Eine Vertretung gilt erst mit der Zusage und nur in dieser Organisation. Das Gegenstück in der Web-App
// heisst «Stellvertretung»; die Seite für die ganze Organisation gibt es nur dort. Routen stellvertretung und stellvertretung/antwort der Brücke.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show stellvertretungStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';
import 'verfuegbarkeit.dart' show anfrageZeit;

const _fett = TextStyle(fontWeight: FontWeight.bold);
const _stand = {'angefragt': 'Angefragt', 'zugesagt': 'Zugesagt', 'abgelehnt': 'Abgelehnt'};
const _art = {'freigegeben': 'Genehmigt', 'abgelehnt': 'Abgelehnt', 'erledigt': 'Erledigt', 'bearbeitet': 'Bearbeitet'};
const _bereich = {
  'fahrzeuge': ('Fahrzeug', 'Fahrzeuge'),
  'material': ('Materialkategorie', 'Materialkategorien'),
  'budget': ('Budgetposition', 'Budgetpositionen'),
};

/// Verantwortung in Worten, schon übersetzt: «4 Materialkategorien, Fahrzeug Raft 7»
String umfangText(List<J> umfang) => [
      for (final b in umfang)
        if ((b['namen'] as List? ?? const [], _bereich[js(b['bereich'])]) case (final namen, (final eins, final viele)) when namen.isNotEmpty)
          namen.length == 1 ? '${tr(eins)} ${namen.single}' : '${namen.length} ${tr(viele)}',
    ].join(', ');

/// Zeitraum der Abwesenheit, schon übersetzt; ständige Vertretungen gelten bei jeder
String vertretungZeit(J x) {
  if (x['abwesenheitId'] == null) return tr('Ständig');
  String zeit(Object? iso) => anfrageZeit(DateTime.parse(js(iso)).toLocal());
  return '${x['von'] == null ? '' : zeit(x['von'])} – ${x['bis'] == null ? tr('bis auf Weiteres') : zeit(x['bis'])}';
}

/// Offene Punkte, die bis zur Rückkehr fällig werden oder einen Entscheid brauchen (ohne Frist)
int faelligBis(List<dynamic> fristen, DateTime? bis) {
  String z(int n) => n.toString().padLeft(2, '0');
  final ende = bis == null ? null : '${bis.year}-${z(bis.month)}-${z(bis.day)}';
  return fristen.where((f) => f == null || ende == null || '$f'.compareTo(ende) <= 0).length;
}

Future<J?> stellvertretungenLaden(Api api) async {
  try {
    return await api.call('stellvertretung');
  } on ApiError catch (e) {
    if (e.status == 404 || e.status == 501) return null; // älterer Server
    rethrow;
  }
}

/// Stand einer Anfrage als Kennzeichnung
class VertretungStand extends StatelessWidget {
  const VertretungStand(this.stand, {super.key});
  final String stand;
  @override
  Widget build(BuildContext context) =>
      Chip2(_stand[stand] ?? stand, color: switch (stand) { 'zugesagt' => okGreen, 'abgelehnt' => accRed, _ => null }, fg: stand == 'angefragt' ? null : Colors.white);
}

/// «Wer vertritt dich?» beim Erfassen der eigenen Abwesenheit: nur für Personen mit Verantwortung, und freiwillig
class VertretungWunsch extends StatefulWidget {
  const VertretungWunsch({super.key, required this.api, required this.onWunsch, this.abwesenheitId, this.bis});
  final Api api;

  /// Wunsch zum Speichern; null, solange die Frage nicht gestellt ist. Dann bleibt es auf dem Server beim Bisherigen.
  final void Function(J? wunsch) onWunsch;

  /// bestehende Abwesenheit, für die schon jemand angefragt sein kann
  final String? abwesenheitId;
  final DateTime? bis;
  @override
  State<VertretungWunsch> createState() => _VertretungWunschState();
}

class _VertretungWunschState extends State<VertretungWunsch> {
  J? _d;
  bool _laedt = true, _nurFaelliges = true;
  String? _err;
  String _wahl = '';

  List<J> get _verantwortung => jl(_d?['verantwortung']);
  J? get _bisher => widget.abwesenheitId == null ? null : jl(_d?['meine']).where((x) => x['abwesenheitId'] == widget.abwesenheitId).firstOrNull;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    setState(() => (_laedt = true, _err = null));
    try {
      final d = await stellvertretungenLaden(widget.api);
      if (!mounted) return;
      setState(() {
        _d = d;
        if (_bisher case final b?) {
          _wahl = js(b['vertretungId']);
          _nurFaelliges = jb(b['nurFaelliges']);
        }
      });
      _melden();
    } catch (e) {
      if (mounted) setState(() => _err = fehlerText(e));
    } finally {
      if (mounted) setState(() => _laedt = false);
    }
  }

  void _melden() => widget.onWunsch(_verantwortung.isEmpty ? null : {'kontoId': _wahl.isEmpty ? null : _wahl, 'nurFaelliges': _nurFaelliges});

  @override
  Widget build(BuildContext context) {
    if (_err != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Die Frage nach einer Vertretung konnte nicht geladen werden.', style: TextStyle(color: accRed)),
        Text(_err!, style: const TextStyle(color: accRed)),
        smallBtn('Erneut versuchen', _laden),
      ]);
    }
    if (_laedt) return const Mut('Wird geladen …');
    final d = _d;
    if (d == null) return const SizedBox.shrink();
    if (_verantwortung.isEmpty) {
      return const Mut('Du bist zurzeit für kein Fahrzeug, keine Materialkategorie und keine Budgetposition verantwortlich. Darum braucht es hier keine Vertretung.', size: 12);
    }
    final kandidaten = jl(d['kandidaten']), bisher = _bisher;
    final kandidat = kandidaten.where((k) => k['kontoId'] == _wahl).firstOrNull;
    final bereiche = kandidat?['bereiche'] as List? ?? const [];
    final fehlend = kandidat == null ? const <J>[] : _verantwortung.where((v) => !bereiche.contains(v['bereich'])).toList();
    final staendig = _wahl.isNotEmpty ? null : jl(d['meine']).where((x) => x['abwesenheitId'] == null && x['stand'] == 'zugesagt').firstOrNull;
    final n = faelligBis(d['fristen'] as List? ?? const [], widget.bis);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: const Text('Wer vertritt dich?', style: _fett)),
      const SizedBox(height: 4),
      const Mut('Du bist verantwortlich für:'),
      m.Text(umfangText(_verantwortung)),
      if (n > 0) Mut(n == 1 ? 'In dieser Zeit ist ein Punkt fällig.' : 'In dieser Zeit sind $n Punkte fällig.'),
      const SizedBox(height: 6),
      DropdownButtonFormField<String>(
          key: const Key('vertretung-wahl'),
          initialValue: _wahl,
          isExpanded: true,
          decoration: InputDecoration(labelText: trn('Vertretung')),
          items: [
            const DropdownMenuItem(value: '', child: Text('Niemand')),
            for (final k in kandidaten) DropdownMenuItem(value: js(k['kontoId']), child: m.Text(js(k['name']), overflow: TextOverflow.ellipsis)),
            // Wer inzwischen nicht mehr wählbar ist, bleibt sichtbar; der Server sagt beim Speichern, warum es nicht geht
            if (bisher != null && kandidaten.every((k) => k['kontoId'] != bisher['vertretungId']))
              DropdownMenuItem(value: js(bisher['vertretungId']), child: m.Text(js(bisher['vertretung']), overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) {
            setState(() => _wahl = v ?? '');
            _melden();
          }),
      if (staendig != null) ...[
        const SizedBox(height: 6),
        const Mut('Ohne eigene Wahl springt deine ständige Vertretung ein:', size: 12),
        m.Text(js(staendig['vertretung'])),
      ],
      if (_wahl.isNotEmpty) ...[
        if (fehlend.isNotEmpty) ...[
          const SizedBox(height: 6),
          const Mut('Diese Person kann nicht übernehmen:', size: 12),
          m.Text(umfangText(fehlend)),
        ],
        CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _nurFaelliges,
            title: const Text('Nur, was fällig wird oder einen Entscheid braucht'),
            onChanged: (v) {
              setState(() => _nurFaelliges = v ?? true);
              _melden();
            }),
        const Mut('Die Person wird angefragt und kann ablehnen. Warum du abwesend bist, steht nicht in der Anfrage.', size: 12),
      ],
    ]);
  }
}

/// «Ich vertrete»: Anfragen beantworten und Zusagen zurücknehmen. Im Profil ohne Vertretung unsichtbar; auf der eigenen Seite dazu, wer mich
/// vertritt und was in meiner Abwesenheit erledigt wurde.
class Stellvertretungen extends StatefulWidget {
  const Stellvertretungen({super.key, required this.s, this.seite = false});
  final IncStore s;
  final bool seite;
  @override
  State<Stellvertretungen> createState() => _StellvertretungenState();
}

class _StellvertretungenState extends State<Stellvertretungen> {
  late final AppLifecycleListener _leben;
  J? _d;
  bool _geladen = false, _laeuft = false;
  String? _ladefehler;
  (String text, bool fehler)? _meldung;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    stellvertretungStand.addListener(_laden);
    _leben = AppLifecycleListener(onResume: _laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    stellvertretungStand.removeListener(_laden);
    _leben.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final d = await stellvertretungenLaden(widget.s.api);
      if (mounted && lauf == _lauf) setState(() => (_d = d, _geladen = true, _ladefehler = null));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _ladefehler = fehlerText(e));
    }
  }

  Future<void> _antworten(J x, bool zusage) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _meldung = null));
    try {
      await widget.s.api.call('stellvertretung/antwort', body: {'id': x['id'], 'zusage': zusage});
      if (mounted) setState(() => _meldung = (zusage ? 'Vertretung zugesagt.' : 'Vertretung abgelehnt.', false));
      stellvertretungStand.value++; // lädt hier und an jeder anderen offenen Stelle neu
    } catch (e) {
      if (mounted) setState(() => _meldung = (fehlerText(e), true));
      if (e is ApiError && !e.offline) await _laden(); // z. B. inzwischen jemand anderes gewählt
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _zuruecknehmen(J x) async {
    if (await confirmDlg(context, 'Zusage zurücknehmen? Die Person braucht dann eine andere Vertretung.', ok: 'Zurücknehmen', danger: true) && mounted) await _antworten(x, false);
  }

  Widget _zeile(J x, String name, {bool aktiv = false, List<Widget> mehr = const []}) => Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
      decoration: BoxDecoration(border: Border(left: BorderSide(color: aktiv ? accRed : Theme.of(context).colorScheme.outlineVariant, width: 4))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [m.Text(name, style: _fett), VertretungStand(js(x['stand']))]),
        m.Text(vertretungZeit(x)),
        m.Text(umfangText(jl(x['umfang']))),
        ...mehr,
      ]));

  Widget _ichVertrete(J x) {
    final offen = ji(x['offen']) ?? 0, angefragt = x['stand'] == 'angefragt';
    return KeyedSubtree(
        key: ValueKey('vertrete-${x['id']}'),
        child: _zeile(x, js(x['name']), aktiv: angefragt || jb(x['laufend']), mehr: [
          if (angefragt) ...[
            Mut(jb(x['nurFaelliges']) ? 'Du erhältst nur, was fällig wird oder einen Entscheid braucht.' : 'Du erhältst alle offenen Punkte dieser Bereiche.', size: 12),
            const Mut('Rechte aus Rollen gehen nicht über.', size: 12),
          ],
          const SizedBox(height: 4),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (angefragt) ...[
              FilledButton(onPressed: _laeuft ? null : () => _antworten(x, true), child: const Text('Ich übernehme')),
              OutlinedButton(onPressed: _laeuft ? null : () => _antworten(x, false), child: const Text('Ablehnen')),
            ] else ...[
              if (jb(x['laufend']) && offen > 0)
                FilledButton(onPressed: () => openWeb(context, widget.s, 'ziel.html#zu-erledigen'), child: Text(offen == 1 ? '1 Punkt offen' : '$offen Punkte offen')),
              OutlinedButton(onPressed: _laeuft ? null : () => _zuruecknehmen(x), child: const Text('Zusage zurücknehmen')),
            ],
          ]),
        ]));
  }

  Widget _erledigt(J x) {
    final zeit = DateTime.tryParse(js(x['zeit']))?.toLocal(), person = js(x['person']), ziel = js(x['ziel']);
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: m.Text(js(x['text'])),
        subtitle: m.Text([tr(_art[js(x['art'])] ?? js(x['art'])), if (zeit != null) anfrageZeit(zeit), if (person.isNotEmpty) person].join(' · ')),
        trailing: ziel.isEmpty ? null : const Icon(Icons.chevron_right),
        onTap: ziel.isEmpty ? null : () => openWeb(context, widget.s, 'ziel.html#$ziel'));
  }

  @override
  Widget build(BuildContext context) {
    final fuer = jl(_d?['fuer']), meine = jl(_d?['meine']), erledigt = jl(_d?['erledigt']), meldung = _meldung, seite = widget.seite;
    if (!seite && fuer.isEmpty && meldung == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MCard(title: 'Ich vertrete', children: [
        if (meldung != null) Text(meldung.$1, style: TextStyle(color: meldung.$2 ? accRed : okGreen, fontWeight: FontWeight.bold)),
        if (_ladefehler != null) ...[
          Text(_ladefehler!, style: const TextStyle(color: accRed)),
          Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
        ] else if (!_geladen)
          const Mut('Wird geladen …')
        else if (fuer.isEmpty)
          const Mut('Du vertrittst niemanden.'),
        ...fuer.map(_ichVertrete),
      ]),
      if (seite && (meine.isNotEmpty || jl(_d?['verantwortung']).isNotEmpty))
        MCard(title: 'Mich vertritt', children: [
          if (meine.isEmpty) const Mut('Niemand. Du wählst eine Vertretung, wenn du dich abwesend meldest.'),
          ...meine.map((x) => _zeile(x, js(x['vertretung']), aktiv: jb(x['laufend']))),
        ]),
      if (seite && erledigt.isNotEmpty) MCard(title: 'Für mich erledigt (letzte 30 Tage)', children: erledigt.map(_erledigt).toList()),
    ]);
  }
}

/// Seite nach dem Antippen der Meldung oder des Eintrags an der Glocke
class StellvertretungSeite extends StatefulWidget {
  const StellvertretungSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einem weiteren Hinweis nur neu laden
  static IncStore? offen;
  @override
  State<StellvertretungSeite> createState() => _StellvertretungSeiteState();
}

class _StellvertretungSeiteState extends State<StellvertretungSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;

  @override
  void initState() {
    super.initState();
    StellvertretungSeite.offen = store;
  }

  @override
  void dispose() {
    if (identical(StellvertretungSeite.offen, store)) StellvertretungSeite.offen = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Stellvertretungen')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [Stellvertretungen(s: store, seite: true)])));
}
