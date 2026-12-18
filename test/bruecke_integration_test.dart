// Brücke gegen einen laufenden neuen Server (ADR 0043). Läuft nur mit SWIFTWATER_URL, z. B.
// SWIFTWATER_URL=http://localhost:5080/ SWIFTWATER_BENUTZER=admin SWIFTWATER_PASSWORT=… SWIFTWATER_MANDANT=dev flutter test test/bruecke_integration_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

void main() {
  final env = Platform.environment;
  final url = env['SWIFTWATER_URL'];
  test('Einsatz über die Brücke', () async {
    final neu = NeueApi(url!);
    final a = await neu.anmelden(env['SWIFTWATER_BENUTZER']!, env['SWIFTWATER_PASSWORT']!, geraet: 'Test');
    expect(a.tokens, isNotNull);
    final api = Api(url, NeuToken(env['SWIFTWATER_MANDANT'] ?? 'dev', a.tokens!).text);

    final me = (await api.call('me'))['me'] as Map;
    expect(me['id'], isA<int>());
    expect((me['maps'] as List), isNotEmpty);
    final modes = (await api.call('modes'))['data'] as List;
    expect(modes, isNotEmpty);
    expect(((await api.call('roles'))['data'] as List), isNotEmpty);

    // Push und Erreichbarkeit (ER-01 bis ER-04)
    expect((await api.call('push/key', body: {'token': 'x'}))['native'], anyOf(0, 1));
    await api.call(
      'reach/report',
      body: {
        'kind': 'android',
        'st': {'notif': 1, 'crit': 0, 'loc': 2},
        'push_on': 0,
      },
    );
    await api.call('reach/report', body: {'kind': 'android', 'ack': 1});
    // Abwesenheit, Regel, Ausbildung, Applog, Testalarm
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await api.call('absence/save', body: {'from': jetzt + 86400, 'until': jetzt + 2 * 86400, 'kind': 'abs', 'note': 'Ferien'});
    final abw = ((await api.call('absences'))['data'] as List).cast<Map>().where((x) => x['note'] == 'Ferien').toList();
    expect(abw, isNotEmpty);
    await api.call('absence/remove', body: {'id': abw.first['id']});
    await api.call('avail/rule/save', body: {'mode': 'on', 'days': 31, 'from': 420, 'to': 1020, 'note': 'Arbeit'});
    final regel = ((await api.call('avail/rules'))['rules'] as List).cast<Map>().firstWhere((x) => x['note'] == 'Arbeit');
    expect([regel['mode'], regel['days'], regel['t_from'], regel['t_to']], ['on', 31, 420, 1020]);
    await api.call('avail/rule/remove', body: {'id': regel['id']});
    expect((await api.call('me/skills'))['items'], isA<List>());
    await api.call('applog/client', body: {'msg': 'Brückentest', 'lvl': 'warn', 'page': 'app/test', 'ver': 'test'});
    expect((await api.call('me/testalarm', body: {'lvl': 'normal'}))['at'], greaterThan(jetzt));
    await api.call('me/testalarm', body: {'lvl': ''});
    expect((await api.call('vehicles'))['vehicles'], isA<List>());
    expect((await api.call('me'))['me'], allOf(contains('beacon_cfg'), contains('app_min')));

    final kinds = me['kinds'] as List;
    final s = await api.call('incident/start', body: {'kind_id': (kinds.first as Map)['id'], 'message': 'Brückentest', 'lat': 47.0, 'lon': 7.5, 'invite_all': 1});
    expect(s['id'], isA<int>());
    api.inc = s['id'] as int;

    await api.call('incident/join', body: {'mode': (modes.firstWhere((m) => m['share_location'] == 1 && m['sec'] == (kinds.first as Map)['sec']) as Map)['code']});
    await api.call('incident/location', body: {'lat': 47.001, 'lon': 7.501, 'manual': 0});
    // Funkloch: Standorte nachtragen; ein Punkt vor der Annahme fällt weg
    final nachtrag = await api.call('incident/location/batch', body: {
      'points': [
        {'t': DateTime.now().millisecondsSinceEpoch, 'lat': 47.0012, 'lon': 7.5012, 'acc': 8},
        {'t': DateTime.now().subtract(const Duration(hours: 1)).millisecondsSinceEpoch, 'lat': 47.0, 'lon': 7.5},
      ],
    });
    expect([nachtrag['taken'], nachtrag['dropped']], [1, 1]);
    await api.call('incident/message', body: {'text': 'Hallo', 'mark': 1, 'mark_lat': 47.0, 'mark_lon': 7.5});
    final r = await api.call('incident/rescuee/save', body: {'name': 'Person A', 'descr': 'rote Jacke'});
    await api.call(
      'incident/poi',
      body: {
        'kind': 'point',
        'name': 'Posten',
        'color': '#ff9f1c',
        'pts': [
          [47.002, 7.502],
        ],
      },
    );

    final st = await api.call('incident/state', query: {'since': '0'});
    final inc = st['incident'] as Map;
    expect(inc['id'], s['id']);
    expect(inc['lat'], closeTo(47.0, 1e-6));
    expect((st['participants'] as List).length, 1);
    expect((st['me'] as Map)['mode'], isNotNull);
    expect((st['messages'] as List).single['text'], 'Hallo');
    expect((st['msg_marks'] as List).length, 1);
    expect((st['rescuees'] as List).single['id'], r['id']);
    expect((st['pois'] as List).single['kind'], 'point');
    expect(st['is_lead'], isTrue);

    final last = (st['messages'] as List).single['id'] as int;
    final st2 = await api.call('incident/state', query: {'since': '$last'});
    expect((st2['messages'] as List), isEmpty);

    await api.call('incident/rescuee/rescued', body: {'id': r['id'], 'rescued': 1});

    // Sicherheit, feste Standorte (nur, wenn der Einsatztyp die Funktion hat)
    final f = st['features'] as Map;
    expect(st['places'], isA<List>());
    expect(st['stops'], isA<List>());
    if (f['sos'] == 1) {
      expect(st['sos_cfg'], isA<Map>());
      await api.call('incident/sos', body: {'on': 1, 'lat': 47.0, 'lon': 7.5});
      final s2 = await api.call('incident/state', query: {'since': '0'});
      expect(((s2['sos'] as List).single as Map)['mine'], 1);
      await api.call('incident/sos', body: {'on': 0});
      expect((await api.call('incident/state', query: {'since': '0'}))['sos'], isEmpty);
    }
    if (f['wtime'] == 1) {
      final w = st['wtime'] as Map;
      await api.call('incident/wtime/start', body: {'suit': w['suit']});
      final s3 = await api.call('incident/state', query: {'since': '0'});
      expect(((s3['wtime'] as Map)['run'] as List).single['lim_s'], greaterThan(0));
      await api.call('incident/wtime/stop');
    }
    if (f['photos'] == 1) {
      final ph = await api.call(
        'incident/photo',
        body: {
          'data': '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkSEw8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJCQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjL/wAARCAAYACADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDkKKKK8U/TAooooAKKKKACiiigD//Z',
          'lat': 47.0,
          'lon': 7.5,
          'acc': 5,
          'dir': 90,
          'note': 'Ufer',
          'at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        },
      );
      final s4 = await api.call('incident/state', query: {'since': '0'});
      final l = (s4['photos'] as Map)['list'] as List;
      expect(l.single['id'], ph['id']);
      expect(l.single['note'], 'Ufer');
      expect((await api.datei('photo/get', {'id': '${ph['id']}', 't': '1'})).daten, isNotEmpty);
      await api.call('incident/photo/save', body: {'id': ph['id'], 'note': 'Brücke'});
      await api.call('incident/photo/remove', body: {'id': ph['id']});
    }
    if (f['veh'] == 1) expect(st['veh'], anyOf(isNull, isA<Map>()));
    final sv = await api.call('incident/state', query: {'since': '0', 'vs': '0'});
    if (sv['voice'] is Map) {
      final v = sv['voice'] as Map;
      expect(v['ch'], isA<List>());
      final sprechen = (v['ch'] as List).where((c) => c['speak'] == 1).toList();
      if (v['ann'] == 1 && sprechen.isNotEmpty) {
        // 0,1 s Stille als WAV (8 kHz, 8 Bit, mono)
        final wav = <int>[
          ...'RIFF'.codeUnits,
          0x44,
          3,
          0,
          0,
          ...'WAVEfmt '.codeUnits,
          16,
          0,
          0,
          0,
          1,
          0,
          1,
          0,
          0x40,
          0x1f,
          0,
          0,
          0x40,
          0x1f,
          0,
          0,
          1,
          0,
          8,
          0,
          ...'data'.codeUnits,
          0x20,
          3,
          0,
          0,
          ...List.filled(800, 128),
        ];
        final d = await api.call(
          'incident/voice',
          body: {'ch': sprechen.first['id'], 'data': base64Encode(wav), 'mime': 'audio/wav', 'dur': 900, 'rec_at': DateTime.now().millisecondsSinceEpoch ~/ 1000},
        );
        final s5 = await api.call('incident/state', query: {'since': '0', 'vs': '0'});
        expect(((s5['voice'] as Map)['items'] as List).any((x) => x['id'] == d['id']), isTrue);
        expect((await api.datei('voice/get', {'id': '${d['id']}'})).daten, isNotEmpty);
      }
      if (v['guests'] == 1 && (v['all_ch'] as List? ?? []).isNotEmpty) {
        final g = await api.call('incident/voice/guest/save', body: {'label': 'Polizei', 'ch': (v['ch'] as List).first['id'], 'speak': 0});
        expect('${g['url']}', contains('gast/funk/'));
        final s6 = await api.call('incident/state', query: {'since': '0'});
        expect(((s6['voice'] as Map)['guest_links'] as List).any((x) => x['id'] == g['id'] && '${x['token']}'.isNotEmpty), isTrue);
        await api.call('incident/voice/guest/remove', body: {'id': g['id']});
      }
    }
    if (st['docs'] is Map && (st['docs'] as Map)['on'] == 1) {
      final dl = await api.call('docs', query: {'q': 'ab'});
      expect(dl['folders'], isA<List>());
      expect(dl['hits'], isA<List>());
      final ds = (dl['docs'] as List).where((x) => x['active'] == 1).toList();
      if (ds.isNotEmpty) {
        final d = await api.call('doc', query: {'id': '${ds.first['id']}'});
        expect(d['title'], ds.first['title']);
        await api.call('doc/fav', body: {'id': d['id'], 'on': 1});
        expect(((await api.call('me'))['me']['docs'] as Map)['fav'], contains(d['id']));
        await api.call('doc/fav', body: {'id': d['id'], 'on': 0});
        if (d['kind'] == 'file' && d['file'] != null) expect((await api.datei('doc/get', {'id': '${d['id']}'})).daten, isNotEmpty);
      }
      expect((await api.call('doc/sugs', query: {'mine': '1'}))['list'], isA<List>());
    }
    if (st['cc'] is Map && (st['cc'] as Map)['can'] == 1) {
      final kl = (await api.call('incident/concepts'))['list'] as List;
      final frei = kl.where((x) => x['state'] == null && (x['items'] as List).isNotEmpty).toList();
      if (frei.isNotEmpty) {
        final c = frei.first;
        await api.call(
          'incident/concept/load',
          body: {
            'id': c['id'],
            'items': [(c['items'] as List).first['id']],
          },
        );
        final cc = (await api.call('incident/state', query: {'since': '0'}))['cc'] as Map;
        expect((cc['loaded'] as List).map((x) => x['concept_id']), contains(c['id']));
        await api.call('incident/concept/remove', body: {'id': c['id']});
      }
    }
    // Ausgangspunkte des Suchgebiets
    if ((st['incident'] as Map)['lat'] != null) expect(st['sources'], isNotEmpty);
    // Unwetterwarnungen
    if (st['meteo'] is Map) {
      expect((st['meteo'] as Map)['warn'], isA<List>());
      final m = await api.call('meteo');
      expect(m['warn'], isA<List>());
      expect(m['areas'], isA<Map>());
    }
    // Pegel, Abfluss und Fliessgeschwindigkeit
    expect(st['flow_area'], isA<Map>());
    expect(st.containsKey('hydro'), isTrue);
    final hy = await api.call('hydro', body: {'ids': <String>[]});
    expect(hy['stations'], isA<List>());
    expect((await api.call('hydro/flow', body: {'ids': <String>[]}))['flow'], isA<Map>());
    final hk = await api.call('hydro/reaches/map');
    expect(hk['reaches'], isA<List>());
    if ((hk['reaches'] as List).isNotEmpty) {
      final r = (hk['reaches'] as List).first;
      final pts = r['pts'] as List;
      expect((await api.call('hydro/along', body: {'a': pts.first, 'b': pts.last}))['reaches'], isA<List>());
    }
    final fa0 = st['flow_area'] as Map;
    await api.call('incident/flow/area', body: {'pct': 25});
    expect(((await api.call('incident/state', query: {'since': '0'}))['flow_area'] as Map)['pct'], 25);
    await api.call('incident/flow/area', body: {'pct': fa0['pct_own'] == 1 ? fa0['pct'] : null});
    try {
      final n = await api.call(
        'overpass',
        body: {
          'around': [500, 46.95, 7.44],
        },
        timeout: const Duration(seconds: 70),
      );
      expect(n['elements'], isA<List>());
    } on ApiError catch (e) {
      // Server erreicht keine Quelle: das Gerät soll selbst fragen
      expect(e.status, 502);
      expect(e.data?['query'], isA<String>());
      await api.call(
        'overpass/stat',
        body: {
          'results': [
            {'url': 'https://overpass.example/api/interpreter', 'ok': 0, 'ms': 12, 'err': 'Test'},
          ],
        },
      );
    }
    if (st['air'] == 1) expect((await api.call('incident/air'))['air'], isA<List>());
    expect(st['absent'], 0);
    expect(st['ex_lead'], isFalse);
    expect(st['ext_templates'], isA<List>());
    expect(st['others'], isA<List>());
    if (st['joint'] != null) expect((st['joint'] as Map)['msgs'], isA<List>());
    if (st['start_plans'] != null) expect(st['start_plans'], isA<List>());
    if (st['air_inc'] != null) {
      final vorher = st['air_inc'] as int;
      await api.call('incident/air/set', body: {'on': 1 - vorher});
      expect((await api.call('incident/state', query: {'since': '0'}))['air_inc'], 1 - vorher);
      await api.call('incident/air/set', body: {'on': vorher});
    }
    await api.call('incident/end');
    final st3 = await api.call('incident/state', query: {'since': '0'});
    expect(st3['incident'] == null || (st3['incident'] as Map)['id'] != s['id'], isTrue);
    if (st3['incident'] == null) {
      expect(st3['ex_plans'], isA<List>());
      expect(st3['ex_sched'], isA<List>());
      expect(st3['fb_open'], isA<int>());
      expect(st3['chk_open'], isA<int>());
    }
    expect(await istNeuerServer(url), isTrue);
    await api.call('logout');
  }, skip: url == null ? 'SWIFTWATER_URL fehlt' : null);
}
