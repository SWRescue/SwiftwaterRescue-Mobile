// Suche am See: Peilungen, Suchkreis auf der Wasserfläche, Suchfelder. Die Testfälle in test/gemeinsam/suche-am-see.json gelten auch für die
// Web-App.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/inc/see.dart';
import 'package:swiftwater_rescue/inc/suchqualitaet.dart';
import 'package:swiftwater_rescue/inc/util.dart';

final gemeinsam = jsonDecode(File('test/gemeinsam/suche-am-see.json').readAsStringSync()) as J;
final bezug = LatLng(jd(jm(gemeinsam['bezug'])['breite'])!, jd(jm(gemeinsam['bezug'])['laenge'])!);

/// Stelle in Metern Ost und Nord um den Bezugspunkt
LatLng ort(num ost, num nord) => LatLng(bezug.latitude + nord / 111320, bezug.longitude + ost / (111320 * math.cos(bezug.latitude * math.pi / 180)));

/// Rechteckiger See mit einer Insel: 600 m breit, Nordufer 40 m über dem Bezugspunkt
final see = Seeflaeche('See', [
  [ort(-300, -400), ort(300, -400), ort(300, 40), ort(-300, 40)],
  [ort(-20, -120), ort(20, -120), ort(20, -80), ort(-20, -80)],
]);

double flaeche(List<LatLng> ring) {
  final k = math.cos(bezug.latitude * math.pi / 180) * 111320;
  var r = 0.0;
  for (var i = 0; i < ring.length; i++) {
    final a = ring[i], b = ring[(i + 1) % ring.length];
    r += ((a.longitude - bezug.longitude) * k * (b.latitude - bezug.latitude) - (b.longitude - bezug.longitude) * k * (a.latitude - bezug.latitude)) * 111320 / 2;
  }
  return r.abs();
}

