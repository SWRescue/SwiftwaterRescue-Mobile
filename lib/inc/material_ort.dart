// Lagerort hinter QR-Code oder NFC-Tag: Mengen, Einzelstücke, Fächer und Soll-Beladung, ohne Personen und Preise. Mit einem Recht für
// Material bucht man hier Mengen, zählt das Fach und beschreibt den Tag. Das Antippen des Tags allein bucht nie.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import '../materiallink.dart';
import 'ctx.dart';
import 'material.dart' show matSperren;
import 'material_basis.dart';
import 'material_inventur.dart';
import 'material_tags.dart';
import 'mein_material.dart' show MatScanSeite, matZeit;
import 'util.dart';

const matEntnahmen = {'verbrauch': 'verbraucht', 'umbuchen': 'umlagern', 'abgang': 'Abgang'};

/// Menge nach der Buchung; null, wenn sie nicht geht (weniger als 1 oder mehr, als da ist)
int? matDanach(int da, int anzahl, {required bool auffuellen}) => anzahl < 1 || !auffuellen && anzahl > da ? null : (auffuellen ? da + anzahl : da - anzahl);

class MatOrtSeite extends StatefulWidget {
  const MatOrtSeite({super.key, required this.z, required this.kennung});
  final MatZugang z;
  final String kennung;
  @override
  State<MatOrtSeite> createState() => _MatOrtSeiteState();
}

class _MatOrtSeiteState extends State<MatOrtSeite> {
  MatZugang get z => widget.z;
  J? _o;
  String? _err;

  @override
  void initState() {
    super.initState();
    _laden();
  }

