// Regenradar, Regenprognose, Blitzgebiete und Wind auf der Karte (Gegenstück zu wetterebenen.ts und wetter-teile.ts der Web-App): Ebenen,
// Abschnitt «Wetter» im Fenster «Ansicht», klein die Zeit der Daten, die Leiste «Verlauf und Prognose» und «Wetter am Einsatzort».
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'piktogramme.dart';
import 'util.dart';
import 'wasser_regeln.dart' show windText, windrose;
import 'wetter_regeln.dart';
import 'wetter_stand.dart';
import 'wind_ebene.dart';
import 'wind_regeln.dart';

const _gemessen = Color(0xFF1F6FC4), _berechnet = Color(0xFF0B7A75), _prognose = Color(0xFF7A4BB5), _alt = Color(0xFFFFD54F), _aufAlt = Color(0xFF222222);

const _titel = {'regen': 'Regenradar', 'blitze': 'Blitzgebiete', 'wind': 'Wind'}, _kurz = {'regen': 'Regen', 'blitze': 'Blitze', 'wind': 'Wind'};

/// Farbe des Zeichens nach Alter der Blitze in Minuten
const _blitzfarben = {0: '#ffe600', 10: '#ff9800', 20: '#b0603a'};

Widget _blitzbild(int alter) => svgBild(
    '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="M13 1 4 14h6l-2 9 11-14h-7z" fill="${_blitzfarben[alter] ?? _blitzfarben[20]}" stroke="#111" stroke-width="1.6"/></svg>',
    width: 22,
    height: 22);

/// Ebenen über den Fachkarten, unter allem anderen; lässt Antippen durch, ausser auf Windstationen mit [tippen]
class Wetterebenen extends StatelessWidget {
  const Wetterebenen(this.w, {super.key, this.tippen});
  final Wetterstand w;
  final void Function(J station, String? zeit)? tippen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: w,
      builder: (_, _) {
        final blitze = w.blitze, wind = w.wind, stufen = w.windstufen, d = w.deckkraft / 100;
        Widget ebenen = IgnorePointer(
            child: Stack(fit: StackFit.expand, children: [
          ?_bild(w.regenbild, jm(w.lage?['grenzen']), d),
          ?_bild(wind?.flaeche, wind?.feld?.bildgrenzen ?? const {}, d),
          if (blitze.isNotEmpty)
            Opacity(
                opacity: (d + 1) / 2,
                child: Stack(fit: StackFit.expand, children: [
                  PolygonLayer(simplificationTolerance: 0, polygons: [
                    for (final b in blitze)
                      for (final (i, r) in (b['ringe'] as List? ?? const []).indexed)
                        if (i == 0)
                          if (_ring(r) case final p when p.length > 2)
                            Polygon(
                                points: p,
                                holePointsList: [for (final l in (b['ringe'] as List).skip(1)) _ring(l)],
                                color: Colors.white.withValues(alpha: .35),
                                borderColor: const Color(0xFF111111),
                                borderStrokeWidth: 1.8),
                  ]),
                  MarkerLayer(rotate: true, markers: [
                    for (final b in blitze)
                      if (jd(b['breite']) != null && jd(b['laenge']) != null)
                        Marker(point: LatLng(jd(b['breite'])!, jd(b['laenge'])!), width: 22, height: 22, child: _blitzbild(ji(b['alter']) ?? 20)),
                  ]),
                ])),
          if (wind?.feld case final feld?) Windpfeile(feld, stufen, farbig: wind?.flaeche == null),
        ]));
        if (wind != null && wind.stationen.isNotEmpty) ebenen = Stack(fit: StackFit.expand, children: [ebenen, Windstationen(wind, stufen, tippen: tippen)]);
        return ebenen;
      });
}

Widget? _bild(MemoryImage? bild, J grenzen, double deckkraft) {
  final [s, w, n, o] = [for (final k in const ['sued', 'west', 'nord', 'ost']) jd(grenzen[k])];
  if (bild == null || s == null || w == null || n == null || o == null) return null;
  return OverlayImageLayer(overlayImages: [
    OverlayImage(key: ObjectKey(bild), bounds: LatLngBounds(LatLng(s, w), LatLng(n, o)), imageProvider: bild, opacity: deckkraft, gaplessPlayback: false),
  ]);
}

