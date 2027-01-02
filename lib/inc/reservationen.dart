// Reservationen (nur neuer Server, nicht im Demo): Fahrzeuge und Material für einen Zeitraum, eine Planung oder eine Schicht reservieren,
// eigene Reservationen ansehen und stornieren, um Absprache bitten und der Belegungsplan als Tagesliste. Routen res/* und material/* der
// Brücke (Form der neuen API). Freigaben erteilen die Verantwortlichen in der Web-App.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../neu/ausbildungsmangel.dart';
import '../monitor.dart' show reservationStand;
import '../neu/sitzung.dart' show NeuToken;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText, hinweis;
import 'mein_material.dart' show MatWunsch, matIso, matReservation, matStatus, matZeitFeld;
import 'schichten.dart' show AlarmSchliesst, schichtZeit;
import 'ausbildungen.dart';
import 'raenge.dart';
import 'store.dart';
import 'util.dart';
import 'verfuegbarkeit.dart' show anfrageZeit;

const _staende = {'frei': 'frei', 'freigabe': 'mit Freigabe', 'belegt': 'belegt', 'nur_planung': 'nur für Planungen'};
const _hinweise = {'reserviert': 'Reserviert', 'sperre': 'Gesperrt', 'termin': 'Termin', 'mindestzahl': 'Für Alarme blieben zu wenige übrig'};
const _zwecke = {
  'Primaer': 'Einsatz',
  'Sekundaer': 'Sekundäreinsatz',
  'Uebung': 'Übung',
  'FreiesEreignis': 'Freies Ereignis',
  'frei': 'Freier Zweck',
  'partner': 'Partnerorganisation',
  'sperre': 'Gesperrt',
  'termin': 'Termin',
};

/// Reservation, die sich noch stornieren lässt
bool resOffen(Object? status) => status == 'angefragt' || status == 'bestaetigt';

/// Fahrzeug im Zeitraum wählbar (sonst belegt oder nur für Planungen)
bool fahrzeugWaehlbar(J f) => f['stand'] == 'frei' || f['stand'] == 'freigabe';

/// Zeitraum eines Tages für den Belegungsplan
({DateTime von, DateTime bis}) belegungstag(DateTime d) => (von: DateTime(d.year, d.month, d.day), bis: DateTime(d.year, d.month, d.day + 1));

bool _fahrzeugeAn(IncStore s) => s.modul('fahrzeuge') && s.funktion('fahrzeuge.reservation');
bool _materialAn(IncStore s) => s.modul('material') && s.funktion('material.reservation');

/// Karte im Menü (ohne Einsatz): mit Reservationen für Fahrzeuge oder Material
Widget? reservationenKarte(BuildContext c, IncStore s) => !s.api.neu || s.demo || !(_fahrzeugeAn(s) || _materialAn(s))
    ? null
    : MCard(title: 'Reservationen', buttons: [
        OutlinedButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => ReservationenSeite(s: s))), child: const Text('📅 Reservationen öffnen')),
      ], children: [
        Mut(_fahrzeugeAn(s) ? 'Fahrzeuge und Material reservieren, eigene Reservationen und Belegungsplan.' : 'Material reservieren und eigene Reservationen ansehen.'),
      ]);

String _positionen(J r) => [
      for (final p in jl(r['positionen'])) '${(ji(p['anzahl']) ?? 1) > 1 ? '${ji(p['anzahl'])}× ' : ''}${js(p['artikel'])}${js(p['groesse']).isEmpty ? '' : ' (${js(p['groesse'])})'}',
    ].join(', ');

/// Nachfragen und stornieren; true = storniert
Future<bool> _stornieren(BuildContext c, Api api, {required bool fahrzeug, required String id, required String was}) async {
  if (!await confirmDlg(c, tr('Reservation von {0} stornieren?').replaceAll('{0}', was), ok: 'Stornieren', cancel: 'Zurück', danger: true)) return false;
  try {
    await api.call(fahrzeug ? 'res/cancel' : 'material/reservation/cancel', body: {'id': id});
    if (c.mounted) hinweis(c, 'Reservation storniert.');
    return true;
  } catch (e) {
    if (c.mounted) hinweis(c, fehlerText(e), fehler: true);
    return false;
  }
}

