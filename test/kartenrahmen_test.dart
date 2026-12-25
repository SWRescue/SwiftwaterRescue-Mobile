// Kartenknöpfe und Personeninfo bleiben auf jedem Bildschirm erreichbar (SWRescue/SwiftwaterRescue#267, #278)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/inc/kartenrahmen.dart';

void main() {
  Future<List<int>> knoepfe(WidgetTester t, {required int n, required int spalten, required double hoehe}) async {
    final getippt = <int>[];
    await t.pumpWidget(MaterialApp(
        home: Align(
            alignment: Alignment.bottomRight,
            child: KnopfRolle(hoehe: hoehe, spalten: spalten, knoepfe: [
              for (var i = 0; i < n; i++)
                GestureDetector(key: Key('k$i'), onTap: () => getippt.add(i), child: Container(width: 48, height: 48, margin: const EdgeInsets.only(top: 8), color: Colors.blue)),
            ]))));
    await t.pump();
    await t.pump();
    return getippt;
  }

  final oben = find.byKey(const Key('knoepfe-oben')), unten = find.byKey(const Key('knoepfe-unten'));

  testWidgets('Passen alle Knöpfe, rollt nichts', (t) async {
    await knoepfe(t, n: 5, spalten: 1, hoehe: 400);
    expect(unten, findsNothing);
    expect(t.getRect(find.byKey(const Key('k4'))).bottom, closeTo(600, 1));
  });

  testWidgets('18 Knöpfe in niedriger Höhe: Pfeil zeigt weitere an, jeder ist erreichbar', (t) async {
    final getippt = await knoepfe(t, n: 18, spalten: 1, hoehe: 240);
    expect(unten, findsOneWidget);
    expect(oben, findsNothing);
    for (var i = 0; i < 18; i++) {
      await t.ensureVisible(find.byKey(Key('k$i')));
      await t.pump();
      await t.tap(find.byKey(Key('k$i')));
    }
    expect(getippt, [for (var i = 0; i < 18; i++) i]);
    await t.pump();
    await t.pump();
    expect(oben, findsOneWidget);
    expect(unten, findsNothing);
  });

  testWidgets('Mehrere Spalten: die erste steht rechts aussen', (t) async {
    await knoepfe(t, n: 10, spalten: 3, hoehe: 240);
    expect(unten, findsNothing);
    final a = t.getRect(find.byKey(const Key('k0'))), b = t.getRect(find.byKey(const Key('k4'))), c = t.getRect(find.byKey(const Key('k9')));
    expect(a.left, greaterThan(b.left));
    expect(b.left, greaterThan(c.left));
    expect(c.bottom, closeTo(600, 1));
  });

  group('Personeninfo ganz im Bild, Notruf bleibt frei', () {
    for (final (name, bild) in [('Handy', const Size(390, 780)), ('klein', const Size(360, 640)), ('quer', const Size(844, 390)), ('Tablet', const Size(1180, 820))]) {
      test(name, () {
        for (final x in [0.0, .25, .5, .75, 1.0]) {
          for (final y in [0.0, .25, .5, .75, 1.0]) {
            final lage = PinfoLage(Offset(bild.width * x, bild.height * y));
            final c = lage.getConstraintsForChild(BoxConstraints.tight(bild));
            final fenster = lage.getPositionForChild(bild, Size(c.maxWidth, c.maxHeight)) & Size(c.maxWidth, c.maxHeight);
            expect(fenster.left, greaterThanOrEqualTo(72), reason: '$x/$y');
            expect(fenster.top, greaterThanOrEqualTo(64), reason: '$x/$y');
            expect(fenster.right, lessThanOrEqualTo(bild.width), reason: '$x/$y');
            expect(fenster.bottom, lessThanOrEqualTo(bild.height), reason: '$x/$y');
          }
        }
      });
    }

    test('mit Platz über dem Marker', () {
      final o = const PinfoLage(Offset(600, 500)).getPositionForChild(const Size(1180, 820), const Size(280, 200));
      expect(o, const Offset(460, 278));
    });
  });
}
