// Regenradar, Regenprognose, Blitzgebiete und Wind: Regeln, Zustand, Brücke, Demo und Oberfläche
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_wetter.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/inc/wetter.dart';
import 'package:swiftwater_rescue/inc/wetter_regeln.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/inc/wasser_regeln.dart' show windrose;
import 'package:swiftwater_rescue/inc/wetter_stand.dart';
import 'package:swiftwater_rescue/inc/wind_ebene.dart';
import 'package:swiftwater_rescue/inc/wind_regeln.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

const _ort = LatLng(47, 8);

/// Server mit dem Wetter des Demos; die Uhr stellt der Test
class _Server extends Api {
  _Server() : super('https://example.invalid/');
  DateTime jetzt = DateTime(2026, 7, 1, 14, 37);
  final aufrufe = <String>[];
  final antworten = <String, J>{};
  ApiError? fehler;
  bool bilderFehlen = false;

  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add('$route ${query?['inc'] ?? '-'}');
    if (fehler case final f?) throw f;
    return antworten[route] ??
        switch (route) {
          'wetter' => demoWetterlage(_ort, jetzt),
          'wetter/verlauf' => demoWetterverlauf(jetzt, mitWind: query?['wind'] == '1'),
          'wetter/wind' => demoWindlage(_ort, jetzt, DateTime.tryParse(query?['zeit'] ?? '')),
          'wetter/wind/prognose' => demoWindfeld(_ort, DateTime.parse(query!['zeit']!), jetzt),
          'wetter/ort/wind' => demoWindAmOrt(_ort, jetzt),
          'wetter/blitze' => demoBlitzlage(_ort, DateTime.parse(query!['zeit']!)),
          _ => demoRegenAmOrt(jetzt),
        };
  }

  @override
  Future<({List<int> daten, String typ})> datei(String route, Map<String, String> query, {Duration timeout = const Duration(seconds: 60)}) async {
    aufrufe.add('$route ${query['zeit']} ${query['prognose'] ?? ''} ${query['stand'] ?? ''}');
    if (bilderFehlen) throw ApiError('weg', 404);
    return (daten: (route == 'wetter/wind/bild' ? demoWindbild : demoRegenbild)(DateTime.parse(query['zeit']!)), typ: 'image/png');
  }
}

Future<void> _ruhig(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump();
  }
}

