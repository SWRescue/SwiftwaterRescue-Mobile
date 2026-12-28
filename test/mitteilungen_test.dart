// Mitteilungen der Organisation (Issue #308): Hinweis im Menü, Leseseite, Schalter im Profil, Brücke zur neuen API
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/mitteilungen.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart' show mitteilungStand;
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const m1 = '0193f2a0-1111-7abc-8def-0123456789ab', m2 = '0193f2a0-2222-7abc-8def-0123456789ab', dok = '0193f2a0-3333-7abc-8def-0123456789ab';

Map<String, dynamic> mitteilung(String id, String titel, {bool kenntnis = false, bool namen = false, bool gelesen = false, bool bestaetigt = false, String? von = 'Anna Muster', bool bearbeitet = false, bool dokument = false}) {
  final zeit = DateTime(2026, 12, 20, 8, 5).toUtc().toIso8601String();
  return {
    'id': id, 'titel': titel, 'text': 'Text von $titel', 'von': von, 'gesendet': zeit, 'sichtbarBis': '2027-01-31', 'bearbeitet': bearbeitet ? zeit : null, 'kenntnisnahme': kenntnis, //
    'namenSichtbar': namen, 'gelesen': gelesen ? zeit : null, 'bestaetigt': bestaetigt ? zeit : null, 'dokument': dokument ? {'id': dok, 'titel': 'Hausordnung'} : null,
  };
}