List<LatLng> _ring(Object? r) => [
      for (final p in r is List ? r : const [])
        if (p is List && p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

/// Quellenangabe auf der Karte, kurz wegen des Handys; der volle Hinweis steht im Abschnitt «Wetter»
List<String> wetterQuellen(Wetterstand w) => [if (w.regenbild != null || w.wind != null) 'MeteoSchweiz', if (w.blitze.isNotEmpty) 'EUMETSAT'];

Widget _stufen(List<J> stufen, [String Function(J)? text]) => Row(children: [
      for (final s in stufen)
        Expanded(
            child: Column(children: [
          Container(height: 9, color: hexColor(s['farbe'])),
          m.Text(text?.call(s) ?? js(s['ab']), style: const TextStyle(fontSize: 11)),
        ])),
    ]);

Widget _windstufen(Wetterstand w) => _stufen(w.windstufen, (s) => '${kmh(jd(s['ab']) ?? 0)}');

/// Abschnitt «Wetter» im Fenster «Ansicht»; leer, wenn es hier kein Wetter gibt. [verlauf] öffnet die Leiste auf der Karte.
class Wetterwahl extends StatefulWidget {
  const Wetterwahl(this.w, {super.key, required this.verlauf});
  final Wetterstand w;
  final VoidCallback verlauf;

  @override
  State<Wetterwahl> createState() => _WetterwahlState();
}

class _WetterwahlState extends State<Wetterwahl> {
  Wetterstand get w => widget.w;

  @override
  void initState() {
    super.initState();
    w.gebraucht();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: w,
      builder: (c, _) {
        if (w.arten.isEmpty) return const SizedBox.shrink();
        final aktiv = w.aktiv;
        return Column(key: const Key('wetter'), crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Divider(),
          Text('Wetter', style: Theme.of(c).textTheme.titleSmall),
          for (final s in w.staende)
            CheckboxListTile(
                key: Key('wetter-${s.art}'),
                dense: true,
                value: w.an.contains(s.art),
                onChanged: (_) => w.umschalten(s.art),
                title: Text(_titel[s.art]!),
                subtitle: w.an.contains(s.art) ? Align(alignment: Alignment.centerLeft, child: _alter(s)) : null),
          if (w.mitVerlauf)
            SizedBox(width: double.infinity, child: OutlinedButton.icon(key: const Key('wetter-verlauf-oeffnen'), onPressed: widget.verlauf, icon: const Icon(Icons.timeline), label: const Text('Verlauf und Prognose'))),
          if (aktiv.isNotEmpty) ...[
            Row(children: [
              const Text('Deckkraft'),
              Expanded(child: Slider(key: const Key('wetter-deckkraft'), min: 20, max: 100, value: w.deckkraft.toDouble(), label: '${w.deckkraft} %', onChanged: w.deckkraftSetzen)),
              m.Text('${w.deckkraft} %'),
            ]),
            if (aktiv.contains('regen')) ...[
              if (w.stufen.isNotEmpty) ...[const Mut('Regen in mm/h', size: 12), _stufen(w.stufen)],
              const Mut('Berge können Regen vor dem Radar verdecken: In Alpentälern kann es regnen, ohne dass die Karte etwas zeigt.', size: 12),
            ],
            if (aktiv.contains('blitze')) ...[
              const SizedBox(height: 6),
              Wrap(spacing: 12, runSpacing: 4, children: [
                for (final (alter, text) in const [(0, 'unter 10 min'), (10, '10 bis 20 min'), (20, '20 bis 30 min')])
                  Row(mainAxisSize: MainAxisSize.min, children: [_blitzbild(alter), const SizedBox(width: 2), Text(text, style: const TextStyle(fontSize: 13))]),
              ]),
              const Mut('Blitze sind nur ungefähr verortet und nicht vollständig. Kein Zeichen heisst nicht: keine Gefahr.', size: 12),
            ],
            if (aktiv.contains('wind')) ...[
              const SizedBox(height: 6),
              if (w.windstufen.isNotEmpty) ...[const Mut('Böen in km/h', size: 12), _windstufen(w)],
              const Mut('Gemessen wird nur an den Stationen. Die Zahl nennt die Böen, die Spitze zeigt, wohin der Wind weht. Eine Station antippen für Mittelwind, Höhe und Messzeit.', size: 12),
              const Mut(_hinweisWind, size: 12),
            ],
            const SizedBox(height: 4),
            m.Text([if (aktiv.contains('regen') || aktiv.contains('wind')) 'MeteoSchweiz', if (aktiv.contains('blitze')) tr('Enthält veränderte Meteosat-Daten von EUMETSAT ${DateTime.now().year}')].join(' · '),
                style: TextStyle(fontSize: 11, color: Theme.of(c).colorScheme.onSurfaceVariant)),
          ],
        ]);
      });

  Widget _alter(Ebenenstand s) {
    final keine = s.frische == Frische.keine, warnen = keine ? !s.laedt : s.frische == Frische.veraltet;
    return _marke(tr(keine ? (s.laedt ? 'lädt …' : 'keine Daten') : 'vor ${s.minuten} min'), warnen ? _alt : null);
  }
}

const _hinweisWind = 'Der Wind kann örtlich stark abweichen, vor allem in Tälern und auf Seen. Keine Sturmwarnung.';

/// Kurze Angabe, mit [farbe] als Schild
Widget _marke(String text, Color? farbe) {
  final t = m.Text(text, style: TextStyle(fontSize: 12.5, fontWeight: farbe == null ? null : FontWeight.bold, color: farbe == null ? null : (farbe == _alt ? _aufAlt : Colors.white)));
  return farbe == null ? t : Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1), decoration: BoxDecoration(color: farbe, borderRadius: BorderRadius.circular(12)), child: t);
}

