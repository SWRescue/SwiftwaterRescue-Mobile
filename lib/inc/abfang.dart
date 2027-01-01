// Fenster «Abfangplan» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#212, Gegenstück zu abfangplan-fenster.ts der Web-App):
// Stellen flussabwärts der letzten Sichtung mit Ankunft von Person und Team, Ampel und Auftrag. Nur für die Einsatzleitung.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'abfang_calc.dart';
import 'ctx.dart';
import 'rd.dart';
import 'store.dart';
import 'tasks.dart';
import 'util.dart';

const abfAmpelName = {'reicht': 'reicht', 'knapp': 'knapp', 'zuspaet': 'zu spät'};
Color abfColor(String? a) => switch (a) { 'reicht' => const Color(0xFF1B7F3B), 'knapp' => const Color(0xFFFFD23F), 'zuspaet' => const Color(0xFFC62828), _ => const Color(0xFF475569) };
Color abfFg(String? a) => a == 'knapp' ? const Color(0xFF111111) : Colors.white;

/// Reserve abgerundet, Verspätung aufgerundet: nie günstiger als gerechnet
String abfReserveTxt(double reserve) {
  final n = (reserve / 60).floor().abs();
  return reserve < 0 ? 'bis $n min nach der Person' : 'Reserve $n min';
}

/// Entwurf des Auftrags zu einer Stelle: Titel, Ort, Team und Frist (früheste Ankunft der Person)
J? abfDraft(IncStore s, AbfZeile z) {
  final r = s.abfRechnung(), t = s.abfTeil, team = z.team;
  if (r == null || t == null || team == null) return null;
  final p = z.w.s.p;
  String kurz(String x, int n) => x.length > n ? x.substring(0, n) : x;
  return {
    'title': kurz(tr('Posten beziehen: ${z.w.s.name}'), 120),
    'note': kurz(tr('Ort: ${fmtC(p.latitude, p.longitude, s.csys == 'none' ? 'lv95' : s.csys)}'), 500),
    'users': [{'id': team['user_id'], 'name': team['name']}],
    'place': z.w.s.poi ? 'markierung' : 'ohne',
    'poi_id': z.w.s.poi ? z.w.s.id : null,
    'ready': (z.w.frueh / 60).floor() * 60, // auf die Minute abgerundet wie auf dem Server
    'abf': {'sid': z.w.s.id, 'teil': abfPerson(t), 'basis': abfBasis(t, r.tempo, r.hoch, r.abschnitte)},
  };
}

class AbfangPanel extends StatefulWidget {
  const AbfangPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<AbfangPanel> createState() => _AbfangPanelState();
}

