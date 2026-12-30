// Kartenknöpfe (SWRescue/SwiftwaterRescue#352): welche Funktionen sich an die Karte heften lassen, was davon im Einsatz da ist, und
// die Seite «Kartenknöpfe anpassen» mit Auswahl und Reihenfolge. Regeln ohne Oberfläche: kartenknoepfe_regeln.dart.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'cc.dart' show ccLead;
import 'checks.dart' show chkState;
import 'ctx.dart';
import 'docs.dart' show docInc;
import 'einsatzmenue.dart';
import 'kartenknoepfe_regeln.dart';
import 'menu.dart' show WahlKarte;
import 'store.dart';
import 'uebergabe.dart' show fueFenster, fueVon;
import 'util.dart';
import 'wtime.dart' show wtState;

/// Anheftbare Funktion; der Code ist der des Servers
class Knopfart {
  const Knopfart(this.code, this.name, this.bild, this.gruppe);
  final String code, name, gruppe;
  final Widget bild;
}

/// In der Reihenfolge des Menüs. Der Server kennt weitere, die es in dieser App nicht gibt; sie bleiben beim Speichern stehen.
const knopfarten = [
  Knopfart('partner', 'Partnerorganisationen', Icon(Icons.handshake), 'Menschen'),
  Knopfart('gebiet', 'Suchgebiet', Icon(Icons.zoom_out_map), 'Ort und Suche'),
  Knopfart('markierungen', 'Markierungen', Icon(Icons.place), 'Ort und Suche'),
  Knopfart('fotos', 'Fotos', Icon(Icons.photo_camera), 'Ort und Suche'),
  Knopfart('see', 'Suche am See', Icon(Icons.sailing), 'Ort und Suche'),
  Knopfart('hochwasser', 'Hochwasser', Icon(Icons.flood), 'Umwelt'),
  Knopfart('messstationen', 'Messstationen', Text('💧', style: TextStyle(fontSize: 16)), 'Umwelt'),
  Knopfart('unwetter', 'Unwetterwarnungen', Icon(Icons.thunderstorm), 'Umwelt'),
  Knopfart('log', 'Einsatzlog', Icon(Icons.list), 'Verlauf'),
  Knopfart('funk', 'Funk', Icon(Icons.mic), 'Im Einsatz'),
  Knopfart('wasserzeit', 'Wasserzeit', Icon(Icons.pool), 'Im Einsatz'),
  Knopfart('checklisten', 'Checklisten', Icon(Icons.checklist), 'Im Einsatz'),
  Knopfart('material', 'Material', Icon(Icons.inventory_2), 'Im Einsatz'),
  Knopfart('adresse', 'Adresse suchen', Icon(Icons.search), 'Auf der Karte'),
  Knopfart('distanz', 'Flussdistanz', Icon(Icons.straighten), 'Auf der Karte'),
  Knopfart('fliess', 'Fliessgeschwindigkeit', Icon(Icons.waves), 'Auf der Karte'),
  Knopfart('dokumente', 'Dokumente', Text('📚', style: TextStyle(fontSize: 16)), 'Nachschlagen'),
  Knopfart('uebergabe', 'Einsatzleitung', Icon(Icons.flag), 'Führen'),
  Knopfart('fuehrung', 'Führung', Icon(Icons.fact_check), 'Führen'),
  Knopfart('abloesungen', 'Ablösungen', Icon(Icons.swap_horiz), 'Führen'),
  Knopfart('pls', '{LS} des Einsatzes', Icon(Icons.gps_fixed), 'Suche leiten'),
  Knopfart('konzepte', 'Einsatzkonzepte', Icon(Icons.library_books), 'Suche leiten'),
  Knopfart('abfangplan', 'Abfangplan', Icon(Icons.timer_outlined), 'Suche leiten'),
  Knopfart('lagebild', 'Lagebild (PDF)', Icon(Icons.picture_as_pdf), 'Nach aussen'),
  Knopfart('oeffentlich', 'Öffentliche Ansicht', Icon(Icons.public), 'Nach aussen'),
  Knopfart('externedokumente', 'Dokumente für Externe', Icon(Icons.folder_shared), 'Nach aussen'),
];

/// Was ein Kartenknopf öffnet: ein Fenster der Karte, eine Zeile im Menü oder, ohne beides, etwas Eigenes (in der Karte)
typedef Knopfziel = ({String? fenster, (String reiter, String zeile)? menue, int zahl, bool dringend});

