// Orange Totmann-Leiste: Auf schmalen Handys und mit grosser Schrift bleiben Text und Knöpfe lesbar und antippbar.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/dman.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';

class _Karte extends Fake implements MapCtl {}

/// Platz neben der Leiste in der Karte: Rand, Menü und SOS-Knopf links, Knopf «Ansicht» rechts
const _daneben = 8 + 56 + 8 + 8 + 48 + 8;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final knopf = find.ancestor(of: find.text('Kontakt hergestellt'), matching: find.bySubtype<ButtonStyleButton>());

  Future<void> zeigen(WidgetTester t, double breite, double schrift, {String art = 'still'}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(breite, 800);
    addTearDown(t.view.reset);
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final s = IncStore(Account(id: 'a1', base: 'https://example.invalid/o/sw/', username: 'anna', token: 'token', name: 'Anna Muster', uid: 1))
      ..st = {
        'now': jetzt,
        'features': {'dman': 1, 'nav': 1},
        'participants': <J>[],
        'dman': {
          'still_min': 5,
          'list': [
            {'id': 1, 'user_id': 2, 'name': 'Beat Beispiel', 'kind': art, 'at': jetzt - 90, 'lat': 47.05, 'lon': 8.31, 'mine': 0},
          ],
        },
      };
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(size: Size(breite, 800), textScaler: TextScaler.linear(schrift)),
            child: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(width: breite - _daneben, child: Builder(builder: (c) => dmBar(c, s, _Karte())!)))))));
  }

  for (final breite in [320.0, 360.0, 390.0, 430.0]) {
    for (final schrift in [1.0, 1.3]) {
      for (final art in ['still', 'lost']) {
        testWidgets('Leiste «$art», $breite breit, Schrift $schrift', (t) async {
          await zeigen(t, breite, schrift, art: art);
          for (final f in [find.byIcon(Icons.my_location), find.byIcon(Icons.navigation), knopf]) {
            expect(t.getRect(f).left, greaterThanOrEqualTo(0));
            expect(t.getRect(f).right, lessThanOrEqualTo(breite - _daneben));
            expect(f.hitTestable(), findsOneWidget);
          }
          // Der Text hat die ganze Breite
          expect(t.getSize(find.textContaining('Beat Beispiel')).width, greaterThan(breite - _daneben - 20));
        });
      }
    }
  }

  testWidgets('Mit Platz: Knöpfe in einer Zeile unter dem Text', (t) async {
    await zeigen(t, 800, 1);
    expect(t.getCenter(knopf).dy, moreOrLessEquals(t.getCenter(find.byIcon(Icons.navigation)).dy, epsilon: 4));
    expect(t.getRect(knopf).top, greaterThanOrEqualTo(t.getRect(find.textContaining('Beat Beispiel')).bottom));
  });
}