Map<String, dynamic> stand(List<Map<String, dynamic>> l) => {'offen': l.where(mitteilungOffen).length, 'mitteilungen': l};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  IncStore store(TestApi api) => IncStore(TestKonto(api));
  Iterable<String> routen(TestApi api) => api.aufrufe.map((a) => a.$1);

  test('Offen ist, was zu lesen oder zu bestätigen ist', () {
    expect(mitteilungOffen(mitteilung(m1, 'a')), isTrue);
    expect(mitteilungOffen(mitteilung(m1, 'a', gelesen: true)), isFalse);
    expect(mitteilungOffen(mitteilung(m1, 'a', kenntnis: true, gelesen: true)), isTrue);
    expect(mitteilungOffen(mitteilung(m1, 'a', kenntnis: true, gelesen: true, bestaetigt: true)), isFalse);
  });

  group('Hinweis im Menü', () {
    Future<void> zeigen(WidgetTester t, TestApi api) async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: MitteilungenHinweis(s: store(api)))));
      await t.pumpAndSettle();
    }

    testWidgets('nennt nur offene und verschwindet, sobald sie gelesen sind', (t) async {
      final api = TestApi({'news': stand([mitteilung(m1, 'Bootshaus gesperrt', kenntnis: true), mitteilung(m2, 'Alt', gelesen: true)])});
      await zeigen(t, api);
      expect(find.text('Neue Mitteilungen (1)'), findsOneWidget);
      expect(find.text('Bootshaus gesperrt'), findsOneWidget);
      expect(find.text('zu bestätigen'), findsOneWidget);
      expect(find.text('Alt'), findsNothing);
      api.antworten['news'] = stand([mitteilung(m1, 'Bootshaus gesperrt', kenntnis: true, bestaetigt: true)]);
      mitteilungStand.value++;
      await t.pumpAndSettle();
      expect(find.text('Bootshaus gesperrt'), findsNothing);
    });

    testWidgets('bleibt ohne offene, bei einem älteren Server und ohne Netz leer', (t) async {
      for (final a in <Object>[stand([]), ApiError('x', 404), ApiError('Keine Verbindung zum Server')]) {
        await zeigen(t, TestApi({'news': a}));
        expect(find.byType(FilledButton), findsNothing);
      }
    });
  });

  group('Seite', () {
    Future<void> seite(WidgetTester t, TestApi api) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: MitteilungenSeite(s: store(api))));
      await t.pumpAndSettle();
    }

    testWidgets('Öffnen heisst gelesen, einmal gesendet; bestätigt wird nur mit dem Knopf', (t) async {
      final api = TestApi({
        'news': stand([mitteilung(m1, 'Bootshaus gesperrt', kenntnis: true, namen: true, bearbeitet: true, dokument: true), mitteilung(m2, 'Grillabend', von: null)]),
        'news/gelesen': {'ok': true},
        'news/bestaetigen': stand([mitteilung(m1, 'Bootshaus gesperrt', kenntnis: true, gelesen: true, bestaetigt: true)]),
      });
      await seite(t, api);
      // Der Server liefert sie in diesem Test weiterhin als ungelesen: Trotzdem geht nur eine Anfrage hinaus
      expect(api.aufrufe.where((a) => a.$1 == 'news/gelesen').map((a) => a.$2), [{'ids': [m1, m2]}]);
      expect(routen(api), isNot(contains('news/bestaetigen')));
      expect(find.text('Anna Muster · 20.12.2026, 08:05 · sichtbar bis 31.01.2027 · bearbeitet 20.12.2026, 08:05'), findsOneWidget);
      expect(find.text('Ehemaliges Mitglied · 20.12.2026, 08:05 · sichtbar bis 31.01.2027'), findsOneWidget);
      expect(find.text('Text von Grillabend'), findsOneWidget);
      expect(find.text('📎 Hausordnung'), findsOneWidget);
      expect(find.text('Wer sendet, sieht die Namen aller, die noch nicht bestätigt haben.'), findsOneWidget);
      expect(find.text('✓ Zur Kenntnis genommen'), findsOneWidget); // nur bei der, die es verlangt
      api.antworten['news'] = api.antworten['news/bestaetigen']!;
      await t.tap(find.text('✓ Zur Kenntnis genommen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.firstWhere((a) => a.$1 == 'news/bestaetigen').$2, {'id': m1});
      expect(find.text('✓ bestätigt am 20.12.2026'), findsOneWidget);
      expect(find.text('✓ Zur Kenntnis genommen'), findsNothing);
    });

    testWidgets('Nur Anzahl sichtbar; zurückgezogen, bevor bestätigt wurde', (t) async {
      final api = TestApi({
        'news': stand([mitteilung(m1, 'Kurs', kenntnis: true, gelesen: true)]),
        'news/bestaetigen': ApiError('Diese Mitteilung gibt es nicht.', 404, null, 'mitteilung.nicht_gefunden'),
      });
      await seite(t, api);
      expect(find.text('Wer sendet, sieht nur, wie viele bestätigt haben.'), findsOneWidget);
      api.antworten['news'] = stand([]);
      await t.tap(find.text('✓ Zur Kenntnis genommen'));
      await t.pumpAndSettle();
      expect(find.text('Diese Mitteilung gibt es nicht.'), findsOneWidget);
      expect(find.text('Zurzeit gibt es keine Mitteilungen.'), findsOneWidget);
    });

    testWidgets('Ohne Netz: Fehler und erneut versuchen', (t) async {
      final api = TestApi({'news': ApiError('Keine Verbindung zum Server')});
      await seite(t, api);
      expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
      api.antworten['news'] = stand([]);
      await t.tap(find.text('Erneut versuchen'));
      await t.pumpAndSettle();
      expect(find.text('Zurzeit gibt es keine Mitteilungen.'), findsOneWidget);
    });
  });

  group('Schalter im Profil', () {
    Future<SwitchListTile> zeigen(WidgetTester t, TestApi api) async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: MitteilungenSchalter(api: api))));
      await t.pumpAndSettle();
      return t.widget<SwitchListTile>(find.byType(SwitchListTile));
    }

    testWidgets('abschalten, sofern die Organisation es zulässt', (t) async {
      final api = TestApi({'news/meldung': {'eingeschaltet': true, 'abschaltenErlaubt': true}});
      expect((await zeigen(t, api)).value, isTrue);
      api.antworten['news/meldung'] = {'eingeschaltet': false, 'abschaltenErlaubt': true};
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$2, {'an': false});
      expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
    });

    testWidgets('gesperrt mit Erklärung', (t) async {
      expect((await zeigen(t, TestApi({'news/meldung': {'eingeschaltet': true, 'abschaltenErlaubt': false}}))).onChanged, isNull);
      expect(find.textContaining('Deine Organisation lässt das Abschalten nicht zu.'), findsOneWidget);
    });
  });

  test('Brücke: Pfade und Inhalt', () async {
    final anfragen = <(String, String, Object?)>[];
    final client = MockClient((r) async {
      anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
      return r.url.path.endsWith('/gelesen') ? http.Response('', 204) : http.Response(jsonEncode(stand([])), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'mitteilungen-test')).text;
      final api = Api('https://example.invalid/', token);
      expect((await api.call('news'))['mitteilungen'], isEmpty);
      await api.call('news/gelesen', body: {'ids': [m1]});
      await api.call('news/bestaetigen', body: {'id': m2});
      await api.call('news/meldung');
      await api.call('news/meldung', body: {'an': false});
      const p = '/api/t/dev/ich/mitteilungen';
      expect(anfragen, [
        ('GET', p, null),
        ('POST', '$p/gelesen', {'ids': [m1]}),
        ('POST', '$p/$m2/kenntnisnahme', <String, dynamic>{}),
        ('GET', '$p/meldung', null),
        ('PUT', '$p/meldung', {'eingeschaltet': false}),
      ].map((x) => isA<(String, String, Object?)>().having((y) => (y.$1, y.$2), 'Pfad', (x.$1, x.$2)).having((y) => y.$3, 'Inhalt', x.$3)).toList());
      // Fremdes gelangt nicht in einen Pfad
      await expectLater(api.call('news/bestaetigen', body: {'id': '../x'}), throwsA(isA<ApiError>()));
      expect(anfragen, hasLength(5));
    }, () => client);
  });
}
