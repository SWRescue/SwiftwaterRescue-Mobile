// Führung des Einsatzes und Übergabe der Einsatzleitung (SWRescue/SwiftwaterRescue#217, Gegenstück zu uebergabe-fenster.ts,
// fuehrung-hinweis.ts und mein-einsatz.ts der Web-App): Seitenfenster «Einsatzleitung», Hinweis auf der Karte, Karte im Menü und
// die Frage beim Verlassen. Es führt immer nur eine Person, auch wenn mehrere Leitungsrechte haben. Regeln: uebergabe_regeln.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import 'ctx.dart';
import 'gefahren.dart' show schmutzVerlassen;
import 'store.dart';
import 'raenge.dart';
import 'uebergabe_regeln.dart';
import 'util.dart';
import '../api.dart' show ApiError;
import '../i18n.dart';

const _gelb = Color(0xFFFFD23F), _dunkel = Color(0xFF231400);
const _farben = {'lage': Color(0xFF1D7FD1), 'offenes': accRed, 'risiken': Color(0xFFE0A800), 'kraefte': Color(0xFF2E9E5B)};

/// Stand der Führung im laufenden Einsatz; null bei einem älteren Server
J? fueVon(IncStore s) => s.inc != null && s.inc!['ended_at'] == null && s.st?['fue'] is Map ? jm(s.st!['fue']) : null;

/// Ich führe den Einsatz
bool fueIch(IncStore s) => ji(fueVon(s)?['id']) == s.uid;

/// Fenster «Einsatzleitung»: für Personen mit Leitungsrechten und die angefragte Person
bool fueFenster(IncStore s) {
  final f = fueVon(s);
  return f != null && (s.canManage || jb(f['may']) || (f['offer'] is Map && ji(jm(f['offer'])['to']) == s.uid));
}

/// Gerätewerte für die Zusammenfassung
J _geraet(IncStore s) => ueGeraet(s.swSegs, s.abfPlan()?.stellen, s.seeFelder);

/// Merker je Konto: Vorschlag auf «Später», gerade übernommen
class _Merker {
  String? spaeter;
  int? inc, fuehrt;
  int ver = 0;
  bool neu = false;
}

final _merker = Expando<_Merker>();

/// Hat die Führung in dieser Sitzung zu mir gewechselt? Wer als Erstes mit Leitungsrechten annimmt, hat nichts übernommen (Fassung 0).
_Merker _folgen(IncStore s, J f) {
  final m = _merker[s] ??= _Merker(), inc = ji(s.inc?['id']), id = ji(f['id']);
  if (id != s.uid || m.inc != inc) {
    m.neu = false;
  } else if (m.fuehrt != s.uid && m.ver > 0) {
    m.neu = true;
  }
  m
    ..inc = inc
    ..fuehrt = id
    ..ver = ji(f['ver']) ?? 0;
  return m;
}

/// Hinweis auf der Karte: Angebot, fehlende Antwort, niemand führt, Schichtwechsel und gleich nach der Übernahme
Widget? fueBanner(IncStore s, MapCtl map, String? panel) {
  final f = fueVon(s);
  if (f == null) return null;
  final m = _folgen(s, f), h = fueHinweis(f, s.uid, s.now);
  void auf() => map.openPanel('fue');
  if (h != null && panel != 'fue' && !(h.art == 'schicht' && h.schicht == m.spaeter)) {
    return _Band(
        key: ValueKey('fue-${h.art}'),
        text: switch (h.art) {
          'angebot' => '${h.name} übergibt dir die Einsatzleitung.',
          'wartet' => '${h.name} hat die Übergabe noch nicht bestätigt. Du leitest weiter.',
          'niemand' => 'Niemand führt den Einsatz. Du kannst die Leitung übernehmen.',
          _ => 'Schicht «${h.schicht}» löst ab. Leitung an ${h.name} übergeben?',
        },
        knoepfe: [
          FilledButton(style: FilledButton.styleFrom(backgroundColor: appBlue, foregroundColor: Colors.white), onPressed: auf, child: Text(h.art == 'schicht' ? 'Leitung übergeben' : 'Ansehen')),
          if (h.art == 'schicht')
            TextButton(
                style: TextButton.styleFrom(foregroundColor: _dunkel),
                onPressed: () {
                  m.spaeter = h.schicht;
                  s.ping();
                },
                child: const Text('Später')),
        ]);
  }
  if (!m.neu) return null;
  return _Band(
      key: const ValueKey('fue-neu'),
      text: 'Du führst jetzt den Einsatz.',
      knoepfe: [
        TextButton(
            style: TextButton.styleFrom(foregroundColor: _dunkel),
            onPressed: () {
              m.neu = false;
              s.ping();
            },
            child: const Text('Schliessen')),
      ]);
}

