import 'dart:convert';
import 'dart:io';

// Demo-Modus (Issue #74): simuliertes Backend über Api.call wie in der Einsatz-App, ohne Netz.
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';

void main() {
  // Szenarien aus den Dateien wie beim Start der App (Issue #135)
  setUpAll(() {
    szenarien = [
      for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
        Szenario(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>),
    ];
  });

  final api = demoAccount().api;
  Future<Map<String, dynamic>> c(String r, [Map<String, dynamic>? b, Map<String, String>? q]) => api.call(r, body: b, query: q);
  Future<String> err(String r, [Map<String, dynamic>? b]) async {
    try {
      await c(r, b ?? {});
      return '';
    } on ApiError catch (e) {
      return e.message;
    }
  }

  test('Beispieldaten: beginnt beim Alarmeingang (T = 0)', () async {
    Demo.restart('bsp');
    final st = await c('incident/state', null, {'since': '0'});
    expect(st['alarm'], true);
    expect(st['participants'] as List, isEmpty);
    expect(st['rescuees'] as List, isEmpty);
  });

  test('Beispieldaten: laufender Einsatz mit simulierten Einsatzkräften', () async {
    Demo.restart('bsp', vorlauf: 150);
    final st = await c('incident/state', null, {'since': '0'});
    expect(st['incident']['kind_name'], 'Einsatz');
    expect((st['participants'] as List).length, greaterThanOrEqualTo(2));
    expect((st['rescuees'] as List).length, 1);
    expect(st['alarm'], true);
    expect(st['can_manage'], false); // noch nicht angenommen
    expect(((await c('roles'))['data'] as List).length, 6);
    expect((await c('me'))['me']['perms'], contains('inc_lead'));
  });

  test('Fahrzeuge: Bus mit Anhänger und Boot, Verladen von Hand mit Prüfung (Issue #177)', () async {
    Demo.restart('bsp', vorlauf: 150);
    var st = await c('incident/state');
    final l = (st['veh']['list'] as List).cast<Map>();
    expect(l.map((v) => v['name']), containsAll(['Bus 1', 'Anhänger 1', 'Boot 1', 'Kommandofahrzeug']));
    expect(l.firstWhere((v) => v['id'] == 3)['carrier_id'], 2); // Boot auf dem Anhänger
    expect(l.firstWhere((v) => v['id'] == 1)['crew'], [102]); // Bus mit Besatzung
    expect(st['veh']['can_link'], 0); // noch nicht angenommen
    expect(await err('incident/vehicle/link', {'id': 3, 'carrier': null}), 'Nur Personen, die am Einsatz teilnehmen');
    await c('incident/join', {'mode': 'direct'});
    expect((await c('incident/vehicle/link', {'id': 3, 'carrier': null}))['ok'], true);
    expect(await err('incident/vehicle/link', {'id': 4, 'carrier': 2}), '«Anhänger 1» kann «Zug-/Personenfahrzeug» nicht aufnehmen');
    expect(await err('incident/vehicle/link', {'id': 1, 'carrier': 3}), '«Boot 1» kann «Zug-/Personenfahrzeug» nicht aufnehmen');
    await c('incident/vehicle/link', {'id': 3, 'carrier': 2});
    expect(await err('incident/vehicle/link', {'id': 1, 'carrier': 2}), '«Anhänger 1» wird selbst von «Bus 1» getragen');
    st = await c('incident/state');
    final log = (st['log'] as List).where((x) => x['kind'] == 'veh').map((x) => x['text']).toList();
    expect(log, containsAll(['lädt «Boot 1» von «Anhänger 1» ab', 'verlädt «Boot 1» auf «Anhänger 1»']));
    expect((st['participants'] as List).firstWhere((p) => p['user_id'] == 102)['veh_id'], 1);
  });

  test('Einsatzkonzept: Vorschlag beim PLS, Vorschau, Laden, Entfernen (Issue #260)', () async {
    Demo.restart('bsp', vorlauf: 150);
    await c('incident/join', {'mode': 'direct'});
    var st = await c('incident/state');
    expect(st['cc']['sug'].length, 1);
    expect(st['cc']['fit'], [1]);
    final l = (await c('incident/concepts'))['list'] as List;
    expect(l.length, 1);
    final items = (l[0]['items'] as List).where((x) => x['def_on'] == 1).map((x) => x['id'] as int).toList();
    await c('incident/concept/load', {'id': 1, 'items': items});
    st = await c('incident/state');
    expect(st['cc']['loaded'].length, 1);
    expect(st['cc']['sug'].length, 0);
    final pois = (st['pois'] as List).where((p) => p['cc_id'] == 1).toList();
    expect(pois.length, 6);
    expect(pois.where((p) => p['cc_role'] != null).length, 2);
    expect((st['externals'] as List).where((e) => e['cc_id'] == 1).length, 1);
    expect((await c('incident/concept/remove', {'id': 1}))['n'], 7);
    st = await c('incident/state');
    expect((st['pois'] as List).where((p) => p['cc_id'] == 1).length, 0);
  });

  test('Abgesuchte Strecken: Standortraster und Markierung der Einsatzleitung (Issue #243)', () async {
    Demo.restart('bsp', vorlauf: 150);
    var st = await c('incident/state');
    expect(st['swept']['m'], 30);
    expect(
      await err('incident/swept/mark', {
        'keys': ['123:4'],
        'v': 1,
      }),
      'Nur die Einsatzleitung kann Abschnitte markieren',
    ); // noch nicht angenommen
    await c('incident/join', {'mode': 'direct'});
    await c('incident/location', {'lat': 47.054, 'lon': 8.302});
    await c('incident/role', {'role_id': 2});
    st = await c('incident/state');
    final pts = (await c('incident/swept', {'since': 0}))['pts'] as List;
    expect(pts.any((p) => p[0] == 47.054 && p[1] == 8.302), true); // eigener Standort im Raster
    expect(
      await err('incident/swept/mark', {
        'keys': ['x'],
        'v': 1,
      }),
      'Keine Abschnitte gewählt',
    );
    expect(
      (await c('incident/swept/mark', {
        'keys': ['123:4', '123:5'],
        'v': 1,
        'len': 100,
      }))['ok'],
      true,
    );
    final segs = (await c('incident/swept', {'since': 0}))['segs'] as List;
    expect(segs.map((x) => x[0]), containsAll(['123:4', '123:5']));
    expect(segs.first[2], 1);
    final v0 = st['swept']['v'];
    expect((await c('incident/state'))['swept']['v'], isNot(v0));
  });

  test('Fotos: senden, Liste, Bild, Bemerkung, löschen (Issue #305)', () async {
    Demo.restart('bsp', vorlauf: 150);
    final img = base64Encode(List<int>.generate(300, (n) => n % 256));
    expect(await err('incident/photo', {'data': img}), 'Nur Teilnehmende können Fotos senden');
    await c('incident/join', {'mode': 'direct'});
    expect(await err('incident/photo', {'data': 'x'}), 'Das Foto fehlt oder ist leer');
    final r = await c('incident/photo', {'data': img, 'lat': 47.05, 'lon': 8.3, 'dir': 370, 'note': ' Jacke ', 'at': 1});
    var l = (await c('incident/state'))['photos']['list'] as List;
    expect(l.length, 1);
    expect(l.first['dir'], 10);
    expect(l.first['note'], 'Jacke');
    expect(l.first['name'], isNotEmpty);
    expect((await c('photo/get', null, {'id': '${r['id']}'}))['src'], 'data:image/jpeg;base64,$img');
    await c('incident/photo/save', {'id': r['id'], 'note': 'Schuh'});
    expect(((await c('photos/list'))['list'] as List).first['note'], 'Schuh');
    await c('incident/photo/remove', {'id': r['id']});
    l = (await c('incident/state'))['photos']['list'] as List;
    expect(l, isEmpty);
  });

  test('Annehmen, Leitung, Rettling, Nachricht mit Antwort, Ende', () async {
    Demo.restart('bsp', vorlauf: 150);
    await c('incident/join', {'mode': 'direct'});
    await c('incident/location', {'lat': 47.054, 'lon': 8.302});
    await c('incident/role', {'role_id': 2});
    var st = await c('incident/state');
    expect(st['can_manage'], true);
    expect(st['me']['role_id'], 2);
    expect(
      (await c('incident/poi', {
        'kind': 'point',
        'name': '',
        'sym': 'sw-ew',
        'pts': [
          [47.06, 8.29],
        ],
      }))['ok'],
      true,
    );
    expect(
      await err('incident/poi', {
        'kind': 'area',
        'name': 'x',
        'pts': [
          [47.06, 8.29],
        ],
      }),
      'Ein Bereich braucht 3 bis 200 Punkte',
    );
    final r = await c('incident/rescuee/save', {
      'name': '',
      'descr': 'Kind',
      'pls': {'lat': 47.055, 'lon': 8.30},
    });
    await c('incident/rescuee/locate', {'id': r['id'], 'own': 1});
    await c('incident/rescuee/rescued', {'id': r['id'], 'rescued': 1});
    await c('incident/external/save', {'name': 'Polizei', 'lat': 47.05, 'lon': 8.3, 'role_id': 4, 'manual': 1});
    await c('incident/message', {
      'text': 'Test?',
      'to': [101],
    });
    await c('incident/record', {'action': 'start'});
    st = await c('incident/state', null, {'since': '0'});
    expect((st['rescuees'] as List).any((x) => x['name'] == 'Unbekannter Rettling 2' && x['rescued_at'] != null), true);
    expect(st['incident']['record'], 1);
    expect((st['ext_inc_templates'] as List).length, 1);
    expect((st['log'] as List).any((l) => '${l['text']}'.contains('Nachricht an Anna Muster: Test?')), true);
    expect(await err('incident/public', {'on': 1}), contains('Demo'));
    // Overpass: wie der Server ohne Antwort, das Gerät fragt selbst
    try {
      await c('overpass', {
        'around': [5000, 47.05, 8.3],
      });
      fail('Overpass ohne Fehler');
    } on ApiError catch (e) {
      expect(e.status, 502);
      expect('${e.data?['query']}', contains('around:5000,47.05000,8.30000'));
    }
    await c('overpass/put', {
      'around': [5000, 47.05, 8.3],
      'elements': [],
    });
    expect(
      (await c('overpass', {
        'around': [5000, 47.05, 8.3],
      }))['elements'],
      isEmpty,
    );
    await c('incident/end');
    st = await c('incident/state');
    expect(st['incident'], null);
    expect(st['last_ended'], isNotNull);
  });

  test('Ansicht «Anfahrt»: Vorgaben, Wahl im Profil, Verspätung, Marken und Zustellung', () async {
    Demo.restart('bsp', vorlauf: 150);
    await c('incident/join', {'mode': 'direct'});
    var st = await c('incident/state');
    expect(st['anf']['auto'], 1);
    expect(st['msg_rcv'], isEmpty);
    await c('me/settings', {'anfahrt': 'aus', 'eta_auto': 0});
    final me = (await c('me'))['me'] as Map;
    expect((me['anfahrt'], me['eta_auto']), ('aus', 0));
    expect((await c('incident/anfahrt', {'on': 1, 'stufe': 'selbst', 'ack': 1}))['ok'], true);
    expect((await c('incident/zustellungen', {'items': []}))['ok'], true);
    expect((await c('incident/status', {'delay_min': 5}))['ok'], true);

    await c('incident/role', {'role_id': 2});
    await c('incident/message', {'text': 'Treffpunkt Parkplatz', 'to': []});
    st = await c('incident/state');
    final l = (st['msg_rcv'] as Map).values.single as List;
    expect(l, isNotEmpty);
    expect((l.first as Map)['st'], 'offen');
  });

  test('Ohne Daten: eigener Einsatz, ohne Leitungsrechte', () async {
    final d = Demo.restart('leer');
    d.lead = false;
    expect((await c('incident/state'))['incident'], null);
    await c('incident/start', {'kind_id': 2, 'message': 'Übung', 'lat': 47.05, 'lon': 8.3, 'record': 1});
    var st = await c('incident/state');
    expect(st['incident']['kind_name'], 'Übung');
    expect(st['alarm'], false);
    expect(st['level'], 'normal');
    // Ersteller: Rechte der Einsatzleitung auch ohne inc_lead
    await c('incident/join', {'mode': 'base'});
    expect((await c('incident/state'))['can_manage'], true);
    // fremder Einsatz ohne Leitung: keine Markierungen
    Demo.restart('bsp', vorlauf: 150).lead = false;
    await c('incident/join', {'mode': 'base'});
    expect(
      await err('incident/poi', {
        'kind': 'point',
        'name': 'x',
        'pts': [
          [47, 8],
        ],
      }),
      'Nur die Einsatzleitung kann Markierungen und Bereiche setzen',
    );
    st = await c('incident/state');
    expect(st['can_manage'], false);
    expect(await err('users'), 'Im Demo-Modus nicht verfügbar');
  });

  test('Szenarien: jedes läuft bis zur Rettung, Personen bewegen sich auf ihren Wegen (Issue #135)', () async {
    expect(szenarien.length, greaterThanOrEqualTo(2));
    for (final z in szenarien) {
      final p = z.plan;
      expect(p.schritte.length, z.ablauf.length, reason: z.id);
      expect(p.dauer, inInclusiveRange(300, 660), reason: z.id);
      Demo.restart('bsp', szenario: z.id, vorlauf: p.dauer.ceil() + 5);
      final st = await c('incident/state', null, {'since': '0'});
      expect(st['incident']['message'] ?? st['incident']['msg'] ?? z.meldung, isNotEmpty, reason: z.id);
      final res = (st['rescuees'] as List).cast<Map>();
      expect(res.first['rescued_at'], isNotNull, reason: z.id);
      final n = p.schritte.where((x) => x.s['art'] == 'annahme').map((x) => x.s['p']).toSet().length;
      expect((st['participants'] as List).length, n, reason: z.id);
      for (final q in (st['participants'] as List).cast<Map>()) {
        expect(q['lat'], isNotNull, reason: '${z.id} ${q['user_id']}');
      }
    }
  });
}
