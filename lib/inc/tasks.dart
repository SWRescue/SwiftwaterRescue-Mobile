// Fenster «Aufträge» der nativen Einsatz-App (SWRescue/SwiftwaterRescue#117, Gegenstück zur Karte «Aufträge» der Web-App):
// Die Einsatzleitung erteilt Aufträge an Personen, Spezialrollen oder Fahrzeuge, wahlweise mit einem Abschnitt am Gewässer
// oder einer Markierung. Zugewiesene übernehmen, melden «Erledigt» mit Ergebnis oder «Kann nicht». Der Server liefert die
// Aufträge mit incident/state (tasks, task_vehs); Zustand: store_task.dart, Kartenebene: map_page_layers.dart.
import 'package:flutter/material.dart' hide Text;
import 'package:latlong2/latlong.dart';

import 'anfahrt_leitung.dart';
import 'anfahrt_regeln.dart';
import 'ctx.dart';
import 'gefahren.dart' show OrtHinweise;
import 'pois.dart';
import 'rd.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'suchangaben.dart';
import 'suchqualitaet.dart';
import 'util.dart';
import '../i18n.dart';
import '../zustellung.dart';

/// Vorgabe der Farbe eines Auftrags (wie der Server)
const taskColor = '#1f6fd1';
const taskColors = [(taskColor, 'Blau'), ('#ff9f1c', 'Orange'), ('#ff4d2e', 'Rot'), ('#ffd23f', 'Gelb'), ('#35c27a', 'Grün'), ('#c78cff', 'Violett')];
const taskStName = {'open': 'Offen', 'taken': 'Übernommen', 'done': 'Erledigt', 'cancelled': 'Abgebrochen'};
const taskSideName = {'beide': 'beide Ufer', 'links': 'linkes Ufer', 'rechts': 'rechtes Ufer', 'wasser': 'im Wasser', 'alles': 'beide Ufer und Wasser'};
const taskResName = {'keins': 'ohne Angabe', 'nichts': 'Nichts gefunden', 'fund': 'Fund', 'teilweise': 'Nur teilweise abgesucht'};

/// Auftrag läuft: offen oder übernommen
bool taskRuns(J a) => a['st'] == 'open' || a['st'] == 'taken';

/// Laufende Aufträge zuerst (eigene voran, dann nach Nummer), danach die abgeschlossenen, neuste zuerst
({List<J> run, List<J> closed}) taskOrder(List<J> l) {
  int nr(J a) => ji(a['nr']) ?? 0;
  int mine(J a) => jb(a['mine']) ? 1 : 0;
  return (
    run: l.where(taskRuns).toList()..sort((a, b) => mine(b) != mine(a) ? mine(b) - mine(a) : nr(a) - nr(b)),
    closed: l.where((a) => !taskRuns(a)).toList()..sort((a, b) => nr(b) - nr(a)),
  );
}

/// Zeitpunkt zur gewählten Uhrzeit: der nächstgelegene zu [now], damit «00:10» kurz vor Mitternacht morgen meint
DateTime taskReadyAt(int hour, int minute, DateTime now) {
  DateTime day(int d) => DateTime(now.year, now.month, now.day + d, hour, minute);
  return [day(0), day(1), day(-1)].reduce((a, b) => b.difference(now).abs() < a.difference(now).abs() ? b : a);
}

/// Frist als Text: Uhrzeit, an einem anderen Tag mit Datum
String taskReadyTxt(num ts, DateTime now) {
  final d = tsDate(ts);
  return d.year == now.year && d.month == now.month && d.day == now.day ? fmtHM(ts) : fmtDT(ts);
}

/// Eigene Aufträge, die noch niemand übernommen hat (Zähler am Kartenknopf)
List<J> taskMineOpen(List<J> l) => l.where((a) => jb(a['mine']) && a['st'] == 'open').toList();

