// «Bist du verfügbar?»: Anfragen anzeigen und beantworten, Brücke zur neuen API
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/verfuegbarkeit.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

const _id = '0193f2a0-1111-7abc-8def-0123456789ab', _id2 = '0193f2a0-2222-7abc-8def-0123456789ab';

/// API ohne Netz: Liste im Speicher, merkt sich die Antworten
class _Api extends Api {
  _Api(this.liste) : super('https://example.invalid/');
  List<Map<String, dynamic>> liste;
  final antworten = <Map<String, dynamic>>[];
  ApiError? ladefehler, antwortfehler;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (route == 'avail/requests') {
      if (ladefehler case final e?) throw e;
      return {'data': liste};
    }
    expect(route, 'avail/answer');
    antworten.add(body!);
    if (antwortfehler case final e?) throw e;
    liste = [
      for (final a in liste)
        if (a['id'] != body['id'])
          a
        else
          {
            ...a,
            'antwort': body['antwort'],
            if (body['antwort'] != 'nein') 'zusageVon': body['von'] ?? a['von'],
            if (body['antwort'] != 'nein') 'zusageBis': body['bis'] ?? a['bis'],
          },
    ];
    return {};
  }
}

Map<String, dynamic> _anfrage([String id = _id, String? bezug = 'Bootsführer']) => {
      'id': id,
      'bezug': bezug,
      // Sekunden: Die Auswahl kennt nur Minuten, die genaue Grenze muss trotzdem erhalten bleiben
      'von': DateTime(2030, 1, 4, 8, 0, 30).toUtc().toIso8601String(),
      'bis': DateTime(2030, 1, 4, 20).toUtc().toIso8601String(),
      'antwort': 'offen',
      'zusageVon': null,
      'zusageBis': null,
    };

Future<void> _zeigen(WidgetTester t, _Api api, {bool seite = false, Future<void> Function()? onZugesagt}) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [Verfuegbarkeitsanfragen(api: api, seite: seite, onZugesagt: onZugesagt)]))));
  await t.pumpAndSettle();
}

