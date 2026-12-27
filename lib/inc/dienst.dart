// Sicherungsdienst: Band über der Karte (Postenkontrolle, wartender Ernstfall, Wechsel zwischen Dienst und Ernstfall, Betrieb), Fenster
// «Posten» und Posten auf der Karte. Zustand: store_dienst.dart, Regeln: dienst_regeln.dart.
// Der Ernstfall ruft Hilfe für andere; für die eigene Notlage bleibt der Notruf (SOS), bewusst an einem anderen Ort.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'dienst_regeln.dart';
import 'dienst_wasser.dart';
import 'rueckzug.dart';
import 'store.dart';
import 'util.dart';
import 'wasser_regeln.dart';

LatLng? _ort(J p) => jd(p['lat']) == null || jd(p['lon']) == null ? null : llOf(p);

/// Hinweise zum Dienst oben auf der Karte
Widget? dienstBand(BuildContext c, IncStore s, MapCtl map, String? panel) {
  final d = s.dienst;
  if (d == null && !s.ernstfallWartet) return null;
  final frage = s.pkFrage, ef = dErnstfall(d), b = jm(d?['betrieb'] ?? const {}), zustand = js(b['st']), vor = jb(d?['lead']) ? js(b['vor']) : '', raeum = dRaeumung(d);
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
    // eigene Farbe, nie das Rot des Rückzugsalarms
    if (raeum != null)
      leiste('dienst-raeumung', raeumGelb, raeumTitel,
          text: raeum['rest'] == null ? null : '${tr('Noch im Wasser')}: ${ji(raeum['rest'])}', knopf: panel != 'dienst' ? 'Ansehen' : null, los: () => map.openPanel('dienst'), schrift: Colors.black),
    if (d != null && dAn(d, 'betrieb') && (zustand != 'offen' || vor.isNotEmpty))
      leiste('dienst-betrieb', dBetriebFarbe[zustand] ?? Colors.grey, dBetriebName[zustand] ?? zustand,
          text: [js(b['grund']), if (vor.isNotEmpty) '⚠ ${tr('Vorschlag: ${dBetriebName[vor] ?? vor}')}'].where((x) => x.isNotEmpty).join(' · '),
          knopf: vor.isNotEmpty && panel != 'dienst' ? 'Ansehen' : null,
          los: () => map.openPanel('dienst')),
  ];
  return l.isEmpty ? null : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: l);
}

const _kartenname = TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 3), Shadow(blurRadius: 3)]);

