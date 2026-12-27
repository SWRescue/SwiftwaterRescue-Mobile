// Gefahren und Kontakt mit verschmutztem Wasser (SWRescue/SwiftwaterRescue#248, Gegenstück zu gefahren-teil.ts und ort-hinweise.ts der
// Web-App): melden, zeigen, aufheben, Hinweise am Ort und die Erinnerung an die Reinigung vor dem Verlassen. Melden geht auch ohne Netz.
import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'checks.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'hochwasser_regeln.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

/// «⚡ Strom», schon übersetzt
String gefahrText(Object? art) => '${gefahrSymbol(art)} ${tr(gefahrenArten[art] ?? 'Gefahr')}';

/// Gefahren an diesem Ort melden, je Art eine; zurück kommen die Arten, die nicht angekommen sind
Future<Set<String>> gefahrenMelden(IncStore s, LatLng p, Iterable<String> arten, int? abstand, String bemerkung, String ok) async => {
      for (final art in arten.toList())
        if (!await s.hwAct('incident/hw/gefahr', {
          'anfrage': {'id': neueKennung(), 'art': art, 'breite': p.latitude, 'laenge': p.longitude, 'abstandM': abstand, 'bemerkung': bemerkung.trim().isEmpty ? null : bemerkung.trim()},
        }, ok))
          art,
    };

/// Gefahren zu einer eben gespeicherten Einsatzstelle. Ohne Punkt tippt die Person den Ort an. Was nicht ankommt, bleibt im Formular der
/// Gefahren stehen: Die Stelle selbst ist dann schon gemeldet. Liefert das Fenster, das danach zu öffnen ist.
Future<String> gefahrenZurStelle(IncStore s, MapCtl map, LatLng? punkt, Set<String> arten, int? abstand, String bemerkung) async {
  if (arten.isEmpty) return 'stellen';
  final p = punkt ?? await map.pickPoint('Tippe auf den Ort der Gefahr.');
  final offen = p == null ? arten : await gefahrenMelden(s, p, arten, abstand, bemerkung, 'Einsatzstelle gespeichert, Gefahr gemeldet');
  if (offen.isEmpty) return 'stellen';
  s.hwWahl
    ..hw = 'gefahren'
    ..gefahr = Gefahrentwurf(offen, abstand, bemerkung);
  return 'hw';
}

