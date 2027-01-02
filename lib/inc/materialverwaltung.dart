// Materialverwaltung in der App: ausgeben, zurücknehmen und prüfen mit NFC-Tag, QR-Code oder Inventar-Nr. Es gelten dieselben Regeln wie
// in der Web-App; Sperren, Fristen, Rang, Ausbildung und Reserve prüft der Server.
import 'package:flutter/material.dart' hide Text;

import '../api.dart';
import '../i18n.dart';
import 'ctx.dart';
import 'material.dart' show matSperren;
import 'material_basis.dart';
import 'material_inventur.dart';
import 'material_tags.dart';
import 'mein_material.dart' show matIso, matRueckgabe, matZeit, matZeitFeld;
import 'util.dart';

const matErgebnisse = {'bestanden': 'bestanden', 'auflage': 'mit Auflage', 'nicht': 'nicht bestanden'};

/// Karte «Materialverwaltung» auf «Mein Material»: jeder Knopf nur mit dem passenden Recht; null ohne Recht
Widget? matVerwaltungKarte(BuildContext c, MatZugang z, Future<void> Function() danach, {required bool nfc}) {
  if (!z.einRecht || !(z.ausgeben || z.pruefung || nfc)) return null;
  Widget b(IconData i, String t, Widget Function() seite) => OutlinedButton.icon(
      onPressed: () async {
        await Navigator.of(c).push(MaterialPageRoute(builder: (_) => seite()));
        await danach();
      },
      icon: Icon(i, size: 18),
      label: Text(t));
  return MCard(title: 'Materialverwaltung', buttons: [
    if (z.ausgeben) ...[b(Icons.logout, 'Ausgeben', () => MatAusgabeSeite(z: z)), b(Icons.login, 'Material zurücknehmen', () => MatRuecknahmeSeite(z: z))],
    if (z.pruefen) b(Icons.fact_check, 'Prüfen', () => MatPruefSeite(z: z)),
    if (z.pruefung) b(Icons.inventory, 'Inventur', () => MatInventurSeite(z: z)),
    if (nfc) b(Icons.contactless, 'NFC-Tags beschreiben', () => MatTagsSeite(z: z)),
  ]);
}

/// Stück einer Ausgabe; [konto] = von Hand gewählte Person
class MatPosten {
  MatPosten(this.stueck);
  final J stueck;
  String? konto;
}

/// Person zu einem Stück: gewählt oder reihum je Artikel, damit z. B. jede Person eine Weste erhält (wie die Web-App)
String? matEmpfaenger(List<String> personen, List<MatPosten> posten, int i) {
  if (personen.isEmpty) return null;
  final p = posten[i];
  if (p.konto != null && personen.contains(p.konto)) return p.konto;
  final vorher = posten.take(i).where((x) => x.stueck['artikel'] == p.stueck['artikel']).length;
  return personen[vorher % personen.length];
}

class MatAusgabeSeite extends StatefulWidget {
  const MatAusgabeSeite({super.key, required this.z, this.kennung});
  final MatZugang z;

  /// Dieses Stück gleich aufnehmen (Adresse oder Inventar-Nr.)
  final String? kennung;
  @override
  State<MatAusgabeSeite> createState() => _MatAusgabeSeiteState();
}

class _MatAusgabeSeiteState extends State<MatAusgabeSeite> {
  MatZugang get z => widget.z;
  MatListe? _l;
  List<J> _leute = const [];
  String? _err;
  final _personen = <String>[], _posten = <MatPosten>[];
  final _abgelehnt = <(String, String)>[];
  bool _zugeteilt = false, _busy = false;
  late DateTime _bis = _morgen();
  final _zweck = TextEditingController();

  static DateTime _morgen() {
    final d = DateTime.now();
    return DateTime(d.year, d.month, d.day + 1, 18);
  }

  @override
  void initState() {
    super.initState();
    _laden();
  }

