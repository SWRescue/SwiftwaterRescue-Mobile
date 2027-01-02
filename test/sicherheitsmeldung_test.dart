// Beinahe-Unfall melden: Formular und Code, eigene Meldung nachsehen und antworten, Erkenntnisse, Unterbruch durch einen Alarm, Brücke
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/sicherheitsmeldung.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const code = 'AB3D-EF6H-JK9M';
final foto = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);

Map<String, dynamic> stand(String s, {String? ergebnis, List<Map<String, dynamic>> nachrichten = const []}) =>
    {'monat': '2027-01-01', 'text': 'Die Leine lag ums Handgelenk.', 'stand': s, 'ergebnis': ergebnis, 'nachrichten': nachrichten};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  TestApi api([Map<String, Object> mehr = const {}]) => TestApi({'sicherheit/erkenntnisse': {'data': <Object>[]}, 'sicherheit/melden': {'code': code}, ...mehr});

  Future<IncStore> seite(WidgetTester t, TestApi a, {IncStore? store}) async {
    await hoch(t);
    final s = store ?? IncStore(TestKonto(a));
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MeldungSeite(s: s, fotoWaehlen: (_) async => Uint8List.fromList(foto)))), child: const Text('auf')))));
    await t.tap(find.text('auf'));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> tippen(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> ausfuellen(WidgetTester t) async {
    await t.enterText(find.byKey(const ValueKey('text')), ' Wurfsack verheddert ');
    await tippen(t, 'Übung');
    await tippen(t, 'Ernst');
  }

  FilledButton melden(WidgetTester t) => t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Melden'));

  testWidgets('melden: ab Werk ohne Namen, erst mit den Pflichtangaben; der Code bleibt nicht auf dem Gerät', (t) async {
    final a = api();
    await seite(t, a);
    expect(melden(t).onPressed, isNull);
    await ausfuellen(t);
    await tippen(t, 'Ort, Material und Fotos hinzufügen (freiwillig)');
    for (var i = 0; i < meldungFotos; i++) {
      await tippen(t, 'Foto aufnehmen');
    }
    expect(t.widget<OutlinedButton>(find.ancestor(of: find.text('Foto aufnehmen'), matching: find.bySubtype<OutlinedButton>())).onPressed, isNull);
    await t.tap(find.byTooltip('Entfernen').first);
    await t.pumpAndSettle();
    await tippen(t, 'Melden');
    expect(a.aufrufe.last.$1, 'sicherheit/melden');
    expect(a.aufrufe.last.$2, {
      'text': 'Wurfsack verheddert', 'bereich': 'uebung', 'schwere': 'ernst', 'vorschlag': null, 'ort': null, 'material': null,
      'fotos': [base64Encode(foto), base64Encode(foto)], 'mitNamen': false, //
    });
    expect(find.text(code), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    await tippen(t, 'Fertig');
    expect(find.text(code), findsNothing);
    expect(melden(t).onPressed, isNull); // leeres Formular
  });

  testWidgets('mit Namen nur nach eigener Wahl', (t) async {
    final a = api();
    await seite(t, a);
    await ausfuellen(t);
    await tippen(t, 'Ohne meinen Namen');
    expect(find.text('Wer Sicherheitsmeldungen bearbeitet, sieht deinen Namen.'), findsOneWidget);
    await tippen(t, 'Melden');
    expect(a.aufrufe.last.$2!['mitNamen'], isTrue);
  });

  testWidgets('ohne Netz bleibt die Eingabe stehen und nichts wird vorgemerkt', (t) async {
    final a = api({'sicherheit/melden': ApiError('Keine Verbindung zum Server', 0)});
    await seite(t, a);
    await ausfuellen(t);
    await tippen(t, 'Melden');
    expect(find.textContaining('Vielleicht ist die Meldung trotzdem angekommen'), findsOneWidget);
    expect(find.text(' Wurfsack verheddert '), findsOneWidget);
    expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
  });

  testWidgets('ein Alarm schliesst die Seite, der Code erscheint beim nächsten Öffnen; nach «Zurück» nicht', (t) async {
    final a = api();
    final s = await seite(t, a);
    await ausfuellen(t);
    await tippen(t, 'Melden');
    s.alarm = AlarmItem('Alarm', '', 'e:1', 'high', null, null);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(find.byType(MeldungSeite), findsNothing);
    s.alarm = null;
    await seite(t, a, store: s);
    expect(find.text(code), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    await seite(t, a, store: s);
    expect(find.text(code), findsNothing);
  });

  testWidgets('nachsehen und antworten; «Anderen Code eingeben» zeigt nichts mehr von der Meldung', (t) async {
    final frage = {'id': 'n1', 'vonMeldenden': false, 'text': 'Im Fahrzeug oder im Lager?', 'tag': '2027-01-03'};
    final antwort = {'id': 'n2', 'vonMeldenden': true, 'text': 'Im Fahrzeug', 'tag': null};
    final a = api({
      'sicherheit/nachsehen': stand('bearbeitung', nachrichten: [frage]),
      'sicherheit/antworten': stand('bearbeitung', nachrichten: [frage, antwort]),
    });
    await seite(t, a);
    await t.enterText(find.byKey(const ValueKey('codeeingabe')), ' $code ');
    await t.pumpAndSettle();
    await tippen(t, 'Nachsehen');
    expect(a.aufrufe.last.$2, {'code': code});
    for (final x in ['Deine Meldung', 'Gemeldet im Januar 2027', 'Rückfrage vom 3.1.2027', 'Im Fahrzeug oder im Lager?']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    expect(find.text('Melden'), findsNothing);
    await t.enterText(find.byKey(const ValueKey('antwort')), 'Im Fahrzeug');
    await t.pumpAndSettle();
    await tippen(t, 'Senden');
    expect(a.aufrufe.last.$2, {'code': code, 'text': 'Im Fahrzeug'});
    expect(find.text('Deine Antwort'), findsOneWidget);
    await tippen(t, 'Anderen Code eingeben');
    expect(find.text('Deine Meldung'), findsNothing);
    expect(t.widget<TextField>(find.byKey(const ValueKey('codeeingabe'))).controller!.text, isEmpty);
  });

  testWidgets('abgeschlossen: Ergebnis, keine Antwort mehr; falscher Code nennt den Grund', (t) async {
    final a = api({'sicherheit/nachsehen': stand('abgeschlossen', ergebnis: 'Handschlaufe gekürzt')});
    await seite(t, a);
    await t.enterText(find.byKey(const ValueKey('codeeingabe')), code);
    await t.pumpAndSettle();
    await tippen(t, 'Nachsehen');
    expect(find.text('Handschlaufe gekürzt'), findsOneWidget);
    expect(find.text('Senden'), findsNothing);
    await tippen(t, 'Anderen Code eingeben');
    a.antworten['sicherheit/nachsehen'] = ApiError('Zu diesem Code gibt es keine Meldung. Prüfe die Schreibweise.', 404);
    await t.enterText(find.byKey(const ValueKey('codeeingabe')), 'falsch');
    await t.pumpAndSettle();
    await tippen(t, 'Nachsehen');
    expect(find.textContaining('Zu diesem Code'), findsOneWidget);
  });

  testWidgets('Erkenntnisse: Titel, aufgeklappt mit Text', (t) async {
    await seite(t, api({'sicherheit/erkenntnisse': {'data': [{'id': 'e1', 'titel': 'Zuerst bestimmen, wer wirft', 'text': 'Laut rufen.', 'veroeffentlicht': '2026-10-04'}]}}));
    expect(find.text('Oktober 2026'), findsOneWidget);
    await tippen(t, 'Zuerst bestimmen, wer wirft');
    expect(find.text('Laut rufen.'), findsOneWidget);
  });

  test('Brücke: Code nur im Inhalt, Fehler in Worten', () async {
    final anfragen = <String>[];
    final client = MockClient((r) async {
      anfragen.add('${r.method} ${r.url} ${r.body}');
      if (r.url.path.endsWith('antworten')) return http.Response(jsonEncode({'title': 'x', 'code': 'sicherheitsmeldung.abgeschlossen'}), 409);
      return http.Response(jsonEncode(r.method == 'GET' ? [] : {'code': code}), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'sicherheit-test')).text;
      final api = Api('https://example.invalid/', token);
      await api.call('sicherheit/melden', body: {'text': 'A', 'mitNamen': false});
      await api.call('sicherheit/nachsehen', body: {'code': code});
      await api.call('sicherheit/erkenntnisse');
      await expectLater(api.call('sicherheit/antworten', body: {'code': code, 'text': 'B'}), throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Die Meldung ist abgeschlossen.')));
      const t = 'https://example.invalid/api/t/dev';
      expect(anfragen, [
        'POST $t/sicherheitsmeldungen ${jsonEncode({'text': 'A', 'mitNamen': false})}',
        'POST $t/sicherheitsmeldungen/nachsehen ${jsonEncode({'code': code})}',
        'GET $t/erkenntnisse ',
        'POST $t/sicherheitsmeldungen/antworten ${jsonEncode({'code': code, 'text': 'B'})}',
      ]);
    }, () => client);
  });
}
