// Sicherungsdienst: Band über der Karte (Postenkontrolle, wartender Ernstfall, Wechsel zwischen Dienst und Ernstfall, Betrieb), Fenster
// «Posten» und Posten auf der Karte. Zustand: store_dienst.dart, Regeln: dienst_regeln.dart.
// Der Ernstfall ruft Hilfe für andere; für die eigene Notlage bleibt der Notruf (SOS), bewusst an einem anderen Ort.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'dienst_regeln.dart';
import 'rueckzug.dart';
import 'store.dart';
import 'util.dart';

LatLng? _ort(J p) => jd(p['lat']) == null || jd(p['lon']) == null ? null : LatLng(jd(p['lat'])!, jd(p['lon'])!);

/// Hinweise zum Dienst oben auf der Karte
Widget? dienstBand(BuildContext c, IncStore s, MapCtl map, String? panel) {
  final d = s.dienst;
  if (d == null && !s.ernstfallWartet) return null;
  final frage = s.pkFrage, ef = dErnstfall(d), b = jm(d?['betrieb'] ?? const {}), zustand = js(b['st']), vor = jb(d?['lead']) ? js(b['vor']) : '';
  final hell = FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, minimumSize: const Size(48, 48));
  Widget leiste(String key, Color farbe, String titel, {String? text, String? knopf, VoidCallback? los, Color schrift = Colors.white}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Semantics(
          liveRegion: true,
          child: Material(
              key: Key(key),
              color: farbe,
              elevation: 4,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(titel, style: TextStyle(color: schrift, fontSize: 16, fontWeight: FontWeight.w800)),
                    if (text != null && text.isNotEmpty) Text(text, style: TextStyle(color: schrift)),
                    if (knopf != null) FilledButton(key: Key('$key-knopf'), style: hell, onPressed: los, child: Text(knopf)),
                  ])))));
  final l = <Widget>[
    if (s.ernstfallWartet) leiste('dienst-wartet', rzRot, 'Ernstfall noch nicht gesendet: funken!', text: 'Er geht von selbst weg, sobald du wieder Empfang hast.'),
    if (frage != null)
      leiste('dienst-kontrolle', const Color(0xFFFFD54F), 'Alles in Ordnung?', text: js(s.dienstMe?['name']), knopf: 'Alles in Ordnung', los: () => unawaited(s.pkOk()), schrift: Colors.black),
    if (d != null && ji(d['inc']) != ji(s.inc?['id']))
      leiste('dienst-zum-dienst', appBlue, js(d['titel']), knopf: 'Zum Dienst', los: () => unawaited(s.setSel(ji(d['inc'])!)))
    else if (ef != null)
      leiste('dienst-zum-ernstfall', rzRot, js(ef['text']), knopf: 'Zum Ernstfall', los: () => unawaited(s.setSel(ji(ef['inc'])!))),
    if (d != null && (zustand != 'offen' || vor.isNotEmpty))
      leiste('dienst-betrieb', dBetriebFarbe[zustand] ?? Colors.grey, dBetriebName[zustand] ?? zustand,
          text: [js(b['grund']), if (vor.isNotEmpty) '⚠ ${tr('Vorschlag: ${dBetriebName[vor] ?? vor}')}'].where((x) => x.isNotEmpty).join(' · '),
          knopf: vor.isNotEmpty && panel != 'dienst' ? 'Ansehen' : null,
          los: () => map.openPanel('dienst')),
  ];
  return l.isEmpty ? null : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: l);
}