/// Linie des Abschnitts
List<LatLng> taskLine(J a) => [
      for (final p in (a['line'] as List? ?? const []))
        if (p is List && p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

/// Mitte der Linie nach Länge (Kürzel auf der Karte)
LatLng? taskMid(List<LatLng> l) {
  if (l.isEmpty) return null;
  var tot = 0.0;
  for (var i = 1; i < l.length; i++) {
    tot += geoDist(l[i - 1], l[i]);
  }
  var d = tot / 2;
  for (var i = 1; i < l.length; i++) {
    final x = geoDist(l[i - 1], l[i]);
    if (x >= d && x > 0) {
      final f = d / x;
      return LatLng(l[i - 1].latitude + (l[i].latitude - l[i - 1].latitude) * f, l[i - 1].longitude + (l[i].longitude - l[i - 1].longitude) * f);
    }
    d -= x;
  }
  return l.last;
}

/// Laufender Auftrag je Person für das Fenster «Einsatzkräfte»: übernommene vor offenen. Zuweisungen über ein Fahrzeug
/// kennt nur der Server; sie erscheinen bei der Person, sobald sie übernommen hat.
Map<int, J> taskByUser(List<J> l, List<J> participants) {
  final r = <int, J>{};
  final run = l.where(taskRuns).toList()..sort((a, b) => (ji(a['nr']) ?? 0) - (ji(b['nr']) ?? 0));
  for (final a in run) {
    final u = ji(jm(a['taken_by'])['id']);
    if (u != null) r.putIfAbsent(u, () => a);
  }
  for (final a in run.where((a) => a['st'] == 'open')) {
    final roles = (a['roles'] as List? ?? const []).map(ji).toSet();
    for (final u in [
      ...jl(a['users']).map((p) => ji(p['id'])),
      ...participants.where((p) => p['left_at'] == null && p['role_id'] != null && roles.contains(ji(p['role_id']))).map((p) => ji(p['user_id'])),
    ]) {
      if (u != null) r.putIfAbsent(u, () => a);
    }
  }
  return r;
}

/// Zeile im Fenster «Einsatzkräfte»: «Auftrag A4» bzw. «Auftrag A4 (offen)»
String? taskOfPerson(IncStore s, J p) {
  if (!s.taskOn) return null;
  final a = taskByUser(s.tasks, s.participants)[ji(p['user_id'])];
  if (a == null) return null;
  return a['st'] == 'taken' ? 'Auftrag ${js(a['code'])}' : 'Auftrag ${js(a['code'])} (offen)';
}

/// Empfänger als Text: Personen, Spezialrollen, Fahrzeuge
String taskTo(IncStore s, J a) => [
      ...jl(a['users']).map((p) => js(p['name'])),
      for (final r in (a['roles'] as List? ?? const [])) js(s.roleOf(r)?['name']),
      for (final v in (a['vehs'] as List? ?? const [])) js(s.taskVehs.where((x) => ji(x['id']) == ji(v)).firstOrNull?['name']),
    ].where((x) => x.isNotEmpty).join(', ');

J? _poiOf(IncStore s, dynamic id) => id == null ? null : s.pois.where((p) => ji(p['id']) == ji(id)).firstOrNull;

List<LatLng> _poiLl(J p) {
  final ll = llOf(p);
  return ll != null ? [ll] : poiPts(p);
}

/// Einsatzstellen des Auftrags in der Reihenfolge der Abarbeitung (SWRescue/SwiftwaterRescue#248)
List<J> taskStellen(IncStore s, J a) {
  final alle = s.stellen;
  return [for (final id in (a['sites'] as List? ?? const [])) ?alle.where((x) => x['id'] == id).firstOrNull];
}

/// Kontrollgebiet des Auftrags
J? taskGebiet(IncStore s, J a) => a['area'] == null ? null : s.kontrollgebiete.where((g) => g['id'] == a['area']).firstOrNull;

/// Punkte des Orts eines Auftrags: Abschnitt bzw. Markierung, leer ohne Ort
/// Orte für die Hinweise auf Gefahren, Wasser und Sperren (SWRescue/SwiftwaterRescue#248): je Stelle ein Punkt, sonst Strecke oder Gebiet
List<({List<LatLng> punkte, bool gebiet})> taskOrte(IncStore s, J a) => a['place'] == 'stellen'
    ? [for (final x in taskStellen(s, a)) (punkte: [?punktVon(x)], gebiet: false)]
    : [(punkte: taskPts(s, a), gebiet: a['place'] == 'kontrolle')];

List<LatLng> taskPts(IncStore s, J a) {
  if (a['place'] == 'abschnitt') return taskLine(a);
  if (a['place'] == 'kontrolle') return punkteVon(taskGebiet(s, a)?['flaeche']);
  if (a['place'] == 'stellen') {
    // Erledigte Stellen fallen weg: Die Navigation führt zur nächsten offenen
    final l = taskStellen(s, a), offen = l.where(stelleLaeuft);
    return [for (final x in offen.isEmpty ? l : offen) ?punktVon(x)];
  }
  final p = a['place'] == 'markierung' ? _poiOf(s, a['poi_id']) : null;
  return p == null ? const [] : _poiLl(p);
}

/// Wohin die Navigation führt: zum Treffpunkt, sonst zum ersten Punkt des Orts
({LatLng p, String name})? taskZiel(IncStore s, J a) {
  final code = 'Auftrag ${js(a['code'])}', m = a['meet'] is Map ? jm(a['meet']) : null, p = llOf(m);
  if (p != null) return (p: p, name: js(m!['name']).isEmpty ? code : js(m['name']));
  final pts = taskPts(s, a);
  return pts.isEmpty ? null : (p: pts.first, name: code);
}

/// Ort des Auftrags als Text
String taskPlaceTxt(IncStore s, J a) {
  if (a['place'] == 'abschnitt') {
    final len = jd(a['len']);
    return ['Abschnitt am Gewässer', if (len != null) kmT(len), tr(taskSideName[a['side']] ?? 'beide Ufer')].join(' · ');
  }
  if (a['place'] == 'markierung') {
    final p = _poiOf(s, a['poi_id']);
    return p == null ? 'Markierung' : '${poiKindName(p)} «${js(p['name'])}»';
  }
  if (a['place'] == 'kontrolle') {
    final g = taskGebiet(s, a);
    return g == null ? 'Kontrollgebiet' : [js(g['kuerzel']), js(g['name'])].where((x) => x.isNotEmpty).join(' ');
  }
  if (a['place'] == 'stellen') return [for (final x in taskStellen(s, a)) '${js(x['kuerzel'])} ${stellenName(x, s.csys)}'].join(' → ');
  return '';
}

/// Entwurf eines Auftrags: bleibt bestehen, solange Anfang und Ende des Abschnitts auf der Karte gewählt werden
class _Draft {
  _Draft(J? a)
      : id = a?['id'],
        title = TextEditingController(text: js(a?['title'])),
        note = TextEditingController(text: js(a?['note'])),
        color = js(a?['color']).isEmpty ? taskColor : js(a!['color']).toLowerCase(),
        place = a == null ? 'ohne' : js(a['place']),
        line = a == null ? [] : taskLine(a),
        len = jd(a?['len']),
        side = js(a?['side']).isEmpty ? 'beide' : js(a!['side']),
        sweep = a == null || a['place'] != 'abschnitt' || jb(a['sweep']),
        poi = ji(a?['poi_id']),
        area = a?['area'] as String?,
        sites = [for (final x in (a?['sites'] as List? ?? const [])) '$x'],
        ready = jn(a?['ready']),
        ready0 = a?['id'] == null ? null : jn(a?['ready']),
        abf = a?['abf'] is Map ? jm(a!['abf']) : null,
        meet = a?['meet'] is Map ? llOf(jm(a!['meet'])) : null,
        meetName = TextEditingController(text: a?['meet'] is Map ? js(jm(a!['meet'])['name']) : ''),
        meet0 = a?['meet'] is Map ? (llOf(jm(a!['meet'])), js(jm(a['meet'])['name'])) : (null, ''),
        users = {...jl(a?['users']).map((p) => ji(p['id'])).whereType<int>()},
        roles = {...(a?['roles'] as List? ?? const []).map(ji).whereType<int>()},
        vehs = {...(a?['vehs'] as List? ?? const []).map(ji).whereType<int>()};
  final dynamic id;
  final TextEditingController title, note;
  String color, place, side;
  List<LatLng> line;
  double? len;
  bool sweep;
  int? poi;
  String? area; // Kontrollgebiet
  final List<String> sites; // Einsatzstellen in der Reihenfolge der Abarbeitung
  num? ready; // Bereit bis (Sekunden), null = ohne Frist
  J? abf; // Verknüpfung mit dem Abfangplan; von Hand geändert gilt sie nicht mehr
  LatLng? meet; // Treffpunkt: dorthin führt die Navigation, null = zum Ort des Auftrags
  final TextEditingController meetName;
  final (LatLng?, String) meet0; // beim Öffnen: Nur eine Änderung geht an den Server
  final num? ready0; // Frist beim Öffnen: Nur eine geänderte geht an den Server
  final Set<int> users, roles, vehs;

  String? get missing => title.text.trim().isEmpty
      ? 'Der Auftrag braucht einen Titel.'
      : users.isEmpty && roles.isEmpty && vehs.isEmpty
          ? 'Wähle mindestens eine Person, eine Spezialrolle oder ein Fahrzeug.'
          : place == 'abschnitt' && line.length < 2
              ? 'Wähle Anfang und Ende des Abschnitts auf der Karte.'
              : place == 'markierung' && poi == null
                  ? 'Wähle eine Markierung.'
                  : place == 'stellen' && sites.isEmpty
                      ? 'Wähle mindestens eine Einsatzstelle.'
                      : place == 'kontrolle' && area == null
                          ? 'Wähle ein Kontrollgebiet.'
                          : null;

  J body() => {
        'id': ?id,
        'title': title.text.trim(),
        'note': note.text.trim(),
        'color': color,
        'place': place,
        'poi_id': place == 'markierung' ? poi : null,
        if (place == 'stellen') 'sites': sites,
        if (place == 'kontrolle') 'area': area,
        'line': place == 'abschnitt' ? [for (final p in line) [double.parse(p.latitude.toStringAsFixed(7)), double.parse(p.longitude.toStringAsFixed(7))]] : null,
        'len': place == 'abschnitt' ? len : null,
        'side': place == 'abschnitt' ? side : null,
        'sweep': place == 'abschnitt' && sweep ? 1 : 0,
        'users': users.toList(),
        'roles': roles.toList(),
        'vehs': vehs.toList(),
        if (ready != ready0) 'ready': ready,
        if (ready != ready0 && ready != null && abf != null) 'abf': abf,
        if ((meet, meet == null ? '' : meetName.text.trim()) != meet0)
          'meet': meet == null ? null : {'lat': double.parse(meet!.latitude.toStringAsFixed(7)), 'lon': double.parse(meet!.longitude.toStringAsFixed(7)), 'name': meetName.text.trim()},
      };
}

/// Auftrag erteilen (a == null) bzw. ändern; nur die Einsatzleitung. Für den Abschnitt schliesst das Formular, bis Anfang
/// und Ende auf der Karte gewählt sind, und öffnet danach wieder mit denselben Angaben.
/// pre: vorbereiteter Entwurf eines neuen Auftrags (Abfangplan, Pendenzen); zurueck: Fenster nach dem Abbrechen eines solchen Entwurfs
Future<void> taskEdit(BuildContext c, IncStore s, MapCtl map, [J? a, J? pre, String zurueck = 'abf']) async {
  final d = _Draft(a ?? pre);
  final ppl = s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined' && ji(p['user_id']) != null).toList();
  final pois = s.pois.where((p) => p['removed'] != 1 && p['removed'] != true).toList();
  final stellen = s.stellen.where((x) => stelleLaeuft(x) || d.sites.contains(x['id'])).toList();
  final gebiete = s.kontrollgebiete;
  if (d.poi != null && !pois.any((p) => ji(p['id']) == d.poi)) d.poi = null;
  Widget chips(Iterable<(int, String)> all, Set<int> sel, StateSetter ss) => Wrap(spacing: 6, runSpacing: 2, children: [
        for (final (id, name) in all)
          FilterChip(label: Text(name), selected: sel.contains(id), onSelected: (v) => ss(() => v ? sel.add(id) : sel.remove(id))),
      ]);
  Widget head(String t) => Padding(padding: const EdgeInsets.only(top: 10, bottom: 2), child: Mut(t));
  for (;;) {
    if (!c.mounted) return;
    var pick = false, pickTreff = false;
    final marken = {for (final p in ppl) if (anfMarke(p) case final m?) ji(p['user_id']): m.zeichen};
    final treff = treffVorschlaege([
      for (final f in s.places)
        for (final n in placeNav(f)) (name: [js(f['name']), n.note].where((x) => x.isNotEmpty).join(', '), p: LatLng(n.lat, n.lon)),
    ], d.place == 'abschnitt' ? d.line : taskPts(s, {'place': d.place, 'poi_id': d.poi, 'sites': d.sites, 'area': d.area}));
    final ok = await formDlg(
        c,
        a == null ? 'Neuer Auftrag' : 'Auftrag ${js(a['code'])} ändern',
        (dc, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: d.title,
                  autofocus: a == null && d.title.text.isEmpty,
                  maxLength: 120,
                  onChanged: (_) => ss(() {}),
                  decoration: InputDecoration(labelText: trn('Auftrag'), hintText: trn('z. B. Linkes Ufer absuchen'))),
              TextField(controller: d.note, maxLength: 500, minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: trn('Bemerkung'))),
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(d.ready == null ? 'Bereit bis: ohne Frist' : 'Bereit bis ${taskReadyTxt(d.ready!, DateTime.now())}'),
                    smallBtn(d.ready == null ? 'Uhrzeit wählen' : 'Ändern', () async {
                      final t = await showTimePicker(context: dc, initialTime: TimeOfDay.fromDateTime(d.ready == null ? DateTime.now().add(const Duration(minutes: 30)) : tsDate(d.ready!)));
                      if (t != null && dc.mounted) {
                        ss(() {
                          d.ready = taskReadyAt(t.hour, t.minute, DateTime.now()).millisecondsSinceEpoch ~/ 1000;
                          d.abf = null;
                        });
                      }
                    }),
                    if (d.ready != null) smallBtn('Entfernen', () => ss(() => d.ready = d.abf = null)),
                  ])),
              if (d.abf != null)
                const Mut(
                    'Aus dem Abfangplan: Ändern sich {LS} oder Fliessgeschwindigkeit, wird die Uhrzeit neu gerechnet und das Team informiert. Eine von Hand geänderte Uhrzeit bleibt stehen.',
                    size: 12),
              head('An'),
              chips([for (final p in ppl) (ji(p['user_id'])!, '${js(p['name'])}${marken[ji(p['user_id'])] == null ? '' : ' ${marken[ji(p['user_id'])]}'}')], d.users, ss),
              if (marken.isNotEmpty) const Padding(padding: EdgeInsets.only(top: 4), child: Mut(anfLegende, size: 12)),
              if (s.iRoles.isNotEmpty) ...[
                head('Spezialrollen'),
                chips([for (final r in s.iRoles) if (ji(r['id']) != null) (ji(r['id'])!, js(r['name']))], d.roles, ss),
              ],
              if (s.taskVehs.isNotEmpty) ...[
                head('Fahrzeuge'),
                chips([for (final v in s.taskVehs) if (ji(v['id']) != null) (ji(v['id'])!, js(v['name']))], d.vehs, ss),
              ],
              if (s.iRoles.isNotEmpty || s.taskVehs.isNotEmpty)
                const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Mut('Bei Spezialrollen und Fahrzeugen sehen alle den Auftrag, die dazugehören. Sobald jemand übernimmt, gilt er als übernommen.', size: 12)),
              head('Ort'),
              Wrap(spacing: 6, runSpacing: 2, children: [
                for (final (k, n) in [('ohne', 'Ohne Ort'), ('abschnitt', 'Abschnitt am Gewässer'), if (pois.isNotEmpty) ('markierung', 'Markierung'), if (stellen.isNotEmpty) ('stellen', 'Einsatzstellen'), if (gebiete.isNotEmpty) ('kontrolle', 'Kontrollgebiet')])
                  ChoiceChip(label: Text(n), selected: d.place == k, onSelected: (_) => ss(() => d.place = k)),
              ]),
              if (d.place == 'abschnitt') ...[
                if (d.line.length > 1) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Abschnitt: ${kmT(d.len ?? 0)}')),
                Align(
                    alignment: Alignment.centerLeft,
                    child: smallBtn(d.line.length > 1 ? 'Abschnitt neu wählen' : 'Anfang und Ende auf der Karte wählen', () {
                      pick = true;
                      Navigator.pop(dc, false);
                    })),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                    initialValue: taskSideName.containsKey(d.side) ? d.side : 'beide',
                    isExpanded: true,
                    decoration: InputDecoration(labelText: trn('Uferseite (in Fliessrichtung)')),
                    items: [for (final e in taskSideName.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => ss(() => d.side = v ?? 'beide')),
                CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: d.sweep,
                    onChanged: (v) => ss(() => d.sweep = v == true),
                    title: const Text('Nach «Erledigt» als abgesucht markieren')),
              ],
              if (d.place == 'markierung')
                Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: DropdownButtonFormField<int>(
                        initialValue: d.poi,
                        isExpanded: true,
                        decoration: InputDecoration(labelText: trn('Markierung, Linie oder Bereich')),
                        items: [
                          for (final p in pois)
                            if (ji(p['id']) != null)
                              DropdownMenuItem(value: ji(p['id']), child: Text('${tr(poiKindName(p))}: ${js(p['name'])}', overflow: TextOverflow.ellipsis)),
                        ],
                        onChanged: (v) => ss(() => d.poi = v))),
              if (d.place == 'kontrolle')
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final g in gebiete)
                    ChoiceChip(label: Text([js(g['kuerzel']), js(g['name'])].where((x) => x.isNotEmpty).join(' ')), selected: d.area == g['id'], onSelected: (_) => ss(() => d.area = js(g['id']))),
                ]),
              if (d.place == 'stellen') ...[
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final x in stellen)
                    FilterChip(
                        label: Text('${js(x['kuerzel'])} ${stellenName(x, s.csys)}'),
                        selected: d.sites.contains(x['id']),
                        onSelected: (v) => ss(() => v ? d.sites.add(js(x['id'])) : d.sites.remove(x['id']))),
                ]),
                if (d.sites.length > 1)
                  Mut('${tr('Reihenfolge')}: ${[for (final id in d.sites) js(stellen.where((x) => x['id'] == id).firstOrNull?['kuerzel'])].join(' → ')}', size: 12),
              ],
              if (s.anf != null) ...[
                head('Treffpunkt'),
                const Mut('Freiwillig. Die Navigation führt dorthin statt zum Ort des Auftrags.', size: 12),
                if (d.meet != null)
                  TextField(controller: d.meetName, maxLength: 120, decoration: InputDecoration(labelText: trn('Bezeichnung des Treffpunkts'), counterText: '')),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 2, children: [
                  for (final v in treff)
                    ChoiceChip(
                        label: Text('${v.name} (${kmT(v.d)})'),
                        selected: d.meet == v.p,
                        onSelected: (_) => ss(() {
                              d.meet = v.p;
                              d.meetName.text = v.name;
                            })),
                ]),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  smallBtn('Auf der Karte wählen', () {
                    pickTreff = true;
                    Navigator.pop(dc, false);
                  }),
                  if (d.meet != null) smallBtn('Ohne Treffpunkt', () => ss(() => d.meet = null)),
                ]),
              ],
              head('Farbe auf der Karte'),
              ColorPick(value: taskColors.any((x) => x.$1 == d.color) ? d.color : taskColor, onChanged: (v) => ss(() => d.color = v), colors: taskColors),
            ]),
        ok: a == null ? 'Auftrag erteilen' : 'Speichern',
        valid: () {
          final m = d.missing;
          if (m != null) s.toast(m, 'err');
          return m == null;
        });
    if (pickTreff) {
      map.closeMenu();
      final p = await map.pickPoint('Treffpunkt auf der Karte antippen');
      c = map.ctx;
      if (p != null) d.meet = p;
      continue;
    }
    if (pick) {
      map.closeMenu();
      final pa = await map.pickPoint('Auftrag: Anfang am Gewässer antippen');
      final pb = pa == null ? null : await map.pickPoint('Auftrag: Ende am Gewässer antippen');
      c = map.ctx; // Fenster und Formular sind für die Punktwahl geschlossen, ihr Kontext besteht nicht mehr
      if (!c.mounted) return;
      if (pa != null && pb != null) {
        final r = await rdSection(s, pa, pb);
        if (!c.mounted) return;
        if (r.err != null) {
          s.toast(r.err!, 'err');
        } else {
          d.line = r.pts;
          d.len = r.d;
        }
      }
      continue;
    }
    if (ok && ji(d.id) != null) s.taskReadyOwn(ji(d.id)!, d.ready);
    if (ok) await s.act('incident/task/save', d.body(), a == null ? 'Auftrag erteilt.' : null);
    map.openPanel(!ok && pre != null ? zurueck : 'task');
    return;
  }
}

