// Fenster «Einsatzstellen» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#248, Gegenstück zu stellen-fenster.ts, stelle-detail.ts und
// stelle-form.ts der Web-App): Liste nach Dringlichkeit und Alter, eine Stelle auf einem Bildschirm mit grossen Tasten, Meldung erfassen.
// Melden und Erledigen gehen auch ohne Netz. Regeln: stellen_regeln.dart, Personen: stellen_personen.dart, Zustand: store_hochwasser.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../zustellung.dart' show zuAuftrag;
import 'ctx.dart';
import 'einsatzort.dart';
import 'einsatzort_regeln.dart';
import 'gefahren.dart';
import 'hochwasser_bausteine.dart';
import 'hochwasser_regeln.dart';
import 'kontrolle.dart';
import 'photos.dart';
import 'stellen_personen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'tasks.dart';
import 'util.dart';

const stellenFilter = {'laufend': 'Laufend', 'offen': 'Ohne Auftrag', 'meine': 'Meine', 'erledigt': 'Erledigt'};

bool _passt(J s, String filter) => switch (filter) { 'offen' => s['stand'] == 'offen', 'meine' => jb(s['meine']), 'erledigt' => !stelleLaeuft(s), _ => stelleLaeuft(s) };

/// Zähler am Kartenknopf: eigene Stellen, für die Leitung solche ohne Auftrag
int stellenZahl(IncStore s) => s.stellen.where((x) => stelleLaeuft(x) && (jb(x['meine']) || (s.canManage && x['stand'] == 'offen'))).length;

/// Laufende Aufträge zu dieser Stelle
List<J> stellenAuftraege(IncStore s, J x) {
  final ids = {for (final a in (x['auftraege'] as List? ?? const [])) kennung(a)};
  return s.tasks.where((a) => taskRuns(a) && ids.contains(ji(a['id']))).toList();
}

/// «3 Personen · Tiere: 2», schon übersetzt
String stellenAnzahl(J s) {
  final p = ji(s['personen']), t = ji(s['tiere']) ?? 0;
  return [
    if (!(p == null && s['art'] == 'tiere' && t > 0)) tr(p == null ? 'Personen: unbekannt' : (p == 1 ? '1 Person' : '$p Personen')),
    if (t > 0) tr('Tiere: $t'),
  ].join(' · ');
}

/// Eine Stelle im Fenster öffnen
void stelleOeffnen(IncStore s, MapCtl map, String id) {
  s.hwWahl
    ..reiter = 'stellen'
    ..stelle = id;
  map.openPanel('stellen');
}

/// Auf der Karte zeigen; am Handy deckt das Fenster sie sonst ab
void hwZeigen(MapCtl map, List<LatLng> pts, {bool schliessen = true}) {
  if (pts.isEmpty) return;
  map.follow(null);
  pts.length == 1 ? map.centerOn(pts.first, zoom: 17) : map.fitPts(pts);
  if (schliessen && MediaQuery.sizeOf(map.ctx).width < 760) map.openPanel(null);
}

class StellenPanel extends StatefulWidget {
  const StellenPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<StellenPanel> createState() => _StellenPanelState();
}