  @override
  void dispose() {
    _zweck.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final r = await Future.wait([z.api.call('material/short'), z.api.call('material/people')]);
      if (!mounted) return;
      setState(() => (_l = MatListe(r[0]), _leute = matJ(r[1]['personen']), _err = null));
      if (widget.kennung case final k? when _posten.isEmpty) await _code(k, tag: false);
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  String _name(String? id) => matS(_leute.where((p) => p['id'] == id).firstOrNull?['name']);

  Future<void> _code(String roh, {required bool tag}) async {
    final f = _l!.finden(z, roh, tag: tag);
    if (f.fehler != null) return matHinweis(context, f.fehler!, fehler: true);
    if (f.ort != null) return matHinweis(context, 'Das ist der Tag eines Lagerorts. Tippe den Tag eines Stücks an.', fehler: true);
    final g = f.stueck!, name = matName(g);
    if (_posten.any((p) => p.stueck['id'] == g['id'])) return matHinweis(context, matT('{0} ist schon in der Liste.', [name]));
    final sperren = (g['sperren'] as List? ?? const []).map((x) => tr(matSperren[x] ?? '$x')).join(', ');
    final grund = g['ausleiheId'] != null ? tr('ausgeliehen') : sperren;
    setState(() {
      _abgelehnt.removeWhere((x) => x.$1 == name);
      grund.isEmpty ? _posten.add(MatPosten(g)) : _abgelehnt.insert(0, (name, grund));
    });
  }

  Future<void> _waehlen() async {
    final w = await matPersonen(context, _leute, _personen.toSet());
    if (w == null || !mounted) return;
    setState(() => _personen
      ..removeWhere((p) => !w.contains(p))
      ..addAll(w.where((p) => !_personen.contains(p)).toList()));
  }

  Future<void> _tauschen(MatPosten p) async {
    final w = await showDialog<String>(
        context: context, builder: (d) => SimpleDialog(title: const Text('An wen?'), children: [for (final id in _personen) SimpleDialogOption(onPressed: () => Navigator.pop(d, id), child: Text(_name(id)))]));
    if (w != null && mounted) setState(() => p.konto = w);
  }

  Future<void> _ausgeben({bool unterschreiten = false}) async {
    setState(() => _busy = true);
    try {
      await z.api.call('material/issue', body: {
        'kontoId': null,
        'planungId': null,
        'partnerId': null,
        'reservationId': null,
        'bis': _zugeteilt ? null : matIso(_bis),
        'zweck': _zweck.text.trim().isEmpty ? null : _zweck.text.trim(),
        'positionen': [
          for (var i = 0; i < _posten.length; i++) {'gegenstandId': _posten[i].stueck['id'], 'artikelId': null, 'lagerortId': null, 'menge': 1, 'kontoId': matEmpfaenger(_personen, _posten, i)},
        ],
        'unterschreiten': unterschreiten,
      });
      if (!mounted) return;
      matHinweis(context, tr('Ausgegeben.'));
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      // Einsatzreserve oder Soll-Beladung: Mit «Material verwalten» lässt sich das bewusst bestätigen, wie im Web
      if (e is ApiError && e.code == 'mat.unterschreitung' && z.verwalten && !unterschreiten) {
        if (await confirmDlg(context, '${e.message}\n\n${tr('Trotzdem ausgeben?')}', ok: 'Trotzdem ausgeben', danger: true) && mounted) await _ausgeben(unterschreiten: true);
        return;
      }
      matHinweis(context, matFehler(e), fehler: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bereit = !_busy && _personen.isNotEmpty && _posten.isNotEmpty && (_zugeteilt || _bis.isAfter(DateTime.now()));
    return PopScope(
        canPop: _posten.isEmpty || _busy,
        onPopInvokedWithResult: (weg, _) async {
          if (weg) return;
          if (await confirmDlg(context, 'Die Liste ist noch nicht ausgegeben.', title: 'Seite verlassen?', ok: 'Verwerfen', danger: true) && context.mounted) Navigator.pop(context);
        },
        child: Scaffold(
            appBar: AppBar(title: const Text('Ausgeben')),
            body: MatLaden(
                daten: _l,
                fehler: _err,
                nochmals: _laden,
                bauen: () => [
                      matTitel(context, 'An wen?'),
                      Wrap(spacing: 6, children: [
                        for (final id in _personen) InputChip(label: Text(_name(id)), onDeleted: () => setState(() => _personen.remove(id))),
                        ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('Person'), onPressed: _waehlen),
                      ]),
                      if (!_zugeteilt) matZeitFeld(context, 'Zurück bis', _bis, (d) => setState(() => _bis = d)),
                      SwitchListTile(contentPadding: EdgeInsets.zero, value: _zugeteilt, onChanged: (v) => setState(() => _zugeteilt = v), title: const Text('Persönlich zuteilen (ohne Frist)')),
                      TextField(
                          controller: _zweck,
                          maxLength: 200,
                          style: const TextStyle(fontSize: 16),
                          decoration: InputDecoration(labelText: trn('Zweck'), border: const OutlineInputBorder(), isDense: true)),
                      MatLeser(text: 'Bereit. Tags nacheinander antippen.', code: _code),
                      matTitel(context, matT('Ausgewählt ({0})', [_posten.length])),
                      for (final (i, p) in _posten.indexed)
                        MatZeile(Icons.check_circle, okGreen, matName(p.stueck), _personen.isEmpty ? tr('Wähle zuerst eine Person.') : matT('für {0}', [_name(matEmpfaenger(_personen, _posten, i))]),
                            onTap: _personen.length > 1 ? () => _tauschen(p) : null,
                            rechts: IconButton(onPressed: () => setState(() => _posten.remove(p)), icon: const Icon(Icons.close), tooltip: trn('Entfernen'))),
                      for (final (name, grund) in _abgelehnt) MatZeile(Icons.block, accRed, name, matT('nicht aufgenommen: {0}', [grund])),
                    ]),
            bottomNavigationBar: matHaupt(matT('Ausgeben ({0})', [_posten.length]), bereit ? _ausgeben : null)));
  }
}

class MatRuecknahmeSeite extends StatefulWidget {
  const MatRuecknahmeSeite({super.key, required this.z});
  final MatZugang z;
  @override
  State<MatRuecknahmeSeite> createState() => _MatRuecknahmeSeiteState();
}

class _MatRuecknahmeSeiteState extends State<MatRuecknahmeSeite> {
  MatZugang get z => widget.z;
  MatListe? _l;
  List<J> _aus = const [];
  J? _a;
  String? _err;
  String _zustand = 'ok';
  bool _belastet = false, _busy = false;
  final _text = TextEditingController();
  final _fertig = <(String, String)>[];

  @override
  void initState() {
    super.initState();
    _laden();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final r = await Future.wait([z.api.call('material/short'), z.api.call('material/loans')]);
      if (mounted) setState(() => (_l = MatListe(r[0]), _aus = matJ(r[1]['ausleihen']), _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  void _waehlen(J a) => setState(() {
        _a = a;
        _zustand = 'ok';
        _belastet = false;
        _text.clear();
      });

  Future<void> _code(String roh, {required bool tag}) async {
    final f = _l!.finden(z, roh, tag: tag);
    if (f.fehler != null) return matHinweis(context, f.fehler!, fehler: true);
    if (f.ort != null) return matHinweis(context, 'Das ist der Tag eines Lagerorts. Tippe den Tag eines Stücks an.', fehler: true);
    if (_a != null && _a!['gegenstandId'] == f.stueck!['id']) return;
    if (_a != null && (_text.text.trim().isNotEmpty || _belastet || _busy)) return matHinweis(context, 'Schliesse zuerst die offene Rücknahme ab.', fehler: true);
    final a = _aus.where((x) => x['gegenstandId'] == f.stueck!['id']).firstOrNull;
    if (a == null) return matHinweis(context, matT('{0} ist nicht ausgeliehen.', [matName(f.stueck!)]), fehler: true);
    _waehlen(a);
  }

  Future<void> _zurueck() async {
    final a = _a!;
    setState(() => _busy = true);
    final r = await matAufruf(context, z.api, 'material/takeback', body: {'id': a['id'], 'zustand': _zustand, 'text': _zustand == 'ok' ? null : _text.text.trim(), 'belastet': _belastet});
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r != null) {
        _fertig.insert(0, (matName(a), '${matS(a['bei'])} · ${tr(matRueckgabe[_zustand]!)}'));
        _a = null;
      }
    });
    await _laden();
  }

  Widget _formular(J a) => MCard(title: matName(a), buttons: [
        FilledButton(onPressed: !_busy && (_zustand == 'ok' || _text.text.trim().isNotEmpty) ? _zurueck : null, child: const Text('Material zurücknehmen')),
        TextButton(onPressed: _busy ? null : () => setState(() => _a = null), child: const Text('Abbrechen')),
      ], children: [
        Mkv([
          (tr('Ausgeliehen an'), matS(a['bei'])),
          (tr('Zurück bis'), a['bis'] == null ? tr('persönlich zugeteilt') : matZeit(a['bis'])),
          (tr('Gehört nach'), matS(a['lagerort'])),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, children: [for (final e in matRueckgabe.entries) ChoiceChip(label: Text(e.value), selected: _zustand == e.key, onSelected: (_) => setState(() => _zustand = e.key))]),
        if (_zustand != 'ok')
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: TextField(
                  controller: _text,
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  onChanged: (_) => setState(() {}),
                  style: const TextStyle(fontSize: 16),
                  decoration: InputDecoration(labelText: trn('Beschreibung'), border: const OutlineInputBorder()))),
        if (a['gegenstandId'] != null)
          CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _belastet,
              onChanged: (v) => setState(() => _belastet = v == true),
              title: const Text('Stark belastet (z. B. Sturz ins Seil) – vor dem nächsten Einsatz prüfen')),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Material zurücknehmen')),
      body: MatLaden(
          daten: _l,
          fehler: _err,
          nochmals: _laden,
          bauen: () => [
                MatLeser(text: 'Tag des Materials antippen.', code: _code),
                if (_a case final a?) _formular(a),
                if (_fertig.isNotEmpty) ...[matTitel(context, 'Eben zurückgenommen'), for (final (n, t) in _fertig) MatZeile(Icons.check_circle, okGreen, n, t)],
                if (_a == null) ...[
                  matTitel(context, matT('Ausgeliehen ({0})', [_aus.length])),
                  if (_aus.isEmpty) const Mut('Es ist nichts ausgeliehen.'),
                  for (final a in _aus)
                    MatZeile(Icons.logout, a['ueberfaellig'] == true ? accRed : Colors.blueGrey, '${matN(a['menge']) > 1 ? '${matN(a['menge'])}× ' : ''}${matName(a)}',
                        [matS(a['bei']), a['bis'] == null ? tr('persönlich zugeteilt') : '${tr('Zurück bis')} ${matZeit(a['bis'])}'].join(' · '),
                        onTap: () => _waehlen(a)),
                ],
              ]));
}

class MatPruefSeite extends StatefulWidget {
  const MatPruefSeite({super.key, required this.z, this.kennung});
  final MatZugang z;
  final String? kennung;
  @override
  State<MatPruefSeite> createState() => _MatPruefSeiteState();
}

class _MatPruefSeiteState extends State<MatPruefSeite> {
  MatZugang get z => widget.z;
  MatListe? _l;
  J? _g;
  String? _err;
  String _ergebnis = 'bestanden';
  DateTime _datum = DateTime.now();
  bool _busy = false;
  final _art = TextEditingController(), _text = TextEditingController();
  final _fertig = <(String, String, String)>[];

  @override
  void initState() {
    super.initState();
    _laden(erst: true);
  }

  @override
  void dispose() {
    _art.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _laden({bool erst = false}) async {
    try {
      final l = await MatListe.laden(z.api);
      if (!mounted) return;
      setState(() => (_l = l, _err = null));
      if (widget.kennung case final k? when erst) await _code(k, tag: false);
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  Future<void> _code(String roh, {required bool tag}) async {
    final f = _l!.finden(z, roh, tag: tag);
    if (f.fehler != null) return matHinweis(context, f.fehler!, fehler: true);
    if (f.ort != null) return matHinweis(context, 'Das ist der Tag eines Lagerorts. Tippe den Tag eines Stücks an.', fehler: true);
    if (_g != null && _g!['id'] == f.stueck!['id']) return;
    if (_g != null && (_text.text.trim().isNotEmpty || _busy)) return matHinweis(context, 'Trage zuerst die offene Prüfung ein.', fehler: true);
    setState(() {
      _g = f.stueck;
      _ergebnis = 'bestanden';
      _datum = DateTime.now();
      _art.text = matS(_g!['pruefArt']);
      _text.clear();
    });
  }

  String get _tag => '${_datum.year}-${_datum.month.toString().padLeft(2, '0')}-${_datum.day.toString().padLeft(2, '0')}';

  Future<void> _eintragen() async {
    final g = _g!;
    setState(() => _busy = true);
    final r = await matAufruf(context, z.api, 'material/check', body: {'id': g['id'], 'datum': _tag, 'art': _art.text, 'ergebnis': _ergebnis, 'bemerkung': _text.text}, ok: 'Prüfung eingetragen.');
    if (!mounted) return;
    if (r != null) await _laden();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (r == null) return;
      final neu = _l!.stueck(matS(g['kennung'])), next = matZeit(neu?['naechstePruefung'], zeit: false);
      _fertig.insert(0, (matName(g), _ergebnis, [tr(matErgebnisse[_ergebnis]!), if (next.isNotEmpty) '${tr('Nächste Prüfung')} $next'].join(' · ')));
      _g = null;
    });
  }

  Widget _formular(J g) => MCard(title: matName(g), buttons: [
        FilledButton(onPressed: _busy ? null : _eintragen, child: const Text('Prüfung eintragen')),
        TextButton(onPressed: _busy ? null : () => setState(() => _g = null), child: const Text('Abbrechen')),
      ], children: [
        Mkv([
          (tr('Gesperrt, weil'), (g['sperren'] as List? ?? const []).map((x) => tr(matSperren[x] ?? '$x')).join(', ')),
          (tr('Letzte Prüfung'), matZeit(g['letztePruefung'], zeit: false)),
          (tr('Nächste Prüfung'), matZeit(g['naechstePruefung'], zeit: false)),
          (tr('Lagerort'), _l!.ortName(g['lagerortId'])),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, children: [for (final e in matErgebnisse.entries) ChoiceChip(label: Text(e.value), selected: _ergebnis == e.key, onSelected: (_) => setState(() => _ergebnis = e.key))]),
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: InkWell(
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: _datum, firstDate: DateTime(2000), lastDate: DateTime.now());
                  if (d != null && mounted) setState(() => _datum = d);
                },
                child: InputDecorator(
                    decoration: InputDecoration(labelText: trn('Datum'), border: const OutlineInputBorder(), isDense: true),
                    child: Row(children: [Expanded(child: Text(matZeit(_tag, zeit: false))), const Icon(Icons.edit_calendar, size: 18)])))),
        TextField(controller: _art, maxLength: 80, style: const TextStyle(fontSize: 16), decoration: InputDecoration(labelText: trn('Prüfart'), border: const OutlineInputBorder(), isDense: true)),
        TextField(
            controller: _text, maxLength: 500, minLines: 1, maxLines: 4, style: const TextStyle(fontSize: 16), decoration: InputDecoration(labelText: trn('Bemerkung'), border: const OutlineInputBorder(), isDense: true)),
      ]);

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Prüfen')),
      body: MatLaden(
          daten: _l,
          fehler: _err,
          nochmals: _laden,
          bauen: () => [
                MatLeser(text: 'Tag des Materials antippen.', code: _code),
                if (_g case final g?) _formular(g),
                if (_fertig.isNotEmpty) ...[
                  matTitel(context, 'Eben geprüft'),
                  for (final (n, e, t) in _fertig) MatZeile(e == 'bestanden' ? Icons.check_circle : Icons.error, e == 'bestanden' ? okGreen : (e == 'auflage' ? accOrange : accRed), n, t),
                ],
              ]));
}
