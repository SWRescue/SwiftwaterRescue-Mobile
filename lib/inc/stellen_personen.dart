// Personen an Einsatzstellen zählen und Personenbilanz (SWRescue/SwiftwaterRescue#248, Gegenstück zu stelle-personen.ts und
// personenbilanz.ts der Web-App). Gezählt wird ohne Namen, als Bewegungen: So bleibt die Zahl auch richtig, wenn zwei Geräte zählen
// oder eine Meldung im Funkloch wartet. Regeln: stellen_regeln.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

/// Bewegung melden: [anzahl] Personen (oder Tiere) von einem Stand in den anderen
Future<bool> personenZaehlen(IncStore s, J x, String nach, int anzahl, {String von = 'offen', Verbleib? wohin, String? sichtung, bool tiere = false}) =>
    s.hwAct('incident/hw/personen', {
      'stelle': x['id'],
      'anfrage': {
        'id': neueKennung(), 'von': von, 'nach': nach, 'anzahl': anzahl, 'verbleib': wohin?.art, 'sammelstelleId': wohin?.id, 'sichtung': sichtung, 'tiere': tiere, //
      },
    });

String _verbleibText(J v) => [tr(verbleibArten[v['art']] ?? js(v['art'])), js(v['name'])].where((x) => x.isNotEmpty).join(' ');

/// «2 Personen wollen bleiben», dazu wann nachzufragen ist
String _bleiben(int n) => n == 1 ? '1 Person will bleiben' : '$n Personen wollen bleiben';
String _nachfragen(IncStore s, J x) {
  final p = jm(x['personenstand']), um = zeitText(zeitS(p['nachfrageUm']), s.now);
  return [
    if (p['informiertUm'] != null) tr('informiert ${zeitText(zeitS(p['informiertUm']), s.now)}'),
    if (um.isNotEmpty) nachfragenFaellig(x, s.now) ? '⚠ ${tr('nachfragen, fällig seit $um')}' : tr('nachfragen um $um'),
  ].join(' · ');
}

class StellePersonen extends StatefulWidget {
  const StellePersonen({super.key, required this.s, required this.x});
  final IncStore s;
  final J x;
  @override
  State<StellePersonen> createState() => _StellePersonenState();
}

class _StellePersonenState extends State<StellePersonen> {
  IncStore get s => widget.s;
  J get x => widget.x;
  int? _gewaehlt;
  String? _sichtung;
  bool _busy = false;

  Future<void> _zaehlen(String nach, int anzahl, {String von = 'offen', Verbleib? wohin, String? sichtung, bool tiere = false}) async {
    setState(() => _busy = true);
    final ok = await personenZaehlen(s, x, nach, anzahl, von: von, wohin: wohin, sichtung: sichtung, tiere: tiere);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _gewaehlt = _sichtung = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = jm(x['personenstand']), offen = offenePersonen(x), sicher = ji(p['sicher']) ?? 0, bleibt = ji(p['bleibt']) ?? 0, vermisst = ji(p['vermisst']) ?? 0;
    final personen = ji(x['personen']), darf = s.stelleBearbeitbar(x), laeuft = stelleLaeuft(x), tiere = offeneTiere(x), tiereSicher = ji(p['tiereSicher']) ?? 0;
    final zaehlbar = darf && laeuft && offen != 0 && !(offen == null && x['art'] == 'tiere');
    final anzahl = _gewaehlt ?? (offen == null || offen < 1 ? 1 : offen), wohin = s.hwWahl.verbleib;
    final ziele = verbleibZiele(s.pois), sichtung = [for (final k in (s.stellenLage['sichtung'] as List? ?? const [])) '$k'];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (mitPersonen(js(x['art'])))
        HwTitel(personen == null ? '$sicher in Sicherheit, Anzahl gemeldet: unbekannt' : '$sicher von ${personen - vermisst} in Sicherheit', key: const Key('personen-stand')),
      for (final v in jl(p['verbleib']))
        HwPosten(_verbleibText(v), '${ji(v['anzahl']) ?? 0}',
            nach: darf && laeuft
                ? Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Tooltip(
                        message: trn('Eine Person zu viel gezählt'),
                        child: smallBtn('−1', key: Key('personen-zurueck-${v['art']}'), _busy ? null : () => _zaehlen('offen', 1, von: 'sicher', wohin: (art: js(v['art']), id: v['sammelstelleId'], name: '')))))
                : null),
      if (vermisst > 0) HwPosten('Als vermisst gesucht', '$vermisst'),
      if (bleibt > 0)
        HwHinweis(key: const Key('personen-bleibt'), children: [
          Text(_bleiben(bleibt), style: const TextStyle(fontWeight: FontWeight.bold)),
          Mut(_nachfragen(s, x), size: 12),
          if (darf)
            HwTasten([
              HwTaste('Nachgefragt, bleibt', key: const Key('personen-nachgefragt'), _busy ? null : () => _zaehlen('bleibt', bleibt, von: 'bleibt')),
              HwTaste('1 kommt doch mit', key: const Key('personen-doch'), _busy || wohin == null ? null : () => _zaehlen('sicher', 1, von: 'bleibt', wohin: wohin)),
            ]),
        ]),
      if (zaehlbar || (darf && (bleibt > 0 || (tiere > 0 && laeuft))))
        HwWahlChips<Verbleib>(
            titel: 'Wohin?',
            werte: {for (final z in ziele) z: z.name.isEmpty ? verbleibArten[z.art]! : z.name},
            an: (z) => wohin?.art == z.art && wohin?.id == z.id,
            onTap: (z) => setState(() => s.hwWahl.verbleib = z)),
      if (zaehlbar) ...[
        if (sichtung.isNotEmpty)
          HwWahlChips<String>(titel: 'Sichtung', werte: {for (final k in sichtung) k: k}, an: (k) => _sichtung == k, onTap: (k) => setState(() => _sichtung = _sichtung == k ? null : k)),
        const SizedBox(height: 8),
        HwZaehler(wert: anzahl, onChanged: (n) => setState(() => _gewaehlt = n)),
        HwTasten([
          HwTaste(anzahl == offen ? '✓ Alle draussen' : 'in Sicherheit', key: const Key('personen-sicher'),
              _busy || wohin == null ? null : () => _zaehlen('sicher', anzahl, wohin: wohin, sichtung: _sichtung), farbe: gutFarbe),
          HwTaste('Will bleiben', key: const Key('personen-bleiben'), _busy ? null : () => _zaehlen('bleibt', anzahl)),
        ]),
        if (wohin == null) const Mut('Zuerst wählen, wohin die Personen kommen.', size: 12),
      ],
      if (tiere > 0 && darf && laeuft)
        HwTasten([HwTaste('✓ Tiere in Sicherheit ($tiere)', key: const Key('tiere-sicher'), _busy || wohin == null ? null : () => _zaehlen('sicher', tiere, wohin: wohin, tiere: true), breit: true)]),
      if (tiereSicher > 0) Mut('Tiere in Sicherheit: $tiereSicher', size: 12),
    ]);
  }
}

