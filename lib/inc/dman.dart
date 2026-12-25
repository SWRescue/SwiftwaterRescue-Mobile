// Totmann-Funktion (Issue #242) in der nativen Einsatz-App, Gegenstück zu web/einsatz/totmann.js. Erkennung ganz im Server (api/dman.php).
// st.dman = {list: offene Meldungen ({id, user_id, name, kind still|lost, at, due, esc, lat, lon, loc_at, mine}), watch, motion, still_min, reply_s, sos_s}.
// Die eigene Rückfrage kommt als alerts d:<id> (Stufe hoch) und erscheint als Alarm-Vollbild; «OK – alles in Ordnung» quittiert ihn und
// sendet incident/dman/ok (IncStore.ackAlarm). Die Einsatzleitung sieht eine Leiste je Meldung (dmBar) und einen Ring am letzten Standort (dmLayer).
// Bewegungssensor: motion.dart meldet mit incident/location mv=1, wenn sich das Gerät bewegt hat (nur solange man überwacht wird).
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';
import '../disp.dart';

const dmOrange = Color(0xFFE07800);

J? dmSt(IncStore s) => s.feat('dman') && s.st?['dman'] is Map ? jm(s.st!['dman']) : null;
List<J> dmList(IncStore s) => jl(dmSt(s)?['list']);
LatLng? dmPos(J x) => jd(x['lat']) == null ? null : LatLng(jd(x['lat'])!, jd(x['lon'])!);
J? dmById(IncStore s, int? id) => dmList(s).where((x) => ji(x['id']) == id).firstOrNull;

String _ago(IncStore s, num? t) {
  final m = ((s.now - (t ?? s.now)) / 60).floor();
  return m < 1 ? 'gerade eben' : 'vor $m min';
}

String dmTxt(J x) => js(x['kind']) == 'lost' ? 'Kein Kontakt' : (jb(x['esc']) ? 'Keine Antwort' : 'Rückfrage läuft');
String dmSub(IncStore s, J x) => js(x['kind']) == 'lost'
    ? 'letzte Meldung ${_ago(s, jn(x['loc_at']) ?? jn(x['at']))}'
    : 'keine Bewegung seit ${(ji(dmSt(s)?['still_min']) ?? 5) + ((s.now - (jn(x['at']) ?? s.now)) / 60).floor().clamp(0, 9999)} min';

/// Text unter der eigenen Rückfrage im Alarm-Vollbild: Countdown bis zur Meldung an die Einsatzleitung
String? dmAskInfo(IncStore s, String key) {
  final id = int.tryParse(RegExp(r'^d:(\d+)$').firstMatch(key)?.group(1) ?? '');
  final x = id == null ? null : dmById(s, id);
  if (x == null) return null;
  if (jb(x['esc'])) return 'Die Einsatzleitung ist alarmiert. Bitte «OK» antippen oder über Funk melden.';
  final r = ((jn(x['due']) ?? s.now) - s.now).round();
  return r > 0 ? 'Ohne Antwort wird in $r s die Einsatzleitung alarmiert.' : 'Die Einsatzleitung wird jetzt alarmiert.';
}

/// orange Leiste oben für die Einsatzleitung: je Meldung Art, Name, Dauer, Zeigen, 🧭, «Kontakt hergestellt»
Widget? dmBar(BuildContext c, IncStore s, MapCtl map) {
  final l = dmList(s).where((x) => !jb(x['mine'])).toList();
  if (l.isEmpty) return null;
  return Column(mainAxisSize: MainAxisSize.min, children: [
    for (final x in l)
      Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Material(
              color: js(x['kind']) == 'lost' ? const Color(0xFF6B6B6B) : (jb(x['esc']) ? const Color(0xFFC45000) : dmOrange),
              elevation: 4,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('${dmTxt(x)} – ${js(x['name'])} – ${dmSub(s, x)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    // Knöpfe unter dem Text: Daneben bliebe ihm auf dem Handy kein Platz
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                      if (dmPos(x) != null) ...[
                        IconButton(tooltip: trn('Zeigen'), color: Colors.white, visualDensity: Disp.i.kompakt, onPressed: () => map.centerOn(dmPos(x)!, zoom: 16), icon: const Icon(Icons.my_location)),
                        if (s.feat('nav'))
                          IconButton(
                              tooltip: trn('Navigieren'),
                              color: Colors.white,
                              visualDensity: Disp.i.kompakt,
                              onPressed: () => navGo(s, jd(x['lat'])!, jd(x['lon'])!, 'Totmann ${js(x['name'])}'),
                              icon: const Icon(Icons.navigation)),
                      ],
                      TextButton(
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: () async {
                            if (await confirmDlg(c, 'Kontakt mit ${js(x['name'])} hergestellt?', ok: 'Beenden')) await s.dmEnd(ji(x['id']));
                          },
                          child: const Text('Kontakt hergestellt')),
                    ]),
                  ])))),
  ]);
}

/// orangefarbener Ring am letzten Standort (grau gestrichelt bei «Kein Kontakt»)
Widget? dmLayer(IncStore s) {
  final l = dmList(s).where((x) => !jb(x['mine']) && dmPos(x) != null).toList();
  if (l.isEmpty) return null;
  return MarkerLayer(markers: [
    for (final x in l)
      Marker(
          point: dmPos(x)!,
          width: 140,
          height: 72,
          child: IgnorePointer(
              child: Column(children: [
            Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: (js(x['kind']) == 'lost' ? Colors.grey : dmOrange).withValues(alpha: .3),
                    border: Border.all(color: js(x['kind']) == 'lost' ? Colors.grey : dmOrange, width: jb(x['esc']) ? 5 : 3)),
                child: const Center(child: Text('!', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18)))),
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: js(x['kind']) == 'lost' ? const Color(0xFF6B6B6B) : dmOrange, borderRadius: BorderRadius.circular(6)),
                child: Text('${dmTxt(x)} – ${js(x['name'])}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
          ]))),
  ]);
}
