// Rückfrage bei einem weiteren Alarm: Regeln, Brücke, Push, Karte mit beiden Antworten
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/alarmfrage.dart';
import 'package:swiftwater_rescue/inc/alarmfrage_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show alarmfragenAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/notify.dart';
import 'package:swiftwater_rescue/push.dart';

const _frage = '0193f2a0-7777-7abc-8def-0123456789ab', _e1 = '0193f2a0-1111-7abc-8def-0123456789ab';

/// Nimmt Antworten an oder lehnt sie ab und merkt sie
class _Antworten extends Api {
  _Antworten() : super('https://example.invalid/', 'demo');
  final gesendet = <Object?>[];
  ApiError? fehler;
  @override
  Future<Map<String, dynamic>> call(String route, {Object? body, Map<String, String>? query, Duration? timeout}) async {
    gesendet.add((route, body));
    if (fehler != null) throw fehler!;
    return {'ok': 1};
  }
}

class _Konto extends Account {
  _Konto(this.api) : super(id: demoId, base: demoBase, username: 'demo', token: 'demo');
  @override
  final Api api;
}

class Lager extends IncStore {
  Lager(List<J> fragen, [Api? api]) : super(api == null ? demoAccount() : _Konto(api)) {
    st = {'now': 1790000000, 'incident': {'id': 7, 'message': 'Test'}, 'can_manage': true, 'af': fragen};
  }
  @override
  Future<void> poll() async {}
}