/// Posten auf der Karte: Nummer, Farbe und Zeichen des Standes. Antippen öffnet das Fenster.
List<Widget> dienstLayers(IncStore s, MapCtl map) {
  final d = s.dienst;
  if (d == null || !s.vis('posten')) return const [];
  final l = [for (final p in jl(d['posten'])) if (_ort(p) != null) p];
  Color farbe(J p) => dStandFarbe[p['st']] ?? Colors.grey;
  return [
    CircleLayer(circles: [
      for (final p in l)
        CircleMarker(point: _ort(p)!, radius: jd(p['um']) ?? 0, useRadiusInMeter: true, color: farbe(p).withValues(alpha: .12), borderColor: farbe(p), borderStrokeWidth: 1.5),
    ]),
    MarkerLayer(markers: [
      for (final p in l)
        Marker(
            point: _ort(p)!,
            width: 140,
            height: 58,
            child: Semantics(
                button: true,
                label: '${tr('Posten')} ${dPosten(p)}, ${tr(dStandName[p['st']] ?? '')}',
                excludeSemantics: true,
                child: GestureDetector(
                    onTap: () => map.openPanel('dienst'),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(color: farbe(p), borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.white, width: 2)),
                          child: Text('${ji(p['nr'])} ${dStandZeichen[p['st']] ?? '?'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15))),
                      Flexible(
                          child: Text(js(p['name']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 3), Shadow(blurRadius: 3)]))),
                    ])))),
    ]),
  ];
}

class DienstPanel extends StatefulWidget {
  const DienstPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<DienstPanel> createState() => _DienstPanelState();
}

class _DienstPanelState extends State<DienstPanel> {
  IncStore get s => widget.s;
  final _was = TextEditingController(), _grund = TextEditingController(), _andere = TextEditingController(), _bem = TextEditingController();
  final _n = TextEditingController(text: '1'), _san = TextEditingController(text: '0');
  bool _busy = false;
  String? _art; // gewähltes Szenario, '' = Andere
  Set<int>? _wahl; // von Hand geänderte Verteilung, null = wie auf dem Server

  @override
  void dispose() {
    for (final c in [_was, _grund, _andere, _bem, _n, _san]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<bool> _tun(Future<bool> Function() f) async {
    if (_busy) return false;
    setState(() => _busy = true);
    try {
      return await f();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  VoidCallback? _knopf(Future<bool> Function() f) => _busy ? null : () => unawaited(_tun(f));
  Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)));
  Widget _warn(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('⚠ ${tr(t)}', style: const TextStyle(color: accRed, fontWeight: FontWeight.w700)));
  Widget _gross(String key, String text, VoidCallback? f, {bool voll = true}) {
    const g = Size.fromHeight(56);
    return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: voll
            ? FilledButton(key: Key(key), style: FilledButton.styleFrom(minimumSize: g), onPressed: f, child: Text(text, textAlign: TextAlign.center))
            : OutlinedButton(key: Key(key), style: OutlinedButton.styleFrom(minimumSize: g), onPressed: f, child: Text(text, textAlign: TextAlign.center)));
  }

  void _zeigen(LatLng p) {
    if (MediaQuery.of(context).size.width < 760) widget.map.openPanel(null);
    widget.map.centerOn(p, zoom: 17);
  }

  // ---------- eigener Posten ----------
  List<Widget> _mein(J d) {
    final m = s.dienstMe;
    if (m == null) return const [];
    if (jb(m['ef'])) return [_titel('Du bist im Ernstfall'), _gross('dienst-zurueck', 'Zurück an meinen Posten', _knopf(s.dienstZurueck))];
    if (js(m['name']).isEmpty) return const [Padding(padding: EdgeInsets.only(top: 8), child: Mut('Du bist zurzeit keinem Posten zugeteilt.'))];
    final da = jb(m['da']), p = jl(d['posten']).where((x) => x['id'] == m['posten']).firstOrNull, ort = p == null ? null : _ort(p);
    return [
      _titel('${tr('Mein Posten')}: ${js(m['name'])}'),
      if (js(m['wartet']).isNotEmpty) _warn('Bleib an ${js(m['wartet'])}, bis deine Ablösung dort ist.'),
      Mkv([
        ('bis', m['bis'] == null ? '' : fmtHM(jn(m['bis']))),
        ('danach', js(m['danach'])),
        ('Ablösung', js(m['abl'])),
        ('Auftrag', js(m['auftrag'])),
        ('Funk', js(d['funk'])),
        ('Einsatzleitung', js(d['fue'])),
        for (final z in dNaechste(d, s.now, 2)) (fmtHM(jn(z['at'])), js(z['text'])),
        ('Nächste Kontrolle', m['ku'] == null ? '' : fmtHM(jn(m['ku']))),
      ]),
      _gross('dienst-am-posten', da ? 'Posten verlassen' : 'Bin am Posten', _knopf(() => s.dienstPosten(!da, posten: m['posten'])), voll: !da),
      if (ort != null) _gross('dienst-zeigen', 'Auf der Karte zeigen', () => _zeigen(ort), voll: false),
    ];
  }