class _AbfangPanelState extends State<AbfangPanel> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  Timer? _t;
  bool _vorbei = false;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
      unawaited(s.abfFahrtLaden());
    });
    s.addListener(_laden);
    WidgetsBinding.instance.addPostFrameCallback((_) => _laden());
  }

  @override
  void dispose() {
    _t?.cancel();
    s.removeListener(_laden);
    super.dispose();
  }

  void _laden() => unawaited(s.abfFahrtLaden());

  void _zeigen(AbfStelle x) {
    map.follow(null);
    map.centerOn(x.p);
    if (MediaQuery.sizeOf(context).width < 760) map.openPanel(null); // am Handy deckt das Fenster die Karte ab
  }

  Widget _row(AbfZeile z) {
    final t = Theme.of(context), x = z.w.s, a = z.task, team = z.team, ready = jn(a?['ready']);
    Widget klein(String txt, {bool warn = false}) =>
        Padding(padding: const EdgeInsets.only(top: 3), child: Text(txt, style: TextStyle(fontSize: 12, color: warn ? null : t.colorScheme.onSurfaceVariant, fontWeight: warn ? FontWeight.bold : null)));
    final ppl = s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined' && ji(p['user_id']) != null).toList();
    return Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        clipBehavior: Clip.antiAlias,
        child: Container(
            decoration: BoxDecoration(border: Border(left: BorderSide(color: abfColor(z.ampel), width: 6))),
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              InkWell(
                  onTap: () => _zeigen(x),
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 40),
                      child: Row(children: [
                        Expanded(child: Text(x.name, style: const TextStyle(fontWeight: FontWeight.bold))),
                        const SizedBox(width: 6),
                        Mut(kmT(z.w.meter)),
                        if (z.ampel != null) ...[const SizedBox(width: 8), Chip2(abfAmpelName[z.ampel]!, color: abfColor(z.ampel), fg: abfFg(z.ampel))],
                      ]))),
              Wrap(spacing: 14, children: [
                Text('Person ${fmtHM(z.w.frueh)}–${fmtHM(z.w.spaet)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                if (z.bereit != null) Text('Team ${fmtHM(z.bereit)}', style: const TextStyle(fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 6),
              DropdownButtonFormField<int?>(
                  key: ValueKey('${x.id}|${z.wahl}|${team?['user_id']}'),
                  initialValue: z.wahl == 'hand' ? ji(team?['user_id']) : null,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: trn('Team'), isDense: true),
                  items: [
                    DropdownMenuItem(
                        value: null,
                        child: Text(
                            switch (z.wahl) { 'hand' => 'Vorschlag verwenden', 'auftrag' => 'Beauftragt: ${js(team?['name'])}', 'vorschlag' => 'Vorschlag: ${js(team?['name'])}', _ => 'Team wählen …' },
                            overflow: TextOverflow.ellipsis)),
                    for (final p in ppl) DropdownMenuItem(value: ji(p['user_id']), child: Text(js(p['name']), overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => s.abfSetTeam(x.id, v)),
              if (x.nichtBenutzbar) klein('⚠ Zugang jetzt nicht benutzbar', warn: true),
              if (z.reserve != null) klein('${tr(abfReserveTxt(z.reserve!))} · ${tr(z.fahrzeit ? 'Fahrzeit' : 'Luftlinie')}') else if (team != null) klein('Kein Standort bekannt, die Ankunft lässt sich nicht rechnen.', warn: true),
              if (z.alt) klein('Standort von ${fmtHM(jn(team?['loc_at']))}, die Ankunft ist unsicher.', warn: true),
              if (a != null) klein([js(a['code']), tr(taskStName[a['st']] ?? ''), if (ready != null) tr('Bereit bis ${taskReadyTxt(ready, DateTime.now())}')].join(' · ')),
              if (team != null && z.wahl != 'auftrag' && s.taskOn)
                Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: smallBtn('Auftrag erteilen', () {
                          final d = abfDraft(s, z);
                          if (d != null) taskEdit(context, s, map, null, d);
                        }, primary: z.ampel != 'zuspaet'))),
            ])));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final head = PanelHead('Abfangplan', onClose: () => map.openPanel(null));
        if (s.abf == null) return Column(children: [head, const Padding(padding: EdgeInsets.all(16), child: Mut('Kein laufender Einsatz.'))]);
        final teile = s.area?.parts ?? const [], teil = s.abfTeil, plan = s.abfPlan();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head,
          Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
            if (teile.length > 1 && teil != null)
              DropdownButtonFormField<String>(
                  key: ValueKey('p|${abfPerson(teil)}|${teile.length}'),
                  initialValue: abfPerson(teil),
                  isExpanded: true,
                  decoration: InputDecoration(labelText: trn('Person')),
                  items: [for (final t in teile) DropdownMenuItem(value: abfPerson(t), child: Text(t.label, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) {
                    if (v != null) s.abfSetTeil(v);
                  }),
            for (final a in s.abfWarnungen())
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text('⚠ ${js(a['code'])}: ${js(a['title'])} – ${tr('Die Uhrzeit lässt sich nicht mehr rechnen. Bitte den Auftrag prüfen.')}', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (plan == null)
              for (final z in s.area?.info ?? const <String>[]) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(z))
            else ...[
              if (teil != null) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Mut('{LS} ${fmtHM(teil.t)} · ${fmtSpd(jd(s.inc?['flow_ms']), s.spdU)}')),
              if (plan.stellen.isEmpty)
                const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                        'Flussabwärts gibt es keine vorbereiteten Stellen. In Frage kommen feste Standorte und Posten aus Einsatzkonzepten höchstens 150 m neben dem Gewässer, oberhalb der nächsten Flusssperre.')),
              ...plan.stellen.map(_row),
              if (plan.vorbei.isNotEmpty)
                FoldGroup(title: 'Wahrscheinlich vorbei', count: plan.vorbei.length, open: _vorbei, onToggle: () => setState(() => _vorbei = !_vorbei), children: [Text(plan.vorbei.map((x) => x.name).join(', '))]),
            ],
            const Padding(
                padding: EdgeInsets.only(top: 10),
                child: Mut(
                    'Schätzung. Hängenbleiben am Ufer oder im Kehrwasser ist nicht eingerechnet; die Absuche oberhalb läuft weiter. Fahrt des Teams: Fahrzeit des Routingdiensts, sonst Luftlinie mit Umwegfaktor, dazu die Rüstzeit. Der Vorschlag gilt je Stelle einzeln.',
                    size: 12)),
          ])),
        ]);
      });
}