class _StellenPanelState extends State<StellenPanel> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  HwWahl get w => s.hwWahl;
  late final Timer _uhr = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _uhr.isActive; // starten
  }

  @override
  void dispose() {
    _uhr.cancel();
    super.dispose();
  }

  String _team(J x) {
    final a = stellenAuftraege(s, x).firstOrNull;
    if (a == null) return js(x['partner']);
    final u = js(jm(a['taken_by'])['name']);
    return [js(a['code']), if (u.isNotEmpty) u else taskTo(s, a)].where((t) => t.isNotEmpty).join(' · ');
  }

  List<Widget> _inhalt(J x) {
    final jetzt = s.now, alter = ((jetzt - (zeitS(x['gemeldet']) ?? jetzt)) / 60).floor().clamp(0, 1 << 30), team = _team(x);
    return [
      HwKopf('${js(x['kuerzel'])} · ${stellenName(x, s.csys)}', dringlichkeiten[x['dringlichkeit']] ?? '', farbe: stellenFarbe(x)),
      Text([stellenAnzahl(x), js(x['zusatz'])].where((t) => t.isNotEmpty).join(' · ')),
      if (stelleDringt(x, jetzt)) Text('⚠ ${tr('Seit $alter min ohne Auftrag')}', style: const TextStyle(fontWeight: FontWeight.bold)),
      Row(children: [Expanded(child: Mut(team.isEmpty ? 'gemeldet vor $alter min' : team, size: 12)), HwMarke(stellenStand[x['stand']] ?? '')]),
    ];
  }

  Widget _zeile(J x) {
    final id = js(x['id']), g = w.gewaehlt;
    if (g == null) {
      return HwZeile(key: Key('stelle-$id'), farbe: stellenFarbe(x), dran: stelleDringt(x, s.now), onTap: () => setState(() => w.stelle = id), children: _inhalt(x));
    }
    void um() => setState(() => g.contains(id) ? g.remove(id) : g.add(id));
    return Row(children: [
      Checkbox(value: g.contains(id), onChanged: (_) => um()),
      Expanded(child: HwZeile(key: Key('stelle-$id'), farbe: stellenFarbe(x), onTap: um, children: _inhalt(x))),
    ]);
  }

  String _kuerzel(List<J> alle, String trenner) => [for (final id in w.gewaehlt ?? const <String>[]) js(alle.where((x) => x['id'] == id).firstOrNull?['kuerzel'])].where((x) => x.isNotEmpty).join(trenner);

  Widget _liste(List<J> alle) {
    final l = alle.where((x) => _passt(x, w.filter)).toList();
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      HwWahlChips<String>(
          schluessel: 'stellen',
          werte: {for (final f in stellenFilter.entries) f.key: '${tr(f.value)} ${alle.where((x) => _passt(x, f.key)).length}'},
          an: (f) => w.filter == f,
          onTap: (f) => setState(() => w.filter = f)),
      const Mut('Sortiert nach Dringlichkeit, dann Alter', size: 12),
      for (final x in s.stellenWartend)
        HwZeile(key: const Key('stelle-wartet'), farbe: dringlichkeitFarbe(js(x['dringlichkeit'])), children: [
          Text([tr('E neu'), js(x['adresse'] ?? x['objekt'])].where((t) => t.isNotEmpty).join(' · '), style: const TextStyle(fontWeight: FontWeight.bold)),
          const Mut(hwWartetText, size: 12),
        ]),
      for (final x in l) _zeile(x),
      if (l.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Keine Einsatzstellen.')),
    ]);
  }

  Widget? _fuss(List<J> alle) {
    if (!s.hwOffen) return null;
    final g = w.gewaehlt;
    if (g != null) {
      return HwFuss(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        HwTasten([
          HwTaste('Auftrag für ${g.length} Stellen', key: const Key('stellen-auftrag'), g.isEmpty
              ? null
              : () {
                  final titel = 'Einsatzstelle ${_kuerzel(alle, ', ')}', ids = [...g];
                  w.gewaehlt = null;
                  unawaited(stellenAuftrag(context, s, map, titel, ids));
                }, primaer: true),
          HwTaste('Abbrechen', () => setState(() => w.gewaehlt = null)),
        ]),
        if (g.isNotEmpty) Mut('${tr('Reihenfolge')}: ${_kuerzel(alle, ' → ')}', size: 12),
      ]));
    }
    return HwFuss(
        child: HwTasten([
      HwTaste('+ Einsatzstelle erfassen', key: const Key('stelle-neu'), () => stelleErfassen(context, s, map), primaer: true, breit: true),
      if (s.canManage && s.taskOn && alle.length > 1)
        HwTaste('Mehrere Stellen, ein Auftrag', key: const Key('stellen-mehrere'), () => setState(() {
              w.filter = 'offen';
              w.gewaehlt = [];
            }), breit: true),
    ]));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final head = PanelHead('Einsatzstellen', onClose: () => map.openPanel(null));
        if (!s.stellenOn) return Column(children: [head, const Padding(padding: EdgeInsets.all(16), child: Mut('Kein laufender Einsatz.'))]);
        final alle = s.stellen, x = alle.where((x) => x['id'] == w.stelle).firstOrNull;
        if (x != null) {
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            head,
            Expanded(child: StelleDetail(key: ValueKey(x['id']), s: s, map: map, x: x, zurueck: () => setState(() => w.stelle = null))),
          ]);
        }
        final reiter = [
          ('stellen', '${tr('Stellen')} ${alle.where(stelleLaeuft).length}'),
          ('personen', '${tr('Personen')} ${ji(jm(s.stellenLage['bilanz'])['gemeldet']) ?? 0}'),
          if (s.kontrollgebiete.isNotEmpty || (s.canManage && s.feat('house'))) ('kontrolle', tr('Kontrolle')),
        ];
        final offen = reiter.any((r) => r.$1 == w.reiter) ? w.reiter : 'stellen';
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head,
          HwReiter(reiter: reiter, offen: offen, onTap: (r) => setState(() => w.reiter = r)),
          Expanded(
              child: switch (offen) {
            'personen' => PersonenBilanz(s: s, onStelle: (id) => setState(() => w.stelle = id)),
            'kontrolle' => KontrolleReiter(s: s, map: map, neu: () => setState(() {})),
            _ => _liste(alle),
          }),
          if (offen == 'stellen') ?_fuss(alle),
        ]);
      });
}

