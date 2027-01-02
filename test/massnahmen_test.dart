// «Meine Massnahmen»: Karte, Liste, Rückmeldung (erledigt mit Fotos, Prüfung, mehr Zeit, zurückgeben), Unterbruch durch einen Alarm, Brücke
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/massnahmen.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const id = '11111111-1111-1111-1111-111111111111';
final foto = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);

Map<String, dynamic> massnahme({String stand = 'offen', bool ab = true, bool pruefen = true, String? grund, String? wunsch, String? antwort, String frist = '2099-02-01'}) => {
      'id': id, 'titel': 'Wurfsäcke ersetzen', 'beschreibung': 'Alle im Fahrzeug 2', 'herkunft': 'review', 'frist': frist, 'stand': stand, //
      'fristvorschlag': wunsch, 'rueckmeldung': antwort, 'begruendung': grund, 'darfAbschliessen': ab, 'darfZurPruefung': pruefen,
    };

Map<String, dynamic> antwort(List<Map<String, dynamic>> l) => {'heute': '2027-01-02', 'bestaetigung': true, 'massnahmen': l};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  TestApi api(Map<String, dynamic> m, [Object? rueckmeldung]) => TestApi({'massnahmen': antwort([m]), 'massnahmen/rueckmelden': rueckmeldung ?? antwort([])});

  Future<IncStore> seite(WidgetTester t, TestApi a, Map<String, dynamic> m, {IncStore? store}) async {
    await hoch(t);
    final s = store ?? IncStore(TestKonto(a));
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (c) => TextButton(
                    onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MassnahmeSeite(s: s, x: m, fotoWaehlen: (_) async => Uint8List.fromList(foto)))),
                    child: const Text('auf'))))));
    await t.tap(find.text('auf'));
    await t.pumpAndSettle();
    return s;
  }

  Future<void> tippen(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> schreiben(WidgetTester t, String text) async {
    await t.enterText(find.byKey(const ValueKey('text')), text);
    await t.pumpAndSettle();
  }

  bool aktiv(WidgetTester t, String text) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>())).onPressed != null;

  testWidgets('als erledigt melden: erst mit Text, Fotos gehen mit, danach schliesst die Seite', (t) async {
    final m = massnahme(), a = api(m);
    await seite(t, a, m);
    expect(aktiv(t, 'Als erledigt melden') || aktiv(t, 'Zur Prüfung geben'), isFalse);
    for (var i = 0; i < massnahmeFotos; i++) {
      await tippen(t, 'Foto aufnehmen');
    }
    expect(aktiv(t, 'Foto aufnehmen'), isFalse);
    for (var i = 0; i < massnahmeFotos - 1; i++) {
      await t.tap(find.byTooltip('Entfernen').first);
      await t.pumpAndSettle();
    }
    await schreiben(t, ' Ersetzt ');
    await tippen(t, 'Als erledigt melden');
    expect(a.aufrufe.last.$1, 'massnahmen/rueckmelden');
    expect(a.aufrufe.last.$2, {'id': id, 'art': 'erledigt', 'text': 'Ersetzt', 'frist': null, 'belege': [{'name': 'Foto 1.jpg', 'daten': base64Encode(foto)}]});
    expect(find.byType(MassnahmeSeite), findsNothing);
    expect(find.text('Danke, als erledigt gemeldet.'), findsOneWidget);
  });

  testWidgets('Knöpfe nach den Angaben des Servers', (t) async {
    for (final (ab, pruefen) in [(true, false), (false, true)]) {
      final m = massnahme(ab: ab, pruefen: pruefen), a = api(m);
      await seite(t, a, m);
      expect(find.text('Als erledigt melden'), ab ? findsOneWidget : findsNothing);
      expect(find.text('Zur Prüfung geben'), pruefen ? findsOneWidget : findsNothing);
      if (pruefen) {
        await schreiben(t, 'Ersetzt');
        await tippen(t, 'Zur Prüfung geben');
        expect(a.aufrufe.last.$2!['art'], 'pruefung');
      }
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('mehr Zeit braucht Grund und spätere Frist, Fotos bleiben weg', (t) async {
    final m = massnahme(), a = api(m);
    await seite(t, a, m);
    await tippen(t, 'Foto aufnehmen');
    await tippen(t, 'Ich brauche mehr Zeit');
    await schreiben(t, 'Lieferung verspätet');
    Finder senden() => find.widgetWithText(FilledButton, 'Neue Frist vorschlagen');
    expect(t.widget<FilledButton>(senden()).onPressed, isNull);
    await tippen(t, 'Neue Frist wählen');
    await tippen(t, 'OK');
    await t.tap(senden());
    await t.pumpAndSettle();
    expect(a.aufrufe.last.$2, {'id': id, 'art': 'zeit', 'text': 'Lieferung verspätet', 'frist': '2099-02-02', 'belege': <Object>[]});
  });

  testWidgets('zurückgeben mit Grund; «Abbrechen» führt zurück', (t) async {
    final m = massnahme(), a = api(m);
    await seite(t, a, m);
    await tippen(t, 'Ich kann das nicht übernehmen');
    await tippen(t, 'Abbrechen');
    expect(find.text('Was wurde gemacht?'), findsOneWidget);
    await tippen(t, 'Ich kann das nicht übernehmen');
    await schreiben(t, 'Bin abwesend');
    await t.tap(find.widgetWithText(FilledButton, 'Massnahme zurückgeben'));
    await t.pumpAndSettle();
    expect((a.aufrufe.last.$2!['art'], a.aufrufe.last.$2!['text']), ('zurueck', 'Bin abwesend'));
  });

  testWidgets('Begründung und Fristvorschlag stehen da; gemeldet lässt nichts mehr zu', (t) async {
    var m = massnahme(grund: 'Foto fehlt', wunsch: '2099-03-01');
    await seite(t, api(m), m);
    expect(find.text('Foto fehlt'), findsOneWidget);
    expect(find.text('Du hast eine neue Frist vorgeschlagen: 01.03.2099'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    m = massnahme(stand: 'bestaetigen', antwort: 'Ist ersetzt');
    await seite(t, api(m), m);
    expect(find.text('Ist ersetzt'), findsOneWidget);
    expect(find.text('Jetzt bestätigt eine zweite Person.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('nennt, dass sie aus einer Sitzung kommt', (t) async {
    final m = {...massnahme(), 'herkunft': 'sitzung'};
    await seite(t, api(m), m);
    expect(find.text('Aus einer Sitzung'), findsOneWidget);
  });

  testWidgets('ohne Netz bleibt die Eingabe stehen', (t) async {
    final m = massnahme();
    await seite(t, api(m, ApiError('Keine Verbindung zum Server', 0)), m);
    await schreiben(t, 'Ersetzt');
    await tippen(t, 'Als erledigt melden');
    expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
    expect(find.text('Ersetzt'), findsOneWidget);
    expect(aktiv(t, 'Als erledigt melden'), isTrue);
  });

  testWidgets('ein Alarm schliesst die Seite, die Eingabe steht beim nächsten Öffnen wieder da', (t) async {
    final m = massnahme(), a = api(m);
    final s = await seite(t, a, m);
    await schreiben(t, 'Halb fertig');
    s.alarm = AlarmItem('Alarm', '', 'e:1', 'high', null, null);
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(find.byType(MassnahmeSeite), findsNothing);
    s.alarm = null;
    await seite(t, a, m, store: s);
    expect(find.text('Halb fertig'), findsOneWidget);
  });

  testWidgets('Karte und Liste: nur Offenes zählt; nach der Rückmeldung neu geladen', (t) async {
    await hoch(t);
    final a = TestApi({'massnahmen': antwort([massnahme(stand: 'ueberfaellig', frist: '2026-12-01')]), 'massnahmen/rueckmelden': antwort([])});
    await t.pumpWidget(MaterialApp(home: Scaffold(body: MassnahmenKarte(s: IncStore(TestKonto(a))))));
    await t.pumpAndSettle();
    expect(find.text('Meine Massnahmen (1)'), findsOneWidget);
    await tippen(t, 'Ansehen und melden');
    expect(find.text('Frist: 01.12.2026'), findsOneWidget);
    expect(find.text('Überfällig'), findsOneWidget);
    await tippen(t, 'Wurfsäcke ersetzen');
    await schreiben(t, 'Ersetzt');
    a.antworten['massnahmen'] = antwort([massnahme(stand: 'bestaetigen')]);
    await tippen(t, 'Zur Prüfung geben');
    expect(find.text('Zu bestätigen'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.textContaining('Meine Massnahmen'), findsNothing); // nichts mehr offen
  });

  testWidgets('älterer Server ohne Massnahmen: leere Liste statt Fehler', (t) async {
    await t.pumpWidget(MaterialApp(home: MassnahmenSeite(s: IncStore(TestKonto(TestApi({'massnahmen': ApiError('Nicht gefunden', 404)}))))));
    await t.pumpAndSettle();
    expect(find.text('Du bist zurzeit für keine Massnahme zuständig.'), findsOneWidget);
  });

  test('Brücke: Adressen, Inhalt und Fehler in Worten', () async {
    final anfragen = <String>[];
    final client = MockClient((r) async {
      anfragen.add('${r.method} ${r.url} ${r.body}');
      if (r.method == 'POST') return http.Response(jsonEncode({'title': 'x', 'code': 'massnahme.nicht_gefunden'}), 404);
      return http.Response(jsonEncode(antwort([])), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'massnahmen-test')).text;
      final api = Api('https://example.invalid/', token);
      await api.call('massnahmen');
      await expectLater(api.call('massnahmen/rueckmelden', body: {'id': id, 'art': 'zurueck', 'text': 'A', 'frist': null, 'belege': <Object>[]}),
          throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Diese Massnahme ist nicht mehr dir zugeteilt.')));
      const t = 'https://example.invalid/api/t/dev/ich/massnahmen';
      expect(anfragen, ['GET $t ', 'POST $t/$id/rueckmeldung ${jsonEncode({'art': 'zurueck', 'text': 'A', 'frist': null, 'belege': <Object>[]})}']);
    }, () => client);
  });
}
