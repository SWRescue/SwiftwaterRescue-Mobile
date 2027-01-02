// «Mein Material» in der App (SWRescue/SwiftwaterRescue#200, Gegenstück zur Seite «Mein Material» und zur Scan-Seite der
// Web-App): eigene Ausleihen und Zuteilungen (zurückgeben, verlängern), Reservationen (stornieren), Katalog mit Verfügbarkeit
// im Zeitraum (reservieren bzw. beantragen) und der QR-Code eines Gegenstands (Kamera oder Inventar-Nr.: was es ist, wo es
// hingehört, selbst ausleihen oder zurückgeben). Nur neuer Server, nicht im Demo. Routen material/* der Brücke (Form der neuen API).
import 'package:flutter/material.dart' hide Text;
import 'package:mobile_scanner/mobile_scanner.dart';

import '../api.dart';
import 'ctx.dart';
import 'material.dart';
import 'material_basis.dart';
import 'material_ort.dart';
import 'material_tags.dart';
import 'materialverwaltung.dart';
import 'ausbildungen.dart';
import 'raenge.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';
import '../materiallink.dart';
import '../neu/ausbildungsmangel.dart';
import '../nfc.dart';

/// Status einer Reservation
const matStatus = {'angefragt': 'angefragt', 'bestaetigt': 'bestätigt', 'abgelehnt': 'abgelehnt', 'storniert': 'storniert', 'abgeholt': 'abgeholt'};

/// Zustand bei der Rückgabe
const matRueckgabe = {'ok': 'in Ordnung', 'mangel': 'mit Mangel', 'verloren': 'verloren'};

/// Warum sich ein gescannter Gegenstand nicht selbst ausleihen lässt (Codes des Servers)
const matGruende = {
  'selbstbedienung': 'Die Organisation erlaubt keine Selbstbedienung; wende dich an die Materialverantwortlichen.',
  'ausgeliehen': 'Dieses Material ist ausgeliehen.',
  'gesperrt': 'Dieses Material ist gesperrt.',
  'nicht_ausleihbar': 'Dieses Material ist nicht ausleihbar.',
  'faehigkeit': 'Dir fehlt die nötige Ausbildung.',
  'max_tage': 'Länger als für diesen Artikel erlaubt.',
  'freigabe': 'Dieses Material braucht eine Freigabe; reserviere es.',
  'reserviert': 'In dieser Zeit ist das Material reserviert oder in einer Reserve.',
  'rang': 'Dein Rang genügt nicht. Reserviere es, damit die Zuständigen die Ausnahme freigeben.',
};

/// Seite hinter einem Tag, QR-Code oder einer Inventar-Nr.: Lagerort oder Gegenstand
Widget matSeite(MatZugang z, String roh) {
  final l = materialLinkAus(roh);
  return l?.ziel == MatZiel.ort ? MatOrtSeite(z: z, kennung: l!.kennung) : MatScanSeite(api: z.api, kennung: roh, zugang: z);
}

/// Karte im Menü (ohne Einsatz): nur neuer Server mit dem Modul «Material», nicht im Demo
Widget? matCard(BuildContext c, IncStore s) => !s.api.neu || s.demo || !s.modul('material')
    ? null
    : MCard(title: 'Mein Material', buttons: [
        OutlinedButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MatAlarmschutz(s: s, child: MeinMaterialSeite(api: s.api, raenge: s.raenge, ich: s.uid, zugang: MatZugang.von(s))))), child: const Text('📦 Mein Material öffnen')),
      ], children: const [
        Mut('Ausgeliehenes Material, Reservationen, Katalog und QR-Code eines Gegenstands.'),
      ]);

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');
String _p2(int n) => n.toString().padLeft(2, '0');

/// Zeitpunkt für die API (ISO 8601 in UTC)
String matIso(DateTime d) => d.toUtc().toIso8601String();

/// Zeit der API (ISO 8601) als «24.12.2026, 09:00» in der Zeit des Geräts; nur das Datum mit [zeit] false
String matZeit(Object? iso, {bool zeit = true}) {
  final d = iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
  if (d == null) return '';
  return '${_p2(d.day)}.${_p2(d.month)}.${d.year}${zeit ? ', ${_p2(d.hour)}:${_p2(d.minute)}' : ''}';
}

