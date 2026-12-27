// Sperren bei Hochwasser (SWRescue/SwiftwaterRescue#248, Gegenstück zu sperren-teil.ts der Web-App): melden, zeigen, aufheben und die
// Rückfrage vor dem Navigieren, weil die Navigations-Apps diese Sperren nicht kennen. Melden geht auch ohne Netz.
import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'hochwasser_regeln.dart';
import 'kontrolle.dart';
import 'pois.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

const sperrFarbe = '#c62828';

/// Fest hinterlegte Standorte mit ihren Anfahrtspunkten und die Treffpunkte der Karte
List<({String name, LatLng p})> _treffpunkte(IncStore s) => [
      for (final f in s.places)
        if (placeNav(f) case final n)
          if (n.isEmpty) ...[
            if (llOf(f) case final p?) (name: js(f['name']), p: p),
          ] else
            for (final x in n) (name: [js(f['name']), x.note].where((t) => t.isNotEmpty).join(', '), p: LatLng(x.lat, x.lon)),
      for (final p in s.pois)
        if (p['sym'] == 'sw-tp' && !jb(p['removed']))
          if (poiPts(p).firstOrNull case final x?) (name: js(p['name']), p: x),
    ];

/// Vor dem Navigieren: Liegt eine Sperre auf dem Weg, fragt die App nach und bietet Treffpunkte ausserhalb an. null = abgebrochen
Future<Naviziel?> sperrenFrage(BuildContext c, IncStore s, Naviziel ziel) async {
  final alle = [...s.sperren, ...s.sperrenWartend], von = s.selfAt, l = aufDemWeg(alle, von, ziel.p);
  if (l.isEmpty) return ziel;
  final treff = treffpunkteAusserhalb(_treffpunkte(s), alle, von, ziel.p);
  return showDialog<Naviziel>(
      context: c,
      builder: (d) => AlertDialog(
          title: const Text('⛔ Sperre auf dem Weg'),
          content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Auf dem Weg könnte eine Sperre liegen. Die Navigations-App kennt sie nicht.'),
            for (final x in l.take(3)) Padding(padding: const EdgeInsets.only(top: 6), child: Text('• ${sperrText(x)}', style: const TextStyle(fontWeight: FontWeight.w600))),
            const SizedBox(height: 10),
            for (final t in treff)
              Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: HwTaste('Treffpunkt ${t.name} (${t.meter} m vom Ziel)', key: Key('navi-treff-${t.name}'), () => Navigator.pop(d, (p: t.p, name: t.name)))),
            HwTaste('Trotzdem navigieren', key: const Key('navi-trotzdem'), () => Navigator.pop(d, ziel)),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen'))]));
}

/// «Unterführung · überflutet · gesperrt für alle», schon übersetzt
String sperrText(J x) => [
      if (js(x['bemerkung']).isNotEmpty) js(x['bemerkung']),
      tr(sperrGruende[x['grund']] ?? ''),
      tr('gesperrt für ${tr(sperrGeltung[x['fuer']] ?? '')}'),
    ].join(' · ');

class SperrenTeil extends StatefulWidget {
  const SperrenTeil({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<SperrenTeil> createState() => _SperrenTeilState();
}

class _SperrenTeilState extends State<SperrenTeil> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;

  Future<void> _zeichnen(Sperrentwurf e, bool strecke) async {
    final l = strecke
        ? await map.drawArea('Zeichne die gesperrte Strecke nach.', color: hexColor(sperrFarbe), line: true)
        : [?await map.pickPoint('Tippe auf die gesperrte Stelle.')];
    if (l != null && l.length >= (strecke ? 2 : 1)) {
      final ok = await s.hwAct('incident/hw/sperre', {
        'anfrage': {'id': e.id, 'punkte': hwPunkte(l), 'grund': e.grund, 'fuer': e.fuer, 'bemerkung': e.bemerkung.text.trim().isEmpty ? null : e.bemerkung.text.trim()},
      }, 'Sperre gemeldet.');
      if (ok) s.hwWahl.sperre = null;
    }
    map.openPanel('hw');
  }

  Widget _formular(Sperrentwurf e) => ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        const HwTitel('Sperre melden'),
        HwWahlChips<String>(schluessel: 'grund', titel: 'Grund', werte: sperrGruende, an: (g) => e.grund == g, onTap: (g) => setState(() => e.grund = g)),
        HwWahlChips<String>(schluessel: 'fuer', titel: 'Gesperrt für', werte: sperrGeltung, an: (g) => e.fuer == g, onTap: (g) => setState(() => e.fuer = g)),
        const SizedBox(height: 10),
        TextField(controller: e.bemerkung, maxLength: 200, decoration: InputDecoration(labelText: trn('Ort oder Bemerkung (freiwillig)'), border: const OutlineInputBorder())),
        const Mut('Danach die Stelle auf der Karte antippen oder die gesperrte Strecke nachzeichnen. Alle im Einsatz sehen sie sofort.', size: 12),
        HwTasten([
          HwTaste('Stelle antippen', key: const Key('sperre-punkt'), () => _zeichnen(e, false), primaer: true),
          HwTaste('Strecke zeichnen', key: const Key('sperre-strecke'), () => _zeichnen(e, true), primaer: true),
          HwTaste('Abbrechen', () => setState(() => s.hwWahl.sperre = null), breit: true),
        ]),
      ]);

  @override
  Widget build(BuildContext context) {
    if (s.hwWahl.sperre case final e? when s.hwOffen) return _formular(e);
    final l = s.sperren, wartet = s.sperrenWartend;
    String titel(J x) => js(x['bemerkung']).isEmpty ? tr(sperrGruende[x['grund']] ?? '') : js(x['bemerkung']);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      for (final x in wartet)
        HwZeile(key: const Key('sperre-wartet'), farbe: sperrFarbe, children: [Text(titel(x), style: const TextStyle(fontWeight: FontWeight.bold)), const Mut(hwWartetText, size: 12)]),
      for (final x in l)
        HwZeile(key: Key('sperre-${x['id']}'), farbe: sperrFarbe, children: [
          Text(titel(x), style: const TextStyle(fontWeight: FontWeight.bold)),
          Mut([
            if (js(x['bemerkung']).isNotEmpty) tr(sperrGruende[x['grund']] ?? ''),
            tr('gesperrt für ${tr(sperrGeltung[x['fuer']] ?? '')}'),
            tr('seit ${zeitText(zeitS(x['seit']), s.now)}'),
            js(s.participants.where((p) => ji(p['user_id']) == kennung(x['erfasstVon'])).firstOrNull?['name']),
          ].where((t) => t.isNotEmpty).join(' · ')),
          Wrap(spacing: 8, children: [
            smallBtn('Auf der Karte', () => hwZeigen(map, punkteVon(x['punkte']))),
            if (s.canManage && s.hwOffen)
              smallBtn('Aufheben', key: Key('sperre-aufheben-${x['id']}'), () async {
                if (await confirmDlg(context, 'Ist der Weg wieder frei? Die Sperre verschwindet dann bei allen.', ok: 'Aufheben')) {
                  await s.hwAct('incident/hw/sperre/weg', {'sperre': x['id']}, 'Sperre aufgehoben.');
                }
              }),
          ]),
        ]),
      if (l.isEmpty && wartet.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Keine Sperren gemeldet.')),
      if (s.hwOffen) HwTasten([HwTaste('+ Sperre melden', key: const Key('sperre-neu'), () => setState(() => s.hwWahl.sperre = Sperrentwurf()), primaer: true, breit: true)]),
    ]);
  }
}
