// Statusmeldungen und Eintreffzeit in der nativen Einsatz-App (Issue #306, Gegenstück zu web/einsatz/status.js).
// st.status (Server stState): list = Status des Einsatztyps (code, name, color, sys, avail, pick), p = je user_id {st, at, auto, eta, eta_src, tgt {k, name, lat, lon}, next}, r = Radien, warn.
// Die Automatik (Ziel erreicht, Eintreffzeit) läuft auf dem Server mit den Standortmeldungen; hier wird nur angezeigt und gemeldet.
import 'dart:math' as math;
import 'package:flutter/material.dart' hide Text;
import 'abloesung.dart';
import 'ctx.dart';
import 'einsatzmenue.dart' show statuswahl;
import 'store.dart';
import 'uebergabe.dart' show fueVerlassen;
import 'util.dart';
import '../i18n.dart';
import '../disp.dart';

const _stOff = ['travel', 'base', 'nopos', 'lost', 'relieved']; // zählen nicht als «vor Ort»
bool stByRole = false; // Fenster «Einsatzkräfte»: nach Spezialrolle statt nach Status gruppieren

J? stState(IncStore s) => s.inc != null && s.feat('status') && s.st?['status'] is Map ? jm(s.st!['status']) : null;
bool stOn(IncStore s) => stState(s) != null;
List<J> stList(IncStore s) => jl(stState(s)?['list']);
J? stDef(IncStore s, dynamic code) => code == null ? null : stList(s).where((x) => x['code'] == code).firstOrNull;
J? stOf(IncStore s, dynamic uid) {
  final p = stState(s)?['p'];
  return uid == null || p is! Map || p['$uid'] is! Map ? null : jm(p['$uid']);
}

String? stSysU(IncStore s, dynamic uid) => js(stDef(s, stOf(s, uid)?['st'])?['sys']).isEmpty ? null : js(stDef(s, stOf(s, uid)?['st'])?['sys']);
double _now(IncStore s) => DateTime.now().millisecondsSinceEpoch / 1000 + s.wtSkew;
bool stGrp(IncStore s) => stOn(s) && !stByRole;

/// Eintreffzeit als Text («~12 min»), von Hand gemeldet mit «gemeldet»
String stEta(IncStore s, J? x) {
  final e = jn(x?['eta']);
  if (e == null) return '';
  final m = ((e - _now(s)) / 60).round();
  return '${x!['eta_src'] == 'manual' ? '${tr('gemeldet')} ' : ''}${m <= 0 ? tr('jetzt') : '~$m min'}';
}

/// «Unterwegs → PLS, ~12 min»
String stTxt(IncStore s, J? x) {
  final d = stDef(s, x?['st']);
  if (d == null) return '';
  final sys = js(d['sys']), tgt = x!['tgt'] is Map ? js(jm(x['tgt'])['name']) : '';
  return '${tr(js(d['name']))}${sys == 'travel' && tgt.isNotEmpty ? ' → $tgt' : ''}${sys == 'base' && js(x['next']).isNotEmpty ? ' (${tr('danach')} ${js(x['next'])})' : ''}'
      '${(sys == 'travel' || sys == 'lost') && x['eta'] != null ? ', ${stEta(s, x)}' : ''}';
}

Widget _dot(Color c, {double size = 10, bool warn = false}) => Container(
    width: size, height: size, decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: warn ? const Color(0xFFFF9F1C) : Colors.white, width: warn ? 2 : 1.5)));

/// Zeile bei der Person (Fenster «Einsatzkräfte», Personeninfo)
Widget? stLine(IncStore s, J p) {
  if (!stOn(s) || p['ext'] != null || p['jk'] != null) return null;
  final x = stOf(s, p['user_id']), d = stDef(s, x?['st']);
  if (d == null) return null;
  final warn = d['sys'] == 'lost' && s.canManage;
  return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(children: [
        _dot(hexColor(d['color']), warn: warn),
        const SizedBox(width: 5),
        Expanded(
            child: Text('${stTxt(s, x)}${jb(x!['auto']) ? '' : ' · ${tr('gemeldet')} ${fmtT(jn(x['at']))}'}',
                style: TextStyle(fontSize: 12, color: warn ? const Color(0xFFFFB35C) : null, fontWeight: warn ? FontWeight.bold : null))),
      ]));
}

/// Knopf der Einsatzleitung: Status oder Ziel einer anderen Person ändern
Widget? stBtn(BuildContext c, IncStore s, MapCtl map, J p) {
  if (!stOn(s) || p['ext'] != null || p['jk'] != null || !s.canManage || ji(p['user_id']) == s.uid || p['left_at'] != null || p['mode'] == 'declined') return null;
  return smallBtn('Status', () => stDlg(c, s, map, p));
}