void main() {
  group('Peilungen (gemeinsame Testfälle)', () {
    const arten = {'punkt': SichtungArt.punkt, 'geschaetzt': SichtungArt.geschaetzt, 'eine': SichtungArt.eine, 'parallel': SichtungArt.parallel, 'kein_schnitt': SichtungArt.keinSchnitt};
    for (final f in jl(gemeinsam['peilungen'])) {
      test(js(f['name']), () {
        final s = sichtungAus([
          for (final (i, p) in jl(f['peilungen']).indexed)
            Peilung(
                id: '$i', name: js(p['wer']).isEmpty ? 'P$i' : js(p['wer']), von: ort((p['von'] as List)[0] as num, (p['von'] as List)[1] as num), //
                richtung: jd(p['richtung'])!, entfernung: jd(p['entfernung']), genauigkeit: jd(p['genauigkeit']), zeit: jn(p['zeit']) ?? 0),
        ]);
        expect(s?.art, f['art'] == null ? isNull : arten[f['art']]);
        if (f['punkt'] is List) {
          final soll = ort((f['punkt'] as List)[0] as num, (f['punkt'] as List)[1] as num);
          expect(seeDistanz(s!.punkt!, soll), lessThanOrEqualTo(jd(f['toleranz'])!));
        } else {
          expect(s?.punkt, isNull);
        }
        if (f['genau'] != null) expect(s!.genau, f['genau']);
        if (f['anzahl'] != null) expect(s!.aus, hasLength(ji(f['anzahl'])!));
      });
    }
  });

  group('Suchkreis auf der Wasserfläche', () {
    test('endet am Ufer und lässt die Insel aus', () {
      final [[ufer, insel]] = kreisAufWasser(bezug, 150, [see]);
      expect(ufer.map((p) => p.latitude).reduce(math.max), lessThanOrEqualTo(ort(0, 40).latitude + 1e-9));
      expect(flaeche(ufer), lessThan(flaeche(kreisring(bezug, 150)) * .7));
      expect(flaeche(insel), closeTo(1600, 50));
    });
    test('bleibt ganz ohne bekannte Fläche, ist leer ohne Wasser', () {
      expect(kreisAufWasser(bezug, 100, null).first.first, hasLength(72));
      expect(kreisAufWasser(ort(0, 400), 100, [see]), isEmpty);
    });
    test('beschneidet unabhängig vom Umlaufsinn', () {
      final kreis = kreisring(bezug, 100);
      expect(flaeche(beschneiden(see.ringe.first, kreis)), closeTo(flaeche(beschneiden(see.ringe.first, kreis.reversed.toList())), .01));
    });
  });

  group('Suchfelder', () {
    test('Schlüssel wie auf dem Server und in der Web-App', () {
      for (final f in jl(jm(gemeinsam['felder'])['schluessel'])) {
        expect(feldschluessel(LatLng(jd(f['breite'])!, jd(f['laenge'])!)), f['schluessel']);
      }
    });

    test('nur auf dem Wasser und im Kreis, ein zu grosser Kreis ergibt keine', () {
      final frei = felderIm([(mitte: bezug, radius: 150, flaechen: null)])!, wasser = felderIm([(mitte: bezug, radius: 150, flaechen: [see])])!;
      expect(frei.length, inInclusiveRange(25, 32));
      expect(wasser.length, lessThan(frei.length));
      expect(wasser.every((f) => see.enthaelt(f.mitte) && seeDistanz(f.mitte, bezug) <= 150), isTrue);
      expect(felderIm([(mitte: bezug, radius: 10000, flaechen: null)]), isNull);
      expect(felderIm(const []), isEmpty);
    });

    final bewertung = Suchbewertung(richtwerte: const {('boot', 'gut', 'langsam'): 80}, standard: 20, stufen: const [Suchstufe('gering', '#c00', 0), Suchstufe('gut', '#0a0', 70)], bestaetigt: true);
    Suchfeld eines(LatLng m) => felderIm([(mitte: m, radius: 60, flaechen: null)])!.firstWhere((f) => f.k == feldschluessel(m));

    test('Spur auf dem Wasser, Auftrag im Wasser und Meldung von Hand zählen; ein Punkt am Ufer nicht', () {
      final f = eines(ort(0, -200));
      void rechne({List<SqPunkt> p = const [], Map<String, SqMarke> m = const {}, List<Durchgang> a = const []}) {
        f.at = null;
        f.stufe = null;
        suchfelderRechnen([f], p, m, a, 30, bewertung, [see]);
      }

      rechne();
      expect([f.at, f.stufe], [null, null]);
      rechne(p: [(p: f.mitte, zeit: 100, frueher: const [])]);
      expect([f.at, f.stufe], [100, 0]);
      rechne(a: [Durchgang(linie: [seeZiel(f.mitte, 270, 80), seeZiel(f.mitte, 90, 80)], seiten: const ['w'], von: 50, zeit: 200, suche: const Suchangaben(methode: 'boot', sicht: 'gut', tempo: 'langsam'))]);
      expect([f.at, f.stufe], [200, 1]);
      rechne(a: [Durchgang(linie: [seeZiel(f.mitte, 270, 80), seeZiel(f.mitte, 90, 80)], seiten: const ['l', 'r'], von: 50, zeit: 200)]);
      expect(f.at, isNull, reason: 'Ufer');
      // von Hand zurückgesetzt: die frühere Spur zählt nicht mehr
      rechne(p: [(p: f.mitte, zeit: 100, frueher: const [])], m: {f.k: const SqMarke(zeit: 150, abgesucht: false)});
      expect([f.at, f.stufe], [null, null]);
      rechne(m: {f.k: const SqMarke(zeit: 150, abgesucht: true)});
      expect(f.at, 150);

      final ufer = eines(ort(0, 25));
      suchfelderRechnen([ufer], [(p: ort(0, 45), zeit: 100, frueher: const [])], const {}, const [], 30, null, [see]);
      expect(ufer.at, isNull);
    });

    test('Stand', () {
      final l = felderIm([(mitte: bezug, radius: 150, flaechen: null)])!;
      l.first.at = 1;
      expect(felderstand(l)!.abgesucht, 1);
      expect(felderstand(const []), isNull);
    });
  });

  group('Lage am See', () {
    test('Wassergebiet vor geladenen Flächen, Dienst am Fluss nie', () {
      final amSee = {'gew': 'see', 'karte': {'gebiet': [for (final p in see.ringe.first) [p.latitude, p.longitude]]}};
      expect(seestand(bezug, amSee, null)!.drin, isTrue);
      expect(seestand(ort(0, 60), amSee, null)!.drin, isFalse);
      expect(seestand(bezug, {'gew': 'fluss'}, [see]), isNull);
      expect(seestand(bezug, null, [see])!.drin, isTrue);
      expect(seestand(ort(0, 400), null, [see]), isNull);
      // keine Fläche bekannt: Die Angabe des Dienstes gilt, der Kreis bleibt ganz
      expect(seestand(ort(0, 400), {'gew': 'see'}, null), (flaechen: null, drin: true));
    });
    test('Ausschnitt auf dem Raster', () {
      expect(seeausschnitt(const LatLng(47.2205, 8.805)), (sued: 47.15, west: 8.75, nord: 47.3, ost: 8.85));
    });
  });
}