/// Anheftbare Funktionen, die im laufenden Einsatz da sind; gleiche Bedingungen wie im Menü
Map<String, Knopfziel> knopfziele(IncStore s) {
  final l = s.canManage, st = s.st;
  Knopfziel zeile(String reiter, String z, [int zahl = 0]) => (fenster: null, menue: (reiter, z), zahl: zahl, dringend: true);
  const Knopfziel eigen = (fenster: null, menue: null, zahl: 0, dringend: true);
  final checks = chkState(s), ext = docInc(s);
  return {
    for (final f in einsatzfunktionen(s))
      ?f.code: (fenster: f.fenster, menue: null, zahl: f.zahl, dringend: f.dringend),
    if (s.joint != null) 'partner': zeile('lage', 'partner'),
    if (s.feat('area') && s.area != null && !s.area!.empty) 'gebiet': eigen,
    if (s.feat('meteo') && st?['meteo'] is Map) 'unwetter': zeile('lage', 'unwetter', s.mtInc.length),
    if (st?['log'] is List) 'log': eigen,
    if (wtState(s) != null && (s.joined || l)) 'wasserzeit': zeile('werkzeuge', 'wasserzeit'),
    if (checks != null && (jl(checks['list']).isNotEmpty || jl(checks['more']).isNotEmpty)) 'checklisten': zeile('werkzeuge', 'checklisten'),
    if (s.ortOn) 'adresse': eigen,
    if (jb(st?['can_flow']) && !s.amSee) 'fliess': zeile('werkzeuge', 'fliess', fliessFehlt(s) ? 1 : 0),
    if (fueFenster(s))
      'uebergabe': (fenster: 'fue', menue: null, zahl: 0, dringend: true)
    else if (l && fueVon(s) != null)
      'uebergabe': zeile('leitung', 'einsatzleitung'),
    if (l) 'pls': zeile('leitung', 'ls'),
    if (ccLead(s)) 'konzepte': zeile('leitung', 'konzepte'),
    if (l && s.feat('sitrep')) 'lagebild': eigen,
    if (l && s.feat('pub')) 'oeffentlich': zeile('leitung', 'oeffentlich'),
    if (l && ext['ext'] is List && ext['ext_cfg'] is Map && s.feat('docs')) 'externedokumente': zeile('leitung', 'extern'),
  };
}

/// Gerätetyp der eigenen Wahl. Massgebend ist die kürzere Seite, damit sich die Knöpfe beim Drehen des Handys nicht ändern.
String knopfGeraet(BuildContext c) => MediaQuery.sizeOf(c).shortestSide < 600 ? 'handy' : 'computer';

/// Angeheftete Funktionen in der eigenen Reihenfolge, auch solche, die im laufenden Einsatz fehlen
List<Knopfart> angeheftet(Knopfwahl w, List<String> vorgabe) {
  final an = w.wirksam(vorgabe);
  return w.geordnet(knopfarten.where((a) => an.contains(a.code)), (a) => a.code);
}

bool _laedt = false;

/// Seite «Kartenknöpfe anpassen» mit dem neusten Stand öffnen
Future<void> knoepfeAnpassen(BuildContext c, IncStore s) async {
  if (_laedt) return; // ein Doppeltipp öffnet keine zweite Seite
  _laedt = true;
  final geraet = knopfGeraet(c), nav = Navigator.of(c, rootNavigator: true);
  final ok = await s.knoepfeLaden().whenComplete(() => _laedt = false);
  if (ok && nav.mounted) await nav.push(MaterialPageRoute<void>(builder: (_) => KnoepfePage(s: s, geraet: geraet)));
}

class KnoepfePage extends StatefulWidget {
  const KnoepfePage({super.key, required this.s, required this.geraet});
  final IncStore s;
  final String geraet;
  @override
  State<KnoepfePage> createState() => _KnoepfePageState();
}

class _KnoepfePageState extends State<KnoepfePage> {
  IncStore get s => widget.s;
  late final _vorgabe = s.knopfVorgabe;
  late final _da = knopfziele(s).keys.toSet();
  late Knopfwahl _w = s.knopfwahl(widget.geraet);
  bool _sortieren = false, _speichert = false;

  Future<void> _speichern() async {
    setState(() => _speichert = true);
    final ok = await s.knoepfeSpeichern(widget.geraet, _w);
    if (!mounted) return;
    setState(() => _speichert = false);
    if (ok) Navigator.of(context).pop();
  }

  void _verschieben(List<Knopfart> l, int von, int nach) {
    final codes = [for (final a in l) a.code];
    codes.insert(nach, codes.removeAt(von));
    setState(() => _w = _w.sortiert(codes));
  }

