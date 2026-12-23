// «Mein Material» (SWRescue/SwiftwaterRescue#200): Katalog, Reservation, Ausleihen und Scan
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/mein_material.dart';

/// API ohne Netz: Antworten je Route, merkt sich die Aufrufe
class _Api extends Api {
  _Api(this.antworten) : super('https://example.invalid/');
  final Map<String, Map<String, dynamic>> antworten;
  final aufrufe = <(String, Map<String, dynamic>?, Map<String, String>?)>[];
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add((route, body, query));
    final a = antworten[route];
    if (a == null) throw ApiError('nicht erwartet: $route', 500);
    return a;
  }
}

void main() {
  const helm = '0193f2a0-1111-7abc-8def-0123456789ab', ausleihe = '0193f2a0-4444-7abc-8def-0123456789ab', art = '0193f2a0-5555-7abc-8def-0123456789ab';

  group('Mein Material', () {
    test('Zeitraum, Verlängern und Reservation', () {
      final z = matZeitraum(DateTime(2026, 12, 31, 18));
      expect([z.von, z.bis], [DateTime(2027, 1, 1, 9), DateTime(2027, 1, 3, 9)]);
      expect(matVerlaengert('2026-12-24T09:00:00Z'), '2026-12-31T09:00:00.000Z');
      expect(matVerlaengert(null), isNull);
      final w = MatWunsch({'id': art, 'name': 'Helm'})
        ..anzahl = 0
        ..groesse = 'M';
      final r = matReservation(DateTime.utc(2027, 1, 1, 8), DateTime.utc(2027, 1, 3, 8), ' Kurs ', false, [w]);
      expect(r['zweck'], 'Kurs');
      expect(r['von'], '2027-01-01T08:00:00.000Z');
      expect(r['positionen'], [
        {'artikelId': art, 'anzahl': 1, 'groesse': 'M', 'gegenstandId': null},
      ]);
    });

    testWidgets('Liste, Katalog und Reservation', (t) async {
      final api = _Api({
        'material/mine': {
          'selbstbedienung': true,
          'ausleihen': [
            {'id': ausleihe, 'artikelId': art, 'artikel': 'Helm', 'gegenstandId': helm, 'nummer': 'H-07', 'menge': 1, 'bis': '2026-12-24T09:00:00Z', 'ueberfaellig': true, 'lagerort': 'Depot › Regal 2'},
          ],
          'reservationen': [],
        },
        'material/catalog': {
          'selbstbedienung': true,
          'privatErlaubt': false,
          'artikel': [
            {'id': art, 'name': 'Neopren', 'kategorie': null, 'art': 'menge', 'groessen': [], 'ausleihe': 'frei', 'faehigkeitFehlt': false, 'verfuegbar': 3, 'frei': 3, 'jeGroesse': {}},
          ],
        },
        'material/reserve': {'status': 'bestaetigt'},
      });
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: MeinMaterialSeite(api: api)));
      await t.pumpAndSettle();
      expect(find.text('Helm H-07'), findsOneWidget);
      expect(find.textContaining('überfällig'), findsOneWidget);
      expect(find.text('Zurück nach Depot › Regal 2'), findsOneWidget);
      expect(api.aufrufe.map((a) => a.$1), ['material/mine', 'material/catalog']);

      await t.tap(find.text('Hinzufügen'));
      await t.pumpAndSettle();
      final reservieren = find.widgetWithText(FilledButton, 'Reservieren');
      expect(t.widget<FilledButton>(reservieren).onPressed, isNull); // ohne Zweck
      await t.enterText(find.widgetWithText(TextField, 'Zweck'), 'Kurs');
      await t.pumpAndSettle();
      await t.tap(reservieren);
      await t.pumpAndSettle();
      final r = api.aufrufe.firstWhere((a) => a.$1 == 'material/reserve').$2!;
      expect(r['zweck'], 'Kurs');
      expect((r['positionen'] as List).single['artikelId'], art);
      expect(find.text('Reserviert.'), findsOneWidget);
    });

    testWidgets('Scan: ausleihen und Grund', (t) async {
      final api = _Api({
        'material/scan': {'gegenstandId': helm, 'artikelId': art, 'artikel': 'Helm', 'nummer': 'H-07', 'sperren': [], 'meine': false, 'ausleihbar': true, 'maxTage': 14},
        'material/borrow': {'id': ausleihe},
      });
      await t.pumpWidget(MaterialApp(home: MatScanSeite(api: api, kennung: 'https://example.ch/o/sw/material/q/AbC')));
      await t.pumpAndSettle();
      expect(find.text('Helm H-07'), findsOneWidget);
      expect(find.text('Höchstens 14 Tage.'), findsOneWidget);
      await t.tap(find.text('Jetzt ausleihen'));
      await t.pumpAndSettle();
      final b = api.aufrufe.firstWhere((a) => a.$1 == 'material/borrow').$2!;
      expect(b['kennung'], 'https://example.ch/o/sw/material/q/AbC'); // die Brücke liest die Kennung aus dem Link
      expect(b['bis'], isA<String>());

      api.antworten['material/scan'] = {'gegenstandId': helm, 'artikelId': art, 'artikel': 'Helm', 'nummer': 'H-07', 'sperren': ['pruefung'], 'meine': false, 'ausleihbar': false, 'grund': 'gesperrt'};
      await t.pumpWidget(MaterialApp(home: MatScanSeite(key: UniqueKey(), api: api, kennung: 'H-07')));
      await t.pumpAndSettle();
      expect(find.text('Prüfung fällig'), findsOneWidget);
      expect(find.text('Dieses Material ist gesperrt.'), findsOneWidget);
      expect(find.text('Jetzt ausleihen'), findsNothing);
    });
  });
}