/// «Erledigt» melden: Ergebnis, Rückmeldung und beim Abschnitt, ob er als abgesucht gilt, dazu freiwillig, wie gesucht wurde
/// (SWRescue/SwiftwaterRescue#215). angaben: false in der Ansicht «Anfahrt», dort wird nichts gefragt.
Future<void> taskDone(BuildContext c, IncStore s, J a, {bool angaben = true}) async {
  final fragen = angaben && a['place'] == 'abschnitt' && s.sucheAngaben;
  final ms = fragen ? await s.sucheTempo(a) : null;
  if (!c.mounted) return;
  Suchangaben? suche;
  var res = 'keins', sweep = jb(a['sweep']);
  final txt = TextEditingController(), sec = a['place'] == 'abschnitt';
  final ok = await formDlg(
      c,
      'Auftrag ${js(a['code'])}: Erledigt melden',
      (dc, ss) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(js(a['title']), style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 2, children: [
              for (final k in ['nichts', 'fund', 'teilweise'])
                ChoiceChip(
                    label: Text(taskResName[k]!),
                    selected: res == k,
                    onSelected: (v) => ss(() {
                          res = v ? k : 'keins';
                          if (sec && jb(a['sweep'])) sweep = res != 'teilweise';
                        })),
            ]),
            TextField(controller: txt, maxLength: 500, minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: trn('Rückmeldung (freiwillig)'))),
            if (sec)
              CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: sweep,
                  onChanged: (v) => ss(() => sweep = v == true),
                  title: const Text('Abschnitt als abgesucht markieren')),
            if (fragen) SuchangabenFeld(ms: ms, grenzen: Tempogrenze.liste(jm(s.st?['suche'])['tempi']), onChanged: (v) => suche = v),
          ]),
      ok: 'Erledigt melden');
  if (!ok) return;
  await s.act('incident/task/status', {'id': a['id'], 'action': 'erledigen', 'result': res, 'reply': txt.text.trim().isEmpty ? null : txt.text.trim(), 'sweep': ?(sec ? (sweep ? 1 : 0) : null), 'suche': ?suche?.toJson()});
}