/// Abstand und Bemerkung einer Gefahr
class GefahrFelder extends StatelessWidget {
  const GefahrFelder({super.key, required this.abstand, required this.bemerkung, required this.onChanged, this.titel = 'Bemerkung (freiwillig)'});
  final TextEditingController abstand, bemerkung;
  final VoidCallback onChanged;
  final String titel;
  @override
  Widget build(BuildContext context) => Column(children: [
        const SizedBox(height: 12),
        TextField(
            key: const Key('gefahr-abstand'),
            controller: abstand,
            keyboardType: TextInputType.number,
            maxLength: 4,
            onChanged: (_) => onChanged(),
            decoration: InputDecoration(
                labelText: trn('Abstand halten in Metern (freiwillig)'),
                counterText: '',
                errorText: abstandGueltig(meterAus(abstand)) ? null : trn(erlaubtText(5, 2000)),
                border: const OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(key: const Key('gefahr-bemerkung'), controller: bemerkung, maxLength: 200, decoration: InputDecoration(labelText: trn(titel), border: const OutlineInputBorder())),
      ]);
}

/// Leer = null; was keine Zahl ist, ist ungültig (0)
int? meterAus(TextEditingController t) => t.text.trim().isEmpty ? null : int.tryParse(t.text.trim()) ?? 0;

/// Gefahren, tiefes Wasser und Sperren bei einem Ort: nur ein Hinweis, sperrt nie
class OrtHinweise extends StatelessWidget {
  const OrtHinweise({super.key, required this.s, required this.orte});
  final IncStore s;
  final List<({List<LatLng> punkte, bool gebiet})> orte;
  @override
  Widget build(BuildContext context) {
    final h = s.flutAn ? orthinweise(orte, [...s.gefahrstellen, ...s.gefahrstellenWartend], [...s.sperren, ...s.sperrenWartend], s.flutAktuell) : null;
    if (h == null) return const SizedBox.shrink();
    return HwHinweis(key: const Key('ort-hinweise'), children: [
      const Text('Achtung an diesem Ort', style: TextStyle(fontWeight: FontWeight.bold)),
      for (final (g, m) in h.gefahren)
        Text([
          gefahrText(g['art']),
          if (m > 10) tr('$m m entfernt'),
          if (g['abstandM'] != null) tr('${ji(g['abstandM'])} m Abstand halten'),
          if (js(g['bemerkung']).isNotEmpty) js(g['bemerkung']),
        ].join(' · ')),
      if (h.wasser case final w?) Text('🌊 ${tr('Wassertiefe')}: ${js(w['tiefe'])}${jb(w['stroemung']) ? ' · ${tr('mit Strömung')}' : ''}'),
      for (final x in h.sperren) Text('⛔ ${tr(sperrGruende[x['grund']] ?? '')} · ${tr('gesperrt für ${tr(sperrGeltung[x['fuer']] ?? '')}')}'),
    ]);
  }
}

/// Vor dem Verlassen des Einsatzes: Wer Kontakt mit verschmutztem Wasser hatte, wird an die Reinigung erinnert, nie gesperrt.
/// true = verlassen.
Future<bool> schmutzVerlassen(BuildContext c, IncStore s) async {
  if (!s.schmutzOffen) return true;
  final liste = js(s.schmutz?['checkliste']), l = _checkliste(s);
  final r = await showDialog<String>(
      context: c,
      builder: (d) => AlertDialog(
              title: const Text('Du hattest Kontakt mit verschmutztem Wasser.'),
              content: Text(liste.isEmpty ? 'Reinige dich und dein Material nach den Vorgaben deiner Organisation.' : 'Arbeite zuerst die Checkliste deiner Organisation durch.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
                TextButton(key: const Key('schmutz-trotzdem'), onPressed: () => Navigator.pop(d, 'weg'), child: const Text('Trotzdem verlassen')),
                if (l != null)
                  FilledButton(key: const Key('schmutz-liste'), onPressed: () => Navigator.pop(d, 'liste'), child: Text(liste))
                else
                  FilledButton(key: const Key('schmutz-erledigt'), onPressed: () => Navigator.pop(d, 'rein'), child: const Text('Reinigung erledigt')),
              ]));
  if (r == 'liste' && l != null && c.mounted) await chkOpen(c, s, l);
  if (r == 'rein') await s.hwAct('incident/hw/schmutz/rein', {'person': s.uid}, 'Reinigung bestätigt.');
  return r == 'weg' || r == 'rein';
}

/// Checkliste zur Reinigung, wenn die Person sie sieht
J? _checkliste(IncStore s) {
  final id = kennung(s.schmutz?['checklisteId']);
  return id == null ? null : jl(chkState(s)?['list']).where((l) => ji(l['list_id']) == id).firstOrNull;
}

class GefahrenTeil extends StatefulWidget {
  const GefahrenTeil({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<GefahrenTeil> createState() => _GefahrenTeilState();
}

class _GefahrenTeilState extends State<GefahrenTeil> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  int? _person;
  bool _busy = false;

  String _name(Object? konto) => js(s.participants.where((p) => ji(p['user_id']) == kennung(konto)).firstOrNull?['name']);

  Future<bool> _tun(String route, J body, String ok) async {
    setState(() => _busy = true);
    final gut = await s.hwAct(route, body, ok);
    if (mounted) setState(() => _busy = false);
    return gut;
  }

  Future<void> _setzen(Gefahrentwurf e) async {
    final p = await map.pickPoint('Tippe auf den Ort der Gefahr.');
    if (p != null) {
      e.arten = await gefahrenMelden(s, p, e.arten, meterAus(e.abstand), e.bemerkung.text, 'Gefahr gemeldet.');
      if (e.arten.isEmpty) s.hwWahl.gefahr = null;
    }
    map.openPanel('hw');
  }

  Widget _formular(Gefahrentwurf e) => ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
        const HwTitel('Gefahr melden'),
        HwWahlChips<String>(
            schluessel: 'gefahr',
            werte: {for (final a in gefahrenArten.keys) a: gefahrText(a)},
            an: e.arten.contains,
            onTap: (a) => setState(() => e.arten = {a})),
        GefahrFelder(abstand: e.abstand, bemerkung: e.bemerkung, onChanged: () => setState(() {})),
        const Mut('Danach die Stelle auf der Karte antippen. Alle im Einsatz sehen die Gefahr, wer in der Nähe ist, erhält eine Meldung.', size: 12),
        HwTasten([
          HwTaste('Stelle antippen', key: const Key('gefahr-punkt'), e.arten.isEmpty || !abstandGueltig(meterAus(e.abstand)) ? null : () => _setzen(e), primaer: true),
          HwTaste('Abbrechen', () => setState(() => s.hwWahl.gefahr = null)),
        ]),
      ]);

  Widget _gefahr(J g) {
    final x = stelleBei(g, s.stellen), wer = _name(g['erfasstVon']);
    return HwZeile(key: Key('gefahr-${g['id']}'), farbe: gefahrFarbe, children: [
      Text(gefahrText(g['art']), style: const TextStyle(fontWeight: FontWeight.bold)),
      if (js(g['bemerkung']).isNotEmpty) Text(js(g['bemerkung'])),
      Mut([
        if (g['abstandM'] != null) tr('${ji(g['abstandM'])} m Abstand halten'),
        tr('seit ${zeitText(zeitS(g['gemeldet']), s.now)}'),
        if (wer.isNotEmpty) wer,
      ].join(' · ')),
      Wrap(spacing: 8, children: [
        if (x != null) smallBtn(js(x['kuerzel']), key: Key('gefahr-stelle-${g['id']}'), () => stelleOeffnen(s, map, js(x['id']))),
        smallBtn('Auf der Karte', () => hwZeigen(map, [?punktVon(g)])),
        if (s.canManage && s.hwOffen)
          smallBtn('Aufheben', key: Key('gefahr-aufheben-${g['id']}'), _busy
              ? null
              : () async {
                  if (await confirmDlg(context, 'Besteht die Gefahr nicht mehr? Sie verschwindet dann bei allen.', ok: 'Aufheben')) {
                    await _tun('incident/hw/gefahr/weg', {'gefahr': g['id']}, 'Gefahr aufgehoben.');
                  }
                }),
      ]),
    ]);
  }

  Iterable<Widget> _schmutz(J z) sync* {
    final kontakte = jl(z['kontakte']), liste = _checkliste(s);
    yield const HwTitel('Kontakt mit verschmutztem Wasser');
    yield const Mut('Wer Kontakt hatte, wird vor dem Verlassen des Einsatzes an die Reinigung von Person und Material erinnert.');
    for (final k in kontakte) {
      final offen = jb(k['offen']), id = kennung(k['kontoId']);
      yield HwZeile(key: Key('schmutz-$id'), farbe: offen ? '#c62828' : '#1f7a4a', children: [
        HwKopf(js(k['name']), offen ? 'Reinigung offen' : 'gereinigt'),
        Mut([tr('Kontakt ${zeitText(zeitS(k['gemeldet']), s.now)}'), if (!jb(k['imEinsatz'])) tr('nicht mehr im Einsatz')].join(' · '), size: 12),
        if (s.hwOffen)
          Wrap(spacing: 8, children: [
            if (offen && id == s.uid && liste != null) smallBtn('${tr('Checkliste öffnen:')} ${js(z['checkliste'])}', key: const Key('schmutz-checkliste'), () => chkOpen(context, s, liste), primary: true),
            if (offen) smallBtn('✓ ${tr('Reinigung erledigt')}', key: Key('schmutz-rein-$id'), _busy ? null : () => _tun('incident/hw/schmutz/rein', {'person': id}, 'Reinigung bestätigt.')),
            smallBtn('Irrtum, entfernen', key: Key('schmutz-weg-$id'), _busy ? null : () => _tun('incident/hw/schmutz/weg', {'person': id}, 'Kontakt entfernt.')),
          ]),
      ]);
    }
    if (s.schmutzWartet) yield HwZeile(farbe: '#c62828', children: [const Text('Kontakt mit Schmutzwasser', style: TextStyle(fontWeight: FontWeight.bold)), const Mut(hwWartetText, size: 12)]);
    if (!s.hwOffen || !s.canManage) return;
    final wer = [for (final p in s.participants) if (p['left_at'] == null && p['mode'] != 'declined') p];
    yield Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          Expanded(
              child: DropdownButtonFormField<int>(
                  key: ValueKey(('schmutz-person', _person)),
                  initialValue: wer.any((p) => ji(p['user_id']) == _person) ? _person : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: trn('Kontakt einer Person'), border: const OutlineInputBorder()),
                  items: [for (final p in wer) DropdownMenuItem(value: ji(p['user_id']), child: Text(js(p['name'])))],
                  onChanged: (v) => setState(() => _person = v))),
          const SizedBox(width: 8),
          smallBtn('Erfassen', key: const Key('schmutz-erfassen'), _person == null || _busy
              ? null
              : () async {
                  if (await _tun('incident/hw/schmutz', {'person': _person}, 'Kontakt erfasst.')) _person = null;
                }),
        ]));
  }

  @override
  Widget build(BuildContext context) {
    if (s.hwWahl.gefahr case final e? when s.hwOffen) return _formular(e);
    final wartet = s.gefahrstellenWartend, z = s.schmutz;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      for (final g in wartet)
        HwZeile(key: const Key('gefahr-wartet'), farbe: gefahrFarbe, children: [Text(gefahrText(g['art']), style: const TextStyle(fontWeight: FontWeight.bold)), const Mut(hwWartetText, size: 12)]),
      for (final g in s.gefahrstellen) _gefahr(g),
      if (s.gefahrstellen.isEmpty && wartet.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Keine Gefahren gemeldet.')),
      if (z != null) ..._schmutz(z),
      if (s.hwOffen)
        HwTasten([
          HwTaste('+ Gefahr melden', key: const Key('gefahr-neu'), () => setState(() => s.hwWahl.gefahr = Gefahrentwurf(const {'strom'}, null, '')), primaer: true, breit: z == null || !s.joined),
          if (z != null && s.joined)
            HwTaste('Kontakt mit Schmutzwasser', key: const Key('schmutz-ich'), _busy || s.schmutzWartet ? null : () => _tun('incident/hw/schmutz', const {}, 'Kontakt erfasst.')),
        ]),
    ]);
  }
}
