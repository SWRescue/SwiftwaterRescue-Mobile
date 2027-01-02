// «Terminumfragen» (nur neuer Server mit dem Modul «Planungen», nicht im Demo; SWRescue/SwiftwaterRescue#411): offene Umfragen, zu denen die
// Person gefragt ist, mit «Ja», «Wenn nötig» oder «Nein» je Termin. Erstellen, vergleichen und festlegen bleibt in der Web-App.
// Routen terminumfragen und terminumfragen/antwort der Brücke (Form der neuen API).
// MCard (ctx.dart) zeigt «buttons» unter «children»; die Reihenfolge der Argumente folgt der Anzeige.
// ignore_for_file: sort_child_properties_last
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart' show ApiError;
import '../i18n.dart';
import '../monitor.dart' show umfrageStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const _titel = 'Offene Terminumfragen';
const _antworten = {'ja': 'Ja', 'wenn_noetig': 'Wenn nötig', 'nein': 'Nein'};
const _wt = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

/// So viele Umfragen stehen auf der Karte im Menü.
const _hoechstens = 3;

String _z2(int n) => n.toString().padLeft(2, '0');
DateTime _zeit(Object? iso) => DateTime.parse(js(iso)).toLocal();
String _uhr(DateTime d) => '${_z2(d.hour)}:${_z2(d.minute)}';
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
String _tag(DateTime d) => '${tr(_wt[d.weekday - 1])} ${_datum(d)}';

/// «08:00 – 12:00»; endet er an einem anderen Tag, steht dieser dabei
String _spanne(J t) {
  final von = _zeit(t['von']), bis = _zeit(t['bis']);
  return '${_uhr(von)} – ${DateUtils.isSameDay(von, bis) ? '' : '${_tag(bis)} '}${_uhr(bis)}';
}

String _schluss(J u) {
  final d = _zeit(u['schluss']);
  return tr(jb(u['offen']) ? 'offen bis {0}' : 'geschlossen seit {0}').replaceAll('{0}', '${_datum(d)} ${_uhr(d)}');
}

/// Was vorgewählt ist: die bisherige Antwort, bei Abwesenheit «Nein»
Map<String, String> umfrageVorwahl(J u) => {
      for (final t in jl(u['termine']))
        if (js(t['antwort']).isNotEmpty) js(t['id']): js(t['antwort']) else if (jb(t['abwesend'])) js(t['id']): 'nein',
    };

/// Ein älterer Server oder einer ohne das Modul kennt keine Umfragen: wie keine
Future<List<J>> _abfragen(IncStore s) async {
  try {
    return jl((await s.api.call('terminumfragen'))['data']);
  } on ApiError catch (e) {
    if (e.status == 404 || e.status == 501 || e.code == 'lizenz.modul_fehlt') return const [];
    rethrow;
  }
}

class _Stand extends StatelessWidget {
  const _Stand(this.u);
  final J u;
  @override
  Widget build(BuildContext context) {
    final n = jl(u['termine']).length;
    return Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Mut('${n == 1 ? tr('1 Termin') : tr('{0} Termine').replaceAll('{0}', '$n')} · ${_schluss(u)}'),
      if (jb(u['offen'])) jb(u['beantwortet']) ? const Chip2('beantwortet', color: okGreen) : const Chip2('Antwort fehlt', color: accOrange),
    ]);
  }
}

/// Karte im Menü ohne Einsatz, solange sich noch antworten lässt; sonst steht hier nichts
class TerminumfragenKarte extends StatefulWidget {
  const TerminumfragenKarte({super.key, required this.s});
  final IncStore s;
  @override
  State<TerminumfragenKarte> createState() => _TerminumfragenKarteState();
}

class _TerminumfragenKarteState extends State<TerminumfragenKarte> {
  IncStore get s => widget.s;
  List<J> _offen = const [];

  @override
  void initState() {
    super.initState();
    umfrageStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    umfrageStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    if (!s.api.neu || s.demo || !s.modul('planungen')) return;
    try {
      final l = (await _abfragen(s)).where((u) => jb(u['offen'])).toList();
      if (mounted) setState(() => _offen = l);
    } catch (_) {} // kein Netz: es bleibt beim letzten Stand
  }

