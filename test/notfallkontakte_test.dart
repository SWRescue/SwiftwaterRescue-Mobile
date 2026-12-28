// Notfallkontakte (Issue #310): eigene Kontakte, Hinweis im Menü, Abruf mit Grund, Brücke zur neuen API
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/notfallkontakte.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart' show notfallStand;
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const person = '0193f2a0-1111-7abc-8def-0123456789ab', einsatz = '0193f2a0-2222-7abc-8def-0123456789ab';

Map<String, dynamic> kontakt(String name, [String? beziehung]) => {'name': name, 'beziehung': beziehung, 'telefon': '+41 79 000 00 00'};

Map<String, dynamic> stand(List<Map<String, dynamic>> kontakte, {bool nachfragen = false, bool unlesbar = false, List<Object> zugriffe = const []}) => {
      'kontakte': kontakte, 'bestaetigt': kontakte.isEmpty ? null : DateTime(2025, 12, 1, 8).toUtc().toIso8601String(), 'nachfragen': nachfragen, 'unlesbar': unlesbar, 'zugriffe': zugriffe, //
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  IncStore store(TestApi api) => IncStore(TestKonto(api));

  group('Eigene Kontakte', () {
    Future<void> seite(WidgetTester t, TestApi api) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: NotfallkontakteSeite(s: store(api))));
      await t.pumpAndSettle();
    }

    FilledButton speichern(WidgetTester t) => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Speichern'));

    testWidgets('erfassen: erst vollständig und mit dem Wissen der Personen speicherbar', (t) async {
      final api = TestApi({'notfall/meine': stand([]), 'notfall/speichern': stand([kontakt('Berta Muster', 'Mutter')])});
      await seite(t, api);
      expect(find.text('Noch kein Kontakt erfasst.'), findsOneWidget);
      expect(find.text('Speichern'), findsNothing);
      await t.tap(find.text('+ Kontakt'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('name0')), ' Berta Muster ');
      await t.enterText(find.byKey(const ValueKey('beziehung0')), 'Mutter');
      await t.pumpAndSettle();
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      expect(speichern(t).onPressed, isNull); // Nummer fehlt
      await t.enterText(find.byKey(const ValueKey('telefon0')), '+41 79 000 00 00');
      await t.pumpAndSettle();
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();
      expect(api.aufrufe.firstWhere((a) => a.$1 == 'notfall/speichern').$2, {'kontakte': [kontakt('Berta Muster', 'Mutter')], 'einverstanden': true});
      expect(find.text('Gespeichert.'), findsOneWidget);
      expect(find.text('Speichern'), findsNothing);
    });

    testWidgets('höchstens drei, umordnen und entfernen; neue Personen brauchen die Bestätigung neu', (t) async {
      final api = TestApi({'notfall/meine': stand([kontakt('A'), kontakt('B')]), 'notfall/speichern': stand([kontakt('B')])});
      await seite(t, api);
      expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
      await t.tap(find.text('+ Kontakt'));
      await t.pumpAndSettle();
      expect(find.text('+ Kontakt'), findsNothing);
      expect(t.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
      await t.tap(find.byTooltip('3. Kontakt entfernen'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('2. Kontakt nach oben'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('2. Kontakt entfernen'));
      await t.pumpAndSettle();
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();
      expect(api.aufrufe.firstWhere((a) => a.$1 == 'notfall/speichern').$2!['kontakte'], [kontakt('B')]);
    });

    testWidgets('«Stimmt noch» und Abrufe mit Zeit, Name, Grund und Organisation', (t) async {
      final zeit = DateTime(2026, 12, 20, 8, 5).toUtc().toIso8601String();
      final api = TestApi({
        'notfall/meine': stand([kontakt('A')], nachfragen: true, zugriffe: [
          {'zeit': zeit, 'name': 'Anna Muster', 'grund': 'verletzt', 'organisation': 'Rettung A'},
          {'zeit': zeit, 'name': null, 'grund': 'auszug', 'organisation': null},
        ]),
        'notfall/bestaetigen': stand([kontakt('A')]),
      });
      await seite(t, api);
      expect(find.text('Zuletzt bestätigt am 01.12.2025. Einmal im Jahr fragen wir nach.'), findsOneWidget);
      expect(find.text('20.12.2026, 08:05 · Anna Muster · Verletzt oder vermisst · Rettung A'), findsOneWidget);
      expect(find.text('20.12.2026, 08:05 · Gelöschte Person · Datenschutzauszug'), findsOneWidget);
      await t.tap(find.text('Stimmt noch'));
      await t.pumpAndSettle();
      expect(find.text('Danke, die Kontakte sind bestätigt.'), findsOneWidget);
    });

    testWidgets('Eine Meldung lädt neu, ohne eine angefangene Eingabe zu verwerfen; ein Fehler lässt sie stehen', (t) async {
      final api = TestApi({'notfall/meine': stand([kontakt('A')]), 'notfall/speichern': ApiError('Keine Verbindung zum Server')});
      await seite(t, api);
      await t.enterText(find.byKey(const ValueKey('name0')), 'Neu');
      await t.pumpAndSettle();
      notfallStand.value++;
      await t.pumpAndSettle();
      expect(find.text('Neu'), findsOneWidget);
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();
      expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
      expect(find.text('Neu'), findsOneWidget);
    });
  });

  testWidgets('Hinweis im Menü nur nach einem Jahr oder wenn unlesbar', (t) async {
    for (final (a, text) in <(Object, String?)>[
      (stand([kontakt('A')]), null),
      (ApiError('x', 404), null),
      (stand([kontakt('A')], nachfragen: true), 'Stimmen deine Notfallkontakte noch? Du hast sie seit einem Jahr nicht bestätigt.'),
      (stand([], unlesbar: true), 'Deine Kontakte lassen sich nicht mehr entschlüsseln. Bitte erfasse sie neu.'),
    ]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: NotfallHinweis(s: store(TestApi({'notfall/meine': a}))))));
      await t.pumpAndSettle();
      expect(find.text('Jetzt prüfen'), text == null ? findsNothing : findsOneWidget);
      if (text != null) expect(find.text(text), findsOneWidget);
    }
  });

  group('Abruf', () {
    test('Knopf mit dem Recht oder als Einsatzleitung, sofern die Organisation es erlaubt; nie bei sich selbst', () {
      bool darf({List<String> rechte = const [], bool leitung = false, int? erlaubt, int? wen = 2, bool laeuft = true}) {
        final s = store(TestApi({}))
          ..me = {'id': 1, 'perms': rechte, 'ice_lead': ?erlaubt}
          ..st = {'incident': laeuft ? {'id': 7} : null, 'can_manage': leitung ? 1 : 0};
        return notfallAbrufbar(s, wen);
      }

      expect(darf(), isFalse);
      expect(darf(rechte: ['ice']), isTrue);
      expect(darf(rechte: ['ice'], erlaubt: 0), isTrue);
      expect(darf(leitung: true, erlaubt: 1), isTrue);
      expect(darf(leitung: true), isTrue);
      expect(darf(leitung: true, erlaubt: 0), isFalse);
      expect(darf(rechte: ['ice'], wen: 1), isFalse);
      expect(darf(rechte: ['ice'], wen: null), isFalse);
      expect(darf(rechte: ['ice'], laeuft: false), isFalse);
    });

    testWidgets('zuerst der Grund, dann die Kontakte, nach fünf Minuten weg', (t) async {
      final api = TestApi({'notfall/abruf': {'name': 'Anna Muster', 'kontakte': [kontakt('Berta Muster', 'Mutter')], 'nachEinsatz': true}});
      var jetzt = DateTime(2026, 12, 20, 8);
      await t.pumpWidget(MaterialApp(home: NotfallAbruf(s: store(api), person: 2, inc: 7, name: 'Anna Muster', uhr: () => jetzt)));
      await t.pumpAndSettle();
      expect(api.aufrufe, isEmpty); // Öffnen allein ruft nichts ab
      expect(find.text('Berta Muster · Mutter'), findsNothing);
      await t.tap(find.text('Verletzt oder vermisst'));
      await t.pumpAndSettle();
      expect(api.aufrufe, hasLength(1));
      expect(api.aufrufe.single.$2, {'user_id': 2, 'inc': 7, 'grund': 'verletzt'});
      expect(find.text('Berta Muster · Mutter'), findsOneWidget);
      expect(find.text('📞 Anrufen'), findsOneWidget);
      expect(find.text('Die Person wird nach dem Einsatz über den Abruf informiert.'), findsOneWidget);
      jetzt = jetzt.add(notfallAusblenden);
      await t.pump(notfallAusblenden);
      await t.pumpAndSettle();
      expect(find.text('Berta Muster · Mutter'), findsNothing);
      expect(find.text('Die Kontakte wurden nach 5 Minuten ausgeblendet.'), findsOneWidget);
    });

    testWidgets('nach einer Pause im Hintergrund sofort weg', (t) async {
      final api = TestApi({'notfall/abruf': {'name': 'Anna Muster', 'kontakte': [kontakt('Berta Muster')], 'nachEinsatz': false}});
      var jetzt = DateTime(2026, 12, 20, 8);
      await t.pumpWidget(MaterialApp(home: NotfallAbruf(s: store(api), person: 2, inc: 7, name: 'Anna Muster', uhr: () => jetzt)));
      await t.tap(find.text('Anderer Grund'));
      await t.pumpAndSettle();
      expect(find.text('Berta Muster'), findsOneWidget);
      for (final z in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        t.binding.handleAppLifecycleStateChanged(z);
      }
      jetzt = jetzt.add(const Duration(minutes: 6));
      for (final z in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        t.binding.handleAppLifecycleStateChanged(z);
      }
      await t.pumpAndSettle();
      expect(find.text('Berta Muster'), findsNothing);
    });

    testWidgets('Ohne Berechtigung oder ohne Kontakte: Text des Servers, erneut möglich', (t) async {
      final api = TestApi({'notfall/abruf': ApiError('Es sind keine Notfallkontakte erfasst.', 404, null, 'notfallkontakte.keine')});
      await t.pumpWidget(MaterialApp(home: NotfallAbruf(s: store(api), person: 2, inc: 7, name: 'Anna Muster')));
      await t.tap(find.text('Medizinischer Notfall'));
      await t.pumpAndSettle();
      expect(find.text('Es sind keine Notfallkontakte erfasst.'), findsOneWidget);
      expect(find.text('Medizinischer Notfall'), findsOneWidget);
    });
  });

  test('Brücke: Pfade und Inhalt', () async {
    final anfragen = <String>[];
    final client = MockClient((r) async {
      anfragen.add('${r.method} ${r.url.path} ${r.body}');
      return http.Response(jsonEncode(stand([])), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'notfall-test')).text;
      final api = Api('https://example.invalid/', token);
      final k = {'name': 'A', 'beziehung': null, 'telefon': '117'};
      await api.call('notfall/meine');
      await api.call('notfall/speichern', body: {'kontakte': [k], 'einverstanden': true});
      await api.call('notfall/bestaetigen');
      await api.call('notfall/abruf', body: {'user_id': Ids.zahl(person), 'inc': Ids.zahl(einsatz), 'grund': 'verletzt'});
      expect(anfragen, [
        'GET /api/konto/notfallkontakte ',
        'PUT /api/konto/notfallkontakte ${jsonEncode({'kontakte': [k], 'einverstanden': true})}',
        'POST /api/konto/notfallkontakte/bestaetigen {}',
        'POST /api/t/dev/notfallkontakte/$person/abruf ${jsonEncode({'grund': 'verletzt', 'einsatzId': einsatz})}',
      ]);
    }, () => client);
  });
}