void main() {
  test('Grenzen einer Teilzusage', () {
    final a = _anfrage(), von = a['von'] as String, bis = a['bis'] as String;
    expect(anfrageGrenze(DateTime(2030, 1, 4, 8), von), von); // unverändert: genaue Grenze
    final neu = anfrageGrenze(DateTime(2030, 1, 4, 10), von);
    expect(neu, DateTime(2030, 1, 4, 10).toUtc().toIso8601String());
    expect(teilGueltig(von, bis, a), isTrue);
    expect(teilGueltig(neu, bis, a), isTrue);
    expect(teilGueltig(bis, von, a), isFalse);
    expect(teilGueltig(neu, neu, a), isFalse);
    expect(teilGueltig(von, DateTime(2030, 1, 4, 21).toUtc().toIso8601String(), a), isFalse);
    expect(teilGueltig(DateTime(2030, 1, 4, 7).toUtc().toIso8601String(), bis, a), isFalse);
  });

  testWidgets('Ja: Zusage anzeigen, keine Tasten mehr, Abwesenheiten neu laden', (t) async {
    final api = _Api([_anfrage()]);
    var zugesagt = 0;
    await _zeigen(t, api, onZugesagt: () async => zugesagt++);
    expect(find.text('Fr 04.01. 08:00 – Fr 04.01. 20:00'), findsOneWidget);
    expect(find.text('Bootsführer'), findsOneWidget);
    await t.tap(find.text('Ja, ganze Zeit'));
    await t.pumpAndSettle();
    expect(api.antworten, [
      {'id': _id, 'antwort': 'ja', 'von': null, 'bis': null},
    ]);
    expect(find.text('Antwort gespeichert.'), findsOneWidget);
    expect(find.text('✓ Du hast zugesagt.'), findsOneWidget);
    expect(find.text('Nein'), findsNothing);
    expect(zugesagt, 1);
  });

  testWidgets('Nein lässt sich noch ändern', (t) async {
    final api = _Api([_anfrage(_id, null)]);
    var zugesagt = 0;
    await _zeigen(t, api, onZugesagt: () async => zugesagt++);
    expect(find.text('Einsatzkräfte'), findsOneWidget);
    await t.tap(find.text('Nein'));
    await t.pumpAndSettle();
    expect(api.antworten.single['antwort'], 'nein');
    expect(zugesagt, 0);
    expect(find.textContaining('Du hast abgesagt.'), findsOneWidget);
    expect(find.text('Nein'), findsNothing);
    expect(find.text('Ja, ganze Zeit'), findsOneWidget);
  });

  testWidgets('Teilweise: Zeitraum wählen, nur innerhalb der Anfrage', (t) async {
    final api = _Api([_anfrage(), _anfrage(_id2)]);
    await _zeigen(t, api);
    await t.tap(find.text('Ja, teilweise …').first);
    await t.pumpAndSettle();
    expect(find.text('Ja, teilweise …'), findsOneWidget); // die zweite Anfrage bleibt unberührt

    Future<void> stunde(String feld, String h) async {
      await t.tap(find.text(feld));
      await t.pumpAndSettle();
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
      await t.tap(find.byIcon(Icons.keyboard_outlined));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, h);
      await t.tap(find.text('OK'));
      await t.pumpAndSettle();
    }

    await stunde('Von', '7'); // vor der Anfrage
    await t.tap(find.text('Zusagen'));
    await t.pumpAndSettle();
    expect(find.text('Der Zeitraum muss innerhalb der Anfrage liegen.'), findsOneWidget);
    expect(api.antworten, isEmpty);

    await stunde('Von', '10');
    await t.tap(find.text('Zusagen'));
    await t.pumpAndSettle();
    expect(api.antworten.single, {'id': _id, 'antwort': 'teilweise', 'von': DateTime(2030, 1, 4, 10).toUtc().toIso8601String(), 'bis': _anfrage()['bis']});
    expect(find.text('Fr 04.01. 10:00 – Fr 04.01. 20:00'), findsOneWidget);
  });

  testWidgets('Fehler des Servers steht da, die Liste ist wieder aktuell', (t) async {
    final api = _Api([_anfrage()])..antwortfehler = ApiError('Der Zeitraum ist schon vorbei.', 409, null, 'verfuegbarkeitsanfrage.vorbei');
    await _zeigen(t, api);
    api.liste = [];
    await t.tap(find.text('Ja, ganze Zeit'));
    await t.pumpAndSettle();
    expect(find.text('Der Zeitraum ist schon vorbei.'), findsOneWidget);
    expect(find.text('Ja, ganze Zeit'), findsNothing);
  });

  testWidgets('Ohne Anfragen im Profil leer, auf der Seite ein Hinweis; älterer Server wie keine', (t) async {
    final api = _Api([])..ladefehler = ApiError('Nicht gefunden', 404);
    await _zeigen(t, api);
    expect(find.text('Bist du verfügbar?'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await _zeigen(t, api, seite: true);
    expect(find.text('Keine offenen Anfragen.'), findsOneWidget);
  });

  testWidgets('Ohne Netz: Fehler und erneut versuchen; neue Meldung lädt nach', (t) async {
    final api = _Api([_anfrage()])..ladefehler = ApiError('Keine Verbindung zum Server');
    await _zeigen(t, api, seite: true);
    expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
    api.ladefehler = null;
    await t.tap(find.text('Erneut versuchen'));
    await t.pumpAndSettle();
    expect(find.text('Ja, ganze Zeit'), findsOneWidget);
    api.liste = [_anfrage(), _anfrage(_id2, 'Taucher')];
    anfragenStand.value++;
    await t.pumpAndSettle();
    expect(find.text('Taucher'), findsOneWidget);
  });

  test('Brücke: Pfade, Inhalt und Fehlertext', () async {
    final anfragen = <(String, String, Object?)>[];
    var fehler = false;
    final client = MockClient((r) async {
      anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
      if (fehler) {
        return http.Response.bytes(utf8.encode(jsonEncode({'title': 'Der Zeitraum ist schon vorbei.', 'code': 'verfuegbarkeitsanfrage.vorbei'})), 409);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(r.method == 'GET' ? [_anfrage()] : _anfrage())), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'verfuegbarkeit-test')).text;
      final api = Api('https://example.invalid/', token);
      expect((await api.call('avail/requests'))['data'], [_anfrage()]);
      await api.call('avail/answer', body: {'id': _id, 'antwort': 'teilweise', 'von': 'a', 'bis': 'b'});
      await api.call('avail/answer', body: {'id': _id, 'antwort': 'nein', 'von': 'a', 'bis': 'b'});
      const pfad = '/api/t/dev/ich/verfuegbarkeitsanfragen';
      expect(anfragen, hasLength(3));
      expect((anfragen[0].$1, anfragen[0].$2), ('GET', pfad));
      expect((anfragen[1].$1, anfragen[1].$2), ('POST', '$pfad/$_id/antwort'));
      expect(anfragen[1].$3, {'antwort': 'teilweise', 'von': 'a', 'bis': 'b'});
      expect(anfragen[2].$3, {'antwort': 'nein', 'von': null, 'bis': null});
      fehler = true;
      await expectLater(api.call('avail/answer', body: {'id': _id, 'antwort': 'ja'}),
          throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Der Zeitraum ist schon vorbei.').having((e) => e.code, 'Code', 'verfuegbarkeitsanfrage.vorbei')));
    }, () => client);
  });
}
