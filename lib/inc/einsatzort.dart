// Einsatzort (SWRescue/SwiftwaterRescue#246): Feld für Adresse oder Koordinaten mit Vorschlägen, Karte «Einsatzort» im Menü, Seite zum
// Setzen und Ändern durch die Einsatzleitung und die Adresssuche für alle. Die Suche läuft über den eigenen Server.
// Regeln in einsatzort_regeln.dart; Routen incident/ort, adresse/suchen und adresse/naechste der Brücke.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'einsatzort_regeln.dart';
import 'status.dart';
import 'store.dart';
import 'util.dart';

/// Farbe des Einsatzorts auf der Karte und in den Karten des Menüs
const ortFarbe = Color(0xFF7B1FA2);

/// Ab so vielen Zeichen sucht das Feld, nach dieser Tipppause
const ortSucheAb = 4, ortTipppause = Duration(milliseconds: 350);

/// Eigener Standort: der schon bekannte, sonst einmal abfragen; ohne Freigabe oder nach 5 s keiner
Future<LatLng?> _eigenerStandort(IncStore s) async {
  if (s.selfAt case final p?) return p;
  if (s.demo) return null;
  try {
    var r = await Geolocator.checkPermission();
    if (r == LocationPermission.denied) r = await Geolocator.requestPermission();
    if (r != LocationPermission.always && r != LocationPermission.whileInUse) return null;
    final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 5)));
    return LatLng(p.latitude, p.longitude);
  } catch (_) {
    return null;
  }
}

/// Feld für Adresse oder Koordinaten: Koordinaten erkennt der Server, zu einem Punkt schlägt es die nächste Adresse vor und trägt sie erst
/// mit «Adresse übernehmen» ein. Freitext bleibt immer möglich, und niemand wartet auf die Suche: Der Wert steht schon beim Tippen.
class Adressfeld extends StatefulWidget {
  const Adressfeld({super.key, required this.s, required this.wert, required this.onChanged, this.onKarte});
  final IncStore s;
  final Ort wert;
  final ValueChanged<Ort> onChanged;

  /// Punkt auf der Karte wählen; ohne fehlt der Knopf
  final VoidCallback? onKarte;
  @override
  State<Adressfeld> createState() => _AdressfeldState();
}

class _AdressfeldState extends State<Adressfeld> {
  IncStore get s => widget.s;
  final _t = TextEditingController();
  Timer? _pause;
  int _lauf = 0; // zählt Eingaben: Eine späte Antwort zu einem alten Text zählt nicht mehr
  J? _ergebnis, _naechste;
  bool _sucht = false, _gestoert = false, _ortet = false, _fehlt = false;

  @override
  void initState() {
    super.initState();
    _anzeigen(widget.wert);
    // Punkt von der Karte: Das Formular öffnet sich danach neu
    if (widget.wert.p != null && widget.wert.quelle == Ortsquelle.punkt) unawaited(_naechsteSuchen(widget.wert.p!));
  }

  @override
  void dispose() {
    _lauf++;
    _pause?.cancel();
    _t.dispose();
    super.dispose();
  }

  void _anzeigen(Ort w) => _t.text = w.adr.isNotEmpty ? w.adr : (w.p == null ? '' : eingabeKoordinaten(w.p!, s.csys));

  void _verwerfen() {
    _lauf++;
    _pause?.cancel();
    _sucht = _gestoert = _fehlt = false;
    _ergebnis = _naechste = null;
  }

  void _tippen(String text) {
    final w = widget.wert, behalten = w.quelle == Ortsquelle.punkt && w.adr.isNotEmpty && text.trim().isNotEmpty;
    setState(() {
      _verwerfen();
      _sucht = text.trim().length >= ortSucheAb;
    });
    widget.onChanged(w.mitOrt(text, behalten ? w.p : null, behalten ? Ortsquelle.punkt : Ortsquelle.text));
    if (!_sucht) return;
    final lauf = _lauf;
    _pause = Timer(ortTipppause, () => _suchen(text, lauf));
  }

