// Vorwarnung ohne Einsatz: laufende anzeigen und beantworten, Schalter im Profil, Brücke zur neuen API
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/vorwarnung.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

const _id = '0193f2a0-1111-7abc-8def-0123456789ab', _id2 = '0193f2a0-2222-7abc-8def-0123456789ab';

/// API ohne Netz: Liste und Schalter im Speicher
class _Api extends Api {
  _Api([this.liste = const []]) : super('https://example.invalid/');
  List<Map<String, dynamic>> liste;
  bool erhalten = true;
  final antworten = <Map<String, dynamic>>[];
  ApiError? ladefehler, schreibfehler;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (body == null) {
      if (ladefehler case final e?) throw e;
      return route == 'vorwarn/laufend' ? {'data': liste} : {'erhalten': erhalten};
    }
    if (schreibfehler case final e?) throw e;
    if (route == 'vorwarn/erhalten') {
      erhalten = body['erhalten'] as bool;
      return {};
    }
    expect(route, 'vorwarn/antwort');
    antworten.add(body);
    liste = [
      for (final v in liste) v['id'] == body['id'] ? {...v, 'meineAntwort': body['bereit'], 'bereit': body['bereit'] == true ? 1 : 0} : v,
    ];
    return {};
  }
}

Map<String, dynamic> _vorwarnung({String id = _id, String name = 'Reuss, Luzern', bool persoenlich = false}) => {
      'id': id,
      'art': 'station',
      'name': name,
      'text': '$name: Abfluss 215.0 m³/s',
      'beginn': DateTime(2030, 1, 4, 8).toUtc().toIso8601String(),
      'gemeldet': DateTime(2030, 1, 4, 8).toUtc().toIso8601String(),
      'meineAntwort': null,
      'bereit': 0,
      'nichtVerfuegbar': 2,
      'persoenlich': persoenlich,
    };

Future<void> _zeigen(WidgetTester t, Widget w) async {
  await t.pumpWidget(MaterialApp(home: Scaffold(body: ListView(children: [w]))));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Antworten, ändern und zurücknehmen', (t) async {
    final api = _Api([_vorwarnung()]);
    await _zeigen(t, Vorwarnungen(api: api));
    expect(find.text('Reuss, Luzern: Abfluss 215.0 m³/s'), findsOneWidget);
    expect(find.text('Fr 04.01. 08:00 ·'), findsOneWidget);
    expect(find.text('0 bereit, 2 nicht verfügbar'), findsOneWidget);
    for (final knopf in ['Ich bin bereit', '✓ Ich bin bereit', 'Heute nicht verfügbar']) {
      await t.tap(find.text(knopf));
      await t.pumpAndSettle();
    }
    expect([for (final a in api.antworten) a['bereit']], [true, null, false]);
    expect(find.text('✓ Heute nicht verfügbar'), findsOneWidget);
    expect(find.text('Ich bin bereit'), findsOneWidget);
  });

  testWidgets('Eigene Vorwarnung: gekennzeichnet und ohne Antwort', (t) async {
    await _zeigen(t, Vorwarnungen(api: _Api([_vorwarnung(persoenlich: true)])));
    expect(find.text('persönlich'), findsOneWidget);
    expect(find.text('Ich bin bereit'), findsNothing);
    expect(find.textContaining('Freiwillig.'), findsNothing);
  });

  testWidgets('Zeile auf der Karte: leer ohne Vorwarnung, neue Meldung lädt nach, Antippen öffnet', (t) async {
    final api = _Api();
    var offen = 0;
    await _zeigen(t, Vorwarnungen(api: api, onOeffnen: () => offen++));
    expect(find.text('Vorwarnung'), findsNothing);
    api.liste = [_vorwarnung(), _vorwarnung(id: _id2, name: 'Aare, Brugg')];
    vorwarnStand.value++;
    await t.pumpAndSettle();
    await t.tap(find.text('Reuss, Luzern · Aare, Brugg'));
    expect(offen, 1);
    expect(find.text('Ich bin bereit'), findsNothing);
  });

  testWidgets('Lädt von sich aus nach; älterer Server wie keine; Fehler der Antwort steht da', (t) async {
    final api = _Api()..ladefehler = ApiError('Nicht gefunden', 404);
    await _zeigen(t, Vorwarnungen(api: api));
    expect(find.text('Zurzeit läuft keine Vorwarnung.'), findsOneWidget);
    api
      ..ladefehler = null
      ..liste = [_vorwarnung()]
      ..schreibfehler = ApiError('Diese Vorwarnung gibt es nicht mehr.', 404);
    await t.pump(const Duration(minutes: 5));
    await t.pumpAndSettle();
    api.liste = [];
    await t.tap(find.text('Ich bin bereit'));
    await t.pumpAndSettle();
    expect(find.text('Diese Vorwarnung gibt es nicht mehr.'), findsOneWidget);
    expect(find.text('Ich bin bereit'), findsNothing);
  });

  testWidgets('Schalter im Profil: speichern, bei einem Fehler bleibt der Stand', (t) async {
    final api = _Api();
    await _zeigen(t, VorwarnSchalter(api: api));
    bool an() => t.widget<SwitchListTile>(find.byType(SwitchListTile)).value;
    expect(an(), isTrue);
    await t.tap(find.byType(SwitchListTile));
    await t.pumpAndSettle();
    expect((an(), api.erhalten), (false, false));
    api.schreibfehler = ApiError('Keine Verbindung zum Server');
    await t.tap(find.byType(SwitchListTile));
    await t.pumpAndSettle();
    expect(an(), isFalse);
    expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
  });

  testWidgets('Älterer Server: kein Schalter', (t) async {
    await _zeigen(t, VorwarnSchalter(api: _Api()..ladefehler = ApiError('Nicht gefunden', 404)));
    expect(find.byType(SwitchListTile), findsNothing);
  });

  test('Brücke: Pfade und Inhalt', () async {
    final anfragen = <(String, String, Object?)>[];
    final client = MockClient((r) async {
      anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
      if (r.method == 'PUT') return http.Response('', 204);
      return http.Response.bytes(utf8.encode(jsonEncode(r.url.path.endsWith('laufend') ? [_vorwarnung()] : {'erhalten': false})), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'vorwarnung-test')).text;
      final api = Api('https://example.invalid/', token);
      expect((await api.call('vorwarn/laufend'))['data'], [_vorwarnung()]);
      expect((await api.call('vorwarn/erhalten'))['erhalten'], isFalse);
      await api.call('vorwarn/antwort', body: {'id': _id, 'bereit': null});
      await api.call('vorwarn/erhalten', body: {'erhalten': true});
      const pfad = '/api/t/dev/ich/vorwarnungen';
      expect([for (final a in anfragen) (a.$1, a.$2)], [('GET', '$pfad/laufend'), ('GET', pfad), ('PUT', '$pfad/$_id/antwort'), ('PUT', pfad)]);
      expect(anfragen[2].$3, {'bereit': null});
      expect(anfragen[3].$3, {'erhalten': true});
    }, () => client);
  });
}