/// Vorgabe des Zeitraums im Katalog: morgen 9 Uhr für zwei Tage (wie die Web-App)
({DateTime von, DateTime bis}) matZeitraum(DateTime jetzt) {
  final von = DateTime(jetzt.year, jetzt.month, jetzt.day + 1, 9);
  return (von: von, bis: von.add(const Duration(days: 2)));
}

/// Position der Auswahl im Katalog
class MatWunsch {
  MatWunsch(this.artikel);
  final J artikel;
  int anzahl = 1;
  String groesse = '';
}

/// Anfrage für material/reserve; planungId: für eine Planung (nur ihre Leitung)
J matReservation(DateTime von, DateTime bis, String zweck, bool privat, List<MatWunsch> korb, {String? planungId}) => {
      'von': matIso(von),
      'bis': matIso(bis),
      'zweck': zweck.trim(),
      'privat': privat,
      'kontoId': null,
      'planungId': planungId,
      'positionen': [
        for (final w in korb) {'artikelId': w.artikel['id'], 'anzahl': w.anzahl < 1 ? 1 : w.anzahl, 'groesse': w.groesse.isEmpty ? null : w.groesse, 'gegenstandId': null},
      ],
    };

/// Verlängern: bisherige Frist plus 7 Tage
String? matVerlaengert(Object? bis) {
  final d = bis is String ? DateTime.tryParse(bis) : null;
  return d == null ? null : matIso(d.add(const Duration(days: 7)));
}

/// Datum und Uhrzeit wählen
Future<DateTime?> matDatumWaehlen(BuildContext c, DateTime init) async {
  final jetzt = DateTime.now();
  final heute = DateTime(jetzt.year, jetzt.month, jetzt.day);
  // eine laufende Planung kann vor heute begonnen haben
  final d = await showDatePicker(context: c, initialDate: init, firstDate: init.isBefore(heute) ? DateTime(init.year, init.month, init.day) : heute, lastDate: jetzt.add(const Duration(days: 730)));
  if (d == null || !c.mounted) return null;
  final t = await showTimePicker(context: c, initialTime: TimeOfDay.fromDateTime(init));
  if (t == null) return null;
  return DateTime(d.year, d.month, d.day, t.hour, t.minute);
}

/// Feld mit Datum und Uhrzeit, Antippen wählt neu
Widget matZeitFeld(BuildContext c, String label, DateTime v, ValueChanged<DateTime> set) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: InputDecorator(
        decoration: InputDecoration(labelText: trn(label), border: const OutlineInputBorder(), isDense: true),
        child: InkWell(
            onTap: () async {
              final d = await matDatumWaehlen(c, v);
              if (d != null) set(d);
            },
            child: Row(children: [Expanded(child: Text(matZeit(matIso(v)))), const Icon(Icons.edit_calendar, size: 18)]))));

/// Rückgabe: Zustand, Beschreibung (bei Mangel oder Verlust) und «stark belastet» bei Einzelstücken; true = zurückgegeben
Future<bool> matZurueckgeben(BuildContext c, Api api, String ausleiheId, String titel, {required bool einzel}) async {
  var zustand = 'ok', belastet = false;
  final text = TextEditingController();
  final ok = await formDlg(
      c,
      '${tr('Zurückgeben')}: $titel',
      (dc, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, children: [
              for (final e in matRueckgabe.entries) ChoiceChip(label: Text(e.value), selected: zustand == e.key, onSelected: (_) => ss(() => zustand = e.key)),
            ]),
            if (zustand != 'ok')
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextField(
                      controller: text,
                      maxLength: 500,
                      minLines: 2,
                      maxLines: 4,
                      onChanged: (_) => ss(() {}),
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(labelText: trn('Beschreibung'), border: const OutlineInputBorder()))),
            if (einzel)
              CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: belastet,
                  onChanged: (v) => ss(() => belastet = v == true),
                  title: const Text('Stark belastet (z. B. Sturz ins Seil) – vor dem nächsten Einsatz prüfen')),
          ]),
      ok: 'Zurückgeben',
      valid: () => zustand == 'ok' || text.text.trim().isNotEmpty);
  if (!ok || !c.mounted) return false;
  final r = await matAufruf(c, api, 'material/return', body: {'id': ausleiheId, 'zustand': zustand, 'text': zustand == 'ok' ? null : text.text.trim(), 'belastet': belastet}, ok: 'Zurückgegeben.');
  return r != null;
}

