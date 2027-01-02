// Stellvertretung: Frage beim Erfassen der Abwesenheit, Antworten, eigene Seite, Profil, Brücke zur neuen API
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/prefs.dart';
import 'package:swiftwater_rescue/inc/stellvertretung.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const _v = '0193f2a0-1111-7abc-8def-0123456789ab', _abw = '0193f2a0-2222-7abc-8def-0123456789ab', _anna = '0193f2a0-3333-7abc-8def-0123456789ab', _beat = '0193f2a0-4444-7abc-8def-0123456789ab';

Map<String, dynamic> umfang(String bereich, List<String> namen) => {'bereich': bereich, 'namen': namen};

Map<String, dynamic> eintrag({String stand = 'angefragt', bool laufend = true, Object? offen, bool staendig = false, bool nurFaelliges = true}) => {
      'id': _v, 'kontoId': _beat, 'name': 'Beat Muster', 'vertretungId': _anna, 'vertretung': 'Anna Muster', 'abwesenheitId': staendig ? null : _abw, //
      'von': DateTime(2030, 1, 4, 8).toUtc().toIso8601String(), 'bis': null, 'laufend': laufend, 'stand': stand, 'nurFaelliges': nurFaelliges,
      'umfang': [umfang('fahrzeuge', ['Raft 7'])], 'offen': offen,
    };