class _Band extends StatelessWidget {
  const _Band({super.key, required this.text, required this.knoepfe});
  final String text;
  final List<Widget> knoepfe;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
          color: _gelb,
          elevation: 3,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Semantics(liveRegion: true, child: Text(text, style: const TextStyle(color: _dunkel, fontWeight: FontWeight.w600))),
                Wrap(spacing: 8, children: knoepfe),
              ]))));
}

/// Zeile bei der Person im Fenster «Einsatzkräfte»
Widget? fueZeile(IncStore s, J p) {
  final f = fueVon(s), u = ji(p['user_id']);
  if (f == null || u == null || p['jk'] != null) return null;
  final t = ji(f['id']) == u ? 'Führt den Einsatz' : (ji(f['dep']) == u ? 'Stellvertretung der Einsatzleitung' : null);
  return t == null ? null : Padding(padding: const EdgeInsets.only(top: 2), child: Text(t, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)));
}

String _gesamt(J f) => f['ext'] is Map ? [js(jm(f['ext'])['org']), js(jm(f['ext'])['name'])].where((x) => x.isNotEmpty).join(', ') : '';

/// Nötiger Rang zum Führen dieses Einsatztyps, wenn die Person ihn nicht erreicht
Rang? _zuTief(IncStore s, Object? person) => person == null ? null : s.raenge.fehltFuer('fuehrung', s.inc?['kind_id'], person);

/// Fehlende Ausbildung zum Führen dieses Einsatztyps
String? _ohneAusbildung(IncStore s, Object? person) => s.ausbildungHinweis('fuehrung', s.inc?['kind_id'], person);

/// [kurz]: Kürzel statt Name des Rangs
List<(String, String)> _wer(IncStore s, J f, {bool kurz = false}) => [
      (tr('Führt'), f['id'] == null ? tr('Niemand führt') : '${js(f['name'])}${switch (s.raenge.von(f['id'])) { final r? => ' (${kurz ? r.kuerzel : r.name})', _ => '' }}'),
      (tr('Stellvertretung'), js(f['dep_name'])),
      (tr('Gesamtleitung'), _gesamt(f)),
    ];

/// Karte im Menü, Reiter «Leitung» bzw. Details des Kopfs: wer führt; mit Leitungsrechten der Weg zum Fenster
Widget? fueKarte(IncStore s, MapCtl map) {
  final f = fueVon(s);
  if (f == null || !(s.joined || s.canManage)) return null;
  return MCard(key: const Key('fue-karte'), title: 'Einsatzleitung', buttons: [
    if (fueFenster(s))
      OutlinedButton(
          onPressed: () {
            map.closeMenu();
            map.openPanel('fue');
          },
          child: Text(fueIch(s) && f['offer'] == null ? 'Leitung übergeben' : 'Einsatzleitung ansehen')),
  ], children: [
    Mkv(_wer(s, f, kurz: true)),
  ]);
}

/// Vor dem Verlassen: zuerst die Erinnerung an die Reinigung nach Schmutzwasser. Wer führt und nicht allein ist, wird zuerst nach der Übergabe gefragt. true = verlassen.
Future<bool> fueVerlassen(BuildContext c, IncStore s, MapCtl map) async {
  if (!await schmutzVerlassen(c, s) || !c.mounted) return false;
  final andere = s.participants.any((p) => p['left_at'] == null && p['mode'] != 'declined' && ji(p['user_id']) != s.uid);
  if (!fueIch(s) || !andere) return true;
  final r = await showDialog<bool>(
      context: c,
      builder: (d) => AlertDialog(
              title: const Text('Leitung übergeben?'),
              content: const Text('Du führst den Einsatz. Übergib zuerst die Leitung, sonst führt niemand.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
                TextButton(style: TextButton.styleFrom(foregroundColor: accRed), onPressed: () => Navigator.pop(d, true), child: const Text('Ohne Übergabe verlassen')),
                FilledButton(onPressed: () => Navigator.pop(d, false), child: const Text('Leitung übergeben')),
              ]));
  if (r == false) {
    map.closeMenu();
    map.openPanel('fue');
  }
  return r == true;
}