class MeinMaterialSeite extends StatefulWidget {
  const MeinMaterialSeite({super.key, required this.api, this.raenge, this.ich, this.zugang});

  /// Rechte und Organisation; ohne sie gibt es keine Materialverwaltung
  final MatZugang? zugang;

  /// Rangsystem und eigene Kennung, für den nötigen Rang im Katalog
  final Raenge? raenge;
  final int? ich;
  final Api api;
  @override
  State<MeinMaterialSeite> createState() => _MeinMaterialSeiteState();
}

class _MeinMaterialSeiteState extends State<MeinMaterialSeite> {
  Api get api => widget.api;
  late final MatZugang z = widget.zugang ?? MatZugang(widget.api);
  NfcStand _nfc = NfcStand.fehlt;
  J? _meins, _katalog;
  String? _err;
  final _scan = TextEditingController();
  final _zweck = TextEditingController();
  late DateTime _von = matZeitraum(DateTime.now()).von, _bis = matZeitraum(DateTime.now()).bis;
  bool _privat = false, _busy = false;
  final _korb = <MatWunsch>[];

  @override
  void initState() {
    super.initState();
    _laden();
    Nfc.i.stand().then((s) {
      if (mounted) setState(() => _nfc = s);
    });
  }

  @override
  void dispose() {
    _scan.dispose();
    _zweck.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final m = await api.call('material/mine');
      if (!mounted) return;
      setState(() => (_meins = m, _err = null));
      if (z.reservation && m['selbstbedienung'] == true) await _katalogLaden();
    } catch (e) {
      if (mounted) setState(() => _err = e is ApiError ? e.message : tr('Unerwarteter Fehler'));
    }
  }

  Future<void> _katalogLaden() async {
    if (!_bis.isAfter(_von)) return;
    try {
      final k = await api.call('material/catalog', query: {'von': matIso(_von), 'bis': matIso(_bis)});
      if (mounted) setState(() => _katalog = k);
    } catch (e) {
      if (mounted) matHinweis(context, e is ApiError ? e.message : tr('Unerwarteter Fehler'), fehler: true);
    }
  }

  Future<void> _oeffnen(String roh) async {
    if (roh.trim().isEmpty) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => matSeite(z, roh.trim())));
    if (mounted) await _laden();
  }

  Future<void> _kamera() async {
    final roh = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const MatQrScannen()));
    if (roh != null) await _oeffnen(roh);
  }

  Future<void> _tag() async {
    final a = await matTagLesen(context);
    if (a == null || !mounted) return;
    final l = materialLinkAus(a);
    if (l != null && !z.eigen(l)) return matHinweis(context, 'Dieser Tag gehört zu einer anderen Organisation.', fehler: true);
    await _oeffnen(a);
  }

  Future<void> _verlaengern(J a) async {
    final bis = matVerlaengert(a['bis']);
    if (bis == null) return;
    if (await matAufruf(context, api, 'material/extend', body: {'id': a['id'], 'bis': bis}, ok: 'Verlängert.') != null) await _laden();
  }

  Future<void> _stornieren(J r) async {
    if (!await confirmDlg(context, tr('Reservation vom {0} stornieren?').replaceAll('{0}', matZeit(r['von'])), ok: 'Stornieren', cancel: 'Zurück', danger: true)) return;
    if (!mounted) return;
    if (await matAufruf(context, api, 'material/reservation/cancel', body: {'id': r['id']}, ok: 'Reservation storniert.') != null) await _laden();
  }

  Future<void> _reservieren() async {
    setState(() => _busy = true);
    final r = await matAufruf(context, api, 'material/reserve', body: matReservation(_von, _bis, _zweck.text, _privat, _korb));
    if (!mounted) return;
    setState(() => _busy = false);
    if (r == null) return;
    matHinweis(context, tr(r['status'] == 'angefragt' ? 'Anfrage gesendet; die Zuständigen entscheiden.' : 'Reserviert.'));
    setState(_korb.clear);
    await _laden();
  }

  Widget _h(String t) => Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: Text(t, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)));

  Widget _ausleihe(J a) {
    final t = Theme.of(context), ueber = a['ueberfaellig'] == true, bis = _s(a['bis']);
    final menge = _n(a['menge']), gr = _s(a['groesse']);
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('${_s(a['artikel'])} ${_s(a['nummer'])}${menge > 1 ? ' × $menge' : ''}${gr.isEmpty ? '' : ' ($gr)'}',
                  style: TextStyle(fontWeight: FontWeight.bold, color: ueber ? accRed : null)),
              Text(bis.isEmpty ? tr('persönlich zugeteilt') : '${tr('bis')} ${matZeit(bis)}${ueber ? ' · ${tr('überfällig')}' : ''}',
                  style: TextStyle(color: ueber ? accRed : t.colorScheme.onSurfaceVariant, fontSize: 13)),
              if (_s(a['lagerort']).isNotEmpty) Text('${tr('Zurück nach')} ${_s(a['lagerort'])}', style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 13)),
              if (bis.isNotEmpty)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 6, runSpacing: 4, children: [
                      smallBtn('Zurückgeben', () async {
                        if (await matZurueckgeben(context, api, _s(a['id']), matText(a), einzel: _s(a['gegenstandId']).isNotEmpty)) await _laden();
                      }),
                      smallBtn('Um 7 Tage verlängern', () => _verlaengern(a)),
                    ])),
            ])));
  }

  Widget _reservation(J r) {
    final t = Theme.of(context), st = _s(r['status']);
    final pos = (r['positionen'] as List? ?? const []).cast<Map>().map((p) => '${_n(p['anzahl']) > 1 ? '${_n(p['anzahl'])}× ' : ''}${_s(p['artikel'])}').join(', ');
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${matZeit(r['von'])} – ${matZeit(r['bis'])} · ${tr(matStatus[st] ?? st)}'),
                Text('$pos${_s(r['antwort']).isEmpty ? '' : ' · ${_s(r['antwort'])}'}', style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 13)),
                if (rangLuecke(r['rang']) case final l?) RangHinweis(l),
                if (ausbildungLuecke(r['ausbildung']) case final l?) RangHinweis(l),
              ])),
              if (st == 'angefragt' || st == 'bestaetigt') smallBtn('Stornieren', () => _stornieren(r), color: accRed),
            ])));
  }

  Widget _artikel(J a) {
    final t = Theme.of(context), frei = _n(a['frei']), verf = _n(a['verfuegbar']), mangel = Ausbildungsmangel.ausJson(a['mangel']);
    // Ohne Angaben (älterer Server) gibt es keine Ausnahme
    final fehlt = a['faehigkeitFehlt'] == true && mangel == null;
    final info = [
      tr('{0} verfügbar').replaceAll('{0}', '$verf'),
      if (frei > verf) tr('mit Freigabe {0}').replaceAll('{0}', '$frei'),
      if (a['ausleihe'] == 'freigabe') tr('braucht eine Freigabe'),
      if (a['maxTage'] != null) tr('höchstens {0} Tage').replaceAll('{0}', '${_n(a['maxTage'])}'),
      if (fehlt) tr('dir fehlt die nötige Ausbildung'),
    ].join(' · ');
    return ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('${_s(a['name'])}${_s(a['kategorie']).isEmpty ? '' : ' · ${_s(a['kategorie'])}'}'),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(info, style: TextStyle(color: fehlt ? accRed : t.colorScheme.onSurfaceVariant, fontSize: 13)),
          if (widget.raenge case final x?)
            if (x.fehlt(widget.ich, x.rang(a['mindestrangId'])) case final r?) RangHinweis(rangFreigabe(r)),
          if (mangel != null) RangHinweis(ausbildungReservation(mangel), farbe: accRed),
        ]),
        trailing: !fehlt && mangel?.keineAusnahme != true && frei > 0 ? smallBtn('Hinzufügen', () => setState(() => _korb.add(MatWunsch(a)))) : null);
  }

  Widget _wunsch(int i) {
    final w = _korb[i], max = _n(w.artikel['frei']), gr = (w.artikel['groessen'] as List? ?? const []).map(_s).toList();
    final je = w.artikel['jeGroesse'] is Map ? w.artikel['jeGroesse'] as Map : const {};
    return Row(children: [
      Expanded(child: Text(_s(w.artikel['name']))),
      IconButton(onPressed: w.anzahl > 1 ? () => setState(() => w.anzahl--) : null, icon: const Icon(Icons.remove_circle_outline), tooltip: trn('Weniger')),
      Text('${w.anzahl}', style: const TextStyle(fontSize: 16)),
      IconButton(onPressed: w.anzahl < max ? () => setState(() => w.anzahl++) : null, icon: const Icon(Icons.add_circle_outline), tooltip: trn('Mehr')),
      if (gr.isNotEmpty)
        DropdownButton<String>(
            value: w.groesse,
            items: [
              DropdownMenuItem(value: '', child: Text('Grösse egal')),
              for (final g in gr) DropdownMenuItem(value: g, child: Text('$g (${_n(je[g])})')),
            ],
            onChanged: (v) => setState(() => w.groesse = v ?? '')),
      IconButton(onPressed: () => setState(() => _korb.removeAt(i)), icon: const Icon(Icons.close), tooltip: trn('Entfernen')),
    ]);
  }

  List<Widget> _katalogTeil() {
    final k = _katalog, artikel = (k?['artikel'] as List? ?? const []).cast<Map>();
    return [
      _h('Katalog'),
      matZeitFeld(context, 'Von', _von, (d) {
        setState(() => _von = d);
        _katalogLaden();
      }),
      matZeitFeld(context, 'Bis', _bis, (d) {
        setState(() => _bis = d);
        _katalogLaden();
      }),
      if (!_bis.isAfter(_von)) const Text('Das Ende muss nach dem Beginn liegen.', style: TextStyle(color: accRed)),
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
              controller: _zweck,
              maxLength: 200,
              onChanged: (_) => setState(() {}),
              style: const TextStyle(fontSize: 16),
              decoration: InputDecoration(labelText: trn('Zweck'), border: const OutlineInputBorder(), isDense: true))),
      if (k?['privatErlaubt'] == true) SwitchListTile(contentPadding: EdgeInsets.zero, value: _privat, onChanged: (v) => setState(() => _privat = v), title: const Text('Private Nutzung')),
      if (k != null && artikel.isEmpty) const Mut('Im Katalog ist nichts ausleihbar.'),
      for (final a in artikel) _artikel(Map<String, dynamic>.from(a)),
      if (_korb.isNotEmpty)
        MCard(title: 'Auswahl', buttons: [
          FilledButton(onPressed: !_busy && _zweck.text.trim().isNotEmpty && _bis.isAfter(_von) ? _reservieren : null, child: const Text('Reservieren')),
        ], children: [
          for (var i = 0; i < _korb.length; i++) _wunsch(i),
          if (_zweck.text.trim().isEmpty) const Mut('Gib einen Zweck an.'),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = _meins;
    final aus = (m?['ausleihen'] as List? ?? const []).cast<Map>(), res = (m?['reservationen'] as List? ?? const []).cast<Map>();
    return Scaffold(
        appBar: AppBar(title: const Text('Mein Material'), actions: [IconButton(onPressed: _laden, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren'))]),
        body: RefreshIndicator(
            onRefresh: _laden,
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _scan,
                        style: const TextStyle(fontSize: 16),
                        textInputAction: TextInputAction.go,
                        onSubmitted: _oeffnen,
                        decoration: InputDecoration(labelText: trn('Inventar-Nr. oder QR-Code'), border: const OutlineInputBorder(), isDense: true))),
                const SizedBox(width: 6),
                smallBtn('Öffnen', () => _oeffnen(_scan.text)),
                IconButton(onPressed: _kamera, icon: const Icon(Icons.qr_code_scanner), tooltip: trn('QR-Code scannen')),
                if (_nfc != NfcStand.fehlt) IconButton(onPressed: _tag, icon: const Icon(Icons.contactless, color: matBlau), tooltip: trn('NFC-Tag lesen')),
              ]),
              const Padding(padding: EdgeInsets.only(top: 4), child: Mut('QR-Code mit der Kamera scannen oder die Inventar-Nr. eingeben.')),
              ?matVerwaltungKarte(context, z, _laden, nfc: _nfc != NfcStand.fehlt),
              if (_err != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_err!, style: const TextStyle(color: accRed))),
              if (m == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
              if (m != null) ...[
                _h('Bei mir'),
                if (aus.isEmpty) const Mut('Du hast kein Material.'),
                for (final a in aus) _ausleihe(Map<String, dynamic>.from(a)),
                if (res.isNotEmpty) ...[_h('Meine Reservationen'), for (final r in res) _reservation(Map<String, dynamic>.from(r))],
                if (z.reservation && m['selbstbedienung'] == true)
                  ..._katalogTeil()
                else if (z.reservation) ...[
                  _h('Katalog'),
                  const Mut('Material für freie Zwecke zu reservieren ist in deiner Organisation ausgeschaltet. Das erlaubt die Verwaltung in den Einstellungen für Material.'),
                ],
              ],
            ])));
  }
}