/// Auftrag zu einer oder mehreren Stellen vorbereiten (Einsatzleitung)
Future<void> stellenAuftrag(BuildContext c, IncStore s, MapCtl map, String titel, List<String> ids) =>
    taskEdit(c, s, map, null, {'title': _kurz(tr(titel), 120), 'place': 'stellen', 'sites': ids.take(30).toList()}, 'stellen');

String _kurz(String t, int n) => t.length > n ? t.substring(0, n) : t;

/// Eine Einsatzstelle auf einem Bildschirm: wer, wo, welcher Treffpunkt
class StelleDetail extends StatefulWidget {
  const StelleDetail({super.key, required this.s, required this.map, required this.x, required this.zurueck});
  final IncStore s;
  final MapCtl map;
  final J x;
  final VoidCallback zurueck;
  @override
  State<StelleDetail> createState() => _StelleDetailState();
}

class _StelleDetailState extends State<StelleDetail> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  J get x => widget.x;
  bool _busy = false, _entscheid = false;

  Future<bool> _tun(Future<bool> Function() f) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final ok = await f();
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<bool> _erledigen([bool berichtigen = false]) =>
      _tun(() => s.hwAct('incident/hw/erledigen', {'stelle': x['id'], if (berichtigen) 'berichtigen': 1}, 'Einsatzstelle erledigt'));

  /// Fehlt jemand, ist vor dem Erledigen zu entscheiden: Zahl berichtigen oder als vermisst suchen
  void _fertig() => (offenePersonen(x) ?? 0) > 0 ? setState(() => _entscheid = true) : unawaited(_erledigen());

  Future<void> _vermisst() async {
    if (await _tun(() => personenZaehlen(s, x, 'vermisst', offenePersonen(x) ?? 0))) await _erledigen();
  }

  Future<void> _stand(String aktion) => _tun(() => s.hwAct('incident/hw/stand', {'stelle': x['id'], 'aktion': aktion}));

  Future<void> _verstaerkung(J? auftrag) {
    final p = punktVon(x);
    return _tun(() => s.hwAct('incident/message', {
          'text': tr('Verstärkung nötig bei ${js(x['kuerzel'])}'),
          'lead': 1,
          if (p != null) ...{'mark': 1, 'mark_lat': p.latitude, 'mark_lon': p.longitude},
          'task_id': ?auftrag?['id'],
        }, 'Die Einsatzleitung ist informiert'));
  }

  Widget _auftrag(J a) {
    final treff = a['meet'] is Map ? jm(a['meet']) : null, u = js(jm(a['taken_by'])['name']);
    return HwZeile(farbe: js(a['color']).isEmpty ? taskColor : js(a['color']), children: [
      Text('${js(a['code'])} ${js(a['title'])}', style: const TextStyle(fontWeight: FontWeight.bold)),
      Mut(u.isEmpty ? taskTo(s, a) : u, size: 12),
      if (treff != null) Text('${tr('Treffpunkt')}: ${js(treff['name']).isEmpty ? tr('auf der Karte gewählt') : js(treff['name'])}'),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = punktVon(x), laeuft = stelleLaeuft(x), offen = s.hwOffen, darf = s.stelleBearbeitbar(x), art = js(x['art']);
    final auftraege = stellenAuftraege(s, x), meiner = auftraege.where((a) => jb(a['mine'])).firstOrNull;
    if (meiner != null) s.gesehen(zuAuftrag, ji(meiner['id']));
    final zuUebernehmen = auftraege.where((a) => jb(a['mine']) && a['st'] == 'open').firstOrNull;
    final treff = meiner?['meet'] is Map ? jm(meiner!['meet']) : null, ziel = llOf(treff) ?? p;
    final bedarf = [for (final b in (x['bedarf'] as List? ?? const [])) tr(stellenBedarf[b] ?? '$b')].join(', ');
    final v = js(jm(x['gemeldetVon'])['name']), n = ji(x['meldungen']) ?? 1, fehlen = offenePersonen(x) ?? 0;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      Align(alignment: Alignment.centerLeft, child: TextButton.icon(key: const Key('stelle-liste'), onPressed: widget.zurueck, icon: const Icon(Icons.chevron_left), label: const Text('Alle Einsatzstellen'))),
      HwZeile(farbe: stellenFarbe(x), children: [
        HwKopf('${js(x['kuerzel'])} · ${stellenName(x, s.csys)}', dringlichkeiten[x['dringlichkeit']] ?? '', farbe: stellenFarbe(x), gross: true),
        Text(stellenAnzahl(x), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        if (bedarf.isNotEmpty) Text(bedarf),
        if (js(x['adresse']).isNotEmpty && js(x['objekt']).isNotEmpty) Text(js(x['objekt'])),
        if (js(x['zusatz']).isNotEmpty) Text(js(x['zusatz'])),
        if (js(x['bemerkung']).isNotEmpty) Text(js(x['bemerkung'])),
        Row(children: [
          Expanded(child: Mut(['${tr('gemeldet ${zeitText(zeitS(x['gemeldet']), s.now)}')}${v.isEmpty ? '' : ' $v'}', if (n > 1) tr('$n Meldungen')].join(' · '), size: 12)),
          HwMarke(stellenStand[x['stand']] ?? ''),
        ]),
      ]),
      if (p != null) OrtHinweise(s: s, orte: [(punkte: [p], gebiet: false)]),
      if (x['personenstand'] is Map && (mitPersonen(art) || art == 'tiere')) StellePersonen(s: s, x: x),
      for (final a in auftraege) _auftrag(a),
      if (js(x['partner']).isNotEmpty) Mut('${tr('Übernommen von')} ${js(x['partner'])}'),
      HwTasten([
        if (ziel != null && s.feat('nav'))
          HwTaste('🧭 Navigieren', key: const Key('stelle-navi'), () => navGo(s, ziel.latitude, ziel.longitude, js(treff?['name']).isEmpty ? 'Einsatzstelle ${js(x['kuerzel'])}' : js(treff!['name']))),
        if (p != null) HwTaste('Zeigen', key: const Key('stelle-zeigen'), () => hwZeigen(map, [p])),
        if (s.phOn && offen) HwTaste('📷 ${tr('Foto')}', key: const Key('stelle-foto'), () => phCapture(map.ctx, s)),
        if (offen && laeuft) ...[
          if (jb(x['meine']) && s.feat('msg')) HwTaste('Verstärkung', key: const Key('stelle-verstaerkung'), _busy ? null : () => _verstaerkung(meiner)),
          if (zuUebernehmen != null)
            HwTaste('Auftrag übernehmen', key: const Key('stelle-uebernehmen'),
                _busy ? null : () => _tun(() => s.hwAct('incident/task/status', {'id': zuUebernehmen['id'], 'action': 'uebernehmen'})),
                primaer: true, breit: true),
          if (darf) HwTaste('✓ ${tr('Erledigt')}', key: const Key('stelle-erledigen'), _busy ? null : _fertig, farbe: gutFarbe, breit: true),
        ],
      ]),
      if (offen && laeuft && darf && _entscheid && fehlen > 0)
        HwHinweis(key: const Key('stelle-entscheid'), rot: true, children: [
          Text('Noch nicht gezählt: $fehlen. Stimmt die gemeldete Zahl nicht, oder fehlt jemand?', style: const TextStyle(fontWeight: FontWeight.bold)),
          HwTasten([
            HwTaste('Zahl berichtigen und erledigen', key: const Key('stelle-berichtigen'), _busy ? null : () => _erledigen(true), breit: true),
            if (s.feat('rd')) HwTaste('Als vermisst suchen', key: const Key('stelle-vermisst'), _busy ? null : _vermisst, primaer: true, breit: true),
          ]),
        ]),
      Wrap(spacing: 8, runSpacing: 6, children: [
        if (offen && laeuft && jb(x['meine']) && meiner != null) smallBtn('Kann nicht', () => taskBack(context, s, meiner)),
        if (offen && laeuft && s.canManage && s.taskOn)
          smallBtn('Auftrag erteilen', key: const Key('stelle-auftrag-neu'), () => stellenAuftrag(context, s, map, 'Einsatzstelle ${js(x['kuerzel'])}', [js(x['id'])]), primary: true),
        if (offen && s.canManage)
          x['stand'] == 'erledigt' || x['stand'] == 'zurueckgestellt'
              ? smallBtn('Wieder öffnen', key: const Key('stelle-oeffnen'), _busy ? null : () => _stand('oeffnen'))
              : smallBtn('Zurückstellen', key: const Key('stelle-zurueckstellen'), _busy ? null : () => _stand('zurueckstellen')),
        if (laeuft && s.stelleAenderbar(x)) smallBtn('Bearbeiten', key: const Key('stelle-aendern'), () => stelleErfassen(context, s, map, x)),
      ]),
    ]);
  }
}