  @override
  Widget build(BuildContext context) => _offen.isEmpty
      ? const SizedBox.shrink()
      : MCard(title: '${tr(_titel)} (${_offen.length})', children: [
          for (final u in _offen.take(_hoechstens))
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  // Titel ist Inhalt der Organisation und wird nicht übersetzt
                  m.Text(js(u['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
                  _Stand(u),
                ])),
        ], buttons: [
          OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TerminumfragenSeite(s: s))), child: const Text('Ansehen und antworten')),
        ]);
}

/// Liste der offenen Umfragen; auch nach dem Antippen des Hinweises
class TerminumfragenSeite extends StatefulWidget {
  const TerminumfragenSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einem weiteren Hinweis nur neu laden
  static IncStore? offen;
  @override
  State<TerminumfragenSeite> createState() => _TerminumfragenSeiteState();
}

class _TerminumfragenSeiteState extends State<TerminumfragenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  List<J>? _liste;
  String? _err;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    TerminumfragenSeite.offen = store;
    umfrageStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(TerminumfragenSeite.offen, store)) TerminumfragenSeite.offen = null;
    umfrageStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = await _abfragen(store);
      if (mounted && lauf == _lauf) setState(() => (_liste = l, _err = null));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  Widget _eintrag(J u) => Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
          key: ValueKey('umfrage-${u['id']}'),
          title: m.Text(js(u['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: _Stand(u)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TerminumfrageSeite(s: store, umfrage: u)))));

  @override
  Widget build(BuildContext context) {
    final l = _liste;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel)),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (_err != null) ...[
                    Text(_err!, style: const TextStyle(color: accRed)),
                    Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                  ] else if (l == null)
                    const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                  if (l != null) ...[
                    if (l.isEmpty) const Mut('Zurzeit gibt es keine offene Terminumfrage für dich.'),
                    for (final u in l) _eintrag(u),
                  ],
                ]))));
  }
}

/// Eine Umfrage mit der eigenen Antwort zu jedem Termin
class TerminumfrageSeite extends StatefulWidget {
  const TerminumfrageSeite({super.key, required this.s, required this.umfrage});
  final IncStore s;
  final J umfrage;
  @override
  State<TerminumfrageSeite> createState() => _TerminumfrageSeiteState();
}

class _TerminumfrageSeiteState extends State<TerminumfrageSeite> with AlarmSchliesst {
  /// Umfrage und Wahl, die ein Alarm nicht verlieren darf; nur im Arbeitsspeicher
  static final _gemerkt = Expando<(String, Map<String, String>)>();

  @override
  IncStore get store => widget.s;

  /// null = inzwischen abgeschlossen oder nicht mehr gefragt
  late J? _u = widget.umfrage;