/// «Kann nicht» melden: Der Auftrag ist wieder offen, die Einsatzleitung erfährt es
Future<void> taskBack(BuildContext c, IncStore s, J a) async {
  final t = await inputDlg(c, 'Auftrag ${js(a['code'])}: «Kann nicht» melden', label: 'Grund (freiwillig)', multi: true, ok: '«Kann nicht» melden');
  if (t == null) return;
  await s.act('incident/task/status', {'id': a['id'], 'action': 'zurueck', 'reply': t.trim().isEmpty ? null : t.trim()});
}

class TaskPanel extends StatefulWidget {
  const TaskPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<TaskPanel> createState() => _TaskPanelState();
}

class _TaskPanelState extends State<TaskPanel> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  final _more = <int>{}; // aufgeklappte «⋯» je Auftrag
  bool _closedOpen = false;

  Future<void> _status(J a, String action, [String? ok]) => s.act('incident/task/status', {'id': a['id'], 'action': action}, ok);

  Future<void> _cancel(J a) async {
    if (!await confirmDlg(context, 'Auftrag ${js(a['code'])} «${js(a['title'])}» abbrechen?', ok: 'Auftrag abbrechen', cancel: 'Zurück', danger: true)) return;
    await _status(a, 'abbrechen');
  }

  void _show(List<LatLng> pts) {
    map.follow(null);
    pts.length == 1 ? map.centerOn(pts.first) : map.fitPts(pts);
    if (MediaQuery.sizeOf(context).width < 760) map.openPanel(null); // am Handy deckt das Fenster die Karte ab
  }

  /// Erneut senden: Der Server erinnert die Empfänger des Auftrags
  Future<void> _erneut(J a) => _status(a, 'erinnern', 'Erinnerung gesendet.');

  Widget _row(J a) {
    if (jb(a['mine']) && taskRuns(a)) s.gesehen(zuAuftrag, ji(a['id']));
    final t = Theme.of(context), id = ji(a['id']) ?? 0, run = taskRuns(a), mine = jb(a['mine']), lead = s.canManage, st = js(a['st']);
    final more = lead && run && _more.contains(id), col = hexColor(a['color'], hexColor(taskColor));
    final pts = taskPts(s, a), place = taskPlaceTxt(s, a), to = taskTo(s, a);
    final taken = jm(a['taken_by']), closed = jm(a['closed_by']);
    final ziel = taskZiel(s, a), treff = a['meet'] is Map ? js(jm(a['meet'])['name']) : '';
    final res = js(a['result']), ready = jn(a['ready']);
    final lines = <String>[
      if (to.isNotEmpty) '${tr('An')}: $to',
      if (place.isNotEmpty) place,
      if (a['meet'] is Map) '${tr('Treffpunkt')}: ${treff.isEmpty ? tr('auf der Karte gewählt') : treff}',
      if (st == 'taken') '${tr('übernommen von')} ${js(taken['name'])} · ${fmtT(jn(a['taken_at']))}',
      if (st == 'open') '${tr('Erteilt')} ${fmtT(jn(a['at']))}${js(jm(a['by'])['name']).isNotEmpty ? ' · ${js(jm(a['by'])['name'])}' : ''}',
      if (!run) '${tr(taskStName[st] ?? st)} ${fmtT(jn(a['closed_at']))}${js(closed['name']).isNotEmpty ? ' · ${js(closed['name'])}' : ''}',
      if (st == 'done' && res.isNotEmpty && res != 'keins') '${tr(taskResName[res] ?? res)}${jb(a['swept']) ? ' · ${tr('gilt als abgesucht')}' : ''}',
      if (st == 'done' && (res.isEmpty || res == 'keins') && jb(a['swept'])) tr('gilt als abgesucht'),
      if (Suchangaben.ausJson(a['suche']) case final x? when !x.leer) '🔍 ${suchangabenText(x)}',
    ];
    final btns = <Widget>[
      if (run && mine && st == 'open') smallBtn('Auftrag übernehmen', () => _status(a, 'uebernehmen'), primary: true),
      if (run && (mine || lead)) smallBtn('Erledigt', () => taskDone(context, s, a), primary: st == 'taken' && mine),
      if (run && mine) smallBtn('Kann nicht', () => taskBack(context, s, a)),
      if (pts.isNotEmpty) smallBtn('Zeigen', () => _show(pts)),
      if (run && ziel != null) ?navBtn(s, ziel.p.latitude, ziel.p.longitude, ziel.name),
      if (lead && run) Tooltip(message: trn('Weitere Aktionen'), child: smallBtn('⋯', () => setState(() => more ? _more.remove(id) : _more.add(id)))),
    ];
    return Opacity(
        opacity: run ? 1 : .75,
        child: Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: mine && st == 'open' ? BorderSide(color: col, width: 2) : BorderSide.none),
            child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Chip2(js(a['code']), color: col),
                    const SizedBox(width: 8),
                    Expanded(child: Text(js(a['title']), style: const TextStyle(fontWeight: FontWeight.bold))),
                    Chip2(taskStName[st] ?? st, color: switch (st) { 'open' => accOrange, 'taken' => const Color(0xFF2563EB), 'done' => okGreen, _ => t.colorScheme.surfaceContainerHighest }),
                  ]),
                  if (js(a['note']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(js(a['note']), style: t.textTheme.bodyMedium)),
                  if (ready != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text('Bereit bis ${taskReadyTxt(ready, DateTime.now())}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))),
                  for (final l in lines) Padding(padding: const EdgeInsets.only(top: 3), child: Text(l, style: TextStyle(color: t.colorScheme.onSurfaceVariant, fontSize: 12))),
                  if (run && s.flutAn) OrtHinweise(s: s, orte: taskOrte(s, a)),
                  if (js(a['reply']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('«${js(a['reply'])}»', style: t.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic))),
                  if (lead && run && jl(a['rcv']).isNotEmpty) ZustellListe(s: s, rcv: jl(a['rcv']), erneut: (_) => _erneut(a)),
                  if (btns.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: btns)),
                  if (more)
                    Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Wrap(spacing: 6, runSpacing: 4, children: [
                          smallBtn('Erinnern', () => _status(a, 'erinnern', 'Erinnerung gesendet.')),
                          smallBtn('✎ Bearbeiten', () => taskEdit(context, s, map, a)),
                          smallBtn('Auftrag abbrechen', () => _cancel(a), color: accRed),
                        ])),
                ]))));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final head = PanelHead('Aufträge', onClose: () => map.openPanel(null));
        if (!s.taskOn) return Column(children: [head, const Padding(padding: EdgeInsets.all(16), child: Mut('Kein laufender Einsatz.'))]);
        final o = taskOrder(s.tasks);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head,
          Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
            if (o.run.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 10), child: Mut('Keine laufenden Aufträge.')) else ...o.run.map(_row),
            if (o.closed.isNotEmpty)
              FoldGroup(title: 'Abgeschlossen', count: o.closed.length, open: _closedOpen, onToggle: () => setState(() => _closedOpen = !_closedOpen), children: o.closed.map(_row).toList()),
          ])),
          if (s.canManage)
            Container(
                decoration: BoxDecoration(border: Border(top: BorderSide(color: Theme.of(context).dividerColor))),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                child: Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: () => taskEdit(context, s, map), child: const Text('+ Auftrag erteilen')))),
        ]);
      });
}