/// Angefangene Meldung; bleibt erhalten, während der Punkt auf der Karte gewählt wird
class _Entwurf {
  _Entwurf(J? x, LatLng? p)
      : id = x?['id'] as String?,
        ort = x == null
            ? (p == null ? const Ort() : Ort(p: p, quelle: Ortsquelle.punkt))
            : Ort(
                adr: js(x['adresse']), p: punktVon(x), quelle: punktVon(x) == null ? Ortsquelle.text : (js(x['adresse']).isEmpty ? Ortsquelle.koordinaten : Ortsquelle.adresse), obj: js(x['objekt']), zus: js(x['zusatz'])),
        art = x == null ? 'personen' : js(x['art']),
        dringlichkeit = x == null ? 'dringend' : js(x['dringlichkeit']),
        personen = TextEditingController(text: js(x?['personen'])),
        tiere = TextEditingController(text: js(x?['tiere'])),
        bemerkung = TextEditingController(text: js(x?['bemerkung'])),
        bedarf = [for (final b in (x?['bedarf'] as List? ?? const [])) '$b'];
  final String? id; // Stelle, die geändert wird; null = neue Meldung
  final String neu = neueKennung(); // bleibt bei einem zweiten Versuch dieselbe
  Ort ort;
  String art, dringlichkeit;
  final TextEditingController personen, tiere, bemerkung;
  final List<String> bedarf;
  final gefahren = <String>{}; // Gefahr an der Stelle: geht nach dem Speichern als eigene Meldung hinaus
  final gefahrAbstand = TextEditingController(), gefahrBemerkung = TextEditingController();
  bool eigene = false; // schon gefragt, ob es dieselbe Stelle ist

