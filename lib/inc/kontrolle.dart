// Reiter «Kontrolle» im Fenster «Einsatzstellen» (SWRescue/SwiftwaterRescue#248, Gegenstück zu kontrolle-gebiete.ts und kontrolle-haus.ts
// der Web-App): Gebiete mit Fortschritt und die Kontrolle Haus für Haus. Ein Tipp erfasst das Ergebnis und führt zum nächsten Haus, auch
// ohne Netz. Regeln: kontrolle_regeln.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'kontrolle_regeln.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'tasks.dart';
import 'util.dart';

/// Haus auf der Karte oder in den Pendenzen angetippt; ohne [haus] nur das Gebiet
void kontrolleOeffnen(IncStore s, MapCtl map, String gebiet, [String? haus]) {
  s.hwWahl
    ..reiter = 'kontrolle'
    ..stelle = null
    ..gebiet = gebiet
    ..haus = haus;
  map.openPanel('stellen');
}

String _adresse(J h) => js(h['adresse']).isEmpty ? tr('Gebäude ohne Adresse') : js(h['adresse']);

class KontrolleReiter extends StatelessWidget {
  const KontrolleReiter({super.key, required this.s, required this.map, required this.neu});
  final IncStore s;
  final MapCtl map;

  /// Auswahl geändert: neu aufbauen
  final VoidCallback neu;

  @override
  Widget build(BuildContext context) {
    final g = s.kontrollgebiet;
    return s.hwWahl.haus != null && g != null ? KontrolleHaus(key: ValueKey(g['id']), s: s, map: map, g: g, neu: neu) : _gebiete(context, g);
  }

  Widget _wartet() => s.kontrolleWartend == 0 ? const SizedBox.shrink() : Mut('Ohne Netz gespeichert: ${s.kontrolleWartend}. Geht von selbst hinaus.', key: const Key('kontrolle-wartet'), size: 12);

  void _haus(Object? id) {
    s.hwWahl.haus = '$id';
    neu();
  }

  Widget _hausZeile(J h, {String? farbe, bool dran = false, String mehr = ''}) => HwZeile(
          key: Key('haus-zeile-${h['id']}'),
          farbe: farbe ?? ergebnisVon(h['stand']).farbe,
          dran: dran,
          onTap: () => _haus(h['id']),
          children: [
            Row(children: [
              Expanded(child: Text(_adresse(h), style: const TextStyle(fontWeight: FontWeight.bold))),
              Mut('zuletzt ${zeitText(zeitS(h['kontrolliert']), s.now)}', size: 12),
            ]),
            Text([tr(ergebnisVon(h['stand']).name), if (mehr.isNotEmpty) mehr].join(' · ')),
          ]);