/// Gegenstand nach einem Scan: was es ist, wo es hingehört, Sperren und Ausleihe; selbst ausleihen oder zurückgeben
class MatScanSeite extends StatefulWidget {
  const MatScanSeite({super.key, required this.api, required this.kennung, this.zugang});
  final MatZugang? zugang;
  final Api api;
  final String kennung;
  @override
  State<MatScanSeite> createState() => _MatScanSeiteState();
}

class _MatScanSeiteState extends State<MatScanSeite> {
  Api get api => widget.api;
  late final MatZugang z = widget.zugang ?? MatZugang(widget.api);
  bool _nfc = false;
  J? _g;
  String? _err;
  bool _busy = false;
  DateTime _bis = DateTime.now().add(const Duration(days: 2));
  final _zweck = TextEditingController();

  @override
  void initState() {
    super.initState();
    _laden();
    Nfc.i.stand().then((s) {
      if (mounted) setState(() => _nfc = s != NfcStand.fehlt);
    });
  }

  @override
  void dispose() {
    _zweck.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final g = await api.call('material/scan', query: {'kennung': widget.kennung});
      if (mounted) setState(() => (_g = g, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = e is ApiError ? e.message : tr('Unerwarteter Fehler'));
    }
  }

  Future<void> _zu(Widget seite) async {
    await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => seite));
    if (mounted) await _laden();
  }

  /// Der Scan nennt die Kennung nicht, wenn die Person die Inventar-Nr. eingab: Die Kurzliste hat sie
  Future<void> _beschreiben() async {
    try {
      final l = await MatListe.laden(api);
      final g = l.stuecke.where((x) => x['id'] == _g?['gegenstandId']).firstOrNull;
      if (g != null && mounted) await _zu(MatTagSchreiben(z: z, ziel: MatTagZiel.stueck(g), liste: l));
    } catch (e) {
      if (mounted) matHinweis(context, matFehler(e), fehler: true);
    }
  }

  Widget _verwaltung(J g) {
    final id = _s(g['gegenstandId']);
    return MCard(title: 'Materialverwaltung', buttons: [
      if (z.ausgeben && _s(g['ausleiheId']).isEmpty)
        OutlinedButton.icon(onPressed: () => _zu(MatAusgabeSeite(z: z, kennung: id)), icon: const Icon(Icons.logout, size: 18), label: const Text('Ausgeben')),
      if (z.pruefen) OutlinedButton.icon(onPressed: () => _zu(MatPruefSeite(z: z, kennung: id)), icon: const Icon(Icons.fact_check, size: 18), label: const Text('Prüfung eintragen')),
      if (_nfc)
        OutlinedButton.icon(
            onPressed: _beschreiben, icon: const Icon(Icons.contactless, size: 18), label: Text(g['nfcTagAm'] == null ? 'NFC-Tag beschreiben' : 'NFC-Tag neu beschreiben')),
    ]);
  }

  Future<void> _ausleihen() async {
    setState(() => _busy = true);
    final r = await matAufruf(context, api, 'material/borrow', body: {'kennung': widget.kennung, 'bis': matIso(_bis), 'zweck': _zweck.text.trim().isEmpty ? null : _zweck.text.trim(), 'privat': false}, ok: 'Ausgeliehen.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) await _laden();
  }

  @override
  Widget build(BuildContext context) {
    final g = _g, t = Theme.of(context);
    final sperren = (g?['sperren'] as List? ?? const []).map((x) => tr(matSperren[x] ?? '$x')).join(', ');
    return Scaffold(
        appBar: AppBar(title: Text(g == null ? 'Material' : '${_s(g['artikel'])} ${_s(g['nummer'])}')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
          if (g == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (g != null) ...[
            Mkv([
              (tr('Grösse'), _s(g['groesse'])),
              (tr('Lagerort'), _s(g['lagerort']).isEmpty ? '–' : _s(g['lagerort'])),
              (tr('Nächste Prüfung'), matZeit(g['naechstePruefung'], zeit: false)),
              (tr('Gesperrt, weil'), sperren),
              if (z.einRecht && g['nfcTagAm'] != null) (tr('NFC-Tag'), matT('beschrieben am {0}', [matZeit(g['nfcTagAm'], zeit: false)])),
              if (_s(g['ausleiheId']).isNotEmpty)
                (tr('Ausgeliehen'), '${tr(g['meine'] == true ? 'bei dir' : 'bei einer anderen Person')}${_s(g['bis']).isEmpty ? '' : ' · ${tr('bis')} ${matZeit(g['bis'])}'}'),
            ]),
            const SizedBox(height: 12),
            if (g['meine'] == true && _s(g['ausleiheId']).isNotEmpty)
              Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(
                      onPressed: () async {
                        if (await matZurueckgeben(context, api, _s(g['ausleiheId']), '${_s(g['artikel'])} ${_s(g['nummer'])}', einzel: true)) await _laden();
                      },
                      child: const Text('Zurückgeben')))
            else if (z.ausleihe && (g['ausleihbar'] == true || g['rangAusnahme'] == true)) ...[
              if (g['rangAusnahme'] == true)
                Mut(g['grund'] == 'faehigkeit'
                    ? '⚠ Dir fehlt die nötige Ausbildung. Als zuständige Person kannst du die Ausnahme selbst bestätigen.'
                    : '⚠ Dein Rang genügt nicht. Als zuständige Person kannst du die Ausnahme selbst bestätigen.'),
              matZeitFeld(context, 'Zurück bis', _bis, (d) => setState(() => _bis = d)),
              if (g['maxTage'] != null) Mut(tr('Höchstens {0} Tage.').replaceAll('{0}', '${_n(g['maxTage'])}')),
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: TextField(
                      controller: _zweck,
                      maxLength: 200,
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(labelText: trn('Zweck'), border: const OutlineInputBorder(), isDense: true))),
              Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _busy ? null : _ausleihen, child: const Text('Jetzt ausleihen'))),
            ] else if (z.ausleihe && _s(g['grund']).isNotEmpty && _s(g['ausleiheId']).isEmpty)
              Text(tr(matGruende[g['grund']] ?? _s(g['grund'])), style: TextStyle(color: t.colorScheme.onSurfaceVariant)),
            if (z.einRecht) _verwaltung(g),
          ],
        ]));
  }
}