  // ---------- Ernstfall ----------
  Future<bool> _fehlalarm(J e) async =>
      await confirmDlg(context, 'Der Einsatz endet und alle Alarmierten erfahren, dass es ein Fehlalarm war.', title: 'Wirklich Fehlalarm?', ok: 'Fehlalarm', danger: true) &&
      await s.ernstfallFehlalarm(e);

  List<Widget> _ernstfall(J d) {
    if (!jb(d['ef_may'])) return const [];
    final e = dErnstfall(d);
    return [
      _titel('Ernstfall'),
      if (e != null) ...[
        Text('${js(e['text'])} · ${fmtHM(jn(e['at']))}', style: const TextStyle(color: rzRot, fontWeight: FontWeight.w800)),
        TextField(key: const Key('dienst-was'), controller: _was, maxLength: 300, decoration: InputDecoration(labelText: tr('Was ist passiert?')), onChanged: (_) => setState(() {})),
        Wrap(spacing: 8, runSpacing: 6, children: [
          FilledButton(
              key: const Key('dienst-nachreichen'),
              onPressed: _was.text.trim().isEmpty
                  ? null
                  : _knopf(() async {
                      final ok = await s.ernstfallText(e, _was.text);
                      if (ok && mounted) _was.clear();
                      return ok;
                    }),
              child: const Text('An alle im Dienst senden')),
          if (jb(e['may']))
            OutlinedButton(key: const Key('dienst-fehlalarm'), style: OutlinedButton.styleFrom(foregroundColor: rzRot), onPressed: _knopf(() => _fehlalarm(e)), child: const Text('Fehlalarm')),
        ]),
        if (jb(d['lead'])) ..._verteilen(d, e),
        const SizedBox(height: 12),
      ],
      HalteKnopf(
          key: const Key('dienst-ernstfall'),
          text: e == null ? 'Ernstfall' : 'Weiterer Ernstfall',
          gesperrt: _busy,
          onAusloesen: () => unawaited(_tun(() async {
                final ok = await s.ernstfall(_was.text);
                if (ok && mounted) _was.clear();
                return ok;
              }))),
      const SizedBox(height: 4),
      const Mut('Alarmiert alle im Dienst. Die App ruft weder 144 noch 117 an. Bist du selbst in Not, drücke SOS.'),
    ];
  }