/// Zusammenfassung einer Übergabe: je Teil ein Block, auf Wunsch mit Häkchen zum Durchgehen
class FuePunkte extends StatefulWidget {
  const FuePunkte(this.punkte, {super.key, required this.einheit, this.haekchen = false});
  final List<J> punkte;
  final String einheit;
  final bool haekchen;
  @override
  State<FuePunkte> createState() => _FuePunkteState();
}

class _FuePunkteState extends State<FuePunkte> {
  final _ok = <String>{};

  Widget _punkt(J p) {
    final personen = uePersonen(p), warn = jb(p['warn']);
    return Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${warn ? '⚠ ' : ''}${uePunktText(p, widget.einheit)}', style: TextStyle(fontWeight: warn ? FontWeight.w600 : null)),
          if (personen.isNotEmpty) Mut(personen, size: 12),
        ]));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (k, titel, leer) in ueTeile)
          () {
            final l = widget.punkte.where((p) => p['part'] == k).toList(), zaehlen = (k == 'offenes' || k == 'risiken') && l.isNotEmpty;
            final kopf = Text('${tr(titel)}${zaehlen ? ' (${l.length})' : ''}', style: const TextStyle(fontWeight: FontWeight.bold));
            return Container(
                key: ValueKey('fue-teil-$k'),
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
                decoration: BoxDecoration(border: Border(left: BorderSide(color: _farben[k]!, width: 4)), color: Theme.of(context).colorScheme.surfaceContainerHighest),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (widget.haekchen)
                    InkWell(
                        onTap: () => setState(() => _ok.contains(k) ? _ok.remove(k) : _ok.add(k)),
                        child: Row(children: [
                          Checkbox(value: _ok.contains(k), onChanged: (x) => setState(() => x == true ? _ok.add(k) : _ok.remove(k))),
                          Expanded(child: kopf),
                        ]))
                  else
                    kopf,
                  if (l.isEmpty) Mut(leer),
                  for (final p in l) _punkt(p),
                ]));
          }(),
      ]);
}

/// Seitenfenster «Einsatzleitung»: Leitung anbieten, ein Angebot durchgehen, übernehmen, Stellvertretung und externe Gesamtleitung
class FuePanel extends StatefulWidget {
  const FuePanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<FuePanel> createState() => _FuePanelState();
}

class _FuePanelState extends State<FuePanel> {
  IncStore get s => widget.s;
  final _hinweis = TextEditingController(), _grund = TextEditingController(), _org = TextEditingController(), _name = TextEditingController();
  int? _an; // gewählte Person; ohne Wahl der Vorschlag der Schicht, sonst die erste der Liste (Stellvertretung zuerst)
  bool _busy = false, _ablehnen = false, _nichtErreichbar = false;
  String _key = '', _gesamtVon = '';
  J? _d; // Antwort zu _key: Vorbereitung oder angebotene Übergabe
  String? _fehler;

  @override
  void initState() {
    super.initState();
    s.addListener(_nachfuehren);
    _nachfuehren();
  }

  @override
  void dispose() {
    s.removeListener(_nachfuehren);
    for (final t in [_hinweis, _grund, _org, _name]) {
      t.dispose();
    }
    super.dispose();
  }

  J? get _angebot => fueVon(s)?['offer'] is Map ? jm(fueVon(s)!['offer']) : null;

  /// Nach jedem Stand: Felder der Gesamtleitung und die Angaben des Servers folgen, sobald sich etwas geändert hat
  void _nachfuehren() {
    final f = fueVon(s);
    if (f == null) return;
    final g = f['ext'] is Map ? jm(f['ext']) : const <String, dynamic>{}, gv = '${js(g['org'])}\n${js(g['name'])}';
    if (gv != _gesamtVon) {
      _gesamtVon = gv;
      _org.text = js(g['org']);
      _name.text = js(g['name']);
    }
    final a = _angebot, meins = a != null && (ji(a['to']) == s.uid || ji(a['from']) == s.uid);
    final k = meins ? 'a:${a['id']}' : (a == null && fueIch(s) ? 's:${s.inc!['id']}:${f['ver']}' : '');
    if (k == _key) return;
    // Beim Wechsel der Übergabe nichts Altes zeigen; eine neue Fassung der Vorbereitung ersetzt die bisherige erst, wenn sie da ist
    if (!(k.startsWith('s:') && _key.startsWith('s:'))) _d = null;
    if (!k.startsWith('a:')) _ablehnen = false;
    _key = k;
    unawaited(_laden());
  }