void main() {
  group('Regeln', () {
    test('Leiste: nicht linear, hin und zurück', () {
      expect([-400, -360, -180, 0, 30, 60, 210, 360, 420].map(leistenstelle), [0, 0, 20, 40, 55, 70, 85, 100, 100]);
      for (final v in [-360, -90, 0, 20, 60, 300]) {
        expect(leistenversatz(leistenstelle(v)), closeTo(v, 1e-9));
      }
    });

    test('Zeitpunkte schliessen an die neuste Messung an, das Berechnete nennt sein Radarbild', () {
      final v = {
        'gemessen': ['2026-07-01T12:25:00Z', '2026-07-01T12:30:00Z'],
        'berechnet': ['2026-07-01T12:40:00Z'],
        'prognose': ['2026-07-01T14:00:00Z', '2026-07-02T14:00:00Z', 'kaputt'],
      };
      final z = wetterzeiten(v, '2026-07-01T12:30:00Z');
      expect(z.map((x) => (x.art, x.versatz)), [(Zeitart.gemessen, -5), (Zeitart.gemessen, 0), (Zeitart.berechnet, 10), (Zeitart.prognose, 90)]);
      expect(z.map((x) => x.stand), [null, null, '2026-07-01T12:30:00Z', null]);
      expect(naechsterIndex(z, 60), 3);
      expect(naechsterIndex(const [], 0), -1);
      expect(wetterzeiten(null, null), isEmpty);
    });

    test('Alter der Daten', () {
      final jetzt = DateTime.utc(2026, 7, 1, 13);
      expect(wetterFrische('regen', '2026-07-01T12:45:00Z', jetzt), Frische.frisch);
      expect(wetterFrische('regen', '2026-07-01T12:44:00Z', jetzt), Frische.veraltet);
      expect(wetterFrische('blitze', '2026-07-01T12:36:00Z', jetzt), Frische.frisch);
      expect(wetterFrische('blitze', '2026-07-01T11:59:00Z', jetzt), Frische.keine);
      expect(wetterFrische('regen', null, jetzt), Frische.keine);
    });

    test('Wind: eigene Stunden nach dem Berechneten, letzte Messung davor, Stunde der Prognose', () {
      final v = {
        'gemessen': ['2026-07-01T12:35:00Z'],
        'berechnet': ['2026-07-01T12:45:00Z', '2026-07-01T13:35:00Z'],
        'prognose': ['2026-07-01T14:00:00Z'],
        'windprognose': ['2026-07-01T13:00:00+00:00', '2026-07-01T14:00:00+00:00', '2026-07-01T15:00:00+00:00'],
      };
      expect(wetterzeiten(v, '2026-07-01T12:35:00Z').map((z) => (z.art, z.versatz)), [
        (Zeitart.gemessen, 0),
        (Zeitart.berechnet, 10),
        (Zeitart.berechnet, 60),
        (Zeitart.prognose, 85),
        (Zeitart.prognose, 145),
      ]);
      expect(windmesszeit('2026-07-01T12:35:00Z'), '2026-07-01T12:30:00.000Z');
      expect(windstunde(v, '2026-07-01T12:45:00Z'), '2026-07-01T13:00:00+00:00');
      expect(windstunde(v, '2026-07-01T14:00:00Z'), '2026-07-01T14:00:00+00:00');
      expect(windstunde(v, '2026-07-01T16:10:00Z'), isNull);
      expect(wetterFrische('wind', '2026-07-01T12:31:00Z', DateTime.utc(2026, 7, 1, 13)), Frische.frisch);
      expect(wetterFrische('wind', '2026-07-01T12:29:00Z', DateTime.utc(2026, 7, 1, 13)), Frische.veraltet);
    });

    test('Wind: Farbe nach Böen, beim Ausdünnen bleibt der stärkste', () {
      final stufen = jl(demoWetterlage(_ort, DateTime(2026))['windstufen']);
      expect([0, 19.9 / 3.6, 20 / 3.6, 120 / 3.6].map((b) => windfarbe(stufen, b)), ['#d9ecf5', '#d9ecf5', '#ffe98a', '#55084f']);
      final l = ausgeduennt([(x: 0, y: 0, boeen: 5, was: 'a'), (x: 30, y: 0, boeen: 20, was: 'b'), (x: 76, y: 0, boeen: 1, was: 'c')]);
      expect(l.map((p) => p.was), ['b', 'c']);
      for (final b in [3.0, 20.0, 56.0, 90.0, 400.0]) {
        expect(b * pfeilschritt(b), inInclusiveRange(56, 112));
      }
    });

    test('Wind: Richtungen über Nord mitteln sich als Vektor, am Rand und in Lücken steht kein Pfeil', () {
      Windfeld feld(List<num?> r) => Windfeld.aus({'spalten': 2, 'zeilen': 1, 'boeen': [10, 10], 'richtungen': r, 'grenzen': const {}, 'bildgrenzen': const {}})!;
      final w = feld([350, 10]).an(.5, 0)!;
      expect((w.richtung + 180) % 360, closeTo(180, 1e-6));
      expect(w.boeen, closeTo(10, 1e-9));
      expect(feld([350, null]).an(.5, 0), isNull);
      expect(feld([350, 10]).an(1.5, 0), isNull);
      expect(feld([90, 270]).an(.5, 0), isNull, reason: 'hebt sich auf');
      expect(Windfeld.aus({'spalten': 2, 'zeilen': 2, 'boeen': [1], 'richtungen': [1]}), isNull);
    });

    test('Wind: Pfeile hängen am Raster und bleiben beim Verschieben stehen', () {
      final f = Windfeld.aus(demoWindfeld(_ort, DateTime(2026, 7, 1, 15), DateTime(2026, 7, 1, 14)))!;
      List<Offset> stellen(Rect sicht) => pfeilstellen(f, const Offset(1000, 1000), const Offset(1900, 1660), sicht).map((p) => p.$1).toList();
      final a = stellen(const Rect.fromLTWH(1100, 1100, 400, 400)), b = stellen(const Rect.fromLTWH(1130, 1110, 400, 400));
      expect(a, isNotEmpty);
      expect(a.where((p) => p.dx > 1130 && p.dy > 1110).every(b.contains), isTrue);
      expect(a.every((p) => p.dx >= 1100 && p.dx <= 1500 && p.dy >= 1100 && p.dy <= 1500), isTrue);
      expect(stellen(const Rect.fromLTWH(0, 0, 500, 500)), isEmpty);
    });

    test('Aussage zur nächsten Stunde', () {
      String? a(num? jetzt, List<num> werte) => regenausblick({
            'jetztMmH': jetzt,
            'naechste': [for (final (i, w) in werte.indexed) {'zeit': DateTime(2026, 7, 1, 15, 10 * i).toUtc().toIso8601String(), 'mmH': w}],
          });
      expect(a(0, []), isNull);
      expect(a(0, [0, .1]), 'In der nächsten Stunde kein Regen in Sicht');
      expect(a(null, [0, 2, 1]), 'Regen ab etwa 15:10');
      expect(a(0, [0, 2, 5]), 'Regen ab etwa 15:10, am stärksten um 15:20');
      expect(a(3, [2, 0, 0]), 'Regen bis etwa 15:10');
      expect(a(3, [2, 1]), 'Regen hält in der nächsten Stunde an');
      expect(a(3, [2, 8]), 'Regen hält an, am stärksten um 15:10');
    });
  });

  group('Zustand', () {
    late _Server server;
    late Wetterstand w;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      server = _Server();
      w = Wetterstand(server, uhr: () => server.jetzt, entpacken: (_) async => true);
    });

    /// Uhr und Zeitgeber zusammen weiterstellen
    Future<void> weiter(WidgetTester t, Duration d, {int schritt = 150}) async {
      for (var ms = 0; ms < d.inMilliseconds; ms += schritt) {
        server.jetzt = server.jetzt.add(Duration(milliseconds: schritt));
        await t.pump(Duration(milliseconds: schritt));
      }
      await _ruhig(t);
    }

    testWidgets('Anfangs aus und ohne Abfrage; eingeschaltet folgt die Karte der Zeit', (t) async {
      w.wahlLaden(await SharedPreferences.getInstance());
      w.quelleSetzen('e7', einsatz: 7, erwartet: true);
      await _ruhig(t);
      expect(server.aufrufe, isEmpty);
      expect(w.arten, wetterArten);
      expect(w.aktiv, isEmpty);

      w.umschalten('regen');
      await _ruhig(t);
      expect(server.aufrufe.first, 'wetter 7');
      expect(w.regenbild, isNotNull);
      expect(w.blitze, isEmpty);
      expect((await SharedPreferences.getInstance()).getStringList('wt_an'), ['regen']);

      final vorher = w.regenbild;
      await weiter(t, const Duration(minutes: 6), schritt: 15000);
      expect(server.aufrufe.where((a) => a.startsWith('wetter 7')).length, inInclusiveRange(6, 8));
      expect(w.regenbild, isNot(same(vorher)));
      w.dispose();
    });

    testWidgets('Ohne neue Daten erst veraltet, dann weg', (t) async {
      w.an = {'regen', 'blitze'};
      w.quelleSetzen('e');
      await _ruhig(t);
      expect(w.blitze, hasLength(6));
      server.fehler = ApiError('offline');
      await weiter(t, const Duration(minutes: 20), schritt: 15000);
      expect(w.staende.first.frische, Frische.veraltet);
      expect(w.regenbild, isNotNull);
      await weiter(t, const Duration(minutes: 45), schritt: 15000);
      expect(w.staende.first.frische, Frische.keine);
      expect(w.regenbild, isNull);
      expect(w.blitze, isEmpty);
      w.dispose();
    });

    testWidgets('Kein Zugang: Der Abschnitt fehlt, ein anderer Einsatz fragt neu', (t) async {
      w.an = {'regen'};
      server.fehler = ApiError('aus', 403);
      w.quelleSetzen('e1', einsatz: 1, erwartet: true);
      await _ruhig(t);
      expect(w.arten, isEmpty);
      server.fehler = null;
      w.quelleSetzen('e2', einsatz: 2, erwartet: true);
      await _ruhig(t);
      expect(w.aktiv, ['regen']);
      w.quelleSetzen(null);
      expect(w.arten, isEmpty);
      expect(w.regenbild, isNull);
      w.dispose();
    });

    testWidgets('Leiste: gewählter Zeitpunkt statt aktueller Lage, Blitze nur gemessen, nach einer Minute zurück', (t) async {
      w.an = {'regen', 'blitze'};
      w.quelleSetzen('e');
      await _ruhig(t);
      w.oeffnen();
      await _ruhig(t);
      expect(w.gewaehlt, isNull);

      w.waehlen(30);
      expect(w.bildzustand, Bildzustand.laedt);
      expect(w.regenbild, isNull, reason: 'nie ein anderes Bild als angeschrieben');
      expect(w.blitze, isEmpty);
      await _ruhig(t);
      expect(w.gewaehlt!.art, Zeitart.berechnet);
      expect(w.bildzustand, Bildzustand.da);
      expect(server.aufrufe.last, 'wetter/regen ${w.gewaehlt!.zeit}  ${w.lage!['regenZeit']}');

      w.waehlen(300);
      await _ruhig(t);
      expect(w.gewaehlt!.art, Zeitart.prognose);
      expect(server.aufrufe.last, 'wetter/regen ${w.gewaehlt!.zeit} 1 ');

      w.waehlen(-60);
      await _ruhig(t);
      expect(w.blitze, isNotEmpty);

      await weiter(t, const Duration(seconds: 61));
      expect(w.offen, isFalse);
      expect(w.regenbild, isNotNull);
      w.dispose();
    });

    testWidgets('Wind: Stationen jetzt und früher, Prognose als Fläche, neben dem Regen nur Pfeile', (t) async {
      w.an = {'wind'};
      w.quelleSetzen('e');
      await _ruhig(t);
      expect(w.wind!.stationen, hasLength(10));
      expect(w.staende.firstWhere((s) => s.art == 'wind').frische, Frische.frisch);
      expect(server.aufrufe.where((a) => a.startsWith('wetter/wind')), ['wetter/wind -']);

      w.oeffnen();
      await _ruhig(t);
      w.waehlen(-60);
      expect(w.wind, isNull, reason: 'nie ein anderer Wind als angeschrieben');
      await _ruhig(t);
      expect(w.wind!.zeit, windmesszeit(w.gewaehlt!.zeit));
      expect(w.windangabe!.stand, isNull);

      w.waehlen(200);
      await _ruhig(t);
      expect(w.gewaehlt!.art, Zeitart.prognose);
      expect(w.bildzustand, Bildzustand.da);
      expect((w.wind!.feld != null, w.wind!.flaeche != null), (true, true));
      expect(w.windangabe!.stand, isNotNull);
      expect(server.aufrufe.any((a) => a.startsWith('wetter/regen')), isFalse);

      final zeit = w.gewaehlt!.zeit;
      w.umschalten('regen');
      await _ruhig(t);
      expect(w.gewaehlt!.zeit, zeit, reason: 'der Zeitpunkt bleibt beim Umschalten');
      expect(w.regenbild, isNotNull);
      expect((w.wind!.feld != null, w.wind!.flaeche), (true, null));
      // Nächste Stunde: Der Regen ist berechnet, beim Wind gilt die ganze Stunde
      w.waehlen(10);
      await _ruhig(t);
      expect(w.gewaehlt!.art, Zeitart.berechnet);
      expect(w.windangabe!.zeit, windstunde(w.verlauf, w.gewaehlt!.zeit));
      w.dispose();
    });

    testWidgets('Wind: erst in der offenen Leiste eingeblendet holt er seine Prognose; ohne sie steht das dort', (t) async {
      w.an = {'regen'};
      w.quelleSetzen('e');
      await _ruhig(t);
      w.oeffnen();
      await _ruhig(t);
      expect(w.windprognoseDa, isFalse);
      w.umschalten('wind');
      await _ruhig(t);
      expect(w.windprognoseDa, isTrue);
      w.umschalten('regen');
      server.antworten['wetter/verlauf'] = demoWetterverlauf(server.jetzt);
      w.schliessen();
      w.oeffnen();
      await _ruhig(t);
      expect(w.hat(Zeitart.prognose), isFalse);
      expect(w.windprognoseDa, isFalse);
      w.dispose();
    });

    testWidgets('Alter Server ohne Wind: Die Ebene fehlt; fehlgeschlagener Abruf kommt mit der nächsten Lage wieder', (t) async {
      w.an = {'regen', 'wind'};
      server.antworten['wetter'] = demoWetterlage(_ort, server.jetzt)..removeWhere((k, _) => k.startsWith('wind'));
      w.quelleSetzen('e1', einsatz: 1, erwartet: true);
      await _ruhig(t);
      expect(w.arten, ['regen', 'blitze']);
      expect(w.ortArten, ['regen']);
      expect(w.wind, isNull);

      server.antworten['wetter'] = demoWetterlage(_ort, server.jetzt);
      server.antworten['wetter/wind'] = {};
      w.erwacht();
      await _ruhig(t);
      expect(w.wind, isNull);
      server.antworten.remove('wetter/wind');
      w.erwacht();
      await _ruhig(t);
      expect(w.wind, isNotNull);
      w.dispose();
    });

    testWidgets('Wetter am Einsatzort: Die Windprognose kommt nach, Umschalten verwirft späte Antworten', (t) async {
      w.an = {'wind'};
      w.quelleSetzen('e7', einsatz: 7, erwartet: true);
      await _ruhig(t);
      server.antworten['wetter/ort/wind'] = {...demoWindAmOrt(_ort, server.jetzt), 'stunden': [], 'laedt': true};
      w.ortOeffnen();
      await _ruhig(t);
      expect(w.ortArt, 'wind');
      expect(jl(w.ort!['stunden']), isEmpty);
      server.antworten.remove('wetter/ort/wind');
      await t.pump(const Duration(seconds: 4));
      await _ruhig(t);
      expect(jl(w.ort!['stunden']), hasLength(6));
      w.ortOeffnen('wind');
      w.ortOeffnen('regen');
      await _ruhig(t);
      expect(w.ort!.containsKey('jetztMmH'), isTrue);
      w.dispose();
    });

    testWidgets('Fehlt ein Bild, steht das dort und die Karte bleibt leer', (t) async {
      w.an = {'regen'};
      w.quelleSetzen('e');
      await _ruhig(t);
      w.oeffnen();
      await _ruhig(t);
      server.bilderFehlen = true;
      w.waehlen(-120);
      await _ruhig(t);
      expect(w.bildzustand, Bildzustand.fehlt);
      expect(w.regenbild, isNull);
      w.dispose();
    });

    testWidgets('Abspielen beginnt bei der aktuellen Lage und erst vom Ende wieder am Anfang', (t) async {
      w.an = {'regen'};
      w.quelleSetzen('e');
      await _ruhig(t);
      w.oeffnen();
      await _ruhig(t);
      w.abspielen();
      await weiter(t, const Duration(milliseconds: 600));
      expect(w.gewaehlt!.versatz, 10);
      w.abspielen();
      expect(w.spielt, isFalse);
      w.abspielen();
      await weiter(t, const Duration(milliseconds: 600));
      expect(w.gewaehlt!.versatz, 20);
      await weiter(t, const Duration(seconds: 8));
      expect(w.spielt, isFalse);
      expect(w.gewaehlt, w.zeiten.last);
      w.abspielen();
      expect(w.gewaehlt, w.zeiten.first);
      w.dispose();
    });

    testWidgets('Oberfläche: Ansicht, Zeit der Daten, Leiste und Wetter am Einsatzort am schmalen Handy', (t) async {
      t.view.physicalSize = const Size(320, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      w.quelleSetzen('e7', einsatz: 7, erwartet: true);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(children: [
        SingleChildScrollView(child: Wetterwahl(w, verlauf: w.oeffnen)),
        Positioned(left: 10, right: 62, bottom: 24, child: Align(alignment: Alignment.bottomLeft, child: Wetterfuss(w))),
      ]))));
      await _ruhig(t);
      expect(find.byKey(const Key('wetter-zeit')), findsNothing);
      await t.tap(find.byKey(const Key('wetter-regen')));
      await _ruhig(t);
      await t.tap(find.byKey(const Key('wetter-blitze')));
      await _ruhig(t);
      final r = wetterUhr(w.lage!['regenZeit']), b = wetterUhr(w.lage!['blitzeZeit']);
      expect(find.text('Regen $r · Blitze $b'), findsOneWidget);

      await t.tap(find.byKey(const Key('wetter-zeit')));
      await _ruhig(t);
      expect(find.text('aktuelle Lage'), findsOneWidget);
      w.waehlen(20);
      await _ruhig(t);
      expect(find.text('etwa ${wetterUhr(w.gewaehlt!.zeit)}'), findsOneWidget);
      expect(find.byKey(const Key('wetter-berechnet')), findsOneWidget);
      // Regler: ganz rechts die letzte Prognose
      final regler = t.getRect(find.byKey(const Key('wetter-regler')));
      await t.tapAt(Offset(regler.right - 2, regler.center.dy));
      await _ruhig(t);
      expect(w.gewaehlt, w.zeiten.last);
      expect(find.text('Prognose'), findsOneWidget);

      await t.tap(find.byKey(const Key('wetter-ort-oeffnen')));
      await _ruhig(t);
      expect(w.offen, isFalse);
      expect(find.byKey(const Key('wetter-schritte')), findsOneWidget);
      expect(find.byKey(const Key('wetter-stunden')), findsOneWidget);
      expect(find.byKey(const Key('wetter-ausblick')), findsOneWidget);
      await t.tap(find.byKey(const Key('wetter-ort-wind')));
      await _ruhig(t);
      expect(find.byKey(const Key('wetter-wind-jetzt')), findsOneWidget);
      expect(find.byKey(const Key('wetter-windbalken')), findsOneWidget);
      await t.tap(find.byKey(const Key('wetter-ort-zu')));
      await _ruhig(t);
      expect(find.byKey(const Key('wetter-zeit')), findsOneWidget);

      w.umschalten('wind');
      w.oeffnen();
      await _ruhig(t);
      w.waehlen(200);
      await _ruhig(t);
      expect(find.textContaining('Wind: Prognose '), findsOneWidget);
      expect(find.textContaining('Regen: Prognose MeteoSchweiz'), findsOneWidget);
      expect(t.takeException(), isNull);
      w.dispose();
    });

    testWidgets('Karte: Regenbild in den Grenzen des Servers, Blitzgebiete darüber, Antippen geht durch', (t) async {
      w.an = {'regen', 'blitze'};
      w.quelleSetzen('e');
      await _ruhig(t);
      var getippt = 0;
      await t.pumpWidget(MaterialApp(
          home: FlutterMap(options: MapOptions(initialCenter: _ort, initialZoom: 9, onTap: (_, _) => getippt++), children: [Wetterebenen(w)])));
      await _ruhig(t);
      final o = t.widget<OverlayImageLayer>(find.byType(OverlayImageLayer)).overlayImages.single as OverlayImage;
      expect((o.bounds.south, o.bounds.north, o.opacity), (46.55, 47.45, .62));
      expect(t.widget<MarkerLayer>(find.byType(MarkerLayer)).markers, hasLength(6));
      await t.tap(find.byType(FlutterMap));
      await t.pump(const Duration(seconds: 1));
      expect(getippt, 1);
      expect(wetterQuellen(w), ['MeteoSchweiz', 'EUMETSAT']);
      await t.pumpWidget(const SizedBox());
      w.dispose();
    });
  });

  testWidgets('Karte: Windstation antippen nennt sie, ohne Empfänger geht der Tipp an die Karte; Pfeile drehen mit', (t) async {
    final server = _Server(), w = Wetterstand(server, uhr: () => server.jetzt, entpacken: (_) async => true)..an = {'wind'};
    w.quelleSetzen('e');
    await _ruhig(t);
    final s = jl(demoWindlage(_ort, server.jetzt)['stationen']).first, mitte = LatLng(jd(s['breite'])!, jd(s['laenge'])!);
    final getippt = <String>[];
    final steuerung = MapController();
    Widget karte(void Function(J, String?)? tippen) => MaterialApp(
        home: FlutterMap(
            mapController: steuerung,
            options: MapOptions(initialCenter: mitte, initialZoom: 10, interactionOptions: const InteractionOptions(flags: InteractiveFlag.none), onTap: (_, _) => getippt.add('Karte')),
            children: [Wetterebenen(w, tippen: tippen)]));
    await t.pumpWidget(karte((s, zeit) => getippt.add('${s['name']} $zeit')));
    await _ruhig(t);
    await t.tapAt(t.getCenter(find.byType(FlutterMap)));
    await t.pump(const Duration(seconds: 1));
    expect(getippt, ['Demo Mitte ${w.wind!.zeit}']);
    await t.pumpWidget(karte(null));
    await t.tapAt(t.getCenter(find.byType(FlutterMap)));
    await t.pump(const Duration(seconds: 1));
    expect(getippt.last, 'Karte');
    expect(wetterQuellen(w), ['MeteoSchweiz']);

    steuerung.rotate(90);
    await _ruhig(t);
    expect(t.widgetList<Windzeichen>(find.byType(Windzeichen)).every((z) => z.drehung == 90), isTrue);

    // Herausgezoomt bleiben weniger Zeichen
    final vorher = t.widgetList(find.byType(Windzeichen)).length;
    steuerung.move(mitte, 7);
    await _ruhig(t);
    expect(t.widgetList(find.byType(Windzeichen)).length, lessThan(vorher));

    w.oeffnen();
    await _ruhig(t);
    w.waehlen(200);
    await _ruhig(t);
    expect(find.byType(Windpfeile), findsOneWidget);
    expect(find.byType(OverlayImageLayer), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    w.dispose();
  });

  testWidgets('Entpacken: gutes Bild bleibt bereit, kaputtes nicht, freigegebenes hängt nie', (t) async {
    await t.runAsync(() async {
      final gut = Wetterbild(demoRegenbild(DateTime(2026, 7, 1, 12)));
      expect(await gut.entpacken(), isTrue);
      gut.freigeben();
      final weg = Wetterbild(demoRegenbild(DateTime(2026, 7, 1, 13))), f = weg.entpacken();
      weg.freigeben();
      expect(await f, isFalse);
    });
  });

  testWidgets('Demo: das Regenbild ist ein lesbares PNG mit Regen und durchsichtigen Stellen', (t) async {
    await t.runAsync(() async {
      final bild = (await (await ui.instantiateImageCodec(demoRegenbild(DateTime.utc(2026, 7, 1, 12)))).getNextFrame()).image;
      expect((bild.width, bild.height), (180, 130));
      final d = (await bild.toByteData())!.buffer.asUint8List(), deckend = [for (var i = 3; i < d.length; i += 4) d[i]];
      expect(deckend.toSet(), {0, 255});
    });
  });

  testWidgets('Demo: Wetter im Einsatz-Stand', (t) async {
    SharedPreferences.setMockInitialValues({});
    final s = IncStore(demoAccount());
    s.wetterSync();
    expect(s.wetter.arten, wetterArten);
    s.wetter.dispose();
  });

  test('Brücke: Pfade mit Einsatz, Zeit, Prognose und Radarstand', () async {
    final pfade = <String>[];
    final client = MockClient((r) async {
      pfade.add('${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}');
      return http.Response.bytes(utf8.encode('{}'), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'wetter-test')).text;
      final api = Api('https://example.invalid/', token);
      const id = '019f0000-0000-7000-8000-000000000123', t = '/api/t/dev/umwelt/wetter';
      final inc = {'inc': '${Ids.zahl(id)}'};
      await api.call('wetter');
      await api.call('wetter', query: inc);
      await api.call('wetter/verlauf', query: inc);
      await api.call('wetter/blitze', query: {'zeit': '2026-07-01T12:30:00+00:00'});
      await api.datei('wetter/regen', {...inc, 'zeit': '2026-07-01T12:40:00Z', 'stand': '2026-07-01T12:30:00Z'});
      await api.datei('wetter/regen', {'zeit': '2026-07-01T14:00:00Z', 'prognose': '1'});
      await api.call('wetter/ort', query: inc);
      await api.call('wetter/verlauf', query: {...inc, 'wind': '1'});
      await api.call('wetter/wind', query: inc);
      await api.call('wetter/wind', query: {'zeit': '2026-07-01T12:30:00Z'});
      await api.call('wetter/wind/prognose', query: {...inc, 'zeit': '2026-07-01T14:00:00Z'});
      await api.datei('wetter/wind/bild', {...inc, 'zeit': '2026-07-01T14:00:00Z'});
      await api.call('wetter/ort/wind', query: inc);
      expect(pfade, [
        t,
        '$t?einsatz=$id',
        '$t/verlauf?einsatz=$id',
        '$t/blitze?zeit=2026-07-01T12%3A30%3A00%2B00%3A00',
        '$t/regen?einsatz=$id&zeit=2026-07-01T12%3A40%3A00Z&stand=2026-07-01T12%3A30%3A00Z',
        '$t/regen?zeit=2026-07-01T14%3A00%3A00Z&prognose=true',
        '/api/t/dev/einsaetze/$id/regen',
        '$t/verlauf?einsatz=$id&wind=true',
        '$t/wind?einsatz=$id',
        '$t/wind?zeit=2026-07-01T12%3A30%3A00Z',
        '$t/wind/prognose?einsatz=$id&zeit=2026-07-01T14%3A00%3A00Z',
        '$t/wind/bild?einsatz=$id&zeit=2026-07-01T14%3A00%3A00Z',
        '/api/t/dev/einsaetze/$id/wind',
      ]);
      await expectLater(api.call('wetter/ort', query: {'inc': '999999999'}), throwsA(anything));
    }, () => client);
  });

  test('Windtexte: die passende Vorlage gewinnt, auch mit Himmelsrichtung und Uhrzeit', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    I18n.setDict(jsonDecode(File('assets/i18n/fr.json').readAsStringSync()) as Map<String, dynamic>, 'fr');
    expect(tr('Bis 15:00: Böen 24 km/h, wahrscheinlich 17 bis 34 km/h'), 'Jusqu’à 15:00 : rafales 24 km/h, probablement 17 à 34 km/h');
    expect(tr('Bis 15:00: Böen 24 km/h'), 'Jusqu’à 15:00 : rafales 24 km/h');
    expect(tr('Wind: Prognose 14:00–15:00, MeteoSchweiz, Stand 14:00'), 'Vent : prévision 14:00–15:00, MétéoSuisse, état 14:00');
    expect(tr('Wind: gemessen um 14:30'), 'Vent : mesuré à 14:30');
    expect(tr('Wind aus ${windrose(225)}'), 'Vent de secteur SO');
    expect(tr('436 m ü. M.'), '436 m s.m.');
  });

  test('Felder stehen im Vertrag, das Demo liefert dieselben', () {
    final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
    Iterable<Object?> felder(String n) => ((s[n] as Map)['properties'] as Map).keys;
    final jetzt = DateTime(2026, 7, 1, 14, 37), lage = demoWetterlage(_ort, jetzt), ort = demoRegenAmOrt(jetzt);
    expect(felder('WetterlageDto'), unorderedEquals(lage.keys));
    expect(felder('BildgrenzenDto'), unorderedEquals(jm(lage['grenzen']).keys));
    expect(felder('BlitzgebietDto'), unorderedEquals(jl(lage['blitze']).first.keys));
    expect(felder('WetterverlaufDto'), unorderedEquals(demoWetterverlauf(jetzt).keys));
    expect(felder('BlitzlageDto'), unorderedEquals(demoBlitzlage(_ort, jetzt).keys));
    expect(felder('RegenAmOrtDto'), unorderedEquals(ort.keys));
    final wind = demoWindAmOrt(_ort, jetzt), windlage = demoWindlage(_ort, jetzt);
    expect(felder('WindstufeDto'), unorderedEquals(jl(lage['windstufen']).first.keys));
    expect(felder('WindlageDto'), unorderedEquals(windlage.keys));
    expect(felder('WindpunktDto'), unorderedEquals(jl(windlage['stationen']).first.keys));
    expect(felder('WindfeldDto'), unorderedEquals(demoWindfeld(_ort, jetzt, jetzt).keys));
    expect(felder('WindAmOrtDto'), unorderedEquals(wind.keys));
    expect(felder('WindstundeDto'), unorderedEquals(jl(wind['stunden']).first.keys));
    expect(s.values.whereType<Map>().map((x) => (x['properties'] as Map?)?.keys.toSet()).nonNulls.any((k) => k.length == 4 && k.containsAll(jl(ort['stunden']).first.keys)), isTrue);
  });
}