/// Reiter «Personen»: gemeldet = offen + in Sicherheit + will bleiben; Unbekanntes steht separat
class PersonenBilanz extends StatelessWidget {
  const PersonenBilanz({super.key, required this.s, required this.onStelle});
  final IncStore s;
  final ValueChanged<String> onStelle;

  @override
  Widget build(BuildContext context) {
    final b = jm(s.stellenLage['bilanz']);
    int n(String k) => ji(b[k]) ?? 0;
    Widget kachel(String k, String t, [int? farbe]) => Expanded(
        child: Card(
            margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 4),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                child: Column(children: [
                  Text('${n(k)}', key: Key('bilanz-$k'), style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: farbe == null ? null : Color(farbe))),
                  Text(t, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                ]))));
    final alle = s.stellen;
    final offene = alle.where((x) => stelleLaeuft(x) && offenePersonen(x) != 0 && mitPersonen(js(x['art'])));
    final bleiben = alle.where((x) => (ji(jm(x['personenstand'])['bleibt']) ?? 0) > 0);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      Row(children: [kachel('gemeldet', 'gemeldet'), kachel('offen', 'offen', 0xFFD9480F), kachel('sicher', 'in Sicherheit', 0xFF2F9E44), kachel('bleibt', 'bleiben')]),
      if (n('unbekannteStellen') > 0) HwHinweis(children: [Text('Stellen mit unbekannter Anzahl Personen: ${n('unbekannteStellen')}. Sie fehlen in diesen Zahlen.')]),
      if (n('vermisst') > 0) HwHinweis(rot: true, children: [Text('An Einsatzstellen nicht angetroffen und als vermisst gesucht: ${n('vermisst')}. Sie zählen bei den Rettlingen.')]),
      if (jl(b['verbleib']).isNotEmpty) const HwTitel('In Sicherheit: Verbleib'),
      for (final v in jl(b['verbleib'])) HwPosten(_verbleibText(v), '${ji(v['anzahl']) ?? 0}'),
      if (jl(b['sichtung']).isNotEmpty) const HwTitel('Sichtung'),
      for (final v in jl(b['sichtung'])) HwPosten(js(v['name']), '${ji(v['anzahl']) ?? 0}'),
      if (offene.isNotEmpty) const HwTitel('Noch offen'),
      for (final x in offene)
        HwZeile(farbe: stellenFarbe(x), onTap: () => onStelle(js(x['id'])), children: [
          HwPosten('${js(x['kuerzel'])} ${stellenName(x, s.csys)}', '${offenePersonen(x) ?? '?'}'),
        ]),
      for (final x in bleiben)
        HwZeile(farbe: '#b45309', dran: nachfragenFaellig(x, s.now), onTap: () => onStelle(js(x['id'])), children: [
          Text(_bleiben(ji(jm(x['personenstand'])['bleibt'])!), style: const TextStyle(fontWeight: FontWeight.bold)),
          Mut(['${js(x['kuerzel'])} ${stellenName(x, s.csys)}', _nachfragen(s, x)].where((t) => t.isNotEmpty).join(' · '), size: 12),
        ]),
      if (n('tiere') > 0) Mut('Tiere: ${n('tiere')}, davon in Sicherheit: ${n('tiereSicher')}'),
      const SizedBox(height: 6),
      const Mut('Gemeldet = offen + in Sicherheit + bleiben. Gezählt wird ohne Namen, Tiere zählen nicht mit.', size: 12),
    ]);
  }
}