  @override
  Widget build(BuildContext context) {
    final l = angeheftet(_w, _vorgabe);
    return Scaffold(
      appBar: AppBar(title: const Text('Kartenknöpfe anpassen')),
      body: SafeArea(
          bottom: false,
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: _sortieren
                      ? ReorderableListView(
                          key: const Key('knoepfe-sortieren'),
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                          buildDefaultDragHandles: false,
                          header: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            ..._kopf(l.length),
                            Mut(l.isEmpty ? 'Noch keine Knöpfe gewählt.' : 'Ziehe einen Knopf am Griff an seinen Platz oder verschiebe ihn mit den Pfeilen. Die festen Knöpfe stehen immer darüber.', size: 13),
                            const SizedBox(height: 6),
                          ]),
                          onReorderItem: (von, nach) => _verschieben(l, von, nach),
                          children: [for (final (n, a) in l.indexed) _zeile(l, n, a)],
                        )
                      : ListView(key: const Key('knoepfe-auswahl'), padding: const EdgeInsets.fromLTRB(12, 0, 12, 16), children: [..._kopf(l.length), ..._auswahl()])))),
      bottomNavigationBar: Material(
          elevation: 8,
          child: SafeArea(
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: OverflowBar(alignment: MainAxisAlignment.end, overflowAlignment: OverflowBarAlignment.end, spacing: 8, overflowSpacing: 4, children: [
                    OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Abbrechen')),
                    FilledButton(key: const Key('knoepfe-speichern'), onPressed: _speichert ? null : _speichern, child: const Text('Speichern')),
                  ])))),
    );
  }

  List<Widget> _kopf(int n) => [
        const SizedBox(height: 8),
        Text(widget.geraet == 'handy' ? 'Was hier gewählt ist, steht zusätzlich als Knopf auf der Karte. Die Wahl gilt für dich auf allen Handys.' : 'Was hier gewählt ist, steht zusätzlich als Knopf auf der Karte. Die Wahl gilt für dich auf allen Computern und Tablets.'),
        const SizedBox(height: 4),
        Mut('${tr('Immer auf der Karte:')} ${['Kamerafokus', for (final f in einsatzfunktionen(s)) if (f.code == null) f.name].map(tr).join(', ')}', size: 13),
        const SizedBox(height: 10),
        SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: false, label: Text('Auswählen')),
              ButtonSegment(value: true, label: Text('${tr('Sortieren')} ($n)')),
            ],
            selected: {_sortieren},
            onSelectionChanged: (w) => setState(() => _sortieren = w.first)),
        Align(
            alignment: Alignment.centerRight,
            child: TextButton(key: const Key('knoepfe-vorgabe'), onPressed: () => setState(() => _w = const Knopfwahl()), child: const Text('Zurück zur Vorgabe'))),
      ];

  List<Widget> _auswahl() {
    final an = _w.wirksam(_vorgabe), t = Theme.of(context);
    return [
      for (final (n, a) in knopfarten.indexed) ...[
        if (n == 0 || knopfarten[n - 1].gruppe != a.gruppe)
          Padding(
              padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
              child: Semantics(header: true, child: Text(a.gruppe, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant)))),
        WahlKarte(a.name,
            key: Key('knopf-${a.code}'),
            bild: a.bild,
            an: an.contains(a.code),
            zusatz: !_da.contains(a.code) ? 'in diesem Einsatz nicht verfügbar' : (_vorgabe.contains(a.code) ? 'Vorgabe des Einsatztyps' : ''),
            tippen: () => setState(() => _w = _w.umgeheftet(_vorgabe, a.code))),
      ],
    ];
  }

  Widget _zeile(List<Knopfart> l, int n, Knopfart a) {
    final blass = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
        key: ValueKey('sort-${a.code}'),
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          ReorderableDragStartListener(
              index: n,
              child: SizedBox(key: Key('griff-${a.code}'), width: 48, height: 56, child: Icon(Icons.drag_indicator, color: blass))),
          SizedBox(width: 26, child: Center(child: IconTheme.merge(data: IconThemeData(size: 20, color: blass), child: a.bild))),
          const SizedBox(width: 10),
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (!_da.contains(a.code)) const Mut('in diesem Einsatz nicht verfügbar', size: 12),
          ])),
          IconButton(key: Key('auf-${a.code}'), tooltip: trn('Nach oben'), icon: const Icon(Icons.arrow_upward), onPressed: n == 0 ? null : () => _verschieben(l, n, n - 1)),
          IconButton(key: Key('ab-${a.code}'), tooltip: trn('Nach unten'), icon: const Icon(Icons.arrow_downward), onPressed: n == l.length - 1 ? null : () => _verschieben(l, n, n + 1)),
        ]));
  }
}
