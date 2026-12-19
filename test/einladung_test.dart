// Einladungslink der Organisation (Issue #179): Server-Adresse und Organisation aus <server>/app/<kennung>.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/einladung.dart';
import 'package:swiftwater_rescue/home.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/umzug.dart';

void main() {
  group('einladungAus', () {
    test('Server und Kennung', () {
      expect(einladungAus('https://swr.example.ch/app/slrg-bern'), const Einladung('https://swr.example.ch/', 'slrg-bern'));
      expect(einladungAus('  https://swr.example.ch/app/slrg-bern/  '), const Einladung('https://swr.example.ch/', 'slrg-bern'));
    });

    test('Server unter einem Unterpfad und mit Port', () {
      expect(einladungAus('https://example.ch/swiftwater/app/seeland'), const Einladung('https://example.ch/swiftwater/', 'seeland'));
      expect(einladungAus('http://localhost:9191/app/swrescue'), const Einladung('http://localhost:9191/', 'swrescue'));
    });

    test('ohne Schema gilt https, Abfrage und Anker zählen nicht', () {
      expect(einladungAus('swr.example.ch/app/seeland?x=1#y'), const Einladung('https://swr.example.ch/', 'seeland'));
    });

    test('kein Einladungslink', () {
      for (final t in [
        '',
        'https://swr.example.ch/',
        'https://swr.example.ch/app/',
        'https://swr.example.ch/o/seeland',
        'https://swr.example.ch/app/Seeland', // Kennungen sind klein geschrieben
        'https://swr.example.ch/app/../x',
        'https://swr.example.ch/app/seeland/einsaetze',
        'Hallo https://swr.example.ch/app/seeland',
        'javascript:alert(1)',
      ]) {
        expect(einladungAus(t), isNull, reason: t);
      }
    });
  });

  test('Name der Organisation ohne Anmeldung', () async {
    late http.Request anfrage;
    final api = NeueApi('https://swr.example.ch/', client: MockClient((r) async {
      anfrage = r;
      return http.Response(jsonEncode({'name': 'SLRG Bern'}), 200, headers: {'content-type': 'application/json'});
    }));
    expect(await api.organisationsname('slrg-bern'), 'SLRG Bern');
    expect(anfrage.url.toString(), 'https://swr.example.ch/api/t/slrg-bern/info');
    expect(anfrage.headers.containsKey('Authorization'), isFalse);
  });

  group('Anmeldeseite', () {
    String feld(WidgetTester t) => t.widget<TextField>(find.byType(TextField).first).controller!.text;

    testWidgets('Einladung füllt Server und Organisation vor', (t) async {
      await t.pumpWidget(const MaterialApp(home: LoginPage(einladung: Einladung('https://swr.example.ch/', 'slrg-bern'))));
      await t.pump();
      expect(feld(t), 'https://swr.example.ch/');
      expect(find.textContaining('Organisation: slrg-bern'), findsOneWidget);
      expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
    });

    testWidgets('eingefügter Einladungslink wird zur Server-Adresse', (t) async {
      await t.pumpWidget(const MaterialApp(home: LoginPage()));
      await t.enterText(find.byType(TextField).first, 'https://swr.example.ch/app/seeland');
      await t.pump();
      expect(feld(t), 'https://swr.example.ch/');
      expect(find.textContaining('Organisation: seeland'), findsOneWidget);

      await t.enterText(find.byType(TextField).first, 'https://anders.example.ch/');
      await t.pump();
      expect(find.textContaining('Organisation:'), findsNothing);
    });

    testWidgets('Umzug: neuer Server fest, ohne Scanner', (t) async {
      final z = umzugAus({
        'umzug': {'url': 'https://neu.example.ch', 'mandant': 'seeland'},
      })!;
      await t.pumpWidget(MaterialApp(home: LoginPage(umzug: z)));
      await t.pump();
      expect(feld(t), 'https://neu.example.ch/');
      expect(t.widget<TextField>(find.byType(TextField).first).enabled, isFalse);
      expect(find.byIcon(Icons.qr_code_scanner), findsNothing);
      expect(find.text('Auf neuen Server umstellen'), findsOneWidget);
    });
  });
}