/// Strecke, Fahrrinnen, Ausstiegsstellen und Wassergebiet (der Server schickt nur Eingeschaltetes), dazu die
/// Posten auf der Karte: Nummer, Farbe und Zeichen des Standes. Antippen öffnet das Fenster.
List<Widget> dienstLayers(IncStore s, MapCtl map) {
  final d = s.dienst;
  if (d == null || !s.vis('posten')) return const [];
  // wer noch nicht dran oder schon fertig ist, steht nur in der Liste
  final l = [for (final p in jl(d['posten'])) if (_ort(p) != null && p['st'] != 'aus') p], k = jm(d['karte'] ?? const {});
  Color farbe(J p) => dStandFarbe[p['st']] ?? Colors.grey;
  List<LatLng> zone(J p) => p['boot'] is Map && p['st'] != 'aus' ? jointPts(jm(p['boot'])['zone']) : const [];
  final gebiet = jointPts(k['gebiet']), strecke = jointPts(k['strecke']), zonen = [for (final p in jl(d['posten'])) if (zone(p).length > 2) p], aus = [for (final a in jl(k['aus'])) if (llOf(a) != null) a];
  return [
    if (gebiet.length > 2 || zonen.isNotEmpty)
      PolygonLayer(polygons: [
        if (gebiet.length > 2) Polygon(points: gebiet, color: gebietFarbe.withValues(alpha: .04), borderColor: gebietFarbe, borderStrokeWidth: 1),
        for (final p in zonen)
          Polygon(points: zone(p), color: farbe(p).withValues(alpha: .08), borderColor: farbe(p), borderStrokeWidth: 2, pattern: StrokePattern.dashed(segments: const [8, 6])),
      ]),
    if (strecke.length > 1 || jl(k['rinnen']).isNotEmpty)
      PolylineLayer(polylines: [
        if (strecke.length > 1) Polyline(points: strecke, color: streckeFarbe, strokeWidth: 4, borderColor: Colors.white.withValues(alpha: .8), borderStrokeWidth: 1.5),
        for (final r in jl(k['rinnen'])) Polyline(points: jointPts(r['pts']), color: rinneFarbe, strokeWidth: 3, pattern: StrokePattern.dashed(segments: const [10, 8])),
      ]),
    // ein Boot hat seine Zone statt eines Umkreises
    CircleLayer(circles: [
      for (final p in l)
        if (p['boot'] is! Map)
          CircleMarker(point: _ort(p)!, radius: jd(p['um']) ?? 0, useRadiusInMeter: true, color: farbe(p).withValues(alpha: .12), borderColor: farbe(p), borderStrokeWidth: 1.5),
    ]),
    if (aus.isNotEmpty)
      MarkerLayer(markers: [
        for (final a in aus)
          Marker(
              point: llOf(a)!,
              width: 130,
              height: 104,
              child: Semantics(
                  label: '${tr('Ausstiegsstelle')}: ${js(a['name'])}',
                  excludeSemantics: true,
                  child: Stack(alignment: Alignment.center, children: [
                    Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: ausstiegFarbe, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                        child: const Icon(Icons.arrow_upward, color: Colors.white, size: 16)),
                    // der Name steht über der Stelle, bei einem Posten am gleichen Ort über dessen Schild (sein Name steht darunter)
                    Positioned(
                        left: 0,
                        right: 0,
                        bottom: l.any((p) => geoDist(_ort(p)!, llOf(a)!) < 60) ? 82 : 66,
                        child: m.Text('↑ ${js(a['name'])}', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: _kartenname)),
                  ]))),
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
                          child: m.Text(js(p['name']), maxLines: 1, overflow: TextOverflow.ellipsis, style: _kartenname)),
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

class _DienstPanelState extends State<DienstPanel> with DienstTeil {
  IncStore get s => widget.s;
  final _was = TextEditingController(), _grund = TextEditingController(), _andere = TextEditingController(), _bem = TextEditingController();
  final _n = TextEditingController(text: '1'), _san = TextEditingController(text: '0');
  String? _art; // gewähltes Szenario, '' = Andere
  Set<int>? _wahl; // von Hand geänderte Verteilung, null = wie auf dem Server

  @override
  void dispose() {
    for (final c in [_was, _grund, _andere, _bem, _n, _san]) {
      c.dispose();
    }
    super.dispose();
  }

  void _zeigen(LatLng p) {
    if (MediaQuery.of(context).size.width < 760) widget.map.openPanel(null);
    widget.map.centerOn(p, zoom: 17);
  }

  // ---------- eigener Posten ----------
  List<Widget> _mein(J d) {
    final m = s.dienstMe;
    if (m == null) return const [];
    if (jb(m['ef'])) return [dTitel('Du bist im Ernstfall'), dGross('dienst-zurueck', 'Zurück an meinen Posten', knopf(s.dienstZurueck))];
    if (js(m['name']).isEmpty) return const [Padding(padding: EdgeInsets.only(top: 8), child: Mut('Du bist zurzeit keinem Posten zugeteilt.'))];
    final da = jb(m['da']), p = jl(d['posten']).where((x) => x['id'] == m['posten']).firstOrNull, ort = p == null ? null : _ort(p);
    final boot = p?['boot'] is Map ? jm(p!['boot']) : null, plaetze = ji(boot?['plaetze']), anBord = s.eigeneZahl('aufgenommen') - s.eigeneZahl('abgegeben');
    return [
      dTitel('${tr('Mein Posten')}: ${js(m['name'])}'),
      if (js(m['wartet']).isNotEmpty) dWarn('Bleib an ${js(m['wartet'])}, bis deine Ablösung dort ist.'),
      Mkv([
        ('bis', m['bis'] == null ? '' : fmtHM(jn(m['bis']))),
        ('danach', js(m['danach'])),
        ('Ablösung', js(m['abl'])),
        ('Auftrag', js(m['auftrag'])),
        if (boot != null) ...[
          ('Boot', js(boot['fz'])),
          ('Besatzung', [for (final x in [...jl(p!['people']), ...jl(p['frei'])]) js(x['name'])].join(', ')),
          if (plaetze != null && (dAn(d, 'zaehlung') || dAn(d, 'raeumung'))) ('Im Boot aufgenommen', tr('$anBord von $plaetze')),
          ('Zone', tr(zonenLage[boot['lage']] ?? '')),
        ],
        ('Funk', js(d['funk'])),
        ('Einsatzleitung', js(d['fue'])),
        for (final z in dNaechste(d, s.now, 2)) (fmtHM(jn(z['at'])), js(z['text'])),
        ('Nächste Kontrolle', m['ku'] == null ? '' : fmtHM(jn(m['ku']))),
      ]),
      dGross('dienst-am-posten', da ? 'Posten verlassen' : 'Bin am Posten', knopf(() => s.dienstPosten(!da, posten: m['posten'])), voll: !da),
      if (da && m['ku'] != null) dGross('dienst-ok', 'Alles in Ordnung', knopf(s.pkOk), voll: m['ko'] != null),
      if (jb(m['wasser']) && m['ku'] != null) Mut('Postenkontrolle auf dem Boot, alle ${ji(d['komin'])} min'),
      if (ort != null) dGross('dienst-zeigen', 'Auf der Karte zeigen', () => _zeigen(ort), voll: false),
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
      dTitel('Ernstfall'),
      if (e != null) ...[
        Text('${js(e['text'])} · ${fmtHM(jn(e['at']))}', style: const TextStyle(color: rzRot, fontWeight: FontWeight.w800)),
        TextField(key: const Key('dienst-was'), controller: _was, maxLength: 300, decoration: InputDecoration(labelText: tr('Was ist passiert?')), onChanged: (_) => setState(() {})),
        Wrap(spacing: 8, runSpacing: 6, children: [
          FilledButton(
              key: const Key('dienst-nachreichen'),
              onPressed: _was.text.trim().isEmpty
                  ? null
                  : knopf(() async {
                      final ok = await s.ernstfallText(e, _was.text);
                      if (ok && mounted) _was.clear();
                      return ok;
                    }),
              child: const Text('An alle im Dienst senden')),
          if (jb(e['may']))
            OutlinedButton(key: const Key('dienst-fehlalarm'), style: OutlinedButton.styleFrom(foregroundColor: rzRot), onPressed: knopf(() => _fehlalarm(e)), child: const Text('Fehlalarm')),
        ]),
        if (dSee(d) && jb(d['dabei'])) RichtungZeigen(s: s),
        if (jb(d['lead'])) ..._verteilen(d, e),
        const SizedBox(height: 12),
      ],
      HalteKnopf(
          key: const Key('dienst-ernstfall'),
          text: e == null ? 'Ernstfall' : 'Weiterer Ernstfall',
          gesperrt: busy,
          onAusloesen: () => unawaited(tun(() async {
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
      dTitel('Kräfte verteilen'),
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
      for (final p in dLeerDurch(d, soll)) dWarn('${dPosten(p)} wird leer.'),
      FilledButton(
          key: const Key('dienst-verteilen'),
          onPressed: hin.isEmpty && zurueck.isEmpty
              ? null
              : knopf(() async {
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
      dTitel('Betrieb'),
      Row(children: [
        Chip2(dBetriebName[st] ?? st, color: dBetriebFarbe[st] ?? Colors.grey, fg: Colors.white),
        const SizedBox(width: 8),
        if (b['at'] != null) Expanded(child: Mut('seit ${fmtHM(jn(b['at']))}')),
      ]),
      if (js(b['grund']).isNotEmpty) Text(js(b['grund'])),
      if (jb(d['lead'])) ...[
        if (vor.isNotEmpty) dWarn('Vorschlag: ${dBetriebName[vor] ?? vor}'),
        TextField(key: const Key('dienst-grund'), controller: _grund, maxLength: 200, decoration: InputDecoration(labelText: tr('Grund'))),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final z in dBetriebSetzen.entries)
            if (z.key != st)
              (z.key == vor ? FilledButton.new : OutlinedButton.new)(
                  key: Key('dienst-betrieb-${z.key}'),
                  onPressed: knopf(() async {
                    final ok = await s.dienstBetrieb(z.key, _grund.text);
                    if (ok && mounted) _grund.clear();
                    return ok;
                  }),
                  child: Text(z.value)),
        ]),
        if (st == 'gesperrt') ...[
          const Mut('Der Betrieb ist gesperrt. Sind noch Kräfte im oder am Wasser, löse den Rückzugsalarm aus.'),
          if (dErnstfall(d) != null) dWarn('Es läuft ein Ernstfall: Löse den Rückzugsalarm auch dort aus.'),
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
          if (p['boot'] is Map) _boot(d, p, jm(p['boot'])),
          for (final x in jl(p['people']))
            _person(
                js(x['name']),
                _personText(x),
                !lead || jb(x['ef'])
                    ? null
                    : jb(x['ka'])
                        ? smallBtn('Per Funk in Ordnung', knopf(() => s.pkOk(ji(x['id']))), primary: true)
                        : smallBtn(jb(x['da']) ? 'Per Funk weg' : 'Per Funk da', knopf(() => s.dienstPosten(!jb(x['da']), posten: p['id'], person: ji(x['id']))))),
          for (final f in jl(p['frei']))
            _person(js(f['name']), tr('ohne Konto'), lead ? smallBtn(jb(f['da']) ? 'Per Funk weg' : 'Per Funk da', knopf(() => s.dienstPosten(!jb(f['da']), frei: f['id']))) : null),
          if (p['wechsel'] != null) Mut('Wechsel um ${fmtHM(jn(p['wechsel']))}'),
        ]));
  }

  /// Boot: Fahrzeug, Lage zur Zone, Kontrolle und freie Plätze. Die Leitung kann per Funk nachfragen und das festhalten.
  Widget _boot(J d, J p, J b) {
    final z = jm(p['zahlen'] ?? const {}), frei = freiePlaetze(b, ji(z['auf']) ?? 0, ji(z['weg']) ?? 0), lage = js(b['lage']), da = jl(p['people']).where((x) => jb(x['da']) && !jb(x['ef'])).firstOrNull;
    return _person(
        js(b['fz']),
        [
          lage.isEmpty ? tr(bootArt[b['art']] ?? 'Ufer') : '${tr(zonenLage[lage] ?? lage)}${b['aussen'] == null ? '' : ' ${tr('seit ${fmtHM(jn(b['aussen']))}')}'}',
          if (b['kon'] != null) '${tr('Nächste Kontrolle')} ${fmtHM(jn(b['kon']))}',
          if (frei != null && (dAn(d, 'zaehlung') || dAn(d, 'raeumung'))) tr('noch $frei Plätze'),
        ].join(' · '),
        jb(d['lead']) && lage.isNotEmpty && lage != 'innen' && da != null
            ? smallBtn('Per Funk in Ordnung', key: Key('boot-funk-${ji(p['nr'])}'), knopf(() => s.pkOk(ji(da['id']))))
            : null);
  }

  // ---------- Grenzwerte, Zeitplan ----------
  List<Widget> _grenzwerte(J d, J g) {
    final betrieb = dAn(d, 'betrieb'), einheit = js(jm(d['wind'] ?? const {})['einheit']);
    final tief = tr(betrieb ? 'Einschränken' : 'Achtung'), hoch = tr(betrieb ? 'Sperren' : 'Kritisch');
    return [
        dTitel('Grenzwerte'),
        if (dAn(d, 'pegel')) Mut(js(g['station']).isEmpty ? 'Keine Messstation in der Nähe' : js(g['station'])),
        for (final w in jl(g['werte']))
          () {
            final wert = jn(w['wert']), art = js(w['art']), stufe = ji(w['st']) ?? 0;
            final t = '${tr(dWertName[art] ?? art)}: ${wert == null ? tr('kein aktueller Wert') : dWert(art, wert, einheit)}${stufe > 0 && !betrieb ? ' · ${stufe > 1 ? hoch : tief}' : ''}${w['at'] == null ? '' : ' · ${fmtHM(jn(w['at']))}'}';
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // ein fehlender Wert gilt nie als in Ordnung
              stufe > 0 || wert == null ? dWarn(t) : Text(t),
              Mut('$tief ${dWert(art, jn(w['e']), einheit)}, $hoch ${dWert(art, jn(w['s']), einheit)}'),
            ]);
          }(),
      ];
  }

  Future<bool> _zaehlen(J z) async {
    final n = jm(z['z'] ?? const {}), offen = jb(n['offen']), lauf = jm(s.dienst?['zahl'] ?? const {});
    // Noch nichts gemeldet: die laufende Zählung vorschlagen, wer im Boot sitzt gilt als abgemeldet
    int start(String k) => z['z'] is Map ? ji(n[k]) ?? 0 : (ji(lauf[k]) ?? 0) + (k == 'ab' ? ji(lauf['auf']) ?? 0 : 0);
    final f = [for (final k in ['start', 'ziel', 'ab']) TextEditingController(text: '${start(k)}')];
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
        dTitel('Zeitplan'),
        for (final (i, z) in jl(d['plan']).indexed)
          () {
            final n = z['z'] is Map ? jm(z['z']) : null;
            return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: _zeile(
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text.rich(TextSpan(children: [TextSpan(text: '${fmtHM(jn(z['at']))}  ', style: const TextStyle(fontWeight: FontWeight.w800)), TextSpan(text: js(z['text']))])),
                    if (n != null) Mut('${ji(n['start'])} gestartet, ${ji(n['ziel'])} im Ziel, ${ji(n['ab'])} abgemeldet'),
                    if (n != null && jb(n['offen'])) dWarn('Differenz der Zählung: ${ji(n['diff'])}'),
                  ]),
                  jb(z['zk']) && jb(d['lead']) ? smallBtn('Zählkontrolle', key: Key('dienst-zaehlen-$i'), knopf(() => _zaehlen(z))) : null,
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
      dTitel('Hilfeleistungen'),
      if (jb(d['dabei']) || jb(d['lead'])) ...[
        Wrap(spacing: 8, children: [
          for (final a in [...arten, '']) ChoiceChip(key: Key('dienst-art-$a'), label: Text(a.isEmpty ? 'Andere' : a), selected: _art == a, onSelected: (v) => setState(() => _art = v ? a : null)),
        ]),
        if (_art != null) ...[
          if (_art!.isEmpty) TextField(key: const Key('dienst-andere'), controller: _andere, maxLength: 40, decoration: InputDecoration(labelText: tr('Art')), onChanged: (_) => setState(() {})),
          Row(children: [zahl('dienst-anzahl', _n, 'Anzahl'), const SizedBox(width: 12), zahl('dienst-san', _san, 'Davon an Sanität übergeben')]),
          TextField(controller: _bem, maxLength: 200, decoration: InputDecoration(labelText: tr('Bemerkung'))),
          const Mut('Keine Namen und keine medizinischen Angaben. Gespeichert wird nur der Posten.'),
          dGross('dienst-erfassen', 'Erfassen', _art!.isEmpty && _andere.text.trim().isEmpty ? null : knopf(_hilfe)),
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
                onPressed: knopf(() async => await confirmDlg(context, 'Hilfeleistung löschen?', ok: 'Löschen', danger: true) && await s.dienstHilfeWeg(h))),
        ]),
    ];
  }

  List<Widget> _anlass(J a) {
    final z = [for (final k in ['veranstalter', 'kontakt', 'sanitaet']) js(a[k])].where((x) => x.isNotEmpty).toList(), tel = js(a['telefon']);
    if (z.isEmpty && tel.isEmpty) return const [];
    return [
      dTitel('Angaben zum Anlass'),
      for (final x in z) Text(x),
      if (tel.isNotEmpty) Align(alignment: Alignment.centerLeft, child: smallBtn('📞 Anrufen', () => telAnruf(s, tel))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst;
    // Läuft die Räumung oder ein Ernstfall, steht sie zuoberst
    final raeumOben = dRaeumung(d) != null || (dErnstfall(d) != null && jb(d?['lead']));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PanelHead('Posten', onClose: () => widget.map.openPanel(null)),
      if (d != null)
        Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: [
          if (s.offline) dWarn('Kein Netz: Der Stand kann veraltet sein. Per Funk klären.'),
          ..._mein(d),
          if (raeumOben) RaeumungTeil(s: s, map: widget.map, hinweis: dRaeumung(d) == null),
          ..._ernstfall(d),
          if (dAn(d, 'betrieb')) ..._betrieb(d),
          // An einem Fest ohne Teilnehmende auf dem Wasser zählt zuerst, wem geholfen wurde
          if (dFest(d)) ..._hilfeleistungen(d),
          if (d['wind'] is Map || dAn(d, 'messung')) WindTeil(s: s),
          if (d['gw'] is Map) ..._grenzwerte(d, jm(d['gw'])),
          ZaehlTeil(s: s),
          dTitel('Alle Posten'),
          if (jl(d['posten']).isEmpty) const Mut('Noch keine Posten.'),
          for (final p in jl(d['posten'])) _posten(d, p),
          if (jl(d['people']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Mut('${tr('Ohne Posten')}: ${jl(d['people']).map((x) => js(x['name'])).join(', ')}')),
          if (jl(d['plan']).isNotEmpty) ..._zeitplan(d),
          if (!raeumOben) RaeumungTeil(s: s, map: widget.map),
          if (!dFest(d)) ..._hilfeleistungen(d),
          if (d['anlass'] is Map) ..._anlass(jm(d['anlass'])),
          EinstellungenTeil(s: s, map: widget.map),
        ])),
    ]);
  }
}
