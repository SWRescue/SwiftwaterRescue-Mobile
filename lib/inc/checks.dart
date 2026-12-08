// Checklisten für Material und Fahrzeuge in der nativen Einsatz-App (Issue #248, Gegenstück zu chkCard/chkOpen in web/checks.js).
// st.checks (Server chkState): list = Einträge der eigenen Person (alle, Spezialrolle) und der Fahrzeuge, more = weitere Fahrzeuge passender Arten.
// Jede Änderung geht sofort an incident/check; die Antwort ist der aktualisierte Eintrag. Listen ohne Einsatz (nach Einsatzende, periodisch)
// füllt man unter «Meine Einsätze» in der Verwaltung (WebView) aus.
import 'package:flutter/material.dart' hide Text;
import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';

J? chkState(IncStore s) => s.inc != null && s.feat('check') && s.st?['checks'] is Map ? jm(s.st!['checks']) : null;
int _open(J e) => jl(e['defects']).where((d) => d['fixed_at'] == null).length;
String chkStand(J e) => e['done_at'] != null ? '✓ ${tr('erledigt')}' : '${ji(e['n']) ?? 0}/${ji(e['total']) ?? 0}';

/// Karte «Checklisten» im Register «Einsatz»
Widget? chkCard(BuildContext c, IncStore s) {
  final C = chkState(s);
  if (C == null) return null;
  final l = jl(C['list']), more = jl(C['more']);
  if (l.isEmpty && more.isEmpty) return null;
  final open = l.where((e) => e['done_at'] == null).length;
  return MCard(title: open > 0 ? 'Checklisten ($open offen)' : 'Checklisten', buttons: [
    if (more.isNotEmpty && jb(C['can']))
      OutlinedButton(
          onPressed: () async {
            final opts = [for (final v in more) for (final x in jl(v['lists'])) (ji(x['id'])!, ji(v['veh_id'])!, '${js(v['name'])} – ${js(x['name'])} (${tr(js(x['phase_name']))})')];
            final k = await showDialog<int>(
                context: c,
                builder: (d) => SimpleDialog(title: const Text('Checkliste eines weiteren Fahrzeugs'), children: [
                      for (var i = 0; i < opts.length; i++) SimpleDialogOption(onPressed: () => Navigator.pop(d, i), child: Text(opts[i].$3)),
                    ]));
            if (k == null || !c.mounted) return;
            try {
              final r = await s.api.call('incident/check', body: {'list_id': opts[k].$1, 'veh_id': opts[k].$2});
              if (c.mounted) await chkOpen(c, s, jm(r['item']));
            } catch (e) {
              s.fail(e);
            }
          },
          child: const Text('Weiteres Fahrzeug')),
  ], children: [
    if (l.isEmpty) const Mut('Für dich und dein Fahrzeug gibt es keine Checkliste.'),
    for (final e in l)
      Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(js(e['veh']).isNotEmpty ? '${js(e['name'])} · ${js(e['veh'])}' : js(e['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
              Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Chip2(chkStand(e), color: e['done_at'] != null ? const Color(0xFF2E7D32) : null),
                if (_open(e) > 0) Chip2('⚠ ${_open(e)} ${_open(e) == 1 ? tr('Mangel') : tr('Mängel')}', color: const Color(0xFFD9822B)),
                Mut(js(e['phase_name']), size: 12),
              ]),
            ])),
            smallBtn(e['done_at'] != null ? 'Ansehen' : 'Ausfüllen', () => chkOpen(c, s, e)),
          ])),
    const Padding(padding: EdgeInsets.only(top: 4), child: Mut('Jede Änderung wird sofort gespeichert. Listen «nach Einsatzende» bleiben danach unter «Meine Einsätze», bis sie erledigt sind.', size: 12)),
  ]);
}