Map<String, dynamic> antwort({List<Map<String, dynamic>>? verantwortung, List<Map<String, dynamic>> meine = const [], List<Map<String, dynamic>> fuer = const [], List<Map<String, dynamic>> erledigt = const []}) => {
      'verantwortung': verantwortung ?? [umfang('fahrzeuge', ['Raft 7']), umfang('material', ['Seile', 'Westen'])],
      'fristen': ['2030-01-05', null, '2030-03-01'],
      'kandidaten': [
        {'kontoId': _anna, 'name': 'Anna Muster', 'bereiche': ['fahrzeuge']},
      ],
      'meine': meine, 'fuer': fuer, 'erledigt': erledigt,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> zeigen(WidgetTester t, Widget w) async {
    await hoch(t);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [w]))));
    await t.pumpAndSettle();
  }

  test('Umfang und Fälliges', () {
    expect(umfangText([umfang('fahrzeuge', ['Raft 7']), umfang('material', ['a', 'b']), umfang('budget', [])]), 'Fahrzeug Raft 7, 2 Materialkategorien');
    final f = ['2030-01-05', null, '2030-03-01'];
    expect(faelligBis(f, DateTime(2030, 1, 5, 6)), 2);
    expect(faelligBis(f, DateTime(2030, 1, 4)), 1); // ohne Frist wartet etwas auf einen Entscheid
    expect(faelligBis(f, null), 3);
  });

  group('Wer vertritt dich?', () {
    testWidgets('Wahl und Umfang gehen als Wunsch mit', (t) async {
      final w = <Map<String, dynamic>?>[];
      await zeigen(t, VertretungWunsch(api: TestApi({'stellvertretung': antwort()}), bis: DateTime(2030, 1, 31), onWunsch: w.add));
      expect(w.single, {'kontoId': null, 'nurFaelliges': true});
      expect(find.text('Fahrzeug Raft 7, 2 Materialkategorien'), findsOneWidget);
      expect(find.text('In dieser Zeit sind 2 Punkte fällig.'), findsOneWidget);
      await t.tap(find.byKey(const Key('vertretung-wahl')));
      await t.pumpAndSettle();
      await t.tap(find.text('Anna Muster').last);
      await t.pumpAndSettle();
      expect(w.last, {'kontoId': _anna, 'nurFaelliges': true});
      expect(find.text('Diese Person kann nicht übernehmen:'), findsOneWidget);
      expect(find.text('2 Materialkategorien'), findsOneWidget);
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      expect(w.last, {'kontoId': _anna, 'nurFaelliges': false});
    });

    testWidgets('Bisherige Wahl ist vorgewählt, auch wenn die Person nicht mehr wählbar ist', (t) async {
      final w = <Map<String, dynamic>?>[];
      final a = antwort(meine: [eintrag(stand: 'zugesagt', nurFaelliges: false)])..['kandidaten'] = <Map<String, dynamic>>[];
      await zeigen(t, VertretungWunsch(api: TestApi({'stellvertretung': a}), abwesenheitId: _abw, onWunsch: w.add));
      expect(t.takeException(), isNull);
      expect(w.single, {'kontoId': _anna, 'nurFaelliges': false});
      expect(find.text('Anna Muster'), findsOneWidget);
    });

    testWidgets('Ständige Vertretung springt ein', (t) async {
      await zeigen(t, VertretungWunsch(api: TestApi({'stellvertretung': antwort(meine: [eintrag(stand: 'zugesagt', staendig: true)])}), onWunsch: (_) {}));
      expect(find.text('Ohne eigene Wahl springt deine ständige Vertretung ein:'), findsOneWidget);
    });

    testWidgets('Ohne Verantwortung ein Hinweis, auf einem älteren Server nichts; beides ohne Wunsch', (t) async {
      final w = <Map<String, dynamic>?>[];
      await zeigen(t, VertretungWunsch(api: TestApi({'stellvertretung': antwort(verantwortung: [])}), onWunsch: w.add));
      expect(find.textContaining('Darum braucht es hier keine Vertretung.'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await zeigen(t, VertretungWunsch(api: TestApi({'stellvertretung': ApiError('x', 404)}), onWunsch: w.add));
      expect(find.byType(Text), findsNothing);
      expect(w, everyElement(isNull));
    });

    testWidgets('Ohne Netz: Fehler und erneut versuchen', (t) async {
      final api = TestApi({'stellvertretung': ApiError('Keine Verbindung zum Server')}), w = <Map<String, dynamic>?>[];
      await zeigen(t, VertretungWunsch(api: api, onWunsch: w.add));
      expect(w, isEmpty);
      api.antworten['stellvertretung'] = antwort();
      await t.tap(find.text('Erneut versuchen'));
      await t.pumpAndSettle();
      expect(find.text('Wer vertritt dich?'), findsOneWidget);
    });
  });

  group('Ich vertrete', () {
    testWidgets('Anfrage zusagen', (t) async {
      final api = TestApi({'stellvertretung': antwort(fuer: [eintrag()]), 'stellvertretung/antwort': <String, dynamic>{}});
      await zeigen(t, Stellvertretungen(s: IncStore(TestKonto(api))));
      expect(find.text('Beat Muster'), findsOneWidget);
      expect(find.text('Fr 04.01. 08:00 – bis auf Weiteres'), findsOneWidget);
      api.antworten['stellvertretung'] = antwort(fuer: [eintrag(stand: 'zugesagt', offen: 2)]);
      await t.tap(find.text('Ich übernehme'));
      await t.pumpAndSettle();
      expect(api.aufrufe.where((a) => a.$1 == 'stellvertretung/antwort').single.$2, {'id': _v, 'zusage': true});
      expect(find.text('Vertretung zugesagt.'), findsOneWidget);
      expect(find.text('2 Punkte offen'), findsOneWidget);
      expect(find.text('Ich übernehme'), findsNothing);
    });

    testWidgets('Zusage zurücknehmen erst nach einer Rückfrage', (t) async {
      final api = TestApi({'stellvertretung': antwort(fuer: [eintrag(stand: 'zugesagt')]), 'stellvertretung/antwort': <String, dynamic>{}});
      await zeigen(t, Stellvertretungen(s: IncStore(TestKonto(api))));
      bool gesendet() => api.aufrufe.any((a) => a.$1 == 'stellvertretung/antwort');
      await t.tap(find.text('Zusage zurücknehmen'));
      await t.pumpAndSettle();
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(gesendet(), isFalse);
      await t.tap(find.text('Zusage zurücknehmen'));
      await t.pumpAndSettle();
      await t.tap(find.text('Zurücknehmen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.firstWhere((a) => a.$1 == 'stellvertretung/antwort').$2, {'id': _v, 'zusage': false});
    });

    testWidgets('Im Profil ohne Vertretung unsichtbar; die Seite zeigt auch, wer mich vertritt und was erledigt ist', (t) async {
      final erledigt = {'zeit': DateTime(2030, 1, 4, 9).toUtc().toIso8601String(), 'person': 'Anna Muster', 'bereich': 'fahrzeuge', 'art': 'erledigt', 'text': 'Öl gewechselt', 'ziel': null};
      final api = TestApi({'stellvertretung': antwort(meine: [eintrag()], erledigt: [erledigt])}), s = IncStore(TestKonto(api));
      await zeigen(t, Stellvertretungen(s: s));
      expect(find.byType(Text), findsNothing);
      await t.pumpWidget(MaterialApp(home: StellvertretungSeite(s: s)));
      await t.pumpAndSettle();
      expect(find.text('Du vertrittst niemanden.'), findsOneWidget);
      expect(find.text('Mich vertritt'), findsOneWidget);
      expect(find.text('Angefragt'), findsOneWidget);
      expect(find.text('Erledigt · Fr 04.01. 09:00 · Anna Muster'), findsOneWidget);
    });

    testWidgets('Ein Hinweis bei offener App lädt neu', (t) async {
      final api = TestApi({'stellvertretung': antwort()});
      await zeigen(t, Stellvertretungen(s: IncStore(TestKonto(api))));
      expect(find.text('Beat Muster'), findsNothing);
      api.antworten['stellvertretung'] = antwort(fuer: [eintrag()]);
      stellvertretungStand.value++;
      await t.pumpAndSettle();
      expect(find.text('Beat Muster'), findsOneWidget);
    });
  });

  testWidgets('Profil: Vertretung steht bei der Abwesenheit und geht beim Ändern mit', (t) async {
    final api = TestApi({
      'absences': {
        'data': [
          {'id': 7, 'guid': _abw, 'mandanten': ['m1'], 'kind': 'abs', 'from_at': 1893744000, 'until_at': null, 'note': 'Ferien', 'now': 1},
        ],
      },
      'avail/rules': {'rules': <Object>[]},
      'stellvertretung': antwort(meine: [eintrag()]),
      'absence/save': <String, dynamic>{},
    });
    final s = IncStore(TestKonto(api))..me = {'id': 1, 'name': 'Beat Muster', 'username': 'beat'};
    await hoch(t);
    await t.pumpWidget(MaterialApp(home: PrefsPage(s: s, onLogout: () async {})));
    await t.pump(const Duration(milliseconds: 300));
    await t.scrollUntilVisible(find.text('+ Abwesenheit erfassen'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Anna Muster'), findsOneWidget);
    expect(find.text('Angefragt'), findsOneWidget);
    await t.tap(find.text('Ändern').first);
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Wer vertritt dich?'), findsOneWidget);
    await t.tap(find.text('Speichern'));
    await t.pump(const Duration(milliseconds: 500));
    final body = api.aufrufe.firstWhere((a) => a.$1 == 'absence/save').$2!;
    expect(body['id'], 7);
    expect(body['mandanten'], ['m1']);
    expect(body['stellvertretung'], {'kontoId': _anna, 'nurFaelliges': true});
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  test('Brücke: Pfade und Inhalt; ohne Wunsch fehlt das Feld', () async {
    final anfragen = <(String, String, Object?)>[];
    final client = MockClient((r) async {
      anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
      return r.url.path.endsWith('/antwort') ? http.Response('', 204) : http.Response.bytes(utf8.encode(jsonEncode(antwort())), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'stellvertretung-test')).text;
      final api = Api('https://example.invalid/', token);
      expect(await api.call('stellvertretung'), antwort());
      await api.call('stellvertretung/antwort', body: {'id': _v, 'zusage': true});
      await api.call('absence/save', body: {'from': 1893744000, 'until': null, 'kind': 'abs', 'note': '', 'stellvertretung': {'kontoId': _anna, 'nurFaelliges': true}});
      await api.call('absence/save', body: {'from': 1893744000, 'until': null, 'kind': 'abs', 'note': '', 'mandanten': ['m1']});
      const ich = '/api/t/dev/ich';
      expect((anfragen[0].$1, anfragen[0].$2), ('GET', '$ich/stellvertretungen'));
      expect((anfragen[1].$1, anfragen[1].$2), ('POST', '$ich/stellvertretungen/$_v/antwort'));
      expect(anfragen[1].$3, {'zusage': true});
      final mit = anfragen[2].$3 as Map, ohne = anfragen[3].$3 as Map;
      expect(mit['stellvertretung'], {'kontoId': _anna, 'nurFaelliges': true});
      expect(mit['mandanten'], isNull);
      expect(ohne.containsKey('stellvertretung'), isFalse);
      expect(ohne['mandanten'], ['m1']);
    }, () => client);
  });

  test('Hinweis führt zur Seite und steht an der Glocke', () {
    for (final k in ['stellvertretung', 'stellvertretung:m1']) {
      expect((istStellvertretung(k), istGlocke(k), istAnfrage(k)), (true, true, false), reason: k);
    }
    expect(istStellvertretung('stellvertretungen'), isFalse);
    expect(istStellvertretung(null), isFalse);
  });
}