/// Unten auf der Karte: klein die Zeit der Daten, auf Wunsch die Leiste «Verlauf und Prognose» oder «Wetter am Einsatzort»
class Wetterfuss extends StatelessWidget {
  const Wetterfuss(this.w, {super.key});
  final Wetterstand w;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: w,
      builder: (c, _) => w.ortOffen
          ? _tafel(c, const Key('wetter-ort'), _ort(c))
          : w.offen
              ? _tafel(c, const Key('wetter-leiste'), _leiste(c))
              : w.aktiv.isNotEmpty
                  ? _knapp(c)
                  : const SizedBox.shrink());

  Widget _tafel(BuildContext c, Key key, List<Widget> inhalt) => ConstrainedBox(
      key: key,
      constraints: BoxConstraints(maxWidth: 560, maxHeight: MediaQuery.of(c).size.height * .6),
      child: Material(
          elevation: 4,
          borderRadius: BorderRadius.circular(8),
          child: SingleChildScrollView(padding: const EdgeInsets.all(8), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: inhalt))));

  // ---- Zeit der Daten: «Regen 14:35 · Blitze 14:30», mit Hinweis, wenn etwas veraltet ist oder fehlt ----
  Widget _knapp(BuildContext c) {
    final l = w.staende.where((s) => w.aktiv.contains(s.art)).toList(), warnen = l.any((s) => s.frische != Frische.frisch && !s.laedt);
    final text = [
      for (final s in l)
        if (tr(_kurz[s.art]!) case final name)
          s.frische == Frische.keine ? '$name: ${tr(s.laedt ? 'lädt …' : 'keine Daten')}' : '$name ${wetterUhr(s.zeit)}${s.frische == Frische.veraltet ? ', ${tr('veraltet')}' : ''}',
    ].join(' · ');
    return Material(
        elevation: 2,
        color: warnen ? _alt : null,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
            key: const Key('wetter-zeit'),
            borderRadius: BorderRadius.circular(16),
            onTap: w.mitVerlauf ? w.oeffnen : null,
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Semantics(button: w.mitVerlauf, hint: w.mitVerlauf ? tr('Verlauf und Prognose') : null, child: m.Text(text, style: TextStyle(fontSize: 13, color: warnen ? _aufAlt : null))))));
  }

  // ---- Leiste «Verlauf und Prognose» ----
  List<Widget> _leiste(BuildContext c) {
    final z = w.gewaehlt, zeit = _zeitraum(z), blitze = w.aktiv.contains('blitze');
    final (angabe, farbe) = _angabe(z);
    return [
      Row(children: [
        IconButton.filled(
            key: const Key('wetter-abspielen'),
            tooltip: tr(w.spielt ? 'Anhalten' : 'Abspielen'),
            style: IconButton.styleFrom(backgroundColor: _gemessen, foregroundColor: Colors.white),
            onPressed: w.abspielen,
            icon: Icon(w.spielt ? Icons.pause : Icons.play_arrow)),
        const SizedBox(width: 8),
        Expanded(
            child: Wrap(spacing: 8, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (w.mitOrt)
            InkWell(
                key: const Key('wetter-ort-oeffnen'),
                onTap: w.ortOeffnen,
                child: Semantics(
                    button: true,
                    hint: tr('Wetter am Einsatzort'),
                    child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: m.Text(zeit, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.dotted)))))
          else
            m.Text(zeit, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          KeyedSubtree(key: const Key('wetter-stand'), child: _marke(angabe, farbe)),
        ])),
        IconButton(key: const Key('wetter-leiste-zu'), tooltip: tr('Schliessen'), onPressed: w.schliessen, icon: const Icon(Icons.close)),
      ]),
      SliderTheme(
          // Der Regler steht genau über der Skala
          data: SliderTheme.of(c).copyWith(
              trackHeight: 5, trackShape: _Spur(w.hat(Zeitart.berechnet)), thumbColor: farbe ?? _gemessen, overlayShape: SliderComponentShape.noOverlay, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10)),
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Slider(
                  key: const Key('wetter-regler'),
                  max: 100,
                  value: leistenstelle(z?.versatz ?? 0),
                  semanticFormatterCallback: (_) => '$zeit, $angabe',
                  onChanged: (v) => w.waehlen(leistenversatz(v))))),
      ExcludeSemantics(child: SizedBox(height: 16, child: CustomMultiChildLayout(delegate: _Skala(), children: [for (final (v, t) in _marken) LayoutId(id: v, child: m.Text(tr(t), style: const TextStyle(fontSize: 11.5)))]))),
      if (w.aktiv.contains('regen') && w.stufen.isNotEmpty) ...[
        Mut(z?.art == Zeitart.prognose ? 'Regen in mm in 1 h' : 'Regen in mm/h', size: 11.5),
        _stufen(w.stufen),
      ],
      if (w.aktiv.contains('wind') && w.windstufen.isNotEmpty) ...[const Mut('Böen in km/h', size: 11.5), _windstufen(w)],
      if (z?.stand case final radar?)
        _klein('${tr('Aus dem Radar von ${wetterUhr(radar)} berechnet, keine amtliche Prognose. Neue Gewitter fehlen.')}${blitze ? ' ${tr('Blitze gibt es nur gemessen')}.' : ''}', key: const Key('wetter-berechnet'))
      else if (z?.art == Zeitart.prognose) ...[
        if (w.mitRegenprognose)
          _klein('${tr('Regen: Prognose MeteoSchweiz, Stand ${wetterUhr(w.prognoseStand)}')}${w.prognoseVeraltet ? ' (${tr('veraltet')})' : ''}', warnen: w.prognoseVeraltet),
        if (blitze) _klein(tr('Blitze gibt es nur gemessen')),
      ] else if (w.aktiv.contains('regen') && !w.verlaufLaedt && !w.hat(Zeitart.prognose) && !w.hat(Zeitart.berechnet))
        _klein(tr('Zurzeit keine Regenprognose')),
      ?_windzeile(),
    ];
  }

  /// Der Wind hat einen eigenen Stand: gemessen alle zehn Minuten, als Prognose immer für eine ganze Stunde.
  Widget? _windzeile() {
    const key = Key('wetter-windzeile');
    final a = w.windangabe;
    if (a == null) {
      return w.aktiv.contains('wind') && !w.verlaufLaedt && !w.windprognoseDa ? _klein(tr('Zurzeit keine Windprognose'), key: key) : null;
    }
    if (a.stand == null) return _klein(tr('Wind: gemessen um ${wetterUhr(a.zeit)}'), key: key);
    final von = wetterUhr(wetterZeit(a.zeit)!.subtract(const Duration(hours: 1)));
    return _klein('${tr('Wind: Prognose $von–${wetterUhr(a.zeit)}, MeteoSchweiz, Stand ${wetterUhr(a.stand)}')}${a.veraltet ? ' (${tr('veraltet')})' : ''}', key: key, warnen: a.veraltet);
  }

  Widget _klein(String text, {Key? key, bool warnen = false}) =>
      Container(key: key, margin: const EdgeInsets.only(top: 4), color: warnen ? _alt : null, child: m.Text(text, style: TextStyle(fontSize: 12, color: warnen ? _aufAlt : null)));

  String _zeitraum(Wetterzeit? z) {
    if (z == null) return wetterUhr(w.staende.where((s) => w.aktiv.contains(s.art)).map((s) => s.zeit).nonNulls.firstOrNull);
    return switch (z.art) {
      Zeitart.gemessen => wetterUhr(z.zeit),
      Zeitart.berechnet => tr('etwa ${wetterUhr(z.zeit)}'),
      Zeitart.prognose => '${wetterUhr(wetterZeit(z.zeit)!.subtract(const Duration(hours: 1)))}–${wetterUhr(z.zeit)}',
    };
  }

  (String, Color?) _angabe(Wetterzeit? z) {
    if (z == null) return (tr(w.verlaufLaedt ? 'lädt …' : 'aktuelle Lage'), null);
    final zusatz = switch (w.bildzustand) { Bildzustand.da => '', Bildzustand.laedt => ' · ${tr('lädt …')}', Bildzustand.fehlt => ' · ${tr('keine Daten')}' };
    final min = w.alter(z.zeit);
    return switch (z.art) {
      Zeitart.berechnet => ('${tr('Berechnet, in ${w.bis(z.zeit)} min')}$zusatz', _berechnet),
      Zeitart.prognose => ('${tr('Prognose')}$zusatz', _prognose),
      Zeitart.gemessen => ('${tr(min < 60 ? 'vor $min min' : 'vor ${min ~/ 60} h ${min % 60} min')}$zusatz', _alt),
    };
  }

  // ---- Wetter am Einsatzort ----
  List<Widget> _ort(BuildContext c) {
    final o = w.ort;
    return [
      Row(children: [
        const Expanded(child: Text('Wetter am Einsatzort', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
        IconButton(key: const Key('wetter-ort-zu'), tooltip: tr('Schliessen'), onPressed: w.ortSchliessen, icon: const Icon(Icons.close)),
      ]),
      if (w.ortArten.length > 1)
        Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              for (final a in w.ortArten)
                Expanded(
                    child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Semantics(
                            selected: a == w.ortArt,
                            child: a == w.ortArt
                                ? FilledButton(
                                    key: Key('wetter-ort-$a'), style: FilledButton.styleFrom(backgroundColor: _gemessen, foregroundColor: Colors.white), onPressed: () => w.ortOeffnen(a), child: Text(_kurz[a]!))
                                : OutlinedButton(key: Key('wetter-ort-$a'), onPressed: () => w.ortOeffnen(a), child: Text(_kurz[a]!))))),
            ])),
      if (w.ortLaedt)
        const Text('lädt …')
      else if (o == null)
        const Text('Die Werte lassen sich zurzeit nicht laden.')
      else
        ...w.ortArt == 'wind' ? _windOrt(c, o) : _regenOrt(c, o),
    ];
  }

  List<Widget> _windOrt(BuildContext c, J o) {
    final s = jm(o['station']), stunden = jl(o['stunden']), r = jd(s['richtung']), hoehe = jd(s['hoeheM']);
    String km(Object? m) => ((jd(m) ?? 0) / 1000).toStringAsFixed(1);
    return [
      if (s.isEmpty)
        const Text('Zurzeit keine Windmessung')
      else ...[
        m.Text('${tr('Böen')} ${windText(jd(s['boeen']))}${r == null ? '' : ', ${tr('Wind aus ${windrose(r)}')}'}', key: const Key('wetter-wind-jetzt'), style: const TextStyle(fontWeight: FontWeight.bold)),
        m.Text([js(s['name']), tr('${km(o['stationDistanzM'])} km entfernt'), if (hoehe != null) tr('${hoehe.round()} m ü. M.'), tr('gemessen um ${wetterUhr(o['zeit'])}')].join(', '), style: const TextStyle(fontSize: 13)),
      ],
      if (stunden.isNotEmpty) ...[
        const SizedBox(height: 6),
        const Mut('Bis 6 Stunden (Böen in km/h, Richtung)', size: 12),
        // Mindestens bis 40 km/h, damit schwacher Wind nicht bedrohlich aussieht
        _balken(c, const Key('wetter-windbalken'), mindestens: 40, [
          for (final x in stunden)
            if (jd(x['richtung']) case final aus)
              (
                oben: '${kmh(jd(x['boeen']) ?? 0)}',
                unten: '${aus == null ? '–' : windrose(aus)}\n${wetterUhr(x['bis'])}',
                wert: (jd(x['boeen']) ?? 0) * 3.6,
                tief: x['hoch'] == null || x['tief'] == null ? null : jd(x['tief'])! * 3.6,
                hoch: x['hoch'] == null || x['tief'] == null ? null : jd(x['hoch'])! * 3.6,
                farbe: hexColor(windfarbe(w.windstufen, jd(x['boeen']) ?? 0)),
                titel: [
                  x['tief'] != null && x['hoch'] != null
                      ? tr('Bis ${wetterUhr(x['bis'])}: Böen ${kmh(jd(x['boeen']) ?? 0)} km/h, wahrscheinlich ${kmh(jd(x['tief'])!)} bis ${kmh(jd(x['hoch'])!)} km/h')
                      : tr('Bis ${wetterUhr(x['bis'])}: Böen ${kmh(jd(x['boeen']) ?? 0)} km/h'),
                  if (aus != null) tr('Wind aus ${windrose(aus)}'),
                ].join(', '),
              ),
        ]),
        _klein(tr('MeteoSchweiz, Prognoseort ${km(o['distanzM'])} km entfernt, Stand ${wetterUhr(o['prognoseStand'])}. Strich: wahrscheinlicher Bereich.')),
      ] else
        Text(jb(o['laedt']) ? 'Die Prognose lädt noch …' : 'Keine Prognose in der Nähe des Einsatzorts'),
      _klein(tr(_hinweisWind)),
    ];
  }

  List<Widget> _regenOrt(BuildContext c, J o) {
    final naechste = jl(o['naechste']), stunden = jl(o['stunden']);
    return [
      m.Text(o['jetztMmH'] != null && o['radarZeit'] != null ? tr('Jetzt ${_zahl(o['jetztMmH'])} mm/h (Radar ${wetterUhr(o['radarZeit'])})') : tr('Zurzeit keine Radarmessung')),
      if (regenausblick(o) case final a?) Text(a, key: const Key('wetter-ausblick'), style: const TextStyle(fontWeight: FontWeight.bold)),
      if (naechste.isNotEmpty) ...[
        const SizedBox(height: 6),
        const Mut('Nächste Stunde (mm/h, berechnet)', size: 12),
        _balken(c, const Key('wetter-schritte'), [
          for (final n in naechste)
            (
              oben: _zahl(n['mmH']),
              unten: wetterUhr(n['zeit']),
              wert: jd(n['mmH']) ?? 0,
              tief: null,
              hoch: null,
              farbe: hexColor(regenfarbe(w.stufen, jd(n['mmH']) ?? 0)),
              titel: tr('Etwa ${wetterUhr(n['zeit'])}: ${_zahl(n['mmH'])} mm/h'),
            ),
        ]),
      ],
      if (stunden.isNotEmpty) ...[
        const SizedBox(height: 6),
        const Mut('Bis 6 Stunden (mm je Stunde)', size: 12),
        _balken(c, const Key('wetter-stunden'), [
          for (final s in stunden)
            (
              oben: _zahl(s['mm']),
              unten: wetterUhr(s['bis']),
              wert: jd(s['mm']) ?? 0,
              tief: s['hoch'] == null ? null : jd(s['tief']),
              hoch: s['tief'] == null ? null : jd(s['hoch']),
              farbe: const Color(0xFF4BA3E3),
              titel: s['tief'] != null && s['hoch'] != null
                  ? tr('Bis ${wetterUhr(s['bis'])}: ${_zahl(s['mm'])} mm, wahrscheinlich ${_zahl(s['tief'])} bis ${_zahl(s['hoch'])} mm')
                  : tr('Bis ${wetterUhr(s['bis'])}: ${_zahl(s['mm'])} mm'),
            ),
        ]),
      ],
      if (naechste.isNotEmpty) _klein(tr('Nächste Stunde: aus dem Radar, nicht amtlich, neue Gewitter fehlen.')),
      if (stunden.isNotEmpty)
        _klein(tr('Bis 6 Stunden: MeteoSchweiz, ${((jd(o['distanzM']) ?? 0) / 1000).toStringAsFixed(1)} km entfernt, Stand ${wetterUhr(o['prognoseStand'])}. Strich: wahrscheinlicher Bereich.'))
      else
        const Text('Keine Prognose in der Nähe des Einsatzorts'),
    ];
  }

  /// Höhen im Verhältnis zum grössten Wert; der Strich zeigt den wahrscheinlichen Bereich
  Widget _balken(BuildContext c, Key key, List<({String oben, String unten, double wert, double? tief, double? hoch, Color farbe, String titel})> l, {double mindestens = 1}) {
    const hoehe = 46.0;
    final hoechstes = l.fold(mindestens, (a, b) => math.max(a, math.max(b.wert, b.hoch ?? 0))), rand = Theme.of(c).colorScheme.onSurface;
    return Row(key: key, children: [
      for (final b in l)
        Expanded(
            child: Semantics(
                label: b.titel,
                excludeSemantics: true,
                child: Column(children: [
                  m.Text(b.oben, maxLines: 1, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  Container(
                      height: hoehe + 1,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: rand))),
                      child: Stack(alignment: Alignment.bottomCenter, children: [
                        FractionallySizedBox(widthFactor: .7, child: Container(height: hoehe * b.wert / hoechstes, color: b.farbe)),
                        if (b.tief case final tief?)
                          if (b.hoch case final hoch?) Positioned(bottom: hoehe * tief / hoechstes, child: Container(width: 2, height: hoehe * math.max(0, hoch - tief) / hoechstes, color: rand)),
                      ])),
                  FittedBox(fit: BoxFit.scaleDown, child: m.Text(b.unten, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5))),
                ]))),
    ]);
  }
}