/// Punkt am Marker in der Statusfarbe (bei Gruppen der erste Status in der Reihenfolge der Liste)
Widget? stMk(IncStore s, List<J> items) {
  if (!stOn(s)) return null;
  final l = stList(s);
  final ds = items.where((p) => p['ext'] == null && p['jk'] == null).map((p) => stDef(s, stOf(s, p['user_id'])?['st'])).whereType<J>().toList();
  if (ds.isEmpty) return null;
  final d = ds.reduce((a, b) => l.indexOf(b) < l.indexOf(a) ? b : a);
  return IgnorePointer(child: _dot(hexColor(d['color']), size: 13, warn: d['sys'] == 'lost' && s.canManage));
}

/// Marker mit Statuspunkt oben rechts (der Marker bleibt 40 × 40)
Widget stWrap(Widget mk, Widget? dot) =>
    dot == null ? mk : Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [mk, Positioned(top: -2, right: -2, child: dot)]);

/// Zähler: «8 vor Ort (5 verfügbar) · 3 unterwegs (nächste ~4 min)»; nur Einrückoptionen, die zählen
String stSum(IncStore s, {bool short = false}) {
  if (!stOn(s)) return '';
  var site = 0, avail = 0, travel = 0, lost = 0;
  double? next;
  for (final p in s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined' && jb(s.modeOf(js(p['mode']))['counts']))) {
    final x = stOf(s, p['user_id']), d = stDef(s, x?['st']);
    if (d == null) continue;
    final sys = js(d['sys']);
    if (sys == 'travel' || sys == 'base' || sys == 'lost') {
      travel++;
      if (sys == 'lost') lost++;
      final e = jn(x!['eta']);
      if (e != null && (next == null || e < next)) next = e.toDouble();
    } else if (!_stOff.contains(sys)) {
      site++;
      if (jb(d['avail'])) avail++;
    }
  }
  final nx = next != null ? math.max(0, ((next - _now(s)) / 60).round()) : null;
  return '$site ${tr('vor Ort')}${!short && avail != site ? ' ($avail ${tr('verfügbar')})' : ''} · $travel ${tr('unterwegs')}'
      '${nx != null ? ' (${short ? '' : '${tr('nächste')} '}~$nx min)' : ''}${lost > 0 && s.canManage ? ' · $lost ${tr('Ziel unbekannt')}' : ''}';
}

/// Status setzen (eigener oder, mit uid, durch die Einsatzleitung); «Abgelöst» fragt nach dem Verlassen
Future<void> stSet(BuildContext c, IncStore s, MapCtl map, String code, [int? uid]) async {
  final d = stDef(s, code);
  final r = await s.act('incident/status', {'code': code, 'user_id': ?uid});
  if (r == null || d?['sys'] != 'relieved' || uid != null || !c.mounted) return;
  if (await confirmDlg(c, 'Du bist abgelöst. Mit «Verlassen» erhältst du keine Meldungen dieses Einsatzes mehr und dein Standort wird nicht mehr geteilt.',
      title: 'Einsatz auch verlassen?', ok: 'Verlassen')) {
    if (!c.mounted || !await fueVerlassen(c, s, map)) return;
    s.selfLeft = true;
    if (await s.act('incident/leave') == null) s.selfLeft = false;
    if (s.manualPos != null) s.setManual(null);
  }
}