  Future<void> _suchen(String text, int lauf) async {
    J? r;
    try {
      r = await s.api.call('adresse/suchen', body: {'text': text.trim()});
    } catch (_) {}
    if (!mounted || lauf != _lauf) return;
    final p = r?['p'] is Map ? llOf(jm(r!['p'])) : null;
    setState(() {
      _sucht = false;
      _gestoert = r == null;
      _ergebnis = p == null ? r : null;
    });
    if (p == null) return;
    widget.onChanged(widget.wert.mitOrt('', p, Ortsquelle.koordinaten));
    await _naechsteSuchen(p);
  }

  Future<void> _naechsteSuchen(LatLng p) async {
    final lauf = _lauf;
    try {
      final r = await s.api.call('adresse/naechste', body: {'lat': p.latitude, 'lon': p.longitude});
      if (mounted && lauf == _lauf) setState(() => _naechste = r['adr'] == null ? null : r);
    } catch (_) {} // ohne Vorschlag bleibt es beim Punkt
  }

  void _waehlen(J v) {
    setState(_verwerfen);
    _t.text = js(v['adr']);
    FocusScope.of(context).unfocus();
    widget.onChanged(widget.wert.mitOrt(js(v['adr']), llOf(v), Ortsquelle.adresse));
  }

  /// Nächste Adresse eintragen; der Punkt bleibt, wo er ist
  void _uebernehmen(String adr) {
    _t.text = adr;
    widget.onChanged(widget.wert.mitOrt(adr, widget.wert.p, Ortsquelle.punkt));
  }

  Future<void> _standort() async {
    final lauf = _lauf;
    setState(() {
      _ortet = true;
      _fehlt = false;
    });
    final p = await _eigenerStandort(s);
    if (!mounted) return;
    setState(() {
      _ortet = false;
      _fehlt = p == null && lauf == _lauf;
    });
    if (p == null || lauf != _lauf) return;
    setState(_verwerfen);
    final w = widget.wert.mitOrt('', p, Ortsquelle.punkt);
    _anzeigen(w);
    widget.onChanged(w);
    await _naechsteSuchen(p);
  }