  /// Nur was die Person selbst angetippt hat; der Rest ist vorgewählt
  final _selbst = <String, String>{};
  bool _laeuft = false, _fehlt = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    if (_gemerkt[store] case final g? when g.$1 == js(widget.umfrage['id'])) {
      _gemerkt[store] = null;
      _selbst.addAll(g.$2);
    }
  }

  @override
  void dispose() {
    if (store.alarm != null && _selbst.isNotEmpty) _gemerkt[store] = (js(widget.umfrage['id']), _selbst);
    super.dispose();
  }

  Map<String, String> _wahl(J u) => {...umfrageVorwahl(u), ..._selbst};

  Future<void> _senden(J u) async {
    final wahl = _wahl(u), termine = jl(u['termine']);
    if (termine.any((t) => wahl[js(t['id'])] == null)) return setState(() => _fehlt = true);
    setState(() => (_laeuft = true, _fehler = null));
    try {
      await store.api.call('terminumfragen/antwort', body: {
        'id': u['id'],
        'antworten': [for (final t in termine) {'terminId': t['id'], 'antwort': wahl[js(t['id'])]}],
      });
      umfrageStand.value++;
      if (!mounted) {
        _gemerkt[store] = null; // ein Alarm schloss die Seite während des Sendens; angekommen ist es trotzdem
        return;
      }
      hinweis(context, 'Deine Antwort ist gespeichert. Bis zum Schluss kannst du sie ändern.');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _fehler = fehlerText(e));
      if (e is ApiError && !e.offline) await _nachfuehren();
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  /// Der Server lehnte ab, z. B. weil die Leitung einen Termin verschoben hat: neuen Stand zeigen, die Wahl zu den übrigen Terminen bleibt.
  Future<void> _nachfuehren() async {
    umfrageStand.value++;
    try {
      final l = await _abfragen(store);
      if (!mounted) return;
      setState(() {
        _u = l.where((u) => u['id'] == widget.umfrage['id']).firstOrNull;
        final da = {for (final t in jl(_u?['termine'])) js(t['id'])};
        _selbst.removeWhere((id, _) => !da.contains(id));
      });
    } catch (_) {} // der Fehler des Sendens steht schon da
  }

  Widget _termin(J u, J t, String? wahl) {
    final id = js(t['id']), ja = ji(t['ja']) ?? 0, notfalls = ji(t['wennNoetig']) ?? 0, nein = ji(t['nein']) ?? 0;
    final stand = tr('{0} Ja, {1} Wenn nötig').replaceAll('{0}', '$ja').replaceAll('{1}', '$notfalls');
    return MCard(key: ValueKey('termin-$id'), children: [
      Text(_tag(_zeit(t['von'])), style: const TextStyle(fontWeight: FontWeight.bold)),
      Mut(_spanne(t)),
      const SizedBox(height: 4),
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final a in _antworten.entries)
          ChoiceChip(
              key: ValueKey('${a.key}-$id'),
              label: Text(a.value),
              labelStyle: const TextStyle(fontSize: 16),
              materialTapTargetSize: MaterialTapTargetSize.padded,
              selected: wahl == a.key,
              onSelected: !jb(u['offen']) || _laeuft ? null : (_) => setState(() => (_selbst[id] = a.key, _fehlt = false))),
      ]),
      if (jb(t['abwesend'])) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Du bist dann abwesend.', style: TextStyle(color: accOrange))),
      if (ja + notfalls + nein > 0)
        if (jb(u['namenSichtbar']))
          ExpansionTile(
              key: ValueKey('namen-$id'),
              tilePadding: EdgeInsets.zero,
              dense: true,
              shape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              expandedAlignment: Alignment.centerLeft,
              title: Mut(stand),
              children: [
                for (final (k, feld) in const [('ja', 'jaNamen'), ('wenn_noetig', 'wennNoetigNamen'), ('nein', 'neinNamen')])
                  if (t[feld] case final List n when n.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(bottom: 4), child: m.Text('${tr(_antworten[k]!)}: ${n.join(', ')}')),
              ])
        else
          Padding(padding: const EdgeInsets.only(top: 4), child: Mut(stand)),
    ]);
  }

  List<Widget> _inhalt(J u) {
    final t = Theme.of(context), wahl = _wahl(u), von = js(u['von']), ort = js(u['ort']);
    return [
      // Titel, Ort und Namen sind Inhalte der Organisation und werden nicht übersetzt
      m.Text(js(u['titel']), style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
      if (von.isNotEmpty) m.Text('${tr('Umfrage von')} $von'),
      if (ort.isNotEmpty) m.Text(ort),
      Mut(_schluss(u)),
      const SizedBox(height: 6),
      for (final x in jl(u['termine'])) _termin(u, x, wahl[js(x['id'])]),
      if (jb(u['offen'])) ...[
        if (_fehlt) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('Bitte zu jedem Termin antworten.', style: TextStyle(color: t.colorScheme.error))),
        const SizedBox(height: 6),
        FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _laeuft ? null : () => _senden(u),
            child: Text(jb(u['beantwortet']) ? 'Antwort ändern' : 'Antwort senden')),
        const SizedBox(height: 6),
        Mut(jb(u['namenSichtbar']) ? 'Deinen Namen sehen die Leitung und alle, die gefragt wurden.' : 'Deinen Namen sieht nur die Leitung. Die anderen sehen die Anzahl.'),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    return Scaffold(
        appBar: AppBar(title: const Text('Terminumfrage')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
          if (_fehler != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_fehler!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
          if (u == null) const Mut('Diese Umfrage ist abgeschlossen, oder du bist nicht mehr gefragt.') else ..._inhalt(u),
        ])));
  }
}