/// Einsatzleitung: Status und Ziel einer Person (Ziel: PLS, Posten gemäss Einsatzkonzept, Markierung, fester Standort, Punkt auf der Karte)
Future<void> stDlg(BuildContext c, IncStore s, MapCtl map, J p) async {
  final uid = ji(p['user_id']), x = stOf(s, uid) ?? {}, name = js(p['name']);
  final tg = x['tgt'] is Map ? js(jm(x['tgt'])['name']) : '';
  final picks = stList(s).where((d) => jb(d['pick'])).toList();
  var code = js(x['st']).isEmpty && picks.isNotEmpty ? js(picks.first['code']) : js(x['st']);
  var tgt = '';
  final opts = <(String, String)>[
    ('', '– ${tr('unverändert')}${tg.isNotEmpty ? ' ($tg)' : ''} –'),
    // «pls» führt zum Einsatzort, ohne ihn zur LS; «ls» immer zur LS
    if (llOf(s.ort) != null) ('pls', tr('Einsatzort')),
    if (s.inc?['lat'] != null) (llOf(s.ort) != null ? 'ls' : 'pls', '{LS}'),
    if (s.feat('cc')) ('cc', tr('Posten gemäss Einsatzkonzept')),
    for (final q in s.pois.where((q) => q['kind'] != 'line' && q['lat'] != null)) ('poi:${q['id']}', js(q['name']).isEmpty ? tr('Markierung') : js(q['name'])),
    for (final q in s.places.where((q) => q['lat'] != null)) ('place:${q['id']}', js(q['name'])),
    ('pt', tr('Punkt auf der Karte wählen …')),
    if (tg.isNotEmpty) ('none', tr('Kein Ziel')),
  ];
  final ok = await showDialog<bool>(
      context: c,
      builder: (d) => StatefulBuilder(
          builder: (d, set) => AlertDialog(
                  title: Text('Status von $name'),
                  content: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    DropdownButtonFormField<String>(
                        initialValue: picks.any((q) => q['code'] == code) ? code : null,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('Status')),
                        items: [for (final q in picks) DropdownMenuItem(value: js(q['code']), child: Text(js(q['name'])))],
                        onChanged: (v) => set(() => code = v ?? code)),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                        initialValue: tgt,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: tr('Neues Ziel')),
                        items: [for (final o in opts) DropdownMenuItem(value: o.$1, child: Text(o.$2, overflow: TextOverflow.ellipsis))],
                        onChanged: (v) => set(() => tgt = v ?? '')),
                    const SizedBox(height: 8),
                    Mut('Ein neues Ziel setzt «Unterwegs» mit Eintreffzeit; $name erhält eine Nachricht mit der Markierung.', size: 12),
                  ])),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(d), child: const Text('Abbrechen')),
                    FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Übernehmen')),
                  ])));
  if (ok != true) return;
  if (tgt.isNotEmpty) {
    final parts = tgt.split(':');
    final b = <String, dynamic>{'user_id': uid, 'kind': parts[0], if (parts.length > 1) 'id': int.tryParse(parts[1])};
    if (parts[0] == 'pt') {
      map.closeMenu();
      final q = await map.pickPoint('Tippe auf die Karte, um das Ziel von «$name» zu setzen.');
      if (q == null) return;
      b.addAll({'lat': q.latitude, 'lon': q.longitude, 'name': tr('Kartenpunkt')});
    }
    await s.act('incident/status/target', b);
  } else if (code != js(x['st'])) {
    await s.act('incident/status', {'code': code, 'user_id': uid});
  }
}

/// Navigationsabsprung (Knopf 🧭): Punkt als eigenes Ziel, ohne zu warten
void stNav(IncStore s, double lat, double lon, String name) {
  final m = s.st?['me'];
  if (!stOn(s) || m is! Map || m['left_at'] != null || m['mode'] == 'declined') return;
  s.api.call('incident/status/nav', body: {'lat': lat, 'lon': lon, 'name': name}).then((_) => s.poll()).catchError((_) {});
}

/// Ortung nicht freigegeben: Status «Kein Standort» (nur solange er automatisch ist)
void stNoPos(IncStore s) {
  final m = s.st?['me'];
  if (!stOn(s) || m is! Map || m['left_at'] != null || m['mode'] == 'declined') return;
  final sys = stSysU(s, s.uid);
  if (sys == 'travel' || sys == 'lost') s.api.call('incident/status/nopos', body: {}).then((_) => s.poll()).catchError((_) {});
}

/// Gruppen im Fenster «Einsatzkräfte» nach Status (Reihenfolge der Liste), ohne Status zuletzt
List<(J?, List<J>)> stGroups(IncStore s, List<J> l) {
  int cmp(J a, J b) => js(a['name']).toLowerCase().compareTo(js(b['name']).toLowerCase());
  final g = <(J?, List<J>)>[
    for (final d in stList(s)) (d, l.where((p) => stOf(s, p['user_id'])?['st'] == d['code']).toList()..sort(cmp)),
    (null, l.where((p) => stDef(s, stOf(s, p['user_id'])?['st']) == null).toList()..sort(cmp)),
  ];
  return g.where((x) => x.$2.isNotEmpty).toList();
}

/// Karte «Mein Status» im Reiter «Ich» (stCard)
class StCard extends StatefulWidget {
  const StCard(this.s, this.map, {super.key, this.abloesung = true});
  final IncStore s;
  final MapCtl map;
  final bool abloesung; // im Menü steht die Ablösung unter «Meine Teilnahme»
  @override
  State<StCard> createState() => _StCardState();
}