  Widget _hinweis(String t, {Color? farbe}) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: farbe == null
          ? Mut(t)
          : Container(
              padding: const EdgeInsets.only(left: 8),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: farbe, width: 4))),
              child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13))));

  List<Widget> _liste(List<J> l) => [
        for (final (i, v) in l.indexed) ...[
          if (!jb(v['own']) && (i == 0 || jb(l[i - 1]['own']))) const Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 2), child: Mut('Weitere Regionen', size: 12)),
          ListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              title: Text(js(v['adr']), style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: switch ([if (js(v['region']).isNotEmpty) js(v['region']), if (!jb(v['nr'])) tr('ohne Hausnummer, Mitte der Strasse'), if (!jb(v['off'])) tr('nicht offiziell')]) {
                [] => null,
                final angaben => Text(angaben.join(' · ')),
              },
              onTap: () => _waehlen(v)),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), w = widget.wert, e = _ergebnis, l = jl(e?['list']);
    List<String> reg(String k) => (e?[k] as List? ?? const []).map((x) => '$x').toList();
    final gebiete = [
      if (reg('reg').isNotEmpty) '${tr('Sucht in:')} ${reg('reg').join(', ')}' else if (reg('load').isEmpty) tr('Für deine Organisation sind keine Regionen gewählt.'),
      if (reg('load').isNotEmpty) '${tr('Wird noch geladen:')} ${reg('load').join(', ')}',
      '©swisstopo',
    ].join(' · ');
    final n = _naechste, vorschlag = n != null && w.p != null && js(n['adr']) != w.adr;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      TextField(
          controller: _t,
          maxLength: 200,
          autocorrect: false,
          textInputAction: TextInputAction.done, // sendet nie das Formular ab, der Alarm hat seinen eigenen Knopf
          scrollPadding: const EdgeInsets.fromLTRB(20, 20, 20, 240), // Platz für die Vorschläge über der Tastatur
          decoration: InputDecoration(
              labelText: trn('Adresse oder Koordinaten'),
              counterText: '',
              border: const OutlineInputBorder(),
              suffixIcon: _sucht ? const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null),
          onChanged: _tippen),
      if (l.isNotEmpty)
        Container(
            margin: const EdgeInsets.only(top: 4),
            constraints: const BoxConstraints(maxHeight: 280),
            decoration: BoxDecoration(border: Border.all(color: t.colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)),
            child: Material(type: MaterialType.transparency, child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: _liste(l)))),
      if (w.p != null)
        _hinweis(w.quelle == Ortsquelle.koordinaten ? '✓ ${tr('Koordinaten erkannt, Punkt gesetzt.')}' : '✓ ${tr('Punkt gesetzt. Prüfe ihn auf der Karte.')}', farbe: okGreen)
      else if (_t.text.trim().isNotEmpty && !_sucht)
        _hinweis('⚠ ${tr('ohne Standort')}', farbe: accRed),
      if (vorschlag)
        Container(
            margin: const EdgeInsets.only(top: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(border: Border.all(color: t.colorScheme.primary, width: 2), borderRadius: BorderRadius.circular(8)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Mut('${tr('Nächste Adresse:')} ${tr('${ji(n['m']) ?? 0} m entfernt')}', size: 12),
              Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(js(n['adr']), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
              FilledButton.icon(onPressed: () => _uebernehmen(js(n['adr'])), icon: const Icon(Icons.check, size: 18), label: const Text('Adresse übernehmen')),
            ])),
      if (_fehlt) _hinweis(tr('Dein Standort ist nicht verfügbar.'), farbe: accRed),
      if (_gestoert)
        _hinweis('Die Adresssuche antwortet nicht. Freitext, Koordinaten und ein Punkt auf der Karte gehen trotzdem.')
      else if (e != null && w.p == null) ...[
        if (l.isEmpty) _hinweis('Keine Adresse gefunden. Freitext, Koordinaten und ein Punkt auf der Karte gehen immer.'),
        _hinweis(gebiete),
      ],
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 6, children: [
        OutlinedButton.icon(onPressed: _ortet ? null : _standort, icon: const Icon(Icons.my_location, size: 18), label: const Text('Mein Standort')),
        if (widget.onKarte != null)
          OutlinedButton.icon(onPressed: widget.onKarte, icon: const Icon(Icons.map_outlined, size: 18), label: Text(w.p == null ? 'Auf der Karte setzen' : 'Auf der Karte verschieben')),
      ]),
    ]);
  }
}

/// Einsatzort erfassen: Adresse oder Koordinaten, Objekt und Zusatz eingeklappt
class OrtEingabe extends StatelessWidget {
  const OrtEingabe({super.key, required this.s, required this.wert, required this.onChanged, this.onKarte});
  final IncStore s;
  final Ort wert;
  final ValueChanged<Ort> onChanged;
  final VoidCallback? onKarte;

  @override
  Widget build(BuildContext context) {
    final mehr = [wert.obj, wert.zus].where((x) => x.trim().isNotEmpty).join(', ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Adressfeld(s: s, wert: wert, onChanged: onChanged, onKarte: onKarte),
      ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(top: 6, bottom: 8),
          shape: const Border(),
          maintainState: true,
          title: const Text('Objekt und Zusatz'),
          subtitle: mehr.isEmpty ? null : Mut(mehr),
          children: [
            TextFormField(
                initialValue: wert.obj,
                maxLength: 100,
                decoration: InputDecoration(labelText: trn('Objekt (z. B. Bootshaus)'), counterText: '', border: const OutlineInputBorder(), isDense: true),
                onChanged: (v) => onChanged(wert.mitAngaben(obj: v))),
            const SizedBox(height: 10),
            TextFormField(
                initialValue: wert.zus,
                maxLength: 300,
                decoration: InputDecoration(labelText: trn('Zusatz (z. B. Zufahrt über Feldweg)'), counterText: '', border: const OutlineInputBorder(), isDense: true),
                onChanged: (v) => onChanged(wert.mitAngaben(zus: v))),
          ]),
    ]);
  }
}