  Future<void> _laden() async {
    try {
      final o = await z.api.call('material/place', query: {'kennung': widget.kennung});
      if (mounted) setState(() => (_o = o, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  Future<void> _zu(Widget seite) async {
    await Navigator.of(context).push<Object?>(MaterialPageRoute(builder: (_) => seite));
    if (mounted) await _laden();
  }

  Future<void> _buchen(J m, bool auffuellen) async {
    final o = _o!, da = matN(m['menge']), text = TextEditingController(), zahl = TextEditingController(text: '1');
    var art = auffuellen ? 'zugang' : (m['art'] == 'verbrauch' ? 'verbrauch' : 'umbuchen');
    String? nach;
    var orte = const <J>[];
    if (!auffuellen) {
      try {
        orte = (await MatListe.laden(z.api)).orte.where((x) => x['id'] != o['id']).toList();
      } catch (e) {
        if (mounted) matHinweis(context, matFehler(e), fehler: true);
        return;
      }
    }
    if (!mounted) return;
    int? danach() => matDanach(da, int.tryParse(zahl.text.trim()) ?? 0, auffuellen: auffuellen);
    void plus(int n) => zahl.text = '${((int.tryParse(zahl.text.trim()) ?? 0) + n).clamp(1, 99999)}';
    final ok = await formDlg(
        context,
        matT(auffuellen ? '{0} auffüllen' : '{0} entnehmen', [matS(m['artikel'])]),
        (dc, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Mut(matT('{0} · {1} vorhanden', [matS(o['pfad']), da])),
              Row(children: [
                IconButton(iconSize: 40, onPressed: () => ss(() => plus(-1)), icon: const Icon(Icons.remove_circle_outline), tooltip: trn('Weniger')),
                Expanded(
                    child: TextField(
                        controller: zahl,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        onChanged: (_) => ss(() {}),
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold))),
                IconButton(iconSize: 40, onPressed: () => ss(() => plus(1)), icon: const Icon(Icons.add_circle_outline), tooltip: trn('Mehr')),
              ]),
              if (!auffuellen)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 6, children: [
                      for (final e in matEntnahmen.entries) ChoiceChip(label: Text(e.value), selected: art == e.key, onSelected: (_) => ss(() => art = e.key)),
                    ])),
              if (art == 'umbuchen')
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: nach,
                        decoration: InputDecoration(labelText: trn('Wohin?'), border: const OutlineInputBorder(), isDense: true),
                        items: [for (final x in orte) DropdownMenuItem(value: matS(x['id']), child: Text(matS(x['name']), overflow: TextOverflow.ellipsis))],
                        onChanged: (v) => ss(() => nach = v))),
              Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: TextField(
                      controller: text,
                      maxLength: 300,
                      style: const TextStyle(fontSize: 16),
                      decoration: InputDecoration(labelText: trn('Bemerkung'), border: const OutlineInputBorder(), isDense: true))),
              Mut(danach() == null ? tr('So viel liegt hier nicht.') : matT('Danach hier: {0}', [danach()!])),
            ]),
        ok: 'Buchen',
        valid: () => danach() != null && (art != 'umbuchen' || nach != null));
    if (!ok || !mounted) return;
    await matAufruf(context, z.api, 'material/book',
        body: {'artikelId': m['artikelId'], 'lagerortId': o['id'], 'anzahl': int.parse(zahl.text.trim()), 'art': art, 'nach': nach, 'text': text.text}, ok: 'Gebucht.');
    // auch nach einem Fehler: Jemand anderes kann inzwischen gebucht haben
    if (mounted) await _laden();
  }

  Widget _menge(J m, List<J> soll) {
    final n = matN(m['menge']), s = soll.where((x) => x['artikelId'] == m['artikelId']).firstOrNull, wenig = s != null && matN(s['ist']) < matN(s['anzahl']);
    return MatZeile(Icons.numbers, wenig ? accOrange : Colors.blueGrey, matS(m['artikel']), s == null ? '' : matT('Soll {0}', [matN(s['anzahl'])]),
        rechts: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('$n', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          if (z.einRecht) ...[
            IconButton(onPressed: n > 0 ? () => _buchen(m, false) : null, icon: const Icon(Icons.remove_circle_outline), tooltip: trn('Entnehmen')),
            IconButton(onPressed: () => _buchen(m, true), icon: const Icon(Icons.add_circle_outline), tooltip: trn('Auffüllen')),
          ],
        ]));
  }

  Widget _stueck(J g) {
    final sperren = (g['sperren'] as List? ?? const []).map((x) => tr(matSperren[x] ?? '$x')).join(', '), aus = g['ausgeliehen'] == true;
    final l = z.link(MatZiel.stueck, matS(g['kennung']));
    return MatZeile(aus ? Icons.logout : (sperren.isEmpty ? Icons.check_circle : Icons.block), aus ? Colors.blueGrey : (sperren.isEmpty ? okGreen : accRed), matName(g),
        [if (aus) tr('ausgeliehen'), if (sperren.isNotEmpty) sperren, if (!aus && sperren.isEmpty) tr('verfügbar')].join(' · '),
        onTap: () => _zu(MatScanSeite(api: z.api, kennung: l?.adresse ?? matS(g['kennung']), zugang: z)));
  }

  @override
  Widget build(BuildContext context) {
    final o = _o;
    return Scaffold(
        appBar: AppBar(title: Text(o == null ? 'Lagerort' : matS(o['name']))),
        body: MatLaden(
            daten: o,
            fehler: _err,
            nochmals: _laden,
            bauen: () {
              final mengen = matJ(o!['mengen']), stuecke = matJ(o['stuecke']), faecher = matJ(o['faecher']), soll = matJ(o['soll']);
              final rest = soll.where((s) => !mengen.any((m) => m['artikelId'] == s['artikelId'])).toList();
              return [
                Mkv([(tr('Lagerort'), matS(o['pfad'])), if (z.einRecht) (tr('NFC-Tag'), o['nfcTagAm'] == null ? '' : matT('beschrieben am {0}', [matZeit(o['nfcTagAm'], zeit: false)]))]),
                if (mengen.isEmpty && stuecke.isEmpty && faecher.isEmpty) const Mut('Hier liegt nichts.'),
                if (mengen.isNotEmpty) ...[matTitel(context, 'Mengen'), for (final m in mengen) _menge(m, soll)],
                if (rest.isNotEmpty) ...[
                  matTitel(context, 'Soll-Beladung'),
                  for (final s in rest)
                    MatZeile(matN(s['ist']) < matN(s['anzahl']) ? Icons.error_outline : Icons.check_circle, matN(s['ist']) < matN(s['anzahl']) ? accOrange : okGreen, matS(s['artikel']),
                        matT('{0} von {1} bereit', [matN(s['ist']), matN(s['anzahl'])])),
                ],
                if (stuecke.isNotEmpty) ...[matTitel(context, matT('Einzelstücke ({0})', [stuecke.length])), for (final g in stuecke) _stueck(g)],
                if (faecher.isNotEmpty) ...[
                  matTitel(context, 'Fächer'),
                  for (final f in faecher)
                    MatZeile(matOrtZeichen[f['art']] ?? Icons.shelves, Colors.blueGrey, matS(f['name']), '', onTap: () => _zu(MatOrtSeite(z: z, kennung: matS(f['kennung'])))),
                ],
                if (z.einRecht)
                  MCard(title: 'Materialverwaltung', buttons: [
                    if (z.pruefung) OutlinedButton.icon(onPressed: () => _zu(MatInventurSeite(z: z, ortId: matS(o['id']))), icon: const Icon(Icons.inventory, size: 18), label: const Text('Fach zählen')),
                    if (o['art'] != 'set')
                      OutlinedButton.icon(
                          onPressed: () => _zu(MatTagSchreiben(z: z, ziel: MatTagZiel.ort({...o, 'name': o['pfad']}))),
                          icon: const Icon(Icons.contactless, size: 18),
                          label: Text(o['nfcTagAm'] == null ? 'NFC-Tag beschreiben' : 'NFC-Tag neu beschreiben')),
                  ]),
              ];
            }));
  }
}