/// Zahl ohne überflüssige Nachkommastelle
String _zahl(Object? v) {
  final x = jd(v) ?? 0;
  return x == x.roundToDouble() ? '${x.round()}' : x.toStringAsFixed(1);
}

/// Beschriftung der Leiste; dichter stossen die Angaben am Handy zusammen
const _marken = [(-360, '−6 h'), (-180, '−3 h'), (0, 'jetzt'), (60, '+1 h'), (360, '+6 h')];

/// Abstand der Leiste vom Rand: halbe Breite des Reglers
const _leistenrand = 10.0;

class _Skala extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    for (final (v, _) in _marken) {
      final g = layoutChild(v, BoxConstraints.loose(size)), x = _leistenrand + leistenstelle(v) / 100 * (size.width - 2 * _leistenrand);
      positionChild(v, Offset((x - g.width / 2).clamp(0, math.max(0, size.width - g.width)), 0));
    }
  }

  @override
  bool shouldRelayout(_Skala alt) => false;
}

/// Gemessen blau, berechnet grün, Prognose violett; ohne Berechnung ist auch die nächste Stunde Prognose
class _Spur extends SliderTrackShape {
  const _Spur(this.berechnet);
  final bool berechnet;

  @override
  Rect getPreferredRect({required RenderBox parentBox, Offset offset = Offset.zero, required SliderThemeData sliderTheme, bool isEnabled = false, bool isDiscrete = false}) {
    final h = sliderTheme.trackHeight!;
    return Rect.fromLTWH(offset.dx + _leistenrand, offset.dy + (parentBox.size.height - h) / 2, parentBox.size.width - 2 * _leistenrand, h);
  }

  @override
  void paint(PaintingContext context, Offset offset,
      {required RenderBox parentBox,
      required SliderThemeData sliderTheme,
      required Animation<double> enableAnimation,
      required Offset thumbCenter,
      Offset? secondaryOffset,
      bool isEnabled = false,
      bool isDiscrete = false,
      required TextDirection textDirection}) {
    final r = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    for (final (von, bis, farbe) in [(-360, 0, _gemessen), (0, 60, berechnet ? _berechnet : _prognose), (60, 360, _prognose)]) {
      context.canvas.drawRect(Rect.fromLTRB(r.left + leistenstelle(von) / 100 * r.width, r.top, r.left + leistenstelle(bis) / 100 * r.width, r.bottom), Paint()..color = farbe);
    }
  }
}