/// Karte «Einsatzort» unter dem Einsatzkopf, für alle; null ohne Einsatzort
Widget? ortKarte(BuildContext c, IncStore s, MapCtl map) {
  final o = s.ort;
  if (o == null) return null;
  final p = llOf(o), rest = ortRest(o, s.csys);
  return Card(
      key: const Key('einsatzort'),
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: Container(
          decoration: const BoxDecoration(border: Border(left: BorderSide(color: ortFarbe, width: 5))),
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Mut('Einsatzort'),
            Text(ortText(o, s.csys), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
            if (rest.isNotEmpty) Mut(rest),
            if (p == null) Text('⚠ ${tr('ohne Standort')}', style: const TextStyle(fontWeight: FontWeight.w600)),
            if (p != null || s.canManage)
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    if (p != null && s.feat('nav')) FilledButton(onPressed: () => ortNavigieren(s, p), child: const Text('🧭 Navigieren')),
                    if (p != null) OutlinedButton(onPressed: () => _zeigen(map, p), child: const Text('Zeigen')),
                    if (s.canManage) OutlinedButton(onPressed: () => ortAendern(c, s, map), child: const Text('Ändern')),
                  ])),
          ])));
}

/// Karte im Register «Leitung», solange kein Einsatzort gesetzt ist; null, wenn die Karte im Einsatz schon steht
Widget? ortLeitungKarte(BuildContext c, IncStore s, MapCtl map) => !s.ortOn || !s.canManage || s.ort != null
    ? null
    : MCard(
        title: 'Einsatzort',
        buttons: [OutlinedButton(onPressed: () => ortAendern(c, s, map), child: const Text('Einsatzort setzen'))],
        children: const [Mut('Nicht gesetzt. Die Anfahrt führt zur {LS}.')]);

/// Navigation zum Einsatzort. Als eigenes Ziel gilt der Einsatzort selbst und nicht nur sein Punkt: Ändert ihn die Einsatzleitung,
/// wandert das Ziel mit.
void ortNavigieren(IncStore s, LatLng p) {
  final t = stOf(s, s.uid)?['tgt'], da = s.selfAt;
  if (stOn(s) && s.joined && !(t is Map && t['k'] == 'pls') && (da == null || geoDist(da, p) > 100)) {
    s.api.call('incident/status/target', body: {'kind': 'pls'}).then((_) => s.poll()).catchError((_) {});
  }
  unawaited(navGo(s, p.latitude, p.longitude, 'Einsatzort', melden: false));
}

void _zeigen(MapCtl map, LatLng p) {
  map.closeMenu();
  map.follow(null);
  map.centerOn(p);
}

/// Entwurf im laufenden Einsatz; bleibt erhalten, während der Punkt auf der Karte gewählt wird
class _Entwurf {
  _Entwurf(this.ort, this.auchLs);
  Ort ort;
  bool auchLs;
}

/// Einsatzort setzen oder ändern (nur Einsatzleitung); vorlage: gefundene Adresse, noch nicht gespeichert
Future<void> ortAendern(BuildContext c, IncStore s, MapCtl map, {Ort? vorlage}) async {
  final nav = Navigator.of(c, rootNavigator: true), alt = Ort.aus(s.ort), id = s.inc?['id'];
  final e = _Entwurf(vorlage == null ? alt : alt.mitOrt(vorlage.adr, vorlage.p, vorlage.quelle), lsFolgt(alt.p, llOf(s.inc)));
  map.closeMenu();
  while (await nav.push(MaterialPageRoute<String>(builder: (_) => _OrtSeite(s: s, e: e, inc: id))) == 'karte') {
    final p = await map.pickPoint('Tippe auf die Karte, um den Einsatzort zu setzen.');
    if (p != null) e.ort = e.ort.mitPunkt(p);
  }
}

class _OrtSeite extends StatefulWidget {
  const _OrtSeite({required this.s, required this.e, required this.inc});
  final IncStore s;
  final _Entwurf e;
  final dynamic inc; // Einsatz, für den die Seite geöffnet wurde
  @override
  State<_OrtSeite> createState() => _OrtSeiteState();
}

class _OrtSeiteState extends State<_OrtSeite> {
  IncStore get s => widget.s;
  _Entwurf get e => widget.e;
  bool _busy = false;

  LatLng? get _ls => llOf(s.inc);

