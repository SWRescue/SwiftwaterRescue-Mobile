// Terminumfragen: Karte, Liste, Antwort je Termin, geänderte Termine, Unterbruch durch einen Alarm, Brücke
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/terminumfragen.dart';
import 'package:swiftwater_rescue/monitor.dart' show umfrageStand;
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const id = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> termin(String t, {String? antwort, bool abwesend = false, int tag = 1, String? bis, List<String> ja = const []}) => {
      'id': t, 'von': DateTime(2099, 5, tag, 19).toUtc().toIso8601String(), 'bis': bis ?? DateTime(2099, 5, tag, 21, 30).toUtc().toIso8601String(), //
      'antwort': antwort, 'abwesend': abwesend, 'ja': ja.length, 'wennNoetig': 0, 'nein': 0, 'jaNamen': ja, 'wennNoetigNamen': <String>[], 'neinNamen': <String>[],
    };

Map<String, dynamic> umfrage(List<Map<String, dynamic>> termine, {bool offen = true, bool beantwortet = false, bool namen = true}) => {
      'id': id, 'titel': 'Nachtübung', 'typname': 'Übung', 'typfarbe': '#1d7fd1', 'ort': 'Werkhof', 'von': 'Anna Muster', //
      'schluss': DateTime(2099, 4, 20, 18).toUtc().toIso8601String(), 'offen': offen, 'beantwortet': beantwortet, 'namenSichtbar': namen, 'termine': termine,
    };

