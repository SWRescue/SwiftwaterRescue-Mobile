// Rote Notruf-Leiste: Auf schmalen Handys und mit grosser Schrift bleiben alle Knöpfe sichtbar und antippbar.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/sos.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';

class _Karte extends Fake implements MapCtl {}

/// Platz neben der Leiste in der Karte: Rand, Menü und SOS-Knopf links, Knopf «Ansicht» rechts
const _daneben = 8 + 56 + 8 + 8 + 48 + 8;

J _notruf({bool eigener = false}) => {
  'id': 1,
  'user_id': eigener ? 1 : 2,
  'name': 'Beat Beispiel',
  'at': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 15,
  'lat': 47.05,
  'lon': 8.31,
  'mine': eigener ? 1 : 0,
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> zeigen(WidgetTester t, double breite, double schrift, {List<J> notrufe = const [], bool wartet = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(breite, 800);
    addTearDown(t.view.reset);
    final s = IncStore(Account(id: 'a1', base: 'https://example.invalid/o/sw/', username: 'anna', token: 'token', name: 'Anna Muster', uid: 1))
      ..st = {
        'now': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'features': {'sos': 1, 'nav': 1},
        'can_manage': 1,
        'participants': <J>[],
        'sos': notrufe,
      }
      ..sosWartet = wartet;
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(breite, 800), textScaler: TextScaler.linear(schrift)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: breite - _daneben,
                child: Builder(builder: (c) => sosBar(c, s, _Karte())!),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Ganz in der Leiste (ein Überlauf liesse den Test ohnehin scheitern)
  void sichtbar(WidgetTester t, Finder f, double breite) {
    final r = t.getRect(f);
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(breite - _daneben));
    expect(f.hitTestable(), findsOneWidget);
  }

  Finder knopf(String text) => find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>());

  for (final breite in [320.0, 360.0, 390.0, 430.0]) {
    for (final schrift in [1.0, 1.3]) {
      testWidgets('Fremder Notruf, $breite breit, Schrift $schrift', (t) async {
        await zeigen(t, breite, schrift, notrufe: [_notruf()]);
        for (final f in [find.byIcon(Icons.my_location), find.byIcon(Icons.navigation), knopf('Quittieren'), knopf('Beenden')]) {
          sichtbar(t, f, breite);
        }
        expect(t.getRect(knopf('Quittieren')).overlaps(t.getRect(knopf('Beenden'))), isFalse);
      });
      testWidgets('Noch nicht gesendet, $breite breit, Schrift $schrift', (t) async {
        await zeigen(t, breite, schrift, wartet: true);
        sichtbar(t, knopf('Zurücknehmen'), breite);
        expect(t.getSize(find.textContaining('SOS NICHT GESENDET')).width, greaterThan(110));
      });
    }
  }

  testWidgets('Mit Platz: eine Zeile, Beenden rechts mit Abstand', (t) async {
    await zeigen(t, 800, 1, notrufe: [_notruf()]);
    final q = t.getRect(knopf('Quittieren')), b = t.getRect(knopf('Beenden'));
    expect(b.center.dy, moreOrLessEquals(q.center.dy, epsilon: 1));
    expect(b.left - q.right, greaterThanOrEqualTo(24));
    expect(b.right, greaterThan(800 - _daneben - 12));
  });

  testWidgets('Eigener Notruf: nur Beenden, rechts', (t) async {
    await zeigen(t, 360, 1, notrufe: [_notruf(eigener: true)]);
    expect(find.text('Quittieren'), findsNothing);
    expect(t.getRect(knopf('Beenden')).right, greaterThan(360 - _daneben - 12));
  });
}