  List<Widget> _verteilen(J d, J e) {
    final ist = dPersonen(e), soll = _wahl ?? ist, hin = soll.difference(ist), zurueck = ist.difference(soll);
    return [
      _titel('Kräfte verteilen'),
      const Mut('Angekreuzte gehen zum Ernstfall, die übrigen bleiben am Posten.'),
      for (final k in dKraefte(d))
        CheckboxListTile(
            key: Key('dienst-geht-${k.id}'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: soll.contains(k.id),
            title: Text(k.name),
            subtitle: k.posten.isEmpty ? null : Text(k.posten),
            onChanged: (v) => setState(() => _wahl = v == true ? {...soll, k.id} : ({...soll}..remove(k.id)))),
      for (final p in dLeerDurch(d, soll)) _warn('${dPosten(p)} wird leer.'),
      FilledButton(
          key: const Key('dienst-verteilen'),
          onPressed: hin.isEmpty && zurueck.isEmpty
              ? null
              : _knopf(() async {
                  final ok = await s.ernstfallKraefte(e, hin, zurueck);
                  if (ok && mounted) setState(() => _wahl = null);
                  return ok;
                }),
          child: const Text('Verteilen')),
      const Mut('Weitere Gruppen bietest du im Menü des Ernstfalls auf. Die App alarmiert sie nie von selbst.'),
    ];
  }

  // ---------- Betrieb ----------
  List<Widget> _betrieb(J d) {
    final b = jm(d['betrieb'] ?? const {}), st = js(b['st']), vor = js(b['vor']);
    return [
      _titel('Betrieb'),
      Row(children: [
        Chip2(dBetriebName[st] ?? st, color: dBetriebFarbe[st] ?? Colors.grey, fg: Colors.white),
        const SizedBox(width: 8),
        if (b['at'] != null) Expanded(child: Mut('seit ${fmtHM(jn(b['at']))}')),
      ]),
      if (js(b['grund']).isNotEmpty) Text(js(b['grund'])),
      if (jb(d['lead'])) ...[
        if (vor.isNotEmpty) _warn('Vorschlag: ${dBetriebName[vor] ?? vor}'),
        TextField(key: const Key('dienst-grund'), controller: _grund, maxLength: 200, decoration: InputDecoration(labelText: tr('Grund'))),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final z in dBetriebSetzen.entries)
            if (z.key != st)
              (z.key == vor ? FilledButton.new : OutlinedButton.new)(
                  key: Key('dienst-betrieb-${z.key}'),
                  onPressed: _knopf(() async {
                    final ok = await s.dienstBetrieb(z.key, _grund.text);
                    if (ok && mounted) _grund.clear();
                    return ok;
                  }),
                  child: Text(z.value)),
        ]),
        if (st == 'gesperrt') ...[
          const Mut('Der Betrieb ist gesperrt. Sind noch Kräfte im oder am Wasser, löse den Rückzugsalarm aus.'),
          if (dErnstfall(d) != null) _warn('Es läuft ein Ernstfall: Löse den Rückzugsalarm auch dort aus.'),
          ?rzAusWarnung(s, widget.map, 'anderer'),
        ],
      ],
    ];
  }

  // ---------- Posten ----------
  String _personText(J x) => jb(x['ef'])
      ? tr('im Ernstfall')
      : jb(x['ka'])
          ? tr('keine Antwort')
          : jb(x['da'])
              ? '${tr('am Posten')}${x['kon'] == null ? '' : ' · ${tr('Nächste Kontrolle')} ${fmtHM(jn(x['kon']))}'}'
              : tr(jb(x['unb']) ? 'kein aktueller Standort' : 'nicht am Posten');

  Widget _person(String name, String text, Widget? knopf) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: _zeile(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(name), Mut(text)]), knopf));

  /// Text links, Knopf rechts; bei grosser Schrift bricht der Knopf um, statt den Text zu verdrängen
  Widget _zeile(Widget text, Widget? knopf) => Row(children: [Expanded(child: text), if (knopf != null) ...[const SizedBox(width: 6), Flexible(child: knopf)]]);

  Widget _posten(J d, J p) {
    final lead = jb(d['lead']), farbe = dStandFarbe[p['st']] ?? Colors.grey, ort = _ort(p);
    return Container(
        key: Key('dienst-posten-${ji(p['nr'])}'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
        decoration: BoxDecoration(border: Border(left: BorderSide(color: farbe, width: 5)), color: Theme.of(context).colorScheme.surfaceContainerHighest),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
              onTap: ort == null ? null : () => _zeigen(ort),
              child: Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(dPosten(p), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                Text('${ji(p['n'])} / ${ji(p['soll'])}'),
                Chip2('${dStandZeichen[p['st']] ?? '?'} ${tr(dStandName[p['st']] ?? '')}', color: farbe, fg: Colors.white),
              ])),
          for (final x in jl(p['people']))
            _person(
                js(x['name']),
                _personText(x),
                !lead || jb(x['ef'])
                    ? null
                    : jb(x['ka'])
                        ? smallBtn('Per Funk in Ordnung', _knopf(() => s.pkOk(ji(x['id']))), primary: true)
                        : smallBtn(jb(x['da']) ? 'Per Funk weg' : 'Per Funk da', _knopf(() => s.dienstPosten(!jb(x['da']), posten: p['id'], person: ji(x['id']))))),
          for (final f in jl(p['frei']))
            _person(js(f['name']), tr('ohne Konto'), lead ? smallBtn(jb(f['da']) ? 'Per Funk weg' : 'Per Funk da', _knopf(() => s.dienstPosten(!jb(f['da']), frei: f['id']))) : null),
          if (p['wechsel'] != null) Mut('Wechsel um ${fmtHM(jn(p['wechsel']))}'),
        ]));
  }

  // ---------- Grenzwerte, Zeitplan ----------
  List<Widget> _grenzwerte(J g) => [
        _titel('Grenzwerte'),
        Mut(js(g['station']).isEmpty ? 'Keine Messstation in der Nähe' : js(g['station'])),
        for (final w in jl(g['werte']))
          () {
            final wert = jn(w['wert']), art = js(w['art']);
            final t = '${tr(dWertName[art] ?? art)}: ${wert == null ? tr('kein aktueller Wert') : dWert(art, wert)}${w['at'] == null ? '' : ' · ${fmtHM(jn(w['at']))}'}';
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // ein fehlender Wert gilt nie als in Ordnung
              (ji(w['st']) ?? 0) > 0 || wert == null ? _warn(t) : Text(t),
              Mut('${tr('Einschränken')} ${dWert(art, jn(w['e']))}, ${tr('Sperren')} ${dWert(art, jn(w['s']))}'),
            ]);
          }(),
      ];

  Future<bool> _zaehlen(J z) async {
    final n = jm(z['z'] ?? const {}), offen = jb(n['offen']);
    final f = [for (final k in ['start', 'ziel', 'ab']) TextEditingController(text: '${ji(n[k]) ?? 0}')];
    var geklaert = false;
    Widget feld(int i, String t) => TextField(key: Key('dienst-zahl-$i'), controller: f[i], keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: InputDecoration(labelText: tr(t)));
    final ok = await formDlg(
        context,
        'Zählkontrolle',
        (c, setzen) => Column(mainAxisSize: MainAxisSize.min, children: [
              feld(0, 'Gestartet'),
              feld(1, 'Im Ziel'),
              feld(2, 'Abgemeldete'),
              if (offen) CheckboxListTile(contentPadding: EdgeInsets.zero, value: geklaert, title: const Text('Differenz ist geklärt'), onChanged: (v) => setzen(() => geklaert = v == true)),
            ]));
    int w(int i) => int.tryParse(f[i].text) ?? 0;
    return ok && await s.dienstZaehlung(z, w(0), w(1), w(2), geklaert: geklaert);
  }

  List<Widget> _zeitplan(J d) => [
        _titel('Zeitplan'),
        for (final (i, z) in jl(d['plan']).indexed)
          () {
            final n = z['z'] is Map ? jm(z['z']) : null;
            return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: _zeile(
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text.rich(TextSpan(children: [TextSpan(text: '${fmtHM(jn(z['at']))}  ', style: const TextStyle(fontWeight: FontWeight.w800)), TextSpan(text: js(z['text']))])),
                    if (n != null) Mut('${ji(n['start'])} gestartet, ${ji(n['ziel'])} im Ziel, ${ji(n['ab'])} abgemeldet'),
                    if (n != null && jb(n['offen'])) _warn('Differenz der Zählung: ${ji(n['diff'])}'),
                  ]),
                  jb(z['zk']) && jb(d['lead']) ? smallBtn('Zählkontrolle', key: Key('dienst-zaehlen-$i'), _knopf(() => _zaehlen(z))) : null,
                ));
          }(),
      ];

  // ---------- Hilfeleistungen ----------
  Future<bool> _hilfe() async {
    final n = int.tryParse(_n.text) ?? 1, ok = await s.dienstHilfe(_art!.isEmpty ? _andere.text : _art!, n, int.tryParse(_san.text) ?? 0, _bem.text);
    if (ok && mounted) {
      setState(() => _art = null);
      _andere.clear();
      _bem.clear();
      _n.text = '1';
      _san.text = '0';
    }
    return ok;
  }

  List<Widget> _hilfeleistungen(J d) {
    final arten = [for (final x in (d['arten'] as List? ?? const [])) '$x'], namen = {for (final p in jl(d['posten'])) p['id']: dPosten(p)}, l = jl(d['hilfe']);
    Widget zahl(String key, TextEditingController c, String t) => Expanded(
        child: TextField(key: Key(key), controller: c, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)], decoration: InputDecoration(labelText: tr(t))));
    return [
      _titel('Hilfeleistungen'),
      if (jb(d['dabei']) || jb(d['lead'])) ...[
        Wrap(spacing: 8, children: [
          for (final a in [...arten, '']) ChoiceChip(key: Key('dienst-art-$a'), label: Text(a.isEmpty ? 'Andere' : a), selected: _art == a, onSelected: (v) => setState(() => _art = v ? a : null)),
        ]),
        if (_art != null) ...[
          if (_art!.isEmpty) TextField(key: const Key('dienst-andere'), controller: _andere, maxLength: 40, decoration: InputDecoration(labelText: tr('Art')), onChanged: (_) => setState(() {})),
          Row(children: [zahl('dienst-anzahl', _n, 'Anzahl'), const SizedBox(width: 12), zahl('dienst-san', _san, 'Davon an Sanität übergeben')]),
          TextField(controller: _bem, maxLength: 200, decoration: InputDecoration(labelText: tr('Bemerkung'))),
          const Mut('Keine Namen und keine medizinischen Angaben. Gespeichert wird nur der Posten.'),
          _gross('dienst-erfassen', 'Erfassen', _art!.isEmpty && _andere.text.trim().isEmpty ? null : _knopf(_hilfe)),
        ],
      ],
      if (l.isEmpty) const Mut('Noch keine Hilfeleistungen.'),
      for (final h in l)
        Row(children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text.rich(TextSpan(children: [TextSpan(text: '${fmtHM(jn(h['at']))} ${ji(h['n'])}× '), TextSpan(text: js(h['art']))])),
            Mut([if ((ji(h['san']) ?? 0) > 0) tr('davon ${ji(h['san'])} an Sanität'), js(namen[h['posten']]), js(h['bem'])].where((x) => x.isNotEmpty).join(' · ')),
          ])),
          if (jb(h['mine']) || jb(d['lead']))
            IconButton(
                tooltip: trn('Löschen'),
                icon: const Icon(Icons.delete_outline),
                onPressed: _knopf(() async => await confirmDlg(context, 'Hilfeleistung löschen?', ok: 'Löschen', danger: true) && await s.dienstHilfeWeg(h))),
        ]),
    ];
  }

  List<Widget> _anlass(J a) {
    final z = [for (final k in ['veranstalter', 'kontakt', 'sanitaet']) js(a[k])].where((x) => x.isNotEmpty).toList(), tel = js(a['telefon']);
    if (z.isEmpty && tel.isEmpty) return const [];
    return [
      _titel('Angaben zum Anlass'),
      for (final x in z) Text(x),
      if (tel.isNotEmpty) Align(alignment: Alignment.centerLeft, child: smallBtn('📞 Anrufen', () => telAnruf(s, tel))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PanelHead('Posten', onClose: () => widget.map.openPanel(null)),
      if (d != null)
        Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
          if (s.offline) _warn('Kein Netz: Der Stand kann veraltet sein. Per Funk klären.'),
          ..._mein(d),
          ..._ernstfall(d),
          ..._betrieb(d),
          _titel('Alle Posten'),
          if (jl(d['posten']).isEmpty) const Mut('Noch keine Posten.'),
          for (final p in jl(d['posten'])) _posten(d, p),
          if (jl(d['people']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Mut('${tr('Ohne Posten')}: ${jl(d['people']).map((x) => js(x['name'])).join(', ')}')),
          if (d['gw'] is Map) ..._grenzwerte(jm(d['gw'])),
          if (jl(d['plan']).isNotEmpty) ..._zeitplan(d),
          ..._hilfeleistungen(d),
          if (d['anlass'] is Map) ..._anlass(jm(d['anlass'])),
        ])),
    ]);
  }
}