/// Um Absprache bitten, mit Bemerkung; true = gesendet
Future<bool> _absprechen(BuildContext c, Api api, String id, {String text = ''}) async {
  final t = await inputDlg(c, 'Um Absprache bitten', label: 'Bemerkung (optional)', value: text, ok: 'Senden', laenge: 200);
  if (t == null || !c.mounted) return false;
  try {
    await api.call('res/ask', body: {'id': id, 'text': t});
    if (c.mounted) hinweis(c, 'Die Person, die reserviert hat, erhält eine Meldung.');
    return true;
  } catch (e) {
    if (c.mounted) hinweis(c, fehlerText(e), fehler: true);
    return false;
  }
}

class ReservationenSeite extends StatefulWidget {
  const ReservationenSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<ReservationenSeite> createState() => _ReservationenSeiteState();
}

class _ReservationenSeiteState extends State<ReservationenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  List<J>? _fahrzeuge, _material;
  String? _err;

  @override
  void initState() {
    super.initState();
    ReservationenSeite.offen = store;
    reservationStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(ReservationenSeite.offen, store)) ReservationenSeite.offen = null;
    reservationStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final f = _fahrzeugeAn(store) ? jl((await store.api.call('res/list'))['data']) : <J>[];
      final a = _materialAn(store) ? jl((await store.api.call('material/mine'))['reservationen']) : <J>[];
      if (mounted) setState(() => (_fahrzeuge = f, _material = a, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = fehlerText(e));
    }
  }

  Future<void> _oeffnen(Widget seite) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => seite));
    if (mounted) await _laden();
  }

  Widget _eintrag(J r, {required bool fahrzeug}) {
    final was = fahrzeug ? js(r['fahrzeug']) : _positionen(r), st = js(r['status']);
    final mehr = [
      if (js(r['zweck']).isNotEmpty) js(r['zweck']),
      if (fahrzeug && js(r['fahrer']).isNotEmpty) '${tr('fährt:')} ${js(r['fahrer'])}',
      if (js(r['antwort']).isNotEmpty) js(r['antwort']),
    ].join(' · ');
    return MCard(key: ValueKey('res-${r['id']}'), children: [
      Row(children: [
        Expanded(child: m.Text('${fahrzeug ? '🚐' : '📦'} $was', style: const TextStyle(fontWeight: FontWeight.bold))),
        Chip2(matStatus[st] ?? st, color: st == 'bestaetigt' ? okGreen : (st == 'angefragt' ? accOrange : null)),
      ]),
      m.Text(schichtZeit(r['von'], r['bis'])),
      if (mehr.isNotEmpty) m.Text(mehr, style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      if (rangLuecke(r['rang']) case final t?) RangHinweis(t),
      if (ausbildungLuecke(r['ausbildung']) case final t?) RangHinweis(t),
      if (r['unterschreitung'] == true && st == 'angefragt') const Mut('⚠ Damit bleiben für Alarme zu wenige übrig.'),
      if (resOffen(st) && (!fahrzeug || jb(r['darfStornieren'])))
        Align(
            alignment: Alignment.centerRight,
            child: smallBtn('Stornieren', () async {
              if (await _stornieren(context, store.api, fahrzeug: fahrzeug, id: js(r['id']), was: was)) await _laden();
            }, color: accRed)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final f = _fahrzeuge, a = _material;
    return Scaffold(
        appBar: AppBar(title: const Text('Reservationen'), actions: [IconButton(onPressed: _laden, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren'))]),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    FilledButton.icon(onPressed: () => _oeffnen(ReservierenSeite(s: store)), icon: const Icon(Icons.add), label: const Text('Reservieren')),
                    if (_fahrzeugeAn(store)) OutlinedButton.icon(onPressed: () => _oeffnen(BelegungsplanSeite(s: store)), icon: const Icon(Icons.calendar_month), label: const Text('Belegungsplan')),
                  ]),
                  Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text('Meine Reservationen', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold))),
                  if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
                  if (f == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                  if (f != null && a != null && f.isEmpty && a.isEmpty) const Mut('Nichts reserviert.'),
                  for (final r in f ?? const <J>[]) _eintrag(r, fahrzeug: true),
                  for (final r in a ?? const <J>[]) _eintrag(r, fahrzeug: false),
                ]))));
  }
}

