// Aufträge der Einsatzleitung (SWRescue/SwiftwaterRescue#117): Brücke, Push-Schlüssel und Hilfen des Fensters
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/inc/tasks.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/push.dart';

void main() {
  const auftrag = '0193f2a0-1111-7abc-8def-0123456789ab', anna = '0193f2a0-2222-7abc-8def-0123456789ab', beat = '0193f2a0-3333-7abc-8def-0123456789ab';
  const rolle = '0193f2a0-4444-7abc-8def-0123456789ab', boot = '0193f2a0-5555-7abc-8def-0123456789ab', marke = '0193f2a0-6666-7abc-8def-0123456789ab';

  test('Brücke: Aufträge der Lage in der Form der App', () {
    final r = auftraegeAlt({
      'auftraege': [
        {
          'id': auftrag,
          'nummer': '4',
          'kuerzel': 'A4',
          'titel': 'Linkes Ufer absuchen',
          'bemerkung': null,
          'farbe': '#1f6fd1',
          'ort': 'abschnitt',
          'markierungId': null,
          'linie': [
            [47.05, 8.3],
            ['47.06', '8.31'],
            [47.07],
          ],
          'laengeMeter': 850.4,
          'seite': 'links',
          'absucheMarkieren': true,
          'personen': [
            {'kontoId': anna, 'name': 'Anna Muster'},
          ],
          'rollen': [rolle],
          'fahrzeuge': [boot],
          'status': 'Uebernommen',
          'erteiltVon': {'kontoId': beat, 'name': 'Beat Beispiel'},
          'erteilt': '2026-12-20T10:00:00Z',
          'uebernommenVon': {'kontoId': anna, 'name': 'Anna Muster'},
          'uebernommen': '2026-12-20T10:02:00Z',
          'abgeschlossenVon': null,
          'abgeschlossen': null,
          'ergebnis': null,
          'rueckmeldung': null,
          'erinnert': null,
          'meiner': true,
          'abgesucht': false,
          'bereitBis': '2026-12-20T10:30:00Z',
        },
      ],
      'auftragsfahrzeuge': [
        {'id': boot, 'name': 'Boot 1', 'kuerzel': 'B1'},
      ],
    });
    final a = (r['tasks'] as List).single as Map;
    expect(a['id'], Ids.zahl(auftrag));
    expect([a['nr'], a['code'], a['title'], a['st'], a['place'], a['side']], [4, 'A4', 'Linkes Ufer absuchen', 'taken', 'abschnitt', 'links']);
    expect(a['line'], [
      [47.05, 8.3],
      [47.06, 8.31],
    ]);
    expect(a['len'], 850.4);
    expect([a['sweep'], a['mine'], a['swept']], [1, 1, 0]);
    expect((a['users'] as List).single, {'id': Ids.zahl(anna), 'name': 'Anna Muster'});
    expect(a['roles'], [Ids.zahl(rolle)]);
    expect(a['vehs'], [Ids.zahl(boot)]);
    expect((a['taken_by'] as Map)['id'], Ids.zahl(anna));
    expect((a['taken_at'] as int) - (a['at'] as int), 120);
    expect(a['closed_by'], isNull);
    expect((a['ready'] as int) - (a['at'] as int), 1800);
    expect(r['task_vehs'], [
      {'id': Ids.zahl(boot), 'name': 'Boot 1', 'code': 'B1'},
    ]);
  });

  test('Brücke: ohne Liste keine Aufträge (Funktion aus oder nicht teilnehmend)', () {
    expect(auftraegeAlt({'auftraege': null}), isEmpty);
    expect(auftraegeAlt({}), isEmpty);
    expect(auftraegeAlt({'auftraege': []})['tasks'], isEmpty);
  });

  test('Brücke: Anfrage zum Erteilen je Ort', () {
    for (final g in [anna, rolle, boot, marke]) {
      Ids.zahl(g);
    }
    final ab = auftragAnfrage({
      'title': '  Linkes Ufer absuchen ',
      'note': ' ',
      'color': '#1f6fd1',
      'place': 'abschnitt',
      'poi_id': Ids.zahl(marke),
      'line': [
        [47.05, 8.3],
        [47.06, 8.31],
      ],
      'len': 850.4,
      'side': 'links',
      'sweep': 1,
      'users': [Ids.zahl(anna), 999], // unbekannte Kennung fällt weg
      'roles': [Ids.zahl(rolle)],
      'vehs': [Ids.zahl(boot)],
    });
    expect([ab['titel'], ab['bemerkung'], ab['ort'], ab['markierungId'], ab['seite'], ab['absucheMarkieren']], ['Linkes Ufer absuchen', null, 'abschnitt', null, 'links', true]);
    expect((ab['linie'] as List).length, 2);
    expect(ab['laengeMeter'], 850.4);
    expect([ab['personen'], ab['rollen'], ab['fahrzeuge']], [
      [anna],
      [rolle],
      [boot],
    ]);

    final mk = auftragAnfrage({'title': 'Sichern', 'place': 'markierung', 'poi_id': Ids.zahl(marke), 'line': [[1, 2], [3, 4]], 'side': 'links', 'sweep': 1});
    expect([mk['ort'], mk['markierungId'], mk['linie'], mk['laengeMeter'], mk['seite'], mk['absucheMarkieren']], ['markierung', marke, null, null, null, false]);
    final oh = auftragAnfrage({'title': 'Material holen', 'note': 'beim Depot', 'place': 'irgendwas'});
    expect([oh['ort'], oh['bemerkung'], oh['personen']], ['ohne', 'beim Depot', isEmpty]);
  });

  test('Brücke: Frist «Bereit bis» geht nur geändert an den Server', () {
    final ohne = auftragAnfrage({'title': 'Posten'});
    expect(ohne.containsKey('bereitBis') || ohne.containsKey('ohneBereitBis'), isFalse);
    final z = DateTime.utc(2026, 12, 20, 10, 30);
    final mit = auftragAnfrage({'title': 'Posten', 'ready': z.millisecondsSinceEpoch ~/ 1000});
    expect(DateTime.parse('${mit['bereitBis']}'), z);
    expect('${mit['bereitBis']}', endsWith('Z'));
    expect(mit.containsKey('ohneBereitBis'), isFalse);
    final weg = auftragAnfrage({'title': 'Posten', 'ready': null});
    expect([weg['ohneBereitBis'], weg.containsKey('bereitBis')], [true, false]);
  });

  test('Frist: Uhrzeit meint den nächstgelegenen Zeitpunkt, Datum nur an einem anderen Tag', () {
    final spaet = DateTime(2026, 12, 20, 23, 50), frueh = DateTime(2026, 12, 21, 0, 5), tag = DateTime(2026, 12, 20, 14);
    expect(taskReadyAt(0, 10, spaet), DateTime(2026, 12, 21, 0, 10));
    expect(taskReadyAt(23, 58, frueh), DateTime(2026, 12, 20, 23, 58));
    expect(taskReadyAt(15, 30, tag), DateTime(2026, 12, 20, 15, 30));
    final ts = DateTime(2026, 12, 21, 0, 10).millisecondsSinceEpoch ~/ 1000;
    expect(taskReadyTxt(ts, frueh), '00:10');
    expect(taskReadyTxt(ts, spaet), '21.12., 00:10');
  });

  test('Push: jede Meldung zu einem Auftrag erhält einen eigenen Schlüssel', () {
    const e = '0193f2a0-1234-7abc-8def-0123456789ab';
    final d = pushDaten({'art': 'auftrag', 'mandant': 'dev', 'stufe': 'Normal', 'titel': 'Neuer Auftrag A4', 'text': 'Linkes Ufer absuchen', 'einsatzId': e, 'bezug': auftrag});
    expect(d['tag'], 'a:${Ids.zahl(auftrag)}');
    expect(d['rep'], '1');
    expect(pushSchluessel(d, 'm1'), 'a:${Ids.zahl(auftrag)}:m1');
    expect(pushSchluessel(d, 'm2'), isNot(pushSchluessel(d, 'm1')));
    expect(pushSchluessel(d, ''), 'a:${Ids.zahl(auftrag)}');
    // andere Meldungen behalten ihren Schlüssel (nichts meldet doppelt)
    expect(pushSchluessel(pushDaten({'art': 'alarm', 'mandant': 'dev', 'einsatzId': e}), 'm1'), 'i:${Ids.zahl(e)}');
  });

  group('Hilfen des Fensters', () {
    Map<String, dynamic> t(int id, int nr, String st, {bool mine = false, int? takenBy, List<int> users = const [], List<int> roles = const []}) => {
          'id': id,
          'nr': nr,
          'code': 'A$nr',
          'st': st,
          'mine': mine ? 1 : 0,
          'taken_by': takenBy == null ? null : {'id': takenBy, 'name': 'x'},
          'users': [for (final u in users) {'id': u, 'name': 'u$u'}],
          'roles': roles,
        };

    test('Reihenfolge: eigene laufende voran, abgeschlossene neuste zuerst', () {
      final o = taskOrder([t(1, 1, 'done'), t(2, 2, 'open'), t(3, 3, 'taken', mine: true), t(4, 4, 'cancelled'), t(5, 5, 'open', mine: true)]);
      expect([for (final a in o.run) a['nr']], [3, 5, 2]);
      expect([for (final a in o.closed) a['nr']], [4, 1]);
      expect([for (final a in taskMineOpen([...o.run, ...o.closed])) a['nr']], [5]);
    });

    test('Auftrag je Person: übernommen vor offen, Spezialrolle zählt, Ausgetretene nicht', () {
      final ppl = [
        {'user_id': 10, 'role_id': 7, 'left_at': null},
        {'user_id': 11, 'role_id': 7, 'left_at': 123},
        {'user_id': 12, 'role_id': null, 'left_at': null},
      ];
      final m = taskByUser([t(1, 1, 'open', users: [12], roles: [7]), t(2, 2, 'taken', takenBy: 12), t(3, 3, 'done', takenBy: 10)], ppl);
      expect(m[12]!['nr'], 2);
      expect(m[10]!['nr'], 1);
      expect(m.containsKey(11), isFalse);
    });

    test('Mitte der Linie nach Länge', () {
      expect(taskMid(const []), isNull);
      final m = taskMid(const [LatLng(47, 8), LatLng(47, 8.01), LatLng(47, 8.04)])!;
      expect(m.longitude, closeTo(8.02, 1e-4));
      expect(taskLine({'line': [[47, 8], ['47.1', 8.1], [1]]}).length, 2);
    });
  });
}
