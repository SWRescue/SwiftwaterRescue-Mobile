// Funkplan (SWRescue/SwiftwaterRescue#432): was am Funkgerät einzustellen ist und wer wie gerufen wird. Ansicht im Fenster «Funk», Zeile je
// Kanal und Anzeige neben der Sprechtaste. Die Einsatzleitung setzt Rufnamen und wechselt den Kanal am Gerät für diesen Einsatz.
// Drucken, Verwaltung und die Übernahme in eine Planung bleiben in der Web-App. Regeln: funkplan_regeln.dart.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../i18n.dart';
import 'ctx.dart';
import 'funkplan_regeln.dart';
import 'store.dart';
import 'util.dart';

const nurGeraetText = 'Nur am Funkgerät: in der App weder Durchsagen noch Live-Konferenz';
const _gelb = Color(0xFFF9C80E);

/// Einstellung am Funkgerät samt Hinweis; ohne Angaben nichts. Eingetragene Werte und Namen werden nicht übersetzt (m.Text).
class FunkgeraetZeile extends StatelessWidget {
  const FunkgeraetZeile(this.kanal, {super.key});
  final J? kanal;
  @override
  Widget build(BuildContext context) {
    final g = fgVon(kanal), nur = nurFunkgeraet(kanal), gw = jb(kanal?['gw']);
    if (g == null && !nur && !gw) return const SizedBox.shrink();
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.settings_input_antenna, size: 18)),
      const SizedBox(width: 6),
      Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (g != null) m.Text('${tr('Funkgerät')}: ${geraetText(g)}', style: const TextStyle(fontWeight: FontWeight.bold)),
        if (js(g?['hinweis']).isNotEmpty) m.Text(js(g!['hinweis']), style: const TextStyle(fontSize: 13)),
        if (gw) const Padding(padding: EdgeInsets.only(top: 2), child: Chip2('Für diesen Einsatz gewechselt', color: _gelb, fg: Colors.black)),
        if (nur) const Mut(nurGeraetText, size: 12),
      ])),
    ]);
  }
}

/// Kanal und Zone am Gerät unter der Sprechtaste auf der Karte; gelb, wenn er für diesen Einsatz gewechselt ist. Ohne Angaben null.
Widget? geraetPille(J? kanal, {Key? key}) {
  final g = fgVon(kanal), kurz = geraetText(g, kurz: true), gw = jb(kanal?['gw']);
  if (kurz.isEmpty) return null;
  return Semantics(
      key: key,
      label: '${tr('Funkgerät')}: ${geraetText(g)}${gw ? '. ${tr('Für diesen Einsatz gewechselt')}' : ''}',
      excludeSemantics: true,
      child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: gw ? _gelb : Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(10)),
          child: m.Text('📻 ${kurz.replaceAll(' · ', '\n')}',
              maxLines: 3, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: TextStyle(color: gw ? Colors.black : Colors.white, fontSize: 12, fontWeight: FontWeight.bold))));
}

/// Ansicht «Funkplan» im Fenster «Funk»
class FunkplanAnsicht extends StatelessWidget {
  const FunkplanAnsicht({super.key, required this.s});
  final IncStore s;