  Widget _gebiete(BuildContext c, J? g) {
    final gebiete = s.kontrollgebiete, eigene = g == null ? const <J>[] : s.haeuserIn(g['id']), fertig = eigene.where((h) => h['stand'] != null).length;
    final wieder = eigene.where(nochmalsHin).toList()..sort((a, b) => (zeitS(a['nochmalsUm']) ?? double.infinity).compareTo(zeitS(b['nochmalsUm']) ?? double.infinity));
    final imWasser = g == null ? const <J>[] : s.hausImWasser(g['id']);
    final auftraege = {for (final a in s.tasks) if (taskRuns(a)) ji(a['id']): a};
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      for (final x in gebiete)
        HwZeile(
            key: Key('gebiet-${x['id']}'),
            farbe: gebietsFarbe,
            dran: x['id'] == g?['id'],
            onTap: () {
              s.hwWahl.gebiet = js(x['id']);
              neu();
              hwZeigen(map, punkteVon(x['flaeche']), schliessen: false);
            },
            children: [
              HwKopf([js(x['kuerzel']), js(x['name'])].where((t) => t.isNotEmpty).join(' · '), '${s.haeuserIn(x['id']).where((h) => h['stand'] != null).length} von ${s.haeuserIn(x['id']).length}'),
              Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: KontrollBalken(s.haeuserIn(x['id']))),
              for (final a in (x['auftraege'] as List? ?? const []))
                if (auftraege[kennung(a)] case final a?) Mut('${js(a['code'])} · ${taskTo(s, a)}', size: 12),
            ]),
      if (gebiete.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Noch kein Kontrollgebiet.')),
      if (g != null) ...[
        if (jb(g['ohneVerzeichnis'])) const HwHinweis(children: [Text('Für dieses Gebiet sind keine Adressen geladen. Bitte die Häuser von Hand auf der Karte antippen.')]),
        if (s.kontrollierbar(g))
          HwTasten([
            HwTaste(fertig > 0 ? 'Weiter kontrollieren' : 'Kontrolle starten', key: const Key('kontrolle-starten'), eigene.isEmpty ? null : () => _haus('naechstes'), farbe: gutFarbe, breit: true),
            HwTaste('+ Gebäude von Hand', key: const Key('haus-neu'), () => _hausNeu(g), breit: true),
          ]),
        for (final (e, n) in kontrollZahlen(eigene)) HwPosten(e.name, '$n', vor: HwMarke(e.zeichen, farbe: e.farbe)),
        if (imWasser.isNotEmpty)
          const HwHinweis(key: Key('kontrolle-im-wasser'), rot: true, children: [Text('Das Wasser hat Häuser erreicht, die schon kontrolliert sind. Bitte nochmals hingehen.')]),
        for (final h in imWasser) _hausZeile(h, farbe: '#0b4aa2'),
        if (wieder.isNotEmpty) const HwTitel('Nochmals hin'),
        for (final h in wieder)
          _hausZeile(h, dran: nochmalsFaellig(h, s.now), mehr: [
            for (final x in jl(h['ergebnisse']))
              if (x['ergebnis'] == h['stand']) [js(x['zusatz']), js(x['bemerkung'])].where((t) => t.isNotEmpty).join(': '),
            if (h['nochmalsUm'] != null) tr('fällig ${zeitText(zeitS(h['nochmalsUm']), s.now)}'),
          ].where((t) => t.isNotEmpty).join(' · ')),
        if (s.canManage && s.hwOffen)
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (s.taskOn)
              smallBtn('Auftrag erteilen', key: const Key('kontrolle-auftrag'),
                  () => taskEdit(c, s, map, null, {'title': tr('Gebäude kontrollieren in ${js(g['kuerzel'])}'), 'place': 'kontrolle', 'area': g['id']}, 'stellen'), primary: true),
            smallBtn('Name des Gebiets', () => _name(c, g)),
            if (fertig == 0 && (g['auftraege'] as List? ?? const []).isEmpty) smallBtn('Gebiet entfernen', key: const Key('gebiet-entfernen'), () => _entfernen(c, g)),
          ]),
      ],
      _wartet(),
      if (s.canManage && s.hwOffen) HwTasten([HwTaste('+ Kontrollgebiet zeichnen', key: const Key('gebiet-neu'), _zeichnen, breit: true)]),
    ]);
  }

  Future<void> _zeichnen() async {
    final l = await map.drawArea('Tippe die Ecken des Gebiets an.', color: hexColor(gebietsFarbe));
    if (l != null && l.length > 2) {
      await s.hwAct('incident/hw/gebiet', {'anfrage': {'name': null, 'flaeche': hwPunkte(l)}}, 'Kontrollgebiet gespeichert');
    }
    map.openPanel('stellen');
  }

  Future<void> _name(BuildContext c, J g) async {
    final n = await inputDlg(c, 'Name des Gebiets', value: js(g['name']));
    if (n != null) await s.hwAct('incident/hw/gebiet', {'gebiet': g['id'], 'anfrage': {'name': n.trim().length > 120 ? n.trim().substring(0, 120) : n.trim(), 'flaeche': g['flaeche']}}, 'Gespeichert');
  }

  Future<void> _entfernen(BuildContext c, J g) async {
    if (await confirmDlg(c, 'Kontrollgebiet ${js(g['kuerzel'])} entfernen?', ok: 'Entfernen')) await s.hwAct('incident/hw/gebiet/weg', {'gebiet': g['id']}, 'Gespeichert');
  }

  /// Gebäude ohne Adresse, z. B. ein Stall, oder jedes Haus, wenn die Adressen der Region nicht geladen sind
  Future<void> _hausNeu(J g) async {
    final p = await map.pickPoint('Tippe auf das Gebäude.');
    if (p != null) {
      final a = {'id': neueKennung(), 'breite': p.latitude, 'laenge': p.longitude, 'adresse': null};
      if (await s.hausErgaenzen(g['id'], a)) s.hwWahl.haus = a['id'] as String;
    }
    map.openPanel('stellen');
  }
}

/// Fortschritt eines Gebiets als farbiger Balken
class KontrollBalken extends StatelessWidget {
  const KontrollBalken(this.haeuser, {super.key});
  final List<J> haeuser;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
      child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
              height: 8,
              child: Row(children: [
                for (final (e, n) in kontrollZahlen(haeuser))
                  if (n > 0) Expanded(flex: n, child: ColoredBox(color: hexColor(e.farbe), child: const SizedBox.expand())),
              ]))));
}