  Future<void> _laden() async {
    final k = _key;
    _fehler = null;
    if (k.isEmpty) return;
    try {
      final d = k.startsWith('a:') ? await s.api.call('incident/lead/get', body: {'id': ji(_angebot?['id'])}) : await s.api.call('incident/lead/state');
      if (mounted && k == _key) setState(() => _d = d);
    } catch (e) {
      if (mounted && k == _key) setState(() => _fehler = e is ApiError ? e.message : 'Unerwarteter Fehler');
    }
  }

  J? _gewaehlt() {
    final l = jl(_d?['people']), v = fueVon(s)?['shift'], id = _an ?? (v is Map ? ji(v['id']) : null);
    return l.where((k) => ji(k['id']) == id).firstOrNull ?? l.firstOrNull;
  }

  Future<bool> _tun(String route, J body, [String? ok]) async {
    setState(() => _busy = true);
    final r = await s.act(route, body, ok);
    if (mounted) setState(() => _busy = false);
    return r != null;
  }

  Future<void> _anbieten(int an) async {
    final n = _hinweis.text.trim();
    if (await _tun('incident/lead/offer', {'to': an, 'note': n.isEmpty ? null : n, 'ver': fueVon(s)?['ver'], 'dev': _geraet(s)}, 'Übergabe angeboten.') && mounted) _hinweis.clear();
  }

  Future<void> _antwort(String action, [String? grund]) async {
    // Nach der Übernahme sagt es der Hinweis auf der Karte
    final ok = {'decline': 'Leitung abgelehnt.', 'withdraw': 'Übergabe zurückgezogen. Du leitest weiter.'}[action];
    if (await _tun('incident/lead/answer', {'id': ji(_angebot?['id']), 'action': action, 'reason': grund}, ok) && mounted && action != 'withdraw') widget.map.openPanel(null);
  }

  Future<void> _uebernehmen(bool notfall) async {
    final ok = await _tun('incident/lead/take', {'ver': fueVon(s)?['ver'], 'emergency': notfall ? 1 : 0});
    if (!mounted) return;
    setState(() => _nichtErreichbar = false);
    if (ok) widget.map.openPanel(null);
  }