  @override
  Widget build(BuildContext context) {
    final v = s.vx.v, lead = v?['all_ch'] != null, rn = jl(v?['rn']), ich = rn.where((r) => ji(r['uid']) == s.uid).firstOrNull;
    final mitAngaben = s.vx.chs.any((k) => fgVon(k) != null || nurFunkgeraet(k)), stand = jn(v?['stand']);
    final kanaele = s.vx.chs.where((k) => lead || fgVon(k) != null || nurFunkgeraet(k));
    final linie = BoxDecoration(border: Border(bottom: BorderSide(color: Theme.of(context).dividerColor)));
    Widget titel(String t) => Padding(padding: const EdgeInsets.only(top: 14, bottom: 4), child: Text(t, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)));
    return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 16), children: [
      if (s.offline) const Mut('Kein Netz: letzter bekannter Stand.'),
      if (ich != null)
        Column(key: const Key('eigener-rufname'), crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Mut('Dein Rufname'),
          m.Text(js(ich['rufname']), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        ]),
      if (mitAngaben || lead) titel('Kanäle'),
      if (!mitAngaben && lead) const Mut('Zu den Kanälen gibt es keine Angaben fürs Funkgerät.'),
      for (final k in kanaele)
        Container(
            key: Key('funkplan-kanal-${k['id']}'),
            decoration: linie,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(js(k['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              FunkgeraetZeile(k),
              if (lead)
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(spacing: 8, runSpacing: 4, children: [
                      smallBtn('Kanal am Gerät wechseln', key: Key('kanalwechsel-${k['id']}'), () => _wechseln(context, k)),
                      if (jb(k['gw'])) smallBtn('Wieder wie im Funkplan', key: Key('kanalwechsel-zurueck-${k['id']}'), () => _zurueck(context, k)),
                    ])),
            ])),
      if (rn.isNotEmpty) titel('Rufnamen im Einsatz (${rn.length})'),
      if (lead && rn.any((r) => jb(r['mf'])))
        const Padding(
            key: Key('rufnamen-mehrfach'),
            padding: EdgeInsets.only(bottom: 4),
            child: Row(children: [Icon(Icons.warning_amber, size: 18, color: _gelb), SizedBox(width: 6), Expanded(child: Text('Mehrere haben denselben Rufnamen', style: TextStyle(fontWeight: FontWeight.w600)))])),
      for (final r in rn)
        Container(
            key: Key('rufname-${r['uid']}'),
            decoration: linie,
            child: Row(children: [
              Expanded(
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        m.Text(js(r['rufname']), style: const TextStyle(fontWeight: FontWeight.bold)),
                        if (js(r['rufname']) != js(r['name'])) m.Text(js(r['name']), style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      ]))),
              if (lead && jb(r['mf'])) Tooltip(message: tr('Mehrere haben denselben Rufnamen'), child: const Icon(Icons.warning_amber, color: _gelb)),
              if (lead && js(r['q']) == 'Leitung')
                IconButton(key: Key('rufname-zurueck-${r['uid']}'), tooltip: tr('Rufname zurücksetzen'), icon: const Icon(Icons.undo), onPressed: () => s.vx.rufnameSetzen(ji(r['uid'])!, '')),
              if (lead) IconButton(key: Key('rufname-aendern-${r['uid']}'), tooltip: tr('Rufname ändern'), icon: const Icon(Icons.edit_outlined), onPressed: () => _rufname(context, r)),
            ])),
      if (stand != null) Padding(key: const Key('funkplan-stand'), padding: const EdgeInsets.only(top: 10), child: Mut('Stand ${_zeit(stand)}', size: 12)),
    ]);
  }

  /// Uhrzeit, an einem anderen Tag mit Datum
  static String _zeit(num t) {
    final d = tsDate(t), h = DateTime.now();
    return d.year == h.year && d.month == h.month && d.day == h.day ? fmtHM(t) : fmtDT(t);
  }

  Future<void> _wechseln(BuildContext c, J k) async {
    final g = fgVon(k) ?? {};
    final kanal = TextEditingController(text: js(g['kanal'])), ausweich = TextEditingController(text: js(g['ausweich'])), zone = TextEditingController(text: js(g['zone']));
    Widget feld(String schluessel, String t, TextEditingController x, StateSetter ss) =>
        TextField(key: Key(schluessel), controller: x, maxLength: 30, onChanged: (_) => ss(() {}), decoration: InputDecoration(labelText: tr(t), errorText: x == kanal && x.text.trim().isEmpty ? tr('Der Kanal am Funkgerät fehlt.') : null));
    final ok = await formDlg(
        c,
        'Kanal am Funkgerät wechseln',
        (_, ss) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(js(k['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
              const Mut('Gilt nur für diesen Einsatz. Ändern Kanal oder Zone, erhalten alle, die diesen Kanal hören, eine Meldung.'),
              feld('geraet-kanal', 'Kanal am Gerät', kanal, ss),
              feld('geraet-ausweich', 'Ausweichkanal', ausweich, ss),
              feld('geraet-zone', 'Zone', zone, ss),
              const Mut('Keine Frequenzen und keine Schlüssel eintragen.', size: 12),
            ]),
        ok: 'Wechseln',
        valid: () => kanal.text.trim().isNotEmpty);
    // Sprechgruppe und Hinweis bleiben, wie sie sind
    if (ok) await s.vx.geraetWechseln(ji(k['id'])!, {...g, 'kanal': kanal.text.trim(), 'ausweich': ausweich.text.trim(), 'zone': zone.text.trim()});
  }

  Future<void> _zurueck(BuildContext c, J k) async {
    if (await confirmDlg(c, 'Kanal «${js(k['name'])}» wieder wie im Funkplan? Ändern Kanal oder Zone, erhalten alle, die ihn hören, eine Meldung.', ok: 'Zurücksetzen')) {
      await s.vx.geraetWechseln(ji(k['id'])!, null);
    }
  }

  Future<void> _rufname(BuildContext c, J r) async {
    final x = TextEditingController(text: js(r['q']) == 'Leitung' ? js(r['rufname']) : '');
    final ok = await formDlg(
        c,
        'Rufname ändern',
        (_, ss) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              m.Text(js(r['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
              TextField(key: const Key('rufname-feld'), controller: x, maxLength: 30, decoration: InputDecoration(labelText: tr('Rufname'))),
              const Mut('Gilt nur für diesen Einsatz. Leer: Rufname des Fahrzeugs oder der Spezialrolle, sonst der Name.'),
            ]));
    if (ok) await s.vx.rufnameSetzen(ji(r['uid'])!, x.text.trim());
  }
}