  int? _zahl(TextEditingController t) => switch (int.tryParse(t.text.trim())) { final n? when n >= 0 => n, _ => null };

  /// Pflicht ist nur der Ort: Adresse, Objekt oder Punkt
  bool get bereit => ort.adr.trim().isNotEmpty || ort.obj.trim().isNotEmpty || ort.p != null;

  /// Gewählte Gefahren, die an diesem Ort noch nicht gemeldet sind
  Set<String> neueGefahren(IncStore s) => s.flutAn ? gefahren.difference(gemeldet(s)) : const {};
  Set<String> gemeldet(IncStore s) => artenAmOrt([...s.gefahrstellen, ...s.gefahrstellenWartend], ort.p);

  J anfrage(String? zuStelle) {
    String? leer(String t) => t.trim().isEmpty ? null : t.trim();
    return {
      'id': id == null ? neu : null,
      'zuStelleId': zuStelle,
      'adresse': leer(ort.adr),
      'objekt': leer(ort.obj),
      'breite': ort.p?.latitude,
      'laenge': ort.p?.longitude,
      'zusatz': leer(_kurz(ort.zus.trim(), 200)),
      'art': art,
      'dringlichkeit': dringlichkeit,
      'personen': _zahl(personen),
      'tiere': _zahl(tiere),
      'bedarf': bedarf,
      'bemerkung': leer(bemerkung.text),
    };
  }
}