/// Ein Haus kontrollieren: ein Tipp je Haus, Wohnung, Bemerkung und Termin nur bei Bedarf
class KontrolleHaus extends StatefulWidget {
  const KontrolleHaus({super.key, required this.s, required this.map, required this.g, required this.neu});
  final IncStore s;
  final MapCtl map;
  final J g;
  final VoidCallback neu;
  @override
  State<KontrolleHaus> createState() => _KontrolleHausState();
}

class _KontrolleHausState extends State<KontrolleHaus> {
  IncStore get s => widget.s;
  final _zusatz = TextEditingController(), _bemerkung = TextEditingController();
  int? _termin, _anzahl;
  String? _eingabe; // personen, bleibt
  bool _auf = false, _sofort = false;
  final _bedarf = <String>{};

  @override
  void dispose() {
    _zusatz.dispose();
    _bemerkung.dispose();
    super.dispose();
  }

  void _leeren() {
    _zusatz.clear();
    _bemerkung.clear();
    _termin = _anzahl = _eingabe = null;
    _auf = _sofort = false;
    _bedarf.clear();
  }

  J? _naechstes(List<J> l, Object? ohne) {
    final z = l.where((h) => h['id'] == ohne).firstOrNull;
    return naechstesHaus(l, s.selfAt ?? (z == null ? null : punktVon(z)), s.now, ohne);
  }

  void _zeigen(J h) {
    setState(() {
      _leeren();
      s.hwWahl.haus = js(h['id']);
    });
    if (punktVon(h) case final p?) widget.map.centerOn(p);
  }

  Future<void> _erfassen(List<J> l, J h, String art) async {
    String? leer(String t) => t.trim().isEmpty ? null : t.trim();
    final zusatz = leer(_zusatz.text), personen = art == 'personen', nochmals = art == 'niemand' || art == 'kein_zugang' ? _termin : null;
    final fertig = s.kontrollieren(h['id'], {
      'id': neueKennung(),
      'ergebnis': art,
      'zusatz': zusatz,
      'anzahl': _eingabe == null ? null : _anzahl,
      'bedarf': personen ? _bedarf.toList() : null,
      'dringlichkeit': personen && _sofort ? 'sofort' : null,
      'nochmalsUm': nochmals == null ? null : tsDate(s.now + nochmals * 60).toUtc().toIso8601String(),
      'bemerkung': leer(_bemerkung.text),
    });
    // Mit Wohnung oder Stockwerk folgt meist die nächste Wohnung im selben Haus. Sonst gleich weiter, ohne auf das Netz zu warten.
    final n = zusatz == null ? _naechstes(l, h['id']) : null;
    if (n != null) {
      _zeigen(n);
    } else {
      setState(() {
        _leeren();
        s.hwWahl.haus = zusatz == null ? 'fertig' : js(h['id']);
      });
    }
    // Abgelehnt: zurück zu diesem Haus, die Meldung nennt den Grund
    if (!await fertig && mounted) setState(() => s.hwWahl.haus = js(h['id']));
  }

