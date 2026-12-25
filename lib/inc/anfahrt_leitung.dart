// Ansicht «Anfahrt», Sicht der Einsatzleitung: Marke je Person («kann reagieren», «Knopf oder Stimme» …), Summe und der Stand je
// Empfänger eines Auftrags oder einer Nachricht (Zugestellt → Gesehen → Antwort) mit «Anrufen» und «Erneut senden».
import 'package:flutter/material.dart' hide Text;

import 'anfahrt_regeln.dart';
import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

const anfLegende = '👥 fährt mit, 🚗 Knopf oder Stimme, 📵 ohne «Anfahrt», ⚠ keine Verbindung. Aufträge gehen trotzdem an alle Gewählten.';

/// Zeichen und Text zur Marke einer Person, null, wenn sie nicht auf der Anfahrt ist
({String zeichen, String text, bool still})? anfMarke(J p) {
  final a = p['anf'] is Map ? jm(p['anf']) : null, m = anfMarken[a?['m']];
  if (m == null) return null;
  final still = a!['m'] == 'still', seit = jn(a['at']);
  return (zeichen: m.$1, text: still && seit != null ? tr('keine Verbindung seit ${fmtHM(seit)}') : tr(m.$2), still: still);
}

/// Zeile bei der Person im Fenster «Einsatzkräfte»
Widget? anfMarkeZeile(J p) {
  final m = anfMarke(p);
  if (m == null) return null;
  return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text('${m.zeichen} ${m.text}', style: TextStyle(fontSize: 12, color: m.still ? const Color(0xFFFFB35C) : null, fontWeight: m.still ? FontWeight.bold : null)));
}

/// «2 von 4 unterwegs können reagieren», leer, wenn niemand unterwegs ist
String anfSummeTxt(IncStore s) {
  final x = anfSumme(s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined'));
  return x == null ? '' : '${x.$1} von ${x.$2} unterwegs können reagieren';
}

const _antwort = {'uebernommen': 'Übernommen', 'zurueck': 'Kann nicht', 'erledigt': 'Erledigt', 'text': 'Nachricht'};

/// Stand eines Empfängers als Text, null ohne Angabe (die Organisation zeigt sie nicht)
String? zustellTxt(J z) {
  final a = _antwort[z['a']];
  if (a != null) return '${tr(a)}${z['aa'] != null ? ' ${fmtHM(jn(z['aa']))}' : ''}';
  return switch (z['st']) {
    'gesehen' => '${tr('Gesehen')} ${fmtHM(jn(z['s']))}',
    'zugestellt' => '${tr('Zugestellt')} ${fmtHM(jn(z['d']))}',
    'offen' => tr('Nicht zugestellt'),
    'unbekannt' => tr('Zustellung unbekannt'),
    _ => null,
  };
}

/// Stand je Empfänger, zugeklappt mit der Summe; «Erneut senden» für alle, die es noch nicht gesehen haben
class ZustellListe extends StatefulWidget {
  const ZustellListe({super.key, required this.s, required this.rcv, this.erneut});
  final IncStore s;
  final List<J> rcv;

  /// Kennungen, an die es nochmals gehen soll
  final Future<void> Function(List<int> an)? erneut;
  @override
  State<ZustellListe> createState() => _ZustellListeState();
}

class _ZustellListeState extends State<ZustellListe> {
  bool _offen = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.s, l = widget.rcv.where((z) => zustellTxt(z) != null).toList();
    if (l.isEmpty) return const SizedBox.shrink();
    final sicht = jb(s.anf?['s'] ?? 1), n = sicht ? l.where((z) => z['s'] != null || js(z['a']).isNotEmpty).length : l.where((z) => js(z['a']).isNotEmpty).length;
    final fehlt = nichtGesehen(l), an = [for (final z in fehlt) ?ji(z['id'])];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
          onTap: () => setState(() => _offen = !_offen),
          child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Icon(_offen ? Icons.expand_more : Icons.chevron_right, size: 18),
                Flexible(child: Mut(sicht ? 'Gesehen: $n von ${l.length}' : 'Antworten: $n', size: 12)),
                if (l.any((z) => z['st'] == 'offen')) const Padding(padding: EdgeInsets.only(left: 4), child: Text('⚠', style: TextStyle(fontSize: 12))),
              ]))),
      if (_offen) ...[
        for (final z in l)
          Padding(
              padding: const EdgeInsets.only(left: 18, bottom: 2),
              child: Row(children: [
                Expanded(child: Text('${js(z['name'])}: ${zustellTxt(z)}', style: TextStyle(fontSize: 13, color: z['st'] == 'offen' ? const Color(0xFFFFB35C) : null))),
                if (nichtGesehen([z]).isNotEmpty) ?telBtn(s, s.participants.where((p) => ji(p['user_id']) == ji(z['id'])).firstOrNull ?? const {}),
              ])),
        if (an.isNotEmpty && widget.erneut != null)
          Padding(padding: const EdgeInsets.only(left: 18, top: 4), child: Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut senden', () => widget.erneut!(an)))),
      ],
    ]);
  }
}
