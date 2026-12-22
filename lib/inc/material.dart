// Fenster «Material» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#200, Gegenstück zum Fenster «Material» der Lagekarte):
// was in den Fahrzeugen fehlt und warum, «Bitte mitbringen» (eigenes ausgeliehenes Einsatzmaterial), für die Einsatzleitung
// wer was ausgeliehen hat, und Meldungen zu Verlust, Schaden oder Verbrauch (stehen im Einsatzlog und im Verlauf des Materials).
// Nur neuer Server, nicht im Demo. Daten: Routen material/incident und material/incident/report der Brücke (Form der neuen API).
import 'package:flutter/material.dart' hide Text;

import '../api.dart';
import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

/// Arten einer Meldung im Einsatz
const matArten = {'verlust': 'Verlust', 'schaden': 'Schaden', 'verbrauch': 'Verbrauch'};

/// Gründe, warum Material nicht bereit ist (Sperrgründe und Zustände, wie die Web-App)
const matSperren = {
  'zustand': 'Zustand',
  'belastet': 'stark belastet',
  'pruefung': 'Prüfung fällig',
  'lebensdauer': 'Lebensdauer abgelaufen',
  'ablauf': 'abgelaufen',
  'reparatur': 'in Reparatur',
  'gesperrt': 'gesperrt',
  'set': 'im ausgeliehenen Set',
};

/// Knopf und Fenster: im laufenden Einsatz für Teilnehmende und die Einsatzleitung, nur auf dem neuen Server
bool matOn(IncStore s) => s.inc != null && s.api.neu && !s.demo && (s.joined || s.canManage);

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');

/// Ausleihe als Text: «2× Wurfsack (M)» bzw. «Helm H-07»
String matText(J a) {
  final nr = _s(a['nummer']), gr = _s(a['groesse']);
  return '${nr.isEmpty ? '${_n(a['menge'])}× ' : ''}${_s(a['artikel'])}${nr.isEmpty ? '' : ' $nr'}${gr.isEmpty ? '' : ' ($gr)'}';
}

/// Grund einer fehlenden Position: «H-07: ausgeliehen an Anna» bzw. «2 Stück: Prüfung fällig, gesperrt»
String matGrund(J g) {
  final nr = _s(g['nummer']);
  final wer = (g['arten'] as List? ?? const []).map((a) => a == 'ausgeliehen' ? '${tr('ausgeliehen an')} ${_s(g['bei'])}' : tr(matSperren[a] ?? '$a')).join(', ');
  return '${nr.isEmpty ? tr('{0} Stück').replaceAll('{0}', '${_n(g['menge'])}') : nr}: $wer';
}

/// Was sich melden lässt: Material auf den Fahrzeugen und eigene ausgeliehene Einzelstücke; Verbrauch nur ohne Einzelstück
List<J> matAuswahl(J d, String art) {
  final alle = <J>[
    for (final m in (d['meldbar'] as List? ?? const []).cast<Map>()) Map<String, dynamic>.from(m),
    for (final a in (d['mitbringen'] as List? ?? const []).cast<Map>())
      if (_s(a['gegenstandId']).isNotEmpty) {'artikelId': a['artikelId'], 'gegenstandId': a['gegenstandId'], 'name': matText(Map<String, dynamic>.from(a)), 'lagerortId': null, 'ort': '–', 'menge': 1},
  ];
  return art == 'verbrauch' ? alle.where((m) => _s(m['gegenstandId']).isEmpty).toList() : alle;
}

/// Meldung vollständig: Material gewählt, bei Mengen mindestens 1, bei Schaden mit Beschreibung
bool matBereit(J? wahl, String art, int menge, String text) =>
    wahl != null && (_s(wahl['gegenstandId']).isNotEmpty || menge >= 1) && (art != 'schaden' || text.trim().isNotEmpty);

/// Anfrage für material/incident/report
J matMeldung(J wahl, String art, int menge, String text) => {
      'art': art,
      'gegenstandId': _s(wahl['gegenstandId']).isEmpty ? null : wahl['gegenstandId'],
      'artikelId': wahl['artikelId'],
      'lagerortId': wahl['lagerortId'],
      'menge': menge,
      'text': text.trim(),
    };

class MatPanel extends StatefulWidget {
  const MatPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<MatPanel> createState() => _MatPanelState();
}