  Widget _gross(String t, VoidCallback? f, {Key? key, Color? farbe}) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: FilledButton(
          key: key, style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: farbe), onPressed: _busy ? null : f, child: Text(t, textAlign: TextAlign.center)));

  /// solange die Angaben fehlen: Fehler mit neuem Versuch, sonst Warteanzeige
  Widget _warten() => _fehler == null
      ? const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
      : Row(children: [Expanded(child: Text(_fehler!)), smallBtn('Nochmals versuchen', _laden)]);

  /// Angebot an mich: durchgehen, übernehmen, rückfragen, ablehnen
  List<Widget> _angefragt(J a) {
    final d = _d, tel = js(d?['phone']);
    return [
      const Text('Leitung übernehmen?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
      Text('${js(a['from_name'])} übergibt dir die Einsatzleitung.'),
      if (d == null)
        _warten()
      else ...[
        Mut('Stand ${fmtHM(jn(d['at']))}'),
        FuePunkte(jl(d['points']), einheit: s.spdU, haekchen: true),
        if (js(d['note']).isNotEmpty) ...[
          const SizedBox(height: 10),
          const Text('Hinweis der bisherigen Leitung', style: TextStyle(fontWeight: FontWeight.bold)),
          Text(js(d['note'])),
        ],
        _gross('Ich übernehme die Leitung', () => _antwort('accept'), key: const Key('fue-bestaetigen')),
        const SizedBox(height: 8),
        if (tel.isNotEmpty)
          OutlinedButton(onPressed: () => telAnruf(s, tel), child: const Text('Rückfrage (anrufen)'))
        else if (s.feat('msg'))
          OutlinedButton(
              key: const Key('fue-rueckfrage'),
              onPressed: () {
                s.msgAn = ji(a['from']);
                widget.map.openPanel('msgs');
              },
              child: const Text('Rückfrage (Nachricht)')),
        if (_ablehnen) TextField(controller: _grund, maxLength: 300, decoration: InputDecoration(labelText: tr('Begründung (freiwillig)'))),
        OutlinedButton(
            key: const Key('fue-ablehnen'),
            style: OutlinedButton.styleFrom(foregroundColor: _ablehnen ? accRed : null),
            onPressed: _busy
                ? null
                : () {
                    if (!_ablehnen) return setState(() => _ablehnen = true);
                    final g = _grund.text.trim();
                    unawaited(_antwort('decline', g.isEmpty ? null : g));
                  },
            child: Text(_ablehnen ? 'Leitung ablehnen' : 'Ablehnen')),
        const SizedBox(height: 4),
        const Mut('Die Häkchen helfen beim Durchgehen, sind aber nicht Pflicht. Danach erfahren alle, wer führt.'),
      ],
    ];
  }

  /// Offenes Angebot an jemand anderen
  List<Widget> _wartet(J a) => [
        Text('${js(a['to_name'])} hat seit ${fmtHM(jn(a['at']))} noch nicht geantwortet.', key: const Key('fue-wartet')),
        if (fueIch(s)) ...[
          Mut('Du leitest weiter, bis ${js(a['to_name'])} bestätigt.'),
          const SizedBox(height: 6),
          OutlinedButton(key: const Key('fue-zurueckziehen'), onPressed: _busy ? null : () => _antwort('withdraw'), child: const Text('Übergabe zurückziehen')),
          if (_d == null) _warten() else FuePunkte(jl(_d!['points']), einheit: s.spdU),
        ],
      ];

  Widget _auswahl(Key key, String label, int? wert, List<J> l, void Function(int?)? f, {bool leer = false}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: InputDecorator(
          decoration: InputDecoration(labelText: tr(label)),
          child: DropdownButtonHideUnderline(
              child: DropdownButton<int?>(
                  key: key,
                  isExpanded: true,
                  isDense: true,
                  value: l.any((k) => ji(k['id']) == wert) ? wert : null,
                  items: [
                    if (leer) const DropdownMenuItem(value: null, child: Text('Keine Stellvertretung')),
                    for (final k in l)
                      DropdownMenuItem(
                          value: ji(k['id']),
                          child: Text(leer ? s.mitRang(k['id'], js(k['name'])) : '${s.mitRang(k['id'], js(k['name']))} · ${tr(jb(k['drives']) ? 'fährt gerade' : (jb(k['site']) ? 'vor Ort' : 'unterwegs'))}', overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: f))));

  /// Ich führe: Person wählen, Zusammenfassung prüfen, anbieten; Stellvertretung
  List<Widget> _fuehrend(J f) {
    final d = _d, l = jl(d?['people']), g = _gewaehlt();
    return [
      Text('Du führst den Einsatz seit ${fmtHM(jn(f['since']))}.', key: const Key('fue-ich')),
      if (d == null)
        _warten()
      else ...[
        if (l.isEmpty) const Mut('Ausser dir nimmt niemand mit Leitungsrechten teil.') else _auswahl(const Key('fue-an'), 'An', ji(g?['id']), l, (x) => setState(() => _an = x)),
        if (_zuTief(s, g?['id']) case final r?) RangHinweis(rangNoetig(r)),
        if (_ohneAusbildung(s, g?['id']) case final t?) RangHinweis(t),
        if (jb(g?['drives'])) Mut('${js(g!['name'])} fährt gerade und kann erst nach der Fahrt übernehmen.'),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: Text('Zusammenfassung automatisch, ${fmtHM(jn(d['at']))}', style: const TextStyle(fontWeight: FontWeight.bold))),
          IconButton(tooltip: tr('Zusammenfassung neu erstellen'), icon: const Icon(Icons.refresh), onPressed: _laden),
        ]),
        if (_fehler != null) Text(_fehler!, style: const TextStyle(color: accRed)),
        FuePunkte([...jl(d['points']), ...ueGeraetPunkte(_geraet(s))], einheit: s.spdU),
        if (g != null) ...[
          const SizedBox(height: 8),
          TextField(
              key: const Key('fue-hinweis'), controller: _hinweis, maxLength: 1000, minLines: 2, maxLines: 5, decoration: InputDecoration(labelText: tr('Was die neue Leitung wissen muss'))),
          _gross('Übergabe anbieten', () => _anbieten(ji(g['id'])!), key: const Key('fue-anbieten')),
          const SizedBox(height: 4),
          Mut('Du leitest weiter, bis ${js(g['name'])} bestätigt. Ohne Antwort nach 3 Minuten meldet sich die App bei dir.'),
          const Divider(height: 28),
          _auswahl(const Key('fue-stv'), 'Stellvertretung', ji(f['dep']), l, _busy ? null : (x) => _tun('incident/lead/deputy', {'user_id': x}, 'Gespeichert.'), leer: true),
          const Mut('Die Stellvertretung kann jederzeit ohne Bestätigung übernehmen.'),
        ],
      ],
    ];
  }

  /// Jemand anderes oder niemand führt
  List<Widget> _andere(J f) {
    final niemand = f['id'] == null, stv = ji(f['dep']) == s.uid;
    return [
      Mkv(_wer(s, f).take(2).toList()),
      if (jb(f['may']))
        if (_zuTief(s, s.uid) case final r?)
          if (niemand || stv) RangHinweis(rangNoetig(r)),
      if (jb(f['may']) && (niemand || stv))
        if (_ohneAusbildung(s, s.uid) case final t?) RangHinweis(t),
      if (jb(f['may']) && (niemand || stv)) ...[
        Mut(niemand ? 'Niemand führt den Einsatz. Wer übernimmt, führt sofort.' : 'Als Stellvertretung kannst du ohne Bestätigung übernehmen. Alle erfahren es.'),
        _gross('Leitung übernehmen', () => _uebernehmen(false), key: const Key('fue-uebernehmen')),
      ] else if (jb(f['may'])) ...[
        const SizedBox(height: 10),
        const Text('Im Notfall übernehmen', style: TextStyle(fontWeight: FontWeight.bold)),
        CheckboxListTile(
            key: const Key('fue-notfall-haken'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _nichtErreichbar,
            title: Text(f['dep'] == null ? 'Die Leitung ist nicht erreichbar.' : 'Leitung und Stellvertretung sind nicht erreichbar.'),
            onChanged: (x) => setState(() => _nichtErreichbar = x == true)),
        _gross('Leitung übernehmen', _nichtErreichbar ? () => _uebernehmen(true) : null, key: const Key('fue-notfall'), farbe: accRed),
        const SizedBox(height: 4),
        const Mut('Du führst sofort. Alle erfahren es, und das Einsatzlog hält es fest.'),
      ],
    ];
  }

  Widget _gesamtleitung(J f) => ExpansionTile(
          key: const Key('fue-gesamt'),
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: f['ext'] is Map,
          title: const Text('Gesamtleitung', style: TextStyle(fontWeight: FontWeight.bold)),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Mut('Externe Gesamtleitung, z. B. die Polizei. Nur ein Vermerk ohne Rechte; leer lassen entfernt ihn.'),
            TextField(controller: _org, maxLength: 100, decoration: InputDecoration(labelText: tr('Organisation'), counterText: '')),
            TextField(controller: _name, maxLength: 100, decoration: InputDecoration(labelText: tr('Name'), counterText: '')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: _busy
                    ? null
                    : () {
                        final o = _org.text.trim(), n = _name.text.trim();
                        unawaited(_tun('incident/lead/ext', {'org': o.isEmpty ? null : o, 'name': n.isEmpty ? null : n}, 'Gespeichert.'));
                      },
                child: const Text('Speichern')),
          ]);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final f = fueVon(s), a = _angebot;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PanelHead('Einsatzleitung', onClose: () => widget.map.openPanel(null)),
          Expanded(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                  child: f == null
                      ? const SizedBox.shrink()
                      : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          if (a != null && ji(a['to']) == s.uid)
                            ..._angefragt(a)
                          else if (a != null && fueIch(s))
                            ..._wartet(a)
                          else if (fueIch(s))
                            ..._fuehrend(f)
                          else ...[
                            if (a != null) ..._wartet(a),
                            ..._andere(f),
                          ],
                          if (s.canManage) _gesamtleitung(f),
                        ]))),
        ]);
      });
}