class _StCardState extends State<StCard> {
  final _em = TextEditingController();
  bool _andere = false;
  @override
  void dispose() {
    _em.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final s = widget.s, m = s.st?['me'];
    final joined = m is Map && m['left_at'] == null && m['mode'] != 'declined';
    if (!stOn(s) || (!joined && !s.canManage)) return const SizedBox.shrink();
    final x = joined ? stOf(s, s.uid) : null, d = stDef(s, x?['st']);
    final tg = x?['tgt'] is Map ? jm(x!['tgt']) : null;
    final manual = joined && (!s.shares(js(m['mode'])) || d?['sys'] == 'nopos');
    final w = statuswahl(d, stList(s).where((q) => jb(q['pick'])).toList(), automatisch: jb(x?['auto']));
    Widget knopf(J q) => OutlinedButton(
        key: Key('status-${js(q['code'])}'),
        style: OutlinedButton.styleFrom(side: BorderSide(color: hexColor(q['color']), width: 1.5), visualDensity: Disp.i.kompakt),
        onPressed: () {
          setState(() => _andere = false);
          stSet(c, s, widget.map, js(q['code']));
        },
        child: Text(js(q['name'])));
    return MCard(title: 'Mein Status', children: [
      if (joined) ...[
        Row(children: [
          Container(width: 6, height: 26, margin: const EdgeInsets.only(right: 8), decoration: BoxDecoration(color: d == null ? null : hexColor(d['color']), borderRadius: BorderRadius.circular(3))),
          Expanded(child: Text(d == null ? '–' : js(d['name']), key: const Key('mein-status'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18))),
          if (jb(x?['auto'])) const Mut('automatisch', size: 12),
        ]),
        if (tg != null)
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(children: [
                Expanded(child: Text('→ ${js(tg['name'])}${js(x!['next']).isNotEmpty ? ' (${tr('danach')} ${js(x['next'])})' : ''}', style: const TextStyle(fontWeight: FontWeight.w600))),
                if (!_andere) ?navBtn(s, tg['lat'], tg['lon'], js(tg['name']), label: 'Zum Ziel'),
              ])),
        if (x?['eta'] != null) Mut([stEta(s, x), if (jb(x?['eta_ohne'])) tr('Sperren nicht berücksichtigt')].join(' · ')),
        const SizedBox(height: 6),
        if (w.ausWasser case final J ort)
          Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: FilledButton(key: const Key('aus-dem-wasser'), onPressed: () => stSet(c, s, widget.map, js(ort['code'])), child: const Text('Aus dem Wasser'))),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final q in w.direkt) knopf(q),
          if (w.andere.isNotEmpty || tg != null)
            OutlinedButton.icon(
                key: const Key('status-andere'),
                style: OutlinedButton.styleFrom(visualDensity: Disp.i.kompakt),
                onPressed: () => setState(() => _andere = !_andere),
                iconAlignment: IconAlignment.end,
                icon: Icon(_andere ? Icons.expand_less : Icons.expand_more, size: 18),
                label: const Text('Andere')),
        ]),
        if (_andere)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final q in w.andere) knopf(q),
                if (tg != null) ...[
                  ?navBtn(s, tg['lat'], tg['lon'], js(tg['name']), label: 'Zum Ziel'),
                  OutlinedButton(onPressed: () => s.act('incident/status/target', {'kind': 'none'}), child: const Text('Ziel entfernen')),
                ],
              ])),
        if (manual)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(children: [
                Expanded(
                    child: TextField(
                        controller: _em,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: tr('Eintreffen in (Minuten)'), isDense: true))),
                const SizedBox(width: 8),
                OutlinedButton(
                    onPressed: () {
                      final v = int.tryParse(_em.text.trim());
                      if (v == null || v < 1 || v > 600) {
                        s.toast('Minuten eingeben (1 bis 600).', 'info');
                        return;
                      }
                      final nopos = stList(s).where((l) => l['sys'] == 'nopos').firstOrNull;
                      s.act('incident/status', {'code': x?['st'] ?? nopos?['code'], 'eta_min': v});
                      _em.clear();
                    },
                    child: const Text('Melden')),
              ])),
      ],
      if (widget.abloesung && joined && ablAn(s)) Padding(padding: const EdgeInsets.only(top: 8), child: MeineAbloesung(s)), // SWRescue/SwiftwaterRescue#216
      if (s.canManage) Padding(padding: const EdgeInsets.only(top: 6), child: Mut('${stSum(s)}. ${tr('Status und Ziel anderer änderst du im Fenster «Einsatzkräfte» (Knopf «Status»).')}', size: 12)),
      if (joined && _andere)
        const Padding(
            padding: EdgeInsets.only(top: 6), child: Mut('«Unterwegs» wechselt beim Ziel automatisch auf «Vor Ort». Mit 🧭 zu einem Ort navigieren setzt diesen als Ziel.', size: 12)),
    ]);
  }
}