J einsatz(int id) => {'id': id, 'kind_name': 'Einsatz', 'message': 'Erster $id\nmehr', 'at': 1790000000, 'adr': 'Seeweg $id'};
J frage({int id = 5, int rest = 60, List<J>? incs, String? done, String? by}) => {
      'id': id, 'subject': 'Boot gekentert', 'text': 'Zwei Personen', 'ort': {'adr': 'Hafen 9'}, 'at': 1790000000, //
      'bis': DateTime.now().millisecondsSinceEpoch + rest * 1000, 'incs': incs ?? [einsatz(7)], 'done': done, 'by': by,
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Regeln', () {
    test('Restzeit läuft auf null und nie darunter', () {
      final f = {'bis': 60000};
      expect([afRest(f, 0), afRest(f, 18500), afRest(f, 60000), afRest(f, 90000)], [60, 42, 0, 0]);
    });

    test('Entscheide nur zu Fragen, die hier offen waren', () {
      final l = [frage(id: 1), frage(id: 2, done: 'eigenes'), frage(id: 3, done: 'nachtrag')];
      expect(afSichtbar(l, {3}, {}).map((f) => f['id']), [1, 3]);
      expect(afSichtbar(l, {3}, {1, 3}), isEmpty);
    });

    test('Entscheid mit Name', () {
      expect(afEntscheid(frage(done: 'eigenes', by: 'Anna')), 'Anna: eigenes Ereignis, Alarm ausgelöst');
      expect(afEntscheid(frage(done: 'nachtrag')), 'Einsatzleitung: gehört zum laufenden Einsatz');
      expect(afEntscheid(frage(done: 'ausgeloest')), 'Ohne Antwort: Alarm ausgelöst');
    });

    test('Schliessen bringt einen anderen Alarm nicht zum Schweigen', () {
      expect(andererAlarm([afTag(5), 'm:3', 'mail_nachtrag:x'], afTag(5)), isFalse);
      for (final t in ['i:9', 'x:1', 'rueckzug:4', afTag(6)]) {
        expect(andererAlarm([afTag(5), t], afTag(5)), isTrue, reason: t);
      }
    });
  });

  test('Brücke: Frage des Servers, Restzeit auf der Uhr des Geräts', () {
    expect(alarmfragenAlt(null, 0), isEmpty);
    final f = alarmfragenAlt([
      {
        'id': _frage, 'einsatztypId': _e1, 'betreff': 'Alarm', 'text': 'Text', 'ort': {'adresse': 'Hafen 9', 'breite': null, 'laenge': null}, //
        'alarmzeit': '2026-12-26T12:00:00Z', 'frist': '2026-12-26T12:01:00Z', 'restS': 42, 'entscheid': null, 'entschiedenVon': null, 'einsatzId': null,
        'einsaetze': [
          {'id': _e1, 'typname': 'Einsatz', 'meldung': 'Erster', 'alarmzeit': '2026-12-26T11:50:00Z', 'einsatzort': {'adresse': 'Seeweg 3'}},
        ],
      },
    ], 1000).single;
    expect((f['id'], f['bis'], (f['ort'] as Map)['adr'], f['done']), (Ids.zahl(_frage), 43000, 'Hafen 9', null));
    expect((f['incs'] as List).single, containsPair('adr', 'Seeweg 3'));
  });

  test('Felder und Pfade stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('AlarmrueckfrageDto'), containsAll(['id', 'betreff', 'text', 'ort', 'alarmzeit', 'restS', 'einsaetze', 'entscheid', 'entschiedenVon']));
    expect(felder('AlarmrueckfrageEinsatzDto'), containsAll(['id', 'typname', 'meldung', 'alarmzeit', 'einsatzort']));
    expect(felder('AlarmantwortAnfrage'), unorderedEquals(['eigenes', 'einsatzId']));
    expect((j['paths'] as Map).keys, containsAll(['/api/t/{mandant}/alarmrueckfragen', '/api/t/{mandant}/alarmrueckfragen/{id}/antwort']));
  });

  test('Brücke: Antworten gehen an den richtigen Pfad', () async {
    final anfragen = <(String, String, Object?)>[];
    final client = MockClient((r) async {
      anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
      return http.Response('', 204);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'alarmfrage-test')).text;
      final api = Api('https://example.invalid/', token);
      await api.call('incident/af/answer', body: {'id': Ids.zahl(_frage), 'own': 1, 'inc': null});
      await api.call('incident/af/answer', body: {'id': Ids.zahl(_frage), 'own': 0, 'inc': Ids.zahl(_e1)});
    }, () => client);
    expect({for (final a in anfragen) (a.$1, a.$2)}, {('POST', '/api/t/dev/alarmrueckfragen/$_frage/antwort')});
    expect([for (final a in anfragen) a.$3], [{'eigenes': true, 'einsatzId': null}, {'eigenes': false, 'einsatzId': _e1}]);
  });

  test('Push: gleicher Schlüssel wie Abfrage, klingelt auch bei offener App; ein Nachtrag ist ein Hinweis', () {
    final d = pushDaten({'art': 'alarmfrage', 'mandant': 'dev', 'stufe': 'Kritisch', 'einsatzId': _e1, 'bezug': _frage, 'titel': 'T', 'text': 'B'});
    expect(pushSchluessel(d, 'm1'), afTag(Ids.zahl(_frage)));
    expect(pushSchluessel(d, 'm2'), afTag(Ids.zahl(_frage)));
    expect((d['crit'], d['hinweis']), ('1', '1'));
    final n = pushDaten({'art': 'mail_nachtrag', 'mandant': 'dev', 'stufe': 'Normal', 'einsatzId': _e1, 'titel': 'T', 'text': 'B'});
    expect(pushSchluessel(n, 'm1'), isNot(pushSchluessel(n, 'm2')));
    expect((n['crit'], n['hinweis']), ('0', '1'));
  });

  group('Karte', () {
    Future<void> zeigen(WidgetTester t, IncStore s, {Size groesse = const Size(360, 640)}) async {
      t.view.physicalSize = groesse;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(listenable: s, builder: (_, _) => AlarmfrageKarten(s: s)))));
    }

    testWidgets('zeigt Inhalt, Restzeit und beide Antworten, auch auf kleinem Bildschirm', (t) async {
      for (final g in const [Size(320, 420), Size(360, 640), Size(800, 360)]) {
        await zeigen(t, Lager([frage(rest: 75)]), groesse: g);
        expect(find.text('Boot gekentert'), findsOneWidget);
        expect(find.textContaining('Hafen 9'), findsOneWidget);
        expect(find.textContaining('Erster 7 · Seeweg 7'), findsOneWidget);
        expect(find.textContaining(RegExp(r'Löst in 1:1\d von selbst aus')), findsOneWidget);
        expect(t.widget<OutlinedButton>(find.byKey(const Key('af-gehoert-5'))).onPressed, isNotNull);
        expect(t.takeException(), isNull);
      }
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('bei mehreren Einsätzen zuerst wählen, auslösen geht immer', (t) async {
      await zeigen(t, Lager([frage(incs: [einsatz(7), einsatz(8)])]));
      expect(t.widget<OutlinedButton>(find.byKey(const Key('af-gehoert-5'))).onPressed, isNull);
      expect(t.widget<FilledButton>(find.byKey(const Key('af-eigenes-5'))).onPressed, isNotNull);
      await t.tap(find.byKey(const Key('af-wahl-5')));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Erster 8').last);
      await t.pumpAndSettle();
      expect(t.widget<OutlinedButton>(find.byKey(const Key('af-gehoert-5'))).onPressed, isNotNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('beide Antworten: gesendet und geschlossen; abgelehnt bleibt die Frage offen', (t) async {
      for (final (knopf, body) in [('af-eigenes-5', {'id': 5, 'own': 1, 'inc': null}), ('af-gehoert-5', {'id': 5, 'own': 0, 'inc': 7})]) {
        final api = _Antworten()..fehler = ApiError('Kein Netz', 0), s = Lager([frage()], api);
        await zeigen(t, s);
        await t.ensureVisible(find.byKey(Key(knopf)));
        await t.tap(find.byKey(Key(knopf)));
        await t.pump();
        await t.pump();
        expect(find.byKey(const Key('af-5')), findsOneWidget);
        expect(s.vorgemerkt, isFalse, reason: 'eine Antwort nach der Frist wäre falsch');
        api.fehler = null;
        await t.tap(find.byKey(Key(knopf)));
        await t.pump();
        await t.pump();
        expect(find.byKey(const Key('af-5')), findsNothing);
        expect(api.gesendet.map((x) => '$x'), List.filled(2, '${('incident/af/answer', body)}'));
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('abgelaufen: «Löst jetzt aus», die Antwort bleibt möglich', (t) async {
      await zeigen(t, Lager([frage(rest: -3)]));
      expect(find.text('Löst jetzt aus …'), findsOneWidget);
      expect(t.widget<FilledButton>(find.byKey(const Key('af-eigenes-5'))).onPressed, isNotNull);
      await t.pumpWidget(const SizedBox());
    });
  });

  test('Nach dem Schliessen und ohne Fragen ist nichts zu zeigen', () {
    final f = frage(), s = Lager([f]);
    expect(s.alarmfragen, hasLength(1));
    s.afSchliessen(f);
    expect(s.alarmfragen, isEmpty);
    expect((Lager([])..st = {'incident': null}).alarmfragen, isEmpty);
  });
}
