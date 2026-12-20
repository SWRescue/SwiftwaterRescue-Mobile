// Rückmeldung auf das Aufgebot (Issue #180): «Komme nicht», «Komme später», Vorschlag und Zähler je Einrückoption
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/inc/spaeter.dart';
import 'package:swiftwater_rescue/inc/store.dart' show ausgangArt;
import 'package:swiftwater_rescue/neu/bruecke.dart';

void main() {
  const direkt = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b', depot = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c';
  String? code(String? id) => switch (id) {
    direkt => 'direct',
    depot => 'depot',
    _ => null,
  };

  test('Brücke: eigene Rückmeldung, Vorschlag, Stufen und Zähler in der Form der App', () {
    final r = rueckmeldungAlt({
      'ich': {'teilnehmend': false, 'aufgeboten': true, 'rueckmeldung': 'spaeter', 'rueckgemeldet': '2026-12-19T22:00:00Z', 'kommtUm': '2026-12-19T22:30:00Z', 'vorschlag': depot},
      'einrueckoptionen': [
        {'id': direkt, 'anzahl': 3},
        {'id': depot, 'anzahl': 0},
        {'id': '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5d', 'anzahl': 9}, // unbekannt: fehlt
      ],
      'spaeterStufen': [20, 5],
      'spaeterFreiMax': 0,
      'rueckmeldungen': {
        'aufgeboten': 5,
        'kommen': 2,
        'spaeter': 1,
        'kommenNicht': 1,
        'offen': 1,
        'personen': [
          {'kontoId': direkt, 'name': 'Anna Muster', 'art': 'absage', 'zeit': '2026-12-19T22:01:00Z', 'kommtUm': null},
          {'kontoId': depot, 'name': 'Beat Beispiel', 'art': 'offen', 'zeit': null, 'kommtUm': null},
        ],
      },
    }, code);

    final ich = r['reply'] as Map;
    expect(ich['kind'], 'later');
    expect(ich['can'], isTrue);
    expect((ich['comes_at'] as int) - (ich['at'] as int), 1800);
    expect(r['suggest'], 'depot');
    expect(r['later_steps'], [5, 20]);
    expect(r['later_max'], 0);
    expect(r['mode_counts'], {'direct': 3, 'depot': 0});
    final alle = r['replies'] as Map;
    expect([alle['alarmed'], alle['come'], alle['later'], alle['no'], alle['open']], [5, 2, 1, 1, 1]);
    expect([for (final p in alle['people'] as List) (p as Map)['kind']], ['no', 'open']);
    expect((alle['people'] as List).first['user_id'], isA<int>());
  });

  test('Brücke: ohne Rückmeldungen (Einsatz beendet) und als Teilnehmende', () {
    final r = rueckmeldungAlt({
      'ich': {'teilnehmend': true, 'aufgeboten': true},
    }, code);
    expect((r['reply'] as Map)['kind'], isNull);
    expect((r['reply'] as Map)['can'], isFalse);
    expect(r['replies'], isNull);
    expect(r['later_steps'], [15, 30, 60]); // Vorgabe des Servers
    expect(r['later_max'], 240);
    expect(rueckArt['absage'], 'no');
  });

  test('Funkloch: Rückmeldungen werden vorgemerkt, die letzte gilt', () {
    expect(ausgangArt('incident/decline', {}), ('reply', 'reply'));
    expect(ausgangArt('incident/later', {'minutes': 15}), ('reply', 'reply'));
    expect(ausgangArt('incident/reply/undo', {}), isNull);
  });

  group('Demo', () {
    setUpAll(() {
      szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json')))
          Szenario(jsonDecode(f.readAsStringSync()) as Map<String, dynamic>),
      ];
    });
    final api = demoAccount().api;
    Future<Map<String, dynamic>> c(String r, [Map<String, dynamic>? b]) => api.call(r, body: b ?? {}, query: r == 'incident/state' ? {'since': '0'} : null);
    Future<String> err(String r, [Map<String, dynamic>? b]) async {
      try {
        await c(r, b);
        return '';
      } on ApiError catch (e) {
        return e.message;
      }
    }

    test('absagen, später kommen, zurücknehmen und doch kommen', () async {
      Demo.restart('bsp');
      var st = await c('incident/state');
      expect(st['reply']['can'], isTrue);
      expect(st['reply']['kind'], isNull);

      await c('incident/decline');
      st = await c('incident/state');
      expect(st['reply']['kind'], 'no');
      expect(st['replies']['no'], 1);

      expect(await err('incident/later', {'minutes': 0}), contains('Minuten'));
      await c('incident/later', {'minutes': 30});
      st = await c('incident/state');
      expect(st['reply']['kind'], 'later');
      expect((st['reply']['comes_at'] as int) - (st['reply']['at'] as int), 1800);

      await c('incident/reply/undo');
      expect((await c('incident/state'))['reply']['kind'], isNull);

      await c('incident/decline');
      await c('incident/join', {'mode': 'direct'});
      st = await c('incident/state');
      expect(st['reply']['kind'], isNull); // die Annahme hebt die Absage auf
      expect(st['reply']['can'], isFalse);
      expect(st['mode_counts']['direct'], greaterThanOrEqualTo(1));
      expect(await err('incident/decline'), contains('schon teil'));
    });
  });

  testWidgets('Blatt «Komme später»: Stufe wählen und freie Minuten bis zum Höchstwert', (t) async {
    int? gewaehlt;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () async => gewaehlt = await showModalBottomSheet<int>(context: c, builder: (_) => const SpaeterBlatt(steps: [15, 30], max: 90)),
                    child: const Text('auf'))))));

    await t.tap(find.text('auf'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('spaeter-30')));
    await t.pumpAndSettle();
    expect(gewaehlt, 30);

    await t.tap(find.text('auf'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('spaeter-frei')), '120');
    await t.tap(find.text('OK'));
    await t.pump();
    expect(find.text('1 bis 90 Minuten'), findsOneWidget);
    await t.enterText(find.byKey(const Key('spaeter-frei')), '45');
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
    expect(gewaehlt, 45);
  });

  testWidgets('Blatt «Komme später» ohne freie Eingabe', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SpaeterBlatt(steps: [5], max: 0))));
    expect(find.byKey(const Key('spaeter-5')), findsOneWidget);
    expect(find.byKey(const Key('spaeter-frei')), findsNothing);
  });
}