class _MatPanelState extends State<MatPanel> {
  IncStore get s => widget.s;
  J? _d;
  String? _err;
  bool _busy = false;
  String _art = 'verlust';
  J? _wahl;
  final _menge = TextEditingController(text: '1');
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _menge.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await s.api.call('material/incident');
      if (mounted) setState(() => (_d = d, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = e is ApiError ? e.message : 'Unerwarteter Fehler');
    }
  }

  Future<void> _melden() async {
    final w = _wahl;
    if (w == null || _busy) return;
    setState(() => _busy = true);
    final r = await s.act('material/incident/report', matMeldung(w, _art, int.tryParse(_menge.text) ?? 0, _text.text), 'Gemeldet; steht im Einsatzlog.');
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r != null) {
        _wahl = null;
        _menge.text = '1';
        _text.clear();
      }
    });
    if (r != null) await _load();
  }

  Widget _h(String t) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

  List<Widget> _fehlt(J d) {
    final t = Theme.of(context);
    final f = (d['fahrzeuge'] as List? ?? const []).cast<Map>();
    return [
      _h('Fehlt in den Fahrzeugen'),
      if (f.isEmpty) const Mut('In den Fahrzeugen fehlt nichts.'),
      for (final v in f)
        Card(
            margin: const EdgeInsets.symmetric(vertical: 3),
            child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(_s(v['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
                  for (final p in (v['fehlend'] as List? ?? const []).cast<Map>()) ...[
                    Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('${_s(p['artikel'])} · ${tr('{0} von {1}').replaceAll('{0}', '${_n(p['ist'])}').replaceAll('{1}', '${_n(p['soll'])}')}')),
                    for (final g in (p['gruende'] as List? ?? const []).cast<Map>())
                      Text(matGrund(Map<String, dynamic>.from(g)), style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 12)),
                  ],
                ]))),
    ];
  }

  List<Widget> _liste(String titel, List<Map> l, {bool bei = false, String? leer}) => [
        _h(titel),
        if (l.isEmpty && leer != null) Mut(leer),
        for (final a in l)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(bei ? '${_s(a['bei'])}: ${matText(Map<String, dynamic>.from(a))}' : '• ${matText(Map<String, dynamic>.from(a))}')),
      ];

  List<Widget> _form(J d) {
    final auswahl = matAuswahl(d, _art);
    if (_wahl != null && !auswahl.any((m) => _gleich(m, _wahl!))) _wahl = null;
    final w = _wahl, menge = int.tryParse(_menge.text) ?? 0;
    return [
      _h('Verlust, Schaden oder Verbrauch melden'),
      Wrap(spacing: 6, children: [
        for (final e in matArten.entries) ChoiceChip(label: Text(e.value), selected: _art == e.key, onSelected: (_) => setState(() => _art = e.key)),
      ]),
      const SizedBox(height: 8),
      DropdownButtonFormField<int>(
        isExpanded: true,
        initialValue: w == null ? null : auswahl.indexWhere((m) => _gleich(m, w)),
        decoration: InputDecoration(labelText: trn('Material'), border: const OutlineInputBorder(), isDense: true),
        items: [
          for (var i = 0; i < auswahl.length; i++)
            DropdownMenuItem(value: i, child: Text('${_s(auswahl[i]['name'])} · ${_s(auswahl[i]['ort'])}', overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (i) => setState(() => _wahl = i == null ? null : auswahl[i]),
      ),
      if (w != null && _s(w['gegenstandId']).isEmpty)
        Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextField(
                controller: _menge,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 16),
                decoration: InputDecoration(labelText: trn('Menge'), helperText: '${tr('höchstens')} ${_n(w['menge'])}', border: const OutlineInputBorder(), isDense: true))),
      Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextField(
              controller: _text,
              maxLength: 500,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(labelText: trn(_art == 'schaden' ? 'Beschreibung des Schadens' : 'Bemerkung'), border: const OutlineInputBorder(), isDense: true))),
      Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(onPressed: !_busy && matBereit(w, _art, menge, _text.text) ? _melden : null, child: const Text('Melden'))),
    ];
  }

  static bool _gleich(J a, J b) => a['artikelId'] == b['artikelId'] && a['gegenstandId'] == b['gegenstandId'] && a['lagerortId'] == b['lagerortId'];

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final head = PanelHead('Material', onClose: () => widget.map.openPanel(null), actions: [
      IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren')),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      head,
      Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        if (_err != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(_err!, style: const TextStyle(color: accRed))),
        if (d == null && _err == null) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        if (d != null) ...[
          ..._fehlt(d),
          if ((d['mitbringen'] as List? ?? const []).isNotEmpty) ..._liste('Bitte mitbringen', (d['mitbringen'] as List).cast<Map>()),
          if (d['leitung'] == true)
            ..._liste('Ausgeliehen bei Einsatzkräften', (d['ausgeliehen'] as List? ?? const []).cast<Map>(), bei: true, leer: 'Die Einsatzkräfte haben kein Material ausgeliehen.'),
          if (matAuswahl(d, 'verlust').isNotEmpty) ..._form(d),
        ],
      ])),
    ]);
  }
}