  /// Wechselte inzwischen der angezeigte Einsatz, nie in den anderen schreiben
  bool _gleicherEinsatz() {
    if (s.inc?['id'] == widget.inc) return true;
    s.toast('Der Einsatz wurde gewechselt. Öffne den Einsatzort neu.', 'err');
    return false;
  }

  Future<void> _speichern() async {
    final o = e.ort.inhalt;
    if (o == null && s.ort == null) return Navigator.pop(context);
    if (!_gleicherEinsatz()) return;
    final i = s.inc!, ls = neueLs(e.auchLs, e.ort.p, _ls);
    // Der Zeitpunkt einer schon gesetzten LS bleibt
    final at = _ls != null && i['pls_at'] != i['alarm_at'] ? i['pls_at'] : null;
    setState(() => _busy = true);
    var ok = await s.act('incident/ort', o ?? {'clear': 1}, 'Gespeichert') != null;
    if (ok && ls != null) ok = await s.act('incident/pls', {'lat': ls.latitude, 'lon': ls.longitude, 'at': ?at}) != null;
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context);
  }

  Future<void> _entfernen() async {
    if (!await confirmDlg(context, 'Einsatzort entfernen? Die Anfahrt führt dann zur {LS}.', ok: 'Entfernen', danger: true)) return;
    if (!mounted || !_gleicherEinsatz()) return;
    setState(() => _busy = true);
    final r = await s.act('incident/ort', {'clear': 1}, 'Gespeichert');
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final ersetzt = _ls != null && neueLs(e.auchLs, e.ort.p, _ls) != null;
    return Scaffold(
        appBar: AppBar(title: const Text('Einsatzort')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.all(16), children: [
          OrtEingabe(s: s, wert: e.ort, onChanged: (o) => setState(() => e.ort = o), onKarte: () => Navigator.pop(context, 'karte')),
          if (e.ort.p != null)
            CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: e.auchLs,
                onChanged: (v) => setState(() => e.auchLs = v == true),
                title: const Text('Auch als {LS} setzen'),
                subtitle: ersetzt ? const Text('⚠ Ersetzt die bisherige {LS}. Drift und Suchgebiet beginnen dann hier.') : null),
          const Mut('Wer unterwegs ist, erfährt die Änderung. Wer selbst ein Ziel gewählt oder einen Auftrag übernommen hat, behält dieses Ziel.'),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 6, children: [
            FilledButton(onPressed: _busy ? null : _speichern, child: const Text('Speichern')),
            OutlinedButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Abbrechen')),
            if (s.ort != null) TextButton(onPressed: _busy ? null : _entfernen, child: const Text('Einsatzort entfernen', style: TextStyle(color: accRed))),
          ]),
        ])));
  }
}

/// Adresse suchen und auf der Karte zeigen, für alle; die Marke sieht nur dieses Gerät
Future<void> adresseSuchen(BuildContext c, IncStore s, MapCtl map) async {
  final nav = Navigator.of(c, rootNavigator: true);
  var w = s.gesucht ?? const Ort();
  final r = await nav.push(MaterialPageRoute<String>(
      builder: (_) => StatefulBuilder(
          builder: (c, ss) => Scaffold(
              appBar: AppBar(title: const Text('Adresse suchen')),
              body: SafeArea(
                  child: ListView(padding: const EdgeInsets.all(16), children: [
                Adressfeld(s: s, wert: w, onChanged: (o) => ss(() => w = o)),
                if (w.p case final p?) ...[
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    FilledButton(onPressed: () => Navigator.pop(c, 'zeigen'), child: const Text('Auf der Karte zeigen')),
                    if (s.feat('nav')) OutlinedButton(onPressed: () => navGo(s, p.latitude, p.longitude, w.adr), child: const Text('🧭 Navigieren')),
                    if (s.ortOn && s.canManage) OutlinedButton(onPressed: () => Navigator.pop(c, 'ort'), child: const Text('Als Einsatzort übernehmen')),
                  ]),
                ],
              ]))))));
  if (r == 'zeigen') {
    s.setGesucht(w);
    _zeigen(map, w.p!);
  } else if (r == 'ort' && map.ctx.mounted) {
    s.setGesucht(null);
    await ortAendern(map.ctx, s, map, vorlage: w);
  }
}