/// Einsatzstelle melden (x == null) oder ändern. Für den Punkt schliesst die Seite und öffnet danach mit denselben Angaben.
Future<void> stelleErfassen(BuildContext c, IncStore s, MapCtl map, [J? x, LatLng? punkt]) async {
  final nav = Navigator.of(c, rootNavigator: true), e = _Entwurf(x, punkt), inc = s.inc?['id'];
  String? ergebnis;
  while ((ergebnis = await nav.push(MaterialPageRoute<String>(builder: (_) => _StelleSeite(s: s, e: e, inc: inc)))) == 'karte') {
    final p = await map.pickPoint('Tippe auf den Ort der Einsatzstelle.');
    if (p != null) e.ort = e.ort.mitPunkt(p);
  }
  map.openPanel(ergebnis == 'gemeldet' ? await gefahrenZurStelle(s, map, e.ort.p, e.neueGefahren(s), meterAus(e.gefahrAbstand), e.gefahrBemerkung.text) : 'stellen');
}

class _StelleSeite extends StatefulWidget {
  const _StelleSeite({required this.s, required this.e, required this.inc});
  final IncStore s;
  final _Entwurf e;
  final Object? inc;
  @override
  State<_StelleSeite> createState() => _StelleSeiteState();
}

class _StelleSeiteState extends State<_StelleSeite> {
  IncStore get s => widget.s;
  _Entwurf get e => widget.e;
  bool _busy = false;