/// Kamera: liefert den Inhalt des ersten QR-Codes (Link oder Kennung) oder null beim Zurückgehen
class MatQrScannen extends StatefulWidget {
  const MatQrScannen({
    super.key,
    this.text = 'QR-Code auf der Etikette des Materials scannen.',
    this.ohneKamera = 'Ohne Zugriff auf die Kamera lässt sich kein QR-Code scannen. Gib die Inventar-Nr. ein.',
  });

  /// Hinweis unter dem Kamerabild und Meldung ohne Berechtigung
  final String text, ohneKamera;
  @override
  State<MatQrScannen> createState() => _MatQrScannenState();
}

class _MatQrScannenState extends State<MatQrScannen> {
  final _kamera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  bool _fertig = false;

  @override
  void dispose() {
    _kamera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('QR-Code scannen')),
      body: Stack(children: [
        MobileScanner(
          controller: _kamera,
          onDetect: (c) {
            final roh = c.barcodes.map((b) => b.rawValue ?? '').firstWhere((v) => v.trim().isNotEmpty, orElse: () => '');
            if (_fertig || roh.isEmpty) return;
            _fertig = true;
            Navigator.pop(context, roh);
          },
          errorBuilder: (_, f) => Center(
              child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(f.errorCode == MobileScannerErrorCode.permissionDenied ? widget.ohneKamera : 'Die Kamera lässt sich nicht starten.',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)))),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 24,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(8)),
            child: Text(widget.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
          ),
        ),
      ]));
}