  Widget _formular(List<J> l, J h, String was) => HwHinweis(children: [
        Text(was == 'bleibt' ? 'Wie viele wollen bleiben?' : 'Wie viele Personen?', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        HwZaehler(wert: _anzahl, onChanged: (n) => setState(() => _anzahl = n)),
        if (was == 'personen') ...[
          HwWahlChips<String>(titel: 'Bedarf', werte: stellenBedarf, an: _bedarf.contains, onTap: (b) => setState(() => _bedarf.contains(b) ? _bedarf.remove(b) : _bedarf.add(b))),
          HwWahlChips<String>(schluessel: 'haus', werte: const {'sofort': 'Dringlichkeit: sofort'}, an: (_) => _sofort, onTap: (_) => setState(() => _sofort = !_sofort)),
        ],
        Mut(was == 'bleibt' ? 'Zählt in der Personenbilanz. Nach der eingestellten Zeit nochmals nachfragen.' : 'Das wird eine Einsatzstelle. Ohne Anzahl gilt «unbekannt».', size: 12),
        HwTasten([
          HwTaste('Erfassen', key: const Key('haus-melden'), () => _erfassen(l, h, was), primaer: true),
          HwTaste('Abbrechen', () => setState(() => _eingabe = null)),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    final l = s.haeuserIn(widget.g['id']), w = s.hwWahl, darf = s.kontrollierbar(widget.g);
    var h = l.where((x) => x['id'] == w.haus).firstOrNull;
    // Festhalten: Mit jeder neuen Position wäre sonst ein anderes Haus das nächste, während jemand schon tippt
    if (h == null && (h = _naechstes(l, null)) != null) w.haus = js(h!['id']);
    final zurueck = Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
            key: const Key('kontrolle-zurueck'),
            onPressed: () {
              w.haus = null;
              widget.neu();
            },
            icon: const Icon(Icons.chevron_left),
            label: const Text('Alle Kontrollgebiete')));
    if (h == null) {
      return ListView(padding: const EdgeInsets.all(12), children: [zurueck, const HwTitel('Alle Häuser sind kontrolliert.', key: Key('kontrolle-fertig'))]);
    }
    final x = h, e = ergebnisVon(x['stand']), p = punktVon(x), ich = s.selfAt, n = _naechstes(l, x['id']);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      zurueck,
      HwTitel('${js(widget.g['kuerzel'])} · ${tr('Haus ${hausNummer(l, x)} von ${l.length}')}', key: const Key('haus-nummer')),
      HwZeile(key: const Key('haus'), farbe: e.farbe, onTap: p == null ? null : () => hwZeigen(widget.map, [p]), children: [
        Text(_adresse(x), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 22)),
        Text([if (ich != null && p != null) tr('${geoDist(ich, p).round()} m entfernt'), tr(e.name)].join(' · ')),
      ]),
      for (final r in jl(x['ergebnisse']))
        HwPosten(
            [
              if (js(r['zusatz']).isNotEmpty) js(r['zusatz']),
              '${tr(ergebnisVon(r['ergebnis']).name)}${r['anzahl'] == null ? '' : ' (${ji(r['anzahl'])})'}',
              zeitText(zeitS(r['zeit']), s.now),
              if (r['nochmalsUm'] != null) tr('nochmals um ${zeitText(zeitS(r['nochmalsUm']), s.now)}'),
              if (js(r['bemerkung']).isNotEmpty) js(r['bemerkung']),
            ].join(' · '),
            '',
            nach: s.stellen.where((y) => y['id'] == r['stelleId']).firstOrNull == null
                ? null
                : smallBtn('${js(s.stellen.firstWhere((y) => y['id'] == r['stelleId'])['kuerzel'])} ›', () => stelleOeffnen(s, widget.map, js(r['stelleId'])))),
      if (darf) ...[
        if (_eingabe != null)
          _formular(l, x, _eingabe!)
        else
          HwTasten([
            for (final a in ['leer', 'personen', 'niemand', 'kein_zugang', 'bleibt'])
              if (ergebnisVon(a) case final t)
                HwTaste('${a == 'leer' || a == 'niemand' ? '${t.zeichen} ' : ''}${tr(t.taste)}', key: Key('haus-$a'), () {
                  if (a != 'personen' && a != 'bleibt') return unawaited(_erfassen(l, x, a));
                  setState(() {
                    _eingabe = a;
                    _anzahl = a == 'bleibt' ? 1 : null;
                  });
                }, farbe: t.farbe, breit: true),
          ]),
        FoldGroup(title: 'Wohnung, Bemerkung, Termin', open: _auf || jl(x['ergebnisse']).isNotEmpty, onToggle: () => setState(() => _auf = !_auf), children: [
          TextField(
              key: const Key('haus-zusatz'),
              controller: _zusatz,
              maxLength: 60,
              decoration: InputDecoration(labelText: trn('Wohnung oder Stockwerk'), hintText: trn('z. B. 2. OG links'), counterText: '')),
          TextField(
              controller: _bemerkung,
              maxLength: 200,
              decoration: InputDecoration(labelText: trn('Bemerkung'), hintText: trn('z. B. Licht brennt, keine Antwort'), counterText: '')),
          const SizedBox(height: 4),
          const Mut('Bitte keine Namen und keine Diagnosen eintragen.', size: 12),
          HwWahlChips<int>(
              schluessel: 'nochmals', titel: 'Nochmals hin in', werte: const {30: '30 min', 60: '60 min', 120: '120 min'}, an: (m) => _termin == m, onTap: (m) => setState(() => _termin = _termin == m ? null : m)),
        ]),
      ] else if (s.hwOffen)
        const Mut('Kontrollieren kann das zugeteilte Team und die Einsatzleitung.'),
      const SizedBox(height: 8),
      if (n != null) HwTaste('${tr('Nächstes Haus')}: ${_adresse(n)}', key: const Key('haus-naechstes'), () => _zeigen(n)),
      if (s.kontrolleWartend > 0) Mut('Ohne Netz gespeichert: ${s.kontrolleWartend}. Geht von selbst hinaus.', key: const Key('kontrolle-wartet'), size: 12),
    ]);
  }
}

/// Punkte für den Server, auf sieben Stellen
List<List<double>> hwPunkte(List<LatLng> l) => [for (final p in l) [double.parse(p.latitude.toStringAsFixed(7)), double.parse(p.longitude.toStringAsFixed(7))]];