/// Reservieren: freier Zweck, Planung oder Schicht; Fahrzeuge und Material mit ihrem Stand im Zeitraum
class ReservierenSeite extends StatefulWidget {
  const ReservierenSeite({super.key, required this.s, this.uhr});
  final IncStore s;
  final DateTime Function()? uhr;
  @override
  State<ReservierenSeite> createState() => _ReservierenSeiteState();
}

class _ReservierenSeiteState extends State<ReservierenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  late DateTime _von, _bis;
  List<J> _planungen = const [], _personen = const [];
  String? _planung, _schicht, _fahrer, _err;
  J? _katalog, _material;
  bool _privat = false, _busy = false;
  int _lauf = 0;
  final _zweck = TextEditingController();
  final _wagen = <String>{}, _gebeten = <String>{};
  final _korb = <MatWunsch>[];

  bool get _mitFahrzeugen => _fahrzeugeAn(store);
  bool get _mitMaterial => _materialAn(store);
  J? get _gewaehlte => _planungen.where((p) => p['id'] == _planung).firstOrNull;
  bool get _zeitOk => _bis.isAfter(_von);
  bool get _fahrzeugeErlaubt => _planung != null || jb(_katalog?['selbstbedienung']) || jb(_katalog?['fuerAndere']);
  bool get _materialErlaubt => _planung != null || jb(_material?['selbstbedienung']);

  /// Nur Fahrzeuge, die im Zeitraum noch wählbar sind
  List<J> get _gewaehlteWagen => !_fahrzeugeErlaubt ? const [] : jl(_katalog?['fahrzeuge']).where((f) => _wagen.contains(f['id']) && _waehlbar(f)).toList();
  List<MatWunsch> get _gewaehltesMaterial => _materialErlaubt ? _korb : const [];
  bool get _bereit => _zeitOk && (_planung != null || _zweck.text.trim().isNotEmpty) && (_gewaehlteWagen.isNotEmpty || _gewaehltesMaterial.isNotEmpty);

  /// Nötiger Rang eines Fahrzeugs oder Artikels, wenn ihn die Person ([wer], ohne Planung sonst ich) nicht erreicht
  Rang? _rangFehlt(J x, [String? wer]) => wer == null && _planung != null ? null : store.raenge.fehlt(wer ?? store.uid, store.raenge.rang(x['mindestrangId']));

  /// Was mir zum Fahren im Zeitraum fehlt, wenn ich selbst fahre. Fährt jemand anderes, prüft es der Server beim Reservieren.
  Ausbildungsmangel? _mangel(J f) {
    final wer = _fahrer ?? (_planung == null ? store.uid : null);
    return wer != null && kennungZahl(wer) == store.uid ? Ausbildungsmangel.ausJson(f['mangel']) : null;
  }

  /// Ohne Planung reserviere ich Material für mich
  Ausbildungsmangel? _mangelArtikel(J a) => _planung == null ? Ausbildungsmangel.ausJson(a['mangel']) : null;
  bool _waehlbar(J f) => fahrzeugWaehlbar(f) && _mangel(f)?.keineAusnahme != true;
  bool get _brauchtFreigabe =>
      _gewaehlteWagen.any((f) => f['stand'] == 'freigabe' || _rangFehlt(f, _fahrer) != null || _mangel(f) != null) ||
      _gewaehltesMaterial.any((w) => w.artikel['ausleihe'] == 'freigabe' || _rangFehlt(w.artikel) != null || _mangelArtikel(w.artikel) != null || w.anzahl > (ji(w.artikel['verfuegbar']) ?? 0));

  @override
  void initState() {
    super.initState();
    final j = (widget.uhr ?? DateTime.now)();
    _von = DateTime(j.year, j.month, j.day + 1, 8);
    _bis = DateTime(j.year, j.month, j.day + 1, 18);
    unawaited(_planungenLaden());
    unawaited(_laden());
  }

  @override
  void dispose() {
    _zweck.dispose();
    super.dispose();
  }

  Future<void> _planungenLaden() async {
    try {
      final l = jl((await store.api.call('res/plans'))['data']);
      if (mounted) setState(() => _planungen = l);
    } catch (_) {} // ohne Planungen bleibt der freie Zweck
    if (!_mitFahrzeugen || !store.modul('fahrzeugakte') || !store.funktion('fahrzeugakte.fahrtenbuch')) return;
    try {
      final l = jl((await store.api.call('trips/mine'))['personen']);
      if (mounted) setState(() => _personen = l);
    } catch (_) {} // dann stehen nur «Noch offen» und «Ich» zur Wahl
  }

  /// Stand von Fahrzeugen und Material im Zeitraum; nur die neuste Antwort zählt
  Future<void> _laden() async {
    final lauf = ++_lauf;
    if (!_zeitOk) return setState(() {});
    final zeit = {'von': matIso(_von), 'bis': matIso(_bis)};
    try {
      final k = _mitFahrzeugen ? await store.api.call('res/vehicles', query: {...zeit, 'planung': ?_planung}) : null;
      final a = _mitMaterial ? await store.api.call('material/catalog', query: zeit) : null;
      if (!mounted || lauf != _lauf) return;
      final artikel = {for (final x in jl(a?['artikel'])) js(x['id']): x};
      setState(() {
        _katalog = k;
        _material = a;
        _err = null;
        // Auswahl behalten, soweit im neuen Zeitraum noch etwas frei ist
        final alt = [..._korb];
        _korb.clear();
        for (final w in alt) {
          final neu = artikel[js(w.artikel['id'])], frei = ji(neu?['frei']) ?? 0;
          if (neu != null && frei > 0) {
            _korb.add(MatWunsch(neu)
              ..anzahl = w.anzahl.clamp(1, frei)
              ..groesse = w.groesse);
          }
        }
      });
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  void _zeitraum(Object? von, Object? bis) {
    final v = DateTime.tryParse(js(von))?.toLocal(), b = DateTime.tryParse(js(bis))?.toLocal();
    if (v == null) return;
    _von = v;
    _bis = b ?? v.add(const Duration(hours: 4));
  }

  void _planungWaehlen(String? id) {
    setState(() {
      _planung = id;
      _schicht = null;
      _fahrer = null;
      _zeitraum(_gewaehlte?['von'], _gewaehlte?['bis']);
    });
    unawaited(_laden());
  }

  void _schichtWaehlen(String? id) {
    setState(() {
      _schicht = id;
      final x = jl(_gewaehlte?['schichten']).where((x) => x['id'] == id).firstOrNull ?? _gewaehlte;
      _zeitraum(x?['von'], x?['bis']);
    });
    unawaited(_laden());
  }

  Future<void> _senden() async {
    final zweck = _zweck.text.trim().isEmpty ? js(_gewaehlte?['titel']) : _zweck.text.trim();
    final beantragt = _brauchtFreigabe, privat = _planung == null && _privat, wagen = [for (final f in _gewaehlteWagen) js(f['id'])], korb = [..._gewaehltesMaterial];
    setState(() => _busy = true);
    try {
      if (wagen.isNotEmpty) {
        await store.api.call('res/reserve', body: {
          'fahrzeugIds': wagen,
          'von': matIso(_von),
          'bis': matIso(_bis),
          'zweck': zweck,
          'privat': privat,
          'planungId': _planung,
          'schichtId': _schicht,
          'kontoId': null,
          'fahrerId': _fahrer,
          'verbund': true,
        });
        // Schlägt danach das Material fehl, sind die Fahrzeuge schon reserviert und nicht nochmals zu senden
        _wagen.clear();
      }
      if (korb.isNotEmpty) await store.api.call('material/reserve', body: matReservation(_von, _bis, zweck, privat, korb, planungId: _planung));
      if (!mounted) return;
      hinweis(context, beantragt ? 'Reserviert bzw. beantragt; für einen Teil braucht es noch eine Freigabe.' : 'Reserviert.');
      Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      hinweis(context, fehlerText(e), fehler: true);
      setState(() => _busy = false);
      await _laden();
    }
  }

  Widget _wahl(String name, String? wert, List<(String?, String)> werte, ValueChanged<String?> set, {Key? key}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: InputDecorator(
          decoration: InputDecoration(labelText: trn(name), border: const OutlineInputBorder(), isDense: true),
          child: DropdownButtonHideUnderline(
              child: DropdownButton<String?>(
                  key: key,
                  isExpanded: true,
                  isDense: true,
                  value: werte.any((w) => w.$1 == wert) ? wert : null,
                  items: [for (final w in werte) DropdownMenuItem(value: w.$1, child: m.Text(w.$2, overflow: TextOverflow.ellipsis))],
                  onChanged: _busy ? null : set))));

  Widget _fahrzeug(J f) {
    final id = js(f['id']), ok = _waehlbar(f), stand = js(f['stand']);
    final namen = [for (final x in jl(_katalog?['fahrzeuge'])) if ((f['verbund'] as List? ?? const []).contains(x['id'])) js(x['name'])];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      CheckboxListTile(
          key: ValueKey('fahrzeug-$id'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: ok && _wagen.contains(id),
          onChanged: !ok || _busy ? null : (v) => setState(() => v == true ? _wagen.add(id) : _wagen.remove(id)),
          title: m.Text(js(f['name'])),
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            m.Text(js(f['art'])),
            if (namen.isNotEmpty) Mut(tr('kommt mit: {0}').replaceAll('{0}', namen.join(', '))),
            if (_planung == null && f['maxTage'] != null) Mut(tr('höchstens {0} Tage').replaceAll('{0}', '${ji(f['maxTage'])}')),
            if (_rangFehlt(f, _fahrer) case final r?) RangHinweis(rangFreigabe(r)),
            if (_mangel(f) case final x?)
              RangHinweis(ausbildungReservation(x), farbe: accRed)
            else if (f['ausbildungFehlt'] == true && f['mangel'] == null)
              m.Text('${tr('Dir fehlt die Ausbildung zum Fahren:')} ${js(f['ausbildung'])}', style: const TextStyle(color: accRed, fontSize: 13)),
          ]),
          secondary: Chip2(_staende[stand] ?? stand, color: stand == 'frei' ? okGreen : (stand == 'freigabe' ? accOrange : (stand == 'belegt' ? accRed : null)))),
      for (final h in jl(f['hinweise']))
        Padding(
            padding: const EdgeInsets.only(left: 48, bottom: 4),
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
              m.Text('${tr(_hinweise[h['art']] ?? js(h['art']))}${js(h['text']).isEmpty ? '' : ' «${js(h['text'])}»'}${h['von'] == null ? '' : ' ${schichtZeit(h['von'], h['bis'])}'}',
                  style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              if (js(h['reservationId']) case final r when r.isNotEmpty)
                _gebeten.contains(r)
                    ? const Mut('Um Absprache gebeten')
                    : smallBtn('Um Absprache bitten', () async {
                        final text = _zweck.text.trim().isEmpty ? js(_gewaehlte?['titel']) : _zweck.text.trim();
                        if (await _absprechen(context, store.api, r, text: text) && mounted) setState(() => _gebeten.add(r));
                      }),
            ])),
    ]);
  }

  Widget _artikel(J a) {
    final frei = ji(a['frei']) ?? 0, verf = ji(a['verfuegbar']) ?? 0, mangel = _mangelArtikel(a);
    // Ohne Angaben (älterer Server) gibt es keine Ausnahme
    final fehlt = a['faehigkeitFehlt'] == true && a['mangel'] == null;
    final w = _korb.where((w) => w.artikel['id'] == a['id']).firstOrNull;
    final groessen = (a['groessen'] as List? ?? const []).map((g) => '$g').toList();
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            m.Text(js(a['name'])),
            Mut([
              tr('{0} verfügbar').replaceAll('{0}', '$verf'),
              if (frei > verf) tr('mit Freigabe {0}').replaceAll('{0}', '$frei'),
              if (a['ausleihe'] == 'freigabe') tr('braucht eine Freigabe'),
              if (fehlt) tr('dir fehlt die nötige Ausbildung'),
            ].join(' · ')),
            if (_rangFehlt(a) case final r?) RangHinweis(rangFreigabe(r)),
            if (mangel != null) RangHinweis(ausbildungReservation(mangel), farbe: accRed),
            if (w != null && groessen.isNotEmpty)
              DropdownButton<String>(
                  value: w.groesse,
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Grösse egal')),
                    for (final g in groessen) DropdownMenuItem(value: g, child: m.Text(g)),
                  ],
                  onChanged: (v) => setState(() => w.groesse = v ?? '')),
          ])),
          if (w != null) ...[
            IconButton(
                onPressed: () => setState(() => w.anzahl > 1 ? w.anzahl-- : _korb.remove(w)), icon: const Icon(Icons.remove_circle_outline), tooltip: trn('Weniger')),
            m.Text('${w.anzahl}', style: const TextStyle(fontSize: 16)),
          ],
          IconButton(
              key: ValueKey('mehr-${a['id']}'),
              onPressed: frei <= (w?.anzahl ?? 0) || (fehlt && _planung == null) || mangel?.keineAusnahme == true ? null : () => setState(() => w == null ? _korb.add(MatWunsch(a)) : w.anzahl++),
              icon: const Icon(Icons.add_circle_outline),
              tooltip: trn('Mehr')),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final p = _gewaehlte, schichten = jl(p?['schichten']), ich = NeuToken.aus(store.acc.token)?.konto;
    final privat = jb(_katalog?['privatErlaubt']) || jb(_material?['privatErlaubt']);
    return Scaffold(
        appBar: AppBar(title: const Text('Reservieren')),
        body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
          if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
          if (_planungen.isNotEmpty)
            _wahl('Wofür?', _planung, [
              (null, tr('Freier Zweck')),
              for (final x in _planungen)
                (
                  js(x['id']),
                  '${tr(_zwecke[x['kategorie']] ?? js(x['kategorie']))}: ${js(x['titel'])}${DateTime.tryParse(js(x['von'])) == null ? '' : ' (${anfrageZeit(DateTime.parse(js(x['von'])).toLocal())})'}'
                ),
            ], _planungWaehlen, key: const Key('wofuer')),
          if (schichten.isNotEmpty)
            _wahl('Schicht', _schicht, [
              (null, tr('Ganze Dauer')),
              for (final x in schichten) (js(x['id']), '${js(x['name'])}, ${schichtZeit(x['von'], x['bis'])}'),
            ], _schichtWaehlen, key: const Key('schicht')),
          if (_schicht == null) ...[
            matZeitFeld(context, 'Von', _von, (d) {
              // Dauer behalten, wenn der Beginn hinter das Ende rückt
              final dauer = _bis.difference(_von);
              setState(() => (_von = d, _bis = _bis.isAfter(d) ? _bis : d.add(dauer)));
              unawaited(_laden());
            }),
            matZeitFeld(context, 'Bis', _bis, (d) {
              setState(() => _bis = d);
              unawaited(_laden());
            }),
          ] else
            m.Text(schichtZeit(matIso(_von), matIso(_bis))),
          if (!_zeitOk) const Text('Das Ende muss nach dem Beginn liegen.', style: TextStyle(color: accRed)),
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: TextField(
                  key: const Key('zweck'),
                  controller: _zweck,
                  maxLength: 200,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(labelText: trn('Zweck'), hintText: p == null ? null : js(p['titel']), border: const OutlineInputBorder(), isDense: true))),
          if (_planung == null && privat)
            SwitchListTile(contentPadding: EdgeInsets.zero, value: _privat, onChanged: (v) => setState(() => _privat = v), title: const Text('Private Nutzung')),
          if (_katalog == null && _material == null && _err == null && _zeitOk) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (_katalog != null && _zeitOk)
            MCard(title: 'Fahrzeuge', children: [
              if (!_fahrzeugeErlaubt)
                const Mut('Fahrzeuge für freie Zwecke zu reservieren ist in deiner Organisation ausgeschaltet. Das erlaubt die Verwaltung in den Einstellungen für Fahrzeuge.')
              else ...[
                if (jl(_katalog!['fahrzeuge']).isEmpty) const Mut('Keine Fahrzeuge erfasst.'),
                for (final f in jl(_katalog!['fahrzeuge'])) _fahrzeug(f),
                if (_gewaehlteWagen.isNotEmpty && (_planung != null || jb(_katalog!['fuerAndere'])))
                  _wahl('Wer fährt?', _fahrer, [
                    (null, tr(_planung != null ? 'Noch offen' : 'Ich')),
                    if (_planung != null && ich != null) (ich, tr('Ich')),
                    for (final x in _personen)
                      if (js(x['id']).toLowerCase() != ich) (js(x['id']), js(x['name'])),
                  ], (v) => setState(() => _fahrer = v), key: const Key('fahrer')),
              ],
            ]),
          if (_material != null && _zeitOk)
            MCard(title: 'Material', children: [
              if (!_materialErlaubt)
                const Mut('Material für freie Zwecke zu reservieren ist in deiner Organisation ausgeschaltet. Das erlaubt die Verwaltung in den Einstellungen für Material.')
              else ...[
                if (jl(_material!['artikel']).isEmpty) const Mut('Im Katalog ist nichts ausleihbar.'),
                for (final a in jl(_material!['artikel'])) _artikel(a),
              ],
            ]),
          const SizedBox(height: 8),
          FilledButton(
              key: const Key('senden'),
              onPressed: _busy || !_bereit ? null : _senden,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: Text(_brauchtFreigabe ? 'Beantragen' : 'Reservieren')),
          if (_planung == null && _zweck.text.trim().isEmpty) const Mut('Gib einen Zweck an.'),
        ])));
  }
}