  Future<void> _melden(String? zuStelle) async {
    if (s.inc?['id'] != widget.inc) return s.toast('Der Einsatz wurde gewechselt. Öffne die Einsatzstelle neu.', 'err');
    setState(() => _busy = true);
    final a = e.anfrage(zuStelle);
    final ok = e.id == null ? await s.hwAct('incident/hw/stelle', {'anfrage': a}, 'Einsatzstelle gemeldet') : await s.hwAct('incident/hw/aendern', {'stelle': e.id, 'anfrage': a}, 'Gespeichert');
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, 'gemeldet');
  }

  Widget _anzahl(String titel, TextEditingController t, String art, String schluessel) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
          key: Key(schluessel),
          controller: t,
          keyboardType: TextInputType.number,
          maxLength: 4,
          onChanged: (v) => setState(() {
                if ((int.tryParse(v) ?? 0) > 0) e.art = artZusammen(e.art, art); // eine Anzahl wählt die Art gleich dazu
              }),
          decoration: InputDecoration(labelText: trn(titel), hintText: trn('unbekannt'), counterText: '', border: const OutlineInputBorder())));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final nahe = e.id != null || e.eigene ? const <({J stelle, double meter})>[] : naheStellen(s.stellen, e.ort, ji(s.stellenLage['doppeltMeter']) ?? 0);
        return Scaffold(
            appBar: AppBar(title: Text(e.id == null ? 'Einsatzstelle erfassen' : 'Einsatzstelle ändern')),
            body: SafeArea(
                child: Column(children: [
              Expanded(
                  child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        OrtEingabe(s: s, wert: e.ort, onChanged: (o) => setState(() => e.ort = o), onKarte: () => Navigator.pop(context, 'karte')),
                        HwWahlChips<String>(
                            schluessel: 'stelle',
                            titel: 'Dringlichkeit',
                            werte: dringlichkeiten,
                            farbe: dringlichkeitFarbe,
                            gesperrt: (_) => e.id != null && !s.canManage,
                            an: (d) => e.dringlichkeit == d,
                            onTap: (d) => setState(() => e.dringlichkeit = d)),
                        _anzahl('Anzahl Personen', e.personen, 'personen', 'stelle-personen'),
                        HwWahlChips<String>(
                            schluessel: 'bedarf', titel: 'Bedarf', werte: stellenBedarf, an: e.bedarf.contains, onTap: (b) => setState(() => e.bedarf.contains(b) ? e.bedarf.remove(b) : e.bedarf.add(b))),
                        HwWahlChips<String>(schluessel: 'art', titel: 'Art', werte: stellenArten, an: (a) => hatArt(e.art, a), onTap: (a) => setState(() => e.art = artGetippt(e.art, a))),
                        _anzahl('Anzahl Tiere', e.tiere, 'tiere', 'stelle-tiere'),
                        const SizedBox(height: 12),
                        TextField(
                            controller: e.bemerkung,
                            maxLength: 500,
                            minLines: 2,
                            maxLines: 5,
                            decoration: InputDecoration(labelText: trn('Bemerkung'), hintText: trn('z. B. Wasser im Gebäude, Zugang über Hintereingang'), border: const OutlineInputBorder())),
                        if (s.flutAn) ...[
                          HwWahlChips<String>(
                              schluessel: 'stelle-gefahr',
                              titel: 'Gefahr an der Stelle (freiwillig)',
                              werte: {for (final a in gefahrenArten.keys) a: gefahrText(a)},
                              gesperrt: e.gemeldet(s).contains,
                              an: (a) => e.gefahren.contains(a) || e.gemeldet(s).contains(a),
                              onTap: (a) => setState(() => e.gefahren.contains(a) ? e.gefahren.remove(a) : e.gefahren.add(a))),
                          if (e.neueGefahren(s).isNotEmpty) ...[
                            GefahrFelder(abstand: e.gefahrAbstand, bemerkung: e.gefahrBemerkung, titel: 'Zur Gefahr, z. B. Stoff oder UN-Nummer (freiwillig)', onChanged: () => setState(() {})),
                            Mut(
                                e.ort.p != null
                                    ? 'Die Gefahr kommt beim Speichern automatisch in die Liste «Gefahren». Wer in der Nähe ist, erhält eine Meldung.'
                                    : 'Ohne Punkt der Stelle tippst du nach dem Speichern den Ort der Gefahr auf der Karte an. Sie kommt dann in die Liste «Gefahren».',
                                size: 12),
                          ],
                        ],
                        const Mut('Bitte keine Namen und keine Diagnosen eintragen.', size: 12),
                      ]))),
              // Unten fest: Die Frage nach einer doppelten Meldung darf niemand übersehen
              HwFuss(
                  child: nahe.isEmpty
                      ? HwTasten([
                          HwTaste(e.id == null ? 'Melden' : 'Speichern', key: const Key('stelle-speichern'), _busy || !e.bereit || (e.neueGefahren(s).isNotEmpty && !abstandGueltig(meterAus(e.gefahrAbstand))) ? null : () => _melden(null), primaer: true),
                          HwTaste('Abbrechen', _busy ? null : () => Navigator.pop(context)),
                        ])
                      : HwHinweis(key: const Key('stelle-doppelt'), children: [
                          const Text('In der Nähe ist schon eine Einsatzstelle gemeldet. Ist es dieselbe?', style: TextStyle(fontWeight: FontWeight.bold)),
                          HwTasten([
                            for (final n in nahe)
                              HwTaste('${tr('Ja, dieselbe:')} ${js(n.stelle['kuerzel'])} ${stellenName(n.stelle, s.csys)} (${n.meter.round()} m)',
                                  key: Key('stelle-dieselbe-${n.stelle['id']}'), _busy ? null : () => _melden(js(n.stelle['id'])), breit: true),
                            HwTaste('Nein, eine andere', key: const Key('stelle-eigene'), () => setState(() => e.eigene = true), breit: true),
                          ]),
                        ])),
            ])));
      });
}
