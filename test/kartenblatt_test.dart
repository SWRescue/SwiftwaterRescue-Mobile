// Blatt zu einem Kartenelement (SWRescue/SwiftwaterRescue#344): Aufbau, Aktionen, zweiter Tipp, Nachladen
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/inc/hochwasser_karte.dart';
import 'package:swiftwater_rescue/inc/kartenblatt.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';

import 'hochwasser_attrappen.dart';

class _Karte extends HwKarte implements BlattKarte {
  _Karte(super.c);
  final frei = <LatLng>[];
  @override
  void freistellen(LatLng p) => frei.add(p);
}

void main() {
  late BuildContext ctx;
  Future<void> seite(WidgetTester t) => t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox.expand();
      }))));
  HwStore speicher() => hwStore(hwStand(stellen: [stelle(1)]));

  testWidgets('Aufbau: Leeres fällt weg, höchstens drei Knöpfe, eine hervorgehobene Aktion', (t) async {
    final s = speicher(), getan = <String>[];
    await seite(t);
    blattZeigen(
        ctx,
        s,
        () => Blatt(titel: 'Depot', art: 'Zufahrt', chips: const [('Offen', null)], warnung: 'Achtung', werte: const [('12 m', 'Tiefe')], angaben: const [('Leer', ''), ('Zustand', 'gut')], aktionen: [
              for (final x in ['Eins', 'Zwei', 'Drei', 'Vier']) BlattAktion(x, () => getan.add(x)),
            ]));
    await t.pumpAndSettle();
    for (final x in ['Depot', 'Zufahrt', 'Offen', 'Achtung', '12 m', 'Tiefe', 'Zustand', 'gut']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    expect(find.text('Leer'), findsNothing);
    expect(find.byWidgetPredicate((w) => w is FilledButton), findsOneWidget);
    expect(find.text('Vier'), findsNothing);
    expect(t.getSize(find.byKey(const Key('blatt-mehr'))).height, greaterThanOrEqualTo(48));
    await t.tap(find.byKey(const Key('blatt-mehr')));
    await t.pumpAndSettle();
    await t.tap(find.text('Vier'));
    await t.pumpAndSettle();
    expect(getan, ['Vier']);
    expect(find.text('Depot'), findsNothing); // die Aktion schliesst das Blatt
  });

  testWidgets('Entfernen steht unter «⋯» und braucht einen zweiten Tipp, ein Doppeltipp zählt nicht', (t) async {
    final s = speicher();
    var weg = 0;
    await seite(t);
    blattZeigen(ctx, s, () => Blatt(titel: 'Markierung', aktionen: [BlattAktion('Entfernen', () => weg++, gefahr: true)]));
    await t.pumpAndSettle();
    expect(find.text('Entfernen'), findsNothing);
    await t.tap(find.byKey(const Key('blatt-mehr')));
    await t.pumpAndSettle();
    await t.tap(find.text('Entfernen'));
    await t.pump();
    await t.tap(find.textContaining('nochmals tippen'));
    await t.pump();
    expect(weg, 0);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 450)));
    await t.tap(find.textContaining('nochmals tippen'));
    await t.pumpAndSettle();
    expect(weg, 1);
  });

  testWidgets('Koordinaten lassen sich kopieren', (t) async {
    String? kopiert;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (m) async {
      if (m.method == 'Clipboard.setData') kopiert = (m.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final s = speicher();
    await seite(t);
    blattZeigen(ctx, s, () => const Blatt(titel: 'Ort', lat: 47, lon: 8));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('blatt-koordinaten')));
    await t.pump();
    expect(kopiert, s.fc(47.0, 8.0));
    expect(kopiert, isNotEmpty);
  });

  testWidgets('Einsatzstelle: Tipp auf die Marke zeigt das Blatt, bleibt beim Nachladen offen und meldet, wenn sie weg ist', (t) async {
    final s = speicher();
    late _Karte karte;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      karte = _Karte(() => c);
      return FlutterMap(
          options: const MapOptions(initialCenter: LatLng(47, 8), initialZoom: 16),
          children: [Builder(builder: (m) => Stack(children: stellenEbene(s, karte, MapCamera.of(m))))]);
    }))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('stelle-marke-${gid(1)}')));
    await t.pumpAndSettle();
    expect(find.text('Demoweg 1'), findsOneWidget);
    expect(find.text('dringend'), findsOneWidget);
    expect(karte.frei, [const LatLng(47, 8)]);
    expect(karte.offen, isNull);

    s.neu(hwStand(stellen: [stelle(1, d: 'sofort')]));
    await t.pumpAndSettle();
    expect(find.text('sofort'), findsOneWidget);

    s.neu(hwStand(stellen: <J>[]));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('blatt-weg')), findsOneWidget);
    expect(find.text('Einsatzstelle öffnen'), findsNothing);

    s.neu(hwStand(stellen: [stelle(1)]));
    await t.pumpAndSettle();
    await t.tap(find.text('Einsatzstelle öffnen'));
    await t.pumpAndSettle();
    expect([karte.offen, s.hwWahl.stelle], ['stellen', gid(1)]);
  });
}