/// Belegungsplan als Tagesliste: je Fahrzeug und Material die Belegungen des Tages
class BelegungsplanSeite extends StatefulWidget {
  const BelegungsplanSeite({super.key, required this.s, this.uhr});
  final IncStore s;
  final DateTime Function()? uhr;
  @override
  State<BelegungsplanSeite> createState() => _BelegungsplanSeiteState();
}

class _BelegungsplanSeiteState extends State<BelegungsplanSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  DateTime get _heute => belegungstag((widget.uhr ?? DateTime.now)()).von;
  late DateTime _tag = _heute;
  J? _plan;
  String? _err;
  String _filter = 'alles';
  int _lauf = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    final lauf = ++_lauf, t = belegungstag(_tag);
    try {
      final p = await store.api.call('res/calendar', query: {'von': matIso(t.von), 'bis': matIso(t.bis)});
      if (mounted && lauf == _lauf) setState(() => (_plan = p, _err = null));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => (_plan = null, _err = fehlerText(e)));
    }
  }

  void _gehen(DateTime d) {
    setState(() => (_tag = belegungstag(d).von, _plan = null));
    unawaited(_laden());
  }

  Future<void> _waehlen() async {
    final d = await showDatePicker(context: context, initialDate: _tag, firstDate: DateTime(_heute.year - 1), lastDate: DateTime(_heute.year + 3));
    if (d != null && mounted) _gehen(d);
  }

  Widget _belegung(J b) {
    final fahrzeug = b['mittel'] == 'fahrzeug', id = js(b['id']), st = js(b['status']), art = js(b['zweckart']);
    final wer = [if (js(b['fuer']).isNotEmpty) js(b['fuer']), if (js(b['zweck']).isNotEmpty && b['zweck'] != b['fuer']) js(b['zweck'])].join(' · ');
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          m.Text(b['bis'] == null ? '${schichtZeit(b['von'], null)} – ${tr('offen')}' : schichtZeit(b['von'], b['bis']), style: const TextStyle(fontWeight: FontWeight.w600)),
          m.Text('${tr(_zwecke[art] ?? art)}${!fahrzeug && js(b['was']).isNotEmpty ? ' · ${js(b['was'])}' : ''}${wer.isEmpty ? '' : ' · $wer'}${st == 'angefragt' ? ' · ${tr('angefragt')}' : ''}'),
          if (rangLuecke(b['rang']) case final t?) RangHinweis(t),
          if (ausbildungLuecke(b['ausbildung']) case final t?) RangHinweis(t),
          if (id.isNotEmpty)
            Wrap(spacing: 8, children: [
              if (jb(b['darfStornieren']))
                smallBtn('Stornieren', () async {
                  if (await _stornieren(context, store.api, fahrzeug: fahrzeug, id: id, was: js(b['was']))) await _laden();
                }, color: accRed)
              else if (fahrzeug && !jb(b['eigene']))
                smallBtn('Um Absprache bitten', () => _absprechen(context, store.api, id)),
            ]),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final p = _plan, eigene = _filter == 'eigene';
    final zeilen = [
      for (final z in jl(p?['zeilen']))
        if (_filter == 'alles' || eigene || z['mittel'] == _filter) (z, jl(z['belegungen']).where((b) => !eigene || jb(b['eigene'])).toList()),
    ].where((z) => !eigene || z.$2.isNotEmpty).toList();
    return Scaffold(
        appBar: AppBar(title: const Text('Belegungsplan'), actions: [IconButton(onPressed: _laden, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren'))]),
        body: SafeArea(
            child: Column(children: [
          Row(children: [
            IconButton(onPressed: () => _gehen(DateTime(_tag.year, _tag.month, _tag.day - 1)), icon: const Icon(Icons.chevron_left), tooltip: trn('Voriger Tag'), iconSize: 32),
            Expanded(child: TextButton(onPressed: _waehlen, child: m.Text(anfrageZeit(_tag).replaceFirst(' 00:00', ' ${_tag.year}'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)))),
            IconButton(onPressed: () => _gehen(DateTime(_tag.year, _tag.month, _tag.day + 1)), icon: const Icon(Icons.chevron_right), tooltip: trn('Nächster Tag'), iconSize: 32),
            if (_tag != _heute) smallBtn('Heute', () => _gehen(_heute)),
          ]),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                for (final f in [('alles', 'Alles'), ('fahrzeug', 'Fahrzeuge'), if (_materialAn(store)) ('material', 'Material'), ('eigene', 'Nur meine')])
                  Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(f.$2), showCheckmark: false, selected: _filter == f.$1, onSelected: (_) => setState(() => _filter = f.$1))),
              ])),
          Expanded(
              child: RefreshIndicator(
                  onRefresh: _laden,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                    if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
                    if (p == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                    if (p != null && zeilen.isEmpty) const Mut('Nichts anzuzeigen.'),
                    for (final (z, l) in zeilen)
                      MCard(key: ValueKey('zeile-${z['id']}'), children: [
                        Row(children: [
                          Expanded(child: m.Text('${z['mittel'] == 'fahrzeug' ? '🚐' : '📦'} ${js(z['name'])}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
                          if (l.isEmpty) const Chip2('frei', color: okGreen),
                        ]),
                        for (final b in l) _belegung(b),
                      ]),
                  ]))),
        ])));
  }
}