Map<String, dynamic> antwort(List<Map<String, dynamic>> l) => {'data': l};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<IncStore> seite(WidgetTester t, TestApi a, Map<String, dynamic> u, {IncStore? store}) async {
    await hoch(t);
    final s = store ?? IncStore(TestKonto(a));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => TerminumfrageSeite(s: s, umfrage: u))), child: const Text('auf'))))));
    await t.tap(find.text('auf'));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> waehlen(WidgetTester t, String k) async {
    await t.tap(find.byKey(ValueKey(k)));
    await t.pumpAndSettle();
  }

  Future<void> tippen(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  bool gewaehlt(WidgetTester t, String k) => t.widget<ChoiceChip>(find.byKey(ValueKey(k))).selected;

  testWidgets('erst mit einer Antwort zu jedem Termin; bei Abwesenheit ist «Nein» vorgewählt', (t) async {
    final a = TestApi({'terminumfragen/antwort': antwort([])});
    await seite(t, a, umfrage([termin('a'), termin('b', abwesend: true, tag: 2), termin('c', tag: 3)]));
    expect(gewaehlt(t, 'nein-b'), isTrue);
    expect(find.text('Du bist dann abwesend.'), findsOneWidget);
    await waehlen(t, 'ja-a');
    await tippen(t, 'Antwort senden');
    expect(find.text('Bitte zu jedem Termin antworten.'), findsOneWidget);
    expect(a.aufrufe, isEmpty);
    await waehlen(t, 'wenn_noetig-c');
    await tippen(t, 'Antwort senden');
    expect(a.aufrufe.single.$1, 'terminumfragen/antwort');
    expect(a.aufrufe.single.$2, {
      'id': id,
      'antworten': [
        {'terminId': 'a', 'antwort': 'ja'},
        {'terminId': 'b', 'antwort': 'nein'},
        {'terminId': 'c', 'antwort': 'wenn_noetig'},
      ],
    });
    expect(find.byType(TerminumfrageSeite), findsNothing);
    expect(find.textContaining('Deine Antwort ist gespeichert.'), findsOneWidget);
  });

  testWidgets('Angaben, Zeiten über Mitternacht und Namen nach Wahl der Umfrage', (t) async {
    final x = termin('a', antwort: 'ja', ja: ['Beat Beispiel'], bis: DateTime(2099, 5, 2, 1).toUtc().toIso8601String());
    await seite(t, TestApi({}), umfrage([x], beantwortet: true));
    for (final x in ['Nachtübung', 'Umfrage von Anna Muster', 'Werkhof', 'offen bis 20.04.2099 18:00', 'Fr 01.05.2099', '19:00 – Sa 02.05.2099 01:00', 'Antwort ändern']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    expect(gewaehlt(t, 'ja-a'), isTrue);
    await tippen(t, '1 Ja, 0 Wenn nötig');
    expect(find.text('Ja: Beat Beispiel'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await seite(t, TestApi({}), umfrage([x], namen: false));
    expect(find.text('1 Ja, 0 Wenn nötig'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
  });

  testWidgets('geschlossen: ansehen ja, antworten nein', (t) async {
    await seite(t, TestApi({}), umfrage([termin('a', antwort: 'ja')], offen: false));
    expect(find.text('geschlossen seit 20.04.2099 18:00'), findsOneWidget);
    expect(t.widget<ChoiceChip>(find.byKey(const ValueKey('nein-a'))).onSelected, isNull);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('Termin inzwischen geändert: neuer Stand, die übrige Wahl bleibt; ohne Umfrage steht das da', (t) async {
    final a = TestApi({
      'terminumfragen/antwort': ApiError('Bitte nochmals', 409),
      'terminumfragen': antwort([umfrage([termin('a'), termin('neu', tag: 9)])]),
    });
    await seite(t, a, umfrage([termin('a'), termin('b', tag: 2)]));
    await waehlen(t, 'ja-a');
    await waehlen(t, 'ja-b');
    await tippen(t, 'Antwort senden');
    expect(find.text('Bitte nochmals'), findsOneWidget);
    expect(find.byKey(const ValueKey('termin-b')), findsNothing);
    expect((gewaehlt(t, 'ja-a'), gewaehlt(t, 'ja-neu')), (true, false));
    a.antworten['terminumfragen'] = antwort([]);
    await waehlen(t, 'nein-neu');
    await tippen(t, 'Antwort senden');
    expect(find.text('Diese Umfrage ist abgeschlossen, oder du bist nicht mehr gefragt.'), findsOneWidget);
  });

  testWidgets('ohne Netz bleibt die Wahl stehen', (t) async {
    final a = TestApi({'terminumfragen/antwort': ApiError('Keine Verbindung zum Server', 0)});
    await seite(t, a, umfrage([termin('a')]));
    await waehlen(t, 'ja-a');
    await tippen(t, 'Antwort senden');
    expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
    expect(gewaehlt(t, 'ja-a'), isTrue);
    expect(a.aufrufe, hasLength(1));
  });

  testWidgets('ein Alarm schliesst die Seite, die Wahl steht beim nächsten Öffnen wieder da', (t) async {
    final a = TestApi({}), u = umfrage([termin('a')]);
    final s = await seite(t, a, u);
    await waehlen(t, 'wenn_noetig-a');
    s.alarm = AlarmItem('Alarm', '', 'e:1', 'high', null, null);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(find.byType(TerminumfrageSeite), findsNothing);
    s.alarm = null;
    await seite(t, a, u, store: s);
    expect(gewaehlt(t, 'wenn_noetig-a'), isTrue);
  });

  testWidgets('Karte und Liste: nur was noch offen ist; nach der Antwort neu geladen', (t) async {
    await hoch(t);
    final a = TestApi({'terminumfragen': antwort([umfrage([termin('a')])]), 'terminumfragen/antwort': antwort([])});
    await t.pumpWidget(MaterialApp(home: Scaffold(body: TerminumfragenKarte(s: IncStore(TestKonto(a))))));
    await t.pumpAndSettle();
    expect(find.text('Offene Terminumfragen (1)'), findsOneWidget);
    expect(find.text('Antwort fehlt'), findsOneWidget);
    await tippen(t, 'Ansehen und antworten');
    await tippen(t, 'Nachtübung');
    await waehlen(t, 'ja-a');
    a.antworten['terminumfragen'] = antwort([umfrage([termin('a', antwort: 'ja')], beantwortet: true)]);
    await tippen(t, 'Antwort senden');
    expect(find.text('beantwortet'), findsOneWidget);
    a.antworten['terminumfragen'] = antwort([umfrage([termin('a')], offen: false)]);
    umfrageStand.value++; // ein Hinweis bei offener App
    await t.pumpAndSettle();
    expect(find.textContaining('geschlossen seit'), findsOneWidget);
  });

  testWidgets('ohne offene Umfrage und mit älterem Server steht keine Karte, die Liste ist leer', (t) async {
    for (final Object x in [antwort([umfrage([termin('a')], offen: false)]), ApiError('Nicht gefunden', 404)]) {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: TerminumfragenKarte(s: IncStore(TestKonto(TestApi({'terminumfragen': x})))))));
      await t.pumpAndSettle();
      expect(find.textContaining('Terminumfragen'), findsNothing);
      await t.pumpWidget(const SizedBox());
    }
    await t.pumpWidget(MaterialApp(home: TerminumfragenSeite(s: IncStore(TestKonto(TestApi({'terminumfragen': ApiError('Nicht gefunden', 404)}))))));
    await t.pumpAndSettle();
    expect(find.text('Zurzeit gibt es keine offene Terminumfrage für dich.'), findsOneWidget);
  });

  test('Brücke: Adressen, Inhalt und Fehler in Worten', () async {
    final anfragen = <String>[];
    final client = MockClient((r) async {
      anfragen.add('${r.method} ${r.url} ${r.body}');
      if (r.method == 'PUT') return http.Response(jsonEncode({'title': 'x', 'code': 'terminumfrage.geschlossen'}), 409);
      return http.Response('[]', 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'umfragen-test')).text;
      final api = Api('https://example.invalid/', token);
      expect(await api.call('terminumfragen'), {'data': <Object>[]});
      final l = [{'terminId': 'a', 'antwort': 'ja'}];
      await expectLater(api.call('terminumfragen/antwort', body: {'id': id, 'antworten': l}),
          throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Die Umfrage nimmt keine Antworten mehr an.')));
      const t = 'https://example.invalid/api/t/dev/terminumfragen';
      expect(anfragen, ['GET $t ', 'PUT $t/$id/antwort ${jsonEncode({'antworten': l})}']);
    }, () => client);
  });
}