/// Dialog zum Ausfüllen (wie chkOpen im Web): Häkchen, Zahl und Text speichern sofort, Mängel mit Bemerkung, «Erledigt» bzw. «Wieder öffnen»
Future<void> chkOpen(BuildContext c, IncStore s, J e0) async {
  var e = e0;
  var busy = false;
  await showDialog<void>(
      context: c,
      builder: (d) => StatefulBuilder(builder: (d2, ss) {
            Future<bool> send(J b) async {
              if (busy) return false;
              ss(() => busy = true);
              try {
                final r = await s.api.call('incident/check', body: {'list_id': e['list_id'], 'veh_id': e['veh_id'], ...b});
                e = jm(r['item']);
                s.poll();
                return true;
              } catch (x) {
                s.fail(x);
                return false;
              } finally {
                if (d2.mounted) ss(() => busy = false);
              }
            }

            final done = e['done_at'] != null, vals = jm(e['vals']), defs = jl(e['defects']), items = jl(e['items']);
            Widget item(J x) {
              final id = ji(x['id']), k = js(x['k']), v = vals['$id'], ds = defs.where((m) => ji(m['item_id']) == id).toList();
              final has = v != null && v != '' && v != false;
              return Container(
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                  decoration: BoxDecoration(
                      border: Border(left: BorderSide(width: 3, color: ds.isNotEmpty ? const Color(0xFFD9822B) : has ? const Color(0xFF2E7D32) : Theme.of(d2).dividerColor)),
                      borderRadius: BorderRadius.circular(4)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      if (k == 'chk')
                        Checkbox(value: v == true, onChanged: done || busy ? null : (b) => send({'item': id, 'v': b == true})),
                      Expanded(
                          child: k == 'chk'
                              ? Text(js(x['t']))
                              : InkWell(
                                  onTap: done || busy
                                      ? null
                                      : () async {
                                          final r = await inputDlg(d2, js(x['t']),
                                              value: v == null ? '' : '$v', type: k == 'num' ? const TextInputType.numberWithOptions(decimal: true, signed: true) : null, ok: 'Speichern');
                                          if (r != null) await send({'item': id, 'v': k == 'num' ? r.trim().replaceAll(',', '.') : r.trim()});
                                        },
                                  child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(js(x['t'])),
                                        Text(v == null ? tr(k == 'num' ? 'Zahl eingeben …' : 'Text eingeben …') : '$v',
                                            style: TextStyle(fontWeight: v == null ? FontWeight.normal : FontWeight.w600, color: v == null ? Theme.of(d2).colorScheme.onSurfaceVariant : null)),
                                      ])))),
                      if (!done)
                        IconButton(
                            tooltip: tr('Mangel melden'),
                            icon: const Icon(Icons.report_problem_outlined, size: 20),
                            onPressed: busy
                                ? null
                                : () async {
                                    final t = TextEditingController();
                                    var rel = false;
                                    final ok = await formDlg(
                                        d2,
                                        'Mangel melden',
                                        (_, fs) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                              Mut(js(x['t'])),
                                              TextField(controller: t, autofocus: true, maxLines: 3, minLines: 1, decoration: InputDecoration(labelText: tr('Beschreibung'))),
                                              if (e['veh_id'] != null)
                                                SwitchListTile(
                                                    contentPadding: EdgeInsets.zero,
                                                    value: rel,
                                                    onChanged: (b) => fs(() => rel = b),
                                                    title: const Text('Einsatzrelevant (im Einsatz beim Fahrzeug anzeigen)')),
                                            ]),
                                        ok: 'Melden',
                                        valid: () => t.text.trim().isNotEmpty);
                                    if (ok) await send({'defect': {'item': id, 'note': t.text.trim(), 'rel': rel ? 1 : 0}});
                                  }),
                    ]),
                    for (final m in ds)
                      Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 2),
                          child: Row(children: [
                            Expanded(
                                child: Text('⚠ ${js(m['note'])}${jb(m['rel']) ? ' · ${tr('einsatzrelevant')}' : ''}${m['fixed_at'] != null ? ' (${tr('behoben')})' : ''}',
                                    style: const TextStyle(color: Color(0xFFD9822B), fontSize: 13))),
                            if (!done && m['fixed_at'] == null)
                              TextButton(
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          if (await confirmDlg(d2, tr('Der Eintrag wird entfernt.'), title: 'Mangel zurückziehen?', ok: 'Zurückziehen')) await send({'undefect': ji(m['id'])});
                                        },
                                  child: const Text('Zurückziehen')),
                          ])),
                  ]));
            }

            final n = ji(e['n']) ?? 0, total = ji(e['total']) ?? 0;
            return AlertDialog(
                title: Text(js(e['name'])),
                scrollable: true,
                content: SizedBox(
                    width: 460,
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (js(e['veh']).isNotEmpty) Mut('${tr('Fahrzeug')} ${js(e['veh'])} · ${tr('gemeinsam für alle')}'),
                      if (js(e['descr']).isNotEmpty) Mut(js(e['descr'])),
                      for (final x in items) item(x),
                      Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Mut(done
                              ? '$n ${tr('von')} $total ${tr('Punkten')} · ${tr('erledigt')} ${fmtDT(jn(e['done_at']))}${js(e['done_by']).isNotEmpty ? ' · ${js(e['done_by'])}' : ''}'
                              : '$n ${tr('von')} $total ${tr('Punkten')} · ${tr('jede Änderung wird sofort gespeichert')}')),
                    ])),
                actions: [
                  if (done)
                    TextButton(onPressed: busy ? null : () => send({'done': 0}), child: const Text('Wieder öffnen')),
                  TextButton(onPressed: () => Navigator.pop(d), child: const Text('Schliessen')),
                  if (!done)
                    FilledButton(
                        onPressed: busy
                            ? null
                            : () async {
                                final miss = total - n;
                                if (miss > 0 &&
                                    !await confirmDlg(d2, miss == 1 ? tr('Ein Punkt ist noch offen.') : '$miss ${tr('Punkte sind noch offen.')}', title: 'Checkliste als erledigt markieren?', ok: 'Erledigt')) {
                                  return;
                                }
                                if (await send({'done': 1}) && d.mounted) Navigator.pop(d);
                              },
                        child: const Text('Erledigt')),
                ]);
          }));
}
