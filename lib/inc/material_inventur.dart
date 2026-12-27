// Inventur eines Lagerorts in der App: Tags, QR-Codes oder Inventar-Nr. nacheinander, Mengen von Hand. Eine offene Inventur setzt der
// Server fort, auch wenn sie im Web begonnen hat. Gebucht wird erst beim Abschliessen.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'ctx.dart';
import 'material_basis.dart';
import 'util.dart';

class MatInventurSeite extends StatefulWidget {
  const MatInventurSeite({super.key, required this.z, this.ortId});
  final MatZugang z;

  /// Gleich mit diesem Lagerort beginnen («Fach zählen»)
  final String? ortId;
  @override
  State<MatInventurSeite> createState() => _MatInventurSeiteState();
}

class _MatInventurSeiteState extends State<MatInventurSeite> {
  MatZugang get z => widget.z;
  MatListe? _l;
  J? _i;
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _laden();
  }

  Future<void> _laden() async {
    try {
      final l = await MatListe.laden(z.api);
      if (!mounted) return;
      setState(() => (_l = l, _err = null));
      if (widget.ortId != null && _i == null) await _starten(widget.ortId!);
    } catch (e) {
      if (mounted) setState(() => _err = matFehler(e));
    }
  }

  Future<void> _starten(String ortId) async {
    final i = await matAufruf(context, z.api, 'material/stocktake', body: {'lagerortId': ortId});
    if (i != null && mounted) setState(() => _i = i);
  }

  Future<void> _zaehlen({String? stueck, String? artikel, required int n}) async {
    final i = await matAufruf(context, z.api, 'material/stocktake/count', body: {'id': _i!['id'], 'gegenstandId': stueck, 'artikelId': artikel, 'gezaehlt': n});
    if (i != null && mounted) setState(() => _i = i);
  }

  Future<void> _code(String roh, {required bool tag}) async {
    final f = _l!.finden(z, roh, tag: tag), i = _i;
    if (f.fehler != null) return matHinweis(context, f.fehler!, fehler: true);
    if (f.ort case final o?) {
      if (i == null) return _starten(matS(o['id']));
      return matHinweis(context, o['id'] == i['lagerortId'] ? 'Dieser Lagerort ist schon gewählt.' : 'Das ist der Tag eines anderen Lagerorts. Schliesse zuerst diese Inventur ab.', fehler: o['id'] != i['lagerortId']);
    }
    if (i == null) return matHinweis(context, 'Wähle zuerst den Lagerort oder tippe seinen Tag an.', fehler: true);
    final g = f.stueck!;
    if (matJ(i['positionen']).any((p) => p['gegenstandId'] == g['id'] && matN(p['gezaehlt']) > 0)) return matHinweis(context, matT('{0} ist schon gezählt.', [matName(g)]));
    await _zaehlen(stueck: matS(g['id']), n: 1);
  }

  Future<void> _menge(J p) async {
    final t = await inputDlg(context, matS(p['artikel']), label: 'Gezählt', value: p['gezaehlt'] == null ? '' : '${matN(p['gezaehlt'])}', type: TextInputType.number, laenge: 5);
    if (t == null || !mounted) return;
    final n = int.tryParse(t.trim());
    if (n == null || n < 0) return matHinweis(context, 'Gib eine ganze Zahl ab 0 ein.', fehler: true);
    await _zaehlen(artikel: matS(p['artikelId']), n: n);
  }

  Future<void> _abschliessen(int fehlend, int ohneMenge) async {
    var verloren = false;
    final ok = await formDlg(
        context,
        'Inventur abschliessen?',
        (dc, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const Text('Abweichungen werden gebucht: Gezählte Mengen gelten, gefundene Stücke von anderswo liegen danach hier.'),
              if (ohneMenge > 0) Padding(padding: const EdgeInsets.only(top: 8), child: Text(matT('{0} Mengen sind nicht gezählt und bleiben unverändert.', [ohneMenge]))),
              if (fehlend > 0) ...[
                Padding(padding: const EdgeInsets.only(top: 8), child: Text(matT('{0} Stücke wurden nicht gefunden.', [fehlend]))),
                CheckboxListTile(contentPadding: EdgeInsets.zero, value: verloren, onChanged: (v) => ss(() => verloren = v == true), title: const Text('Nicht gefundene als verloren markieren')),
              ],
            ]),
        ok: 'Abschliessen');
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final r = await matAufruf(context, z.api, 'material/stocktake/finish', body: {'id': _i!['id'], 'fehlendeVerloren': verloren}, ok: 'Inventur abgeschlossen.');
    if (!mounted) return;
    setState(() => _busy = false);
    if (r != null) Navigator.pop(context);
  }

  Widget _stueck(J p) {
    final da = matN(p['gezaehlt']) > 0, hier = matN(p['erwartet']) > 0, name = matName(p);
    if (da && !hier && p['ausgeliehen'] != true) {
      return MatZeile(Icons.swap_horiz, accOrange, name, matS(p['lagerort']).isEmpty ? tr('wird hierher gelegt') : matT('gehört nach {0}, wird hierher gelegt', [matS(p['lagerort'])]));
    }
    if (da) return MatZeile(Icons.check_circle, okGreen, name, tr('gefunden'));
    if (p['ausgeliehen'] == true) return MatZeile(Icons.logout, Colors.blueGrey, name, tr('ausgeliehen, wird nicht erwartet'));
    return MatZeile(Icons.radio_button_unchecked, Colors.grey, name, tr('noch nicht gefunden'));
  }

  Widget _mengenzeile(J p) {
    final n = p['gezaehlt'], soll = matN(p['erwartet']), d = n == null ? 0 : matN(n) - soll;
    return MatZeile(n == null ? Icons.radio_button_unchecked : Icons.check_circle, n == null ? Colors.grey : (d == 0 ? okGreen : accOrange), matS(p['artikel']),
        [matT('erwartet {0}', [soll]), if (d < 0) matT('{0} fehlen', [-d]), if (d > 0) matT('{0} zu viel', [d])].join(' · '),
        rechts: OutlinedButton(onPressed: () => _menge(p), child: Text(n == null ? 'Zählen' : '${matN(n)}')));
  }

  @override
  Widget build(BuildContext context) {
    final i = _i, pos = matJ(i?['positionen']);
    final stuecke = pos.where((p) => p['gegenstandId'] != null).toList(), mengen = pos.where((p) => p['gegenstandId'] == null).toList();
    final erwartet = stuecke.where((p) => matN(p['erwartet']) > 0).toList(), gefunden = erwartet.where((p) => matN(p['gezaehlt']) > 0).length, gezaehlt = mengen.where((p) => p['gezaehlt'] != null).length;
    return Scaffold(
        appBar: AppBar(title: Text(widget.ortId == null ? 'Inventur' : 'Fach zählen')),
        body: MatLaden(
            daten: _l,
            fehler: _err,
            nochmals: _laden,
            bauen: () => [
                  if (i != null) Mkv([(tr('Lagerort'), matS(i['lagerort']))]),
                  const SizedBox(height: 4),
                  MatLeser(text: i == null ? 'Tag des Lagerorts antippen oder unten wählen.' : 'Bereit. Tags nacheinander antippen.', code: _code),
                  if (i == null) ...[
                    matTitel(context, 'Lagerort wählen'),
                    for (final o in _l!.orte) MatZeile(Icons.shelves, Colors.blueGrey, matS(o['name']), '', onTap: () => _starten(matS(o['id']))),
                  ] else ...[
                    if (mengen.isNotEmpty) ...[
                      matFortschritt(matT('Mengen: {0} von {1} gezählt', [gezaehlt, mengen.length]), gezaehlt, mengen.length),
                      for (final p in mengen) _mengenzeile(p),
                    ],
                    if (stuecke.isNotEmpty) ...[
                      matFortschritt(matT('Einzelstücke: {0} von {1} gefunden', [gefunden, erwartet.length]), gefunden, erwartet.length),
                      for (final p in stuecke) _stueck(p),
                    ],
                    if (pos.isEmpty) const Mut('Hier ist nichts erfasst. Tippe an, was du findest.'),
                  ],
                ]),
        bottomNavigationBar: i == null ? null : matHaupt('Inventur abschliessen', _busy ? null : () => _abschliessen(erwartet.length - gefunden, mengen.length - gezaehlt)));
  }
}
