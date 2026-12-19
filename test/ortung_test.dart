import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show standortAnfrage;
import 'package:swiftwater_rescue/ortung.dart';

void main() {
  group('Ortungsstufe', () {
    test('aktiv meldet häufig, ruhig selten mit Distanzfilter', () {
      expect(ortungsstufe(aktiv: true, akku: 80), Ortungsstufe.aktiv);
      expect(ortungsstufe(aktiv: false, akku: 80), Ortungsstufe.ruhig);
      expect(Ortungsstufe.ruhig.distanzM, greaterThan(0));
      expect(Ortungsstufe.aktiv.sendenMs, lessThan(Ortungsstufe.ruhig.sendenMs));
    });

    test('tiefer Akku spart, ausser beim Laden oder ohne Angabe', () {
      expect(ortungsstufe(aktiv: true, akku: 20), Ortungsstufe.aktivSparsam);
      expect(ortungsstufe(aktiv: false, akku: 5), Ortungsstufe.ruhigSparsam);
      expect(ortungsstufe(aktiv: false, akku: 5, laedt: true), Ortungsstufe.ruhig);
      expect(ortungsstufe(aktiv: false), Ortungsstufe.ruhig);
      expect(ortungsstufe(aktiv: true, akku: 21), Ortungsstufe.aktiv);
    });
  });

  group('Bewegungsmelder', () {
    test('erste Position, Geschwindigkeit oder Strecke zählen als Bewegung, 2 min lang', () {
      final b = Bewegungsmelder();
      expect(b.aktiv(0), isFalse);
      b.position(47.0, 8.0, 0, 0);
      expect(b.aktiv(119999), isTrue);
      expect(b.aktiv(120000), isFalse);

      b.position(47.0001, 8.0, 0, 130000); // gut 11 m: kein Wechsel
      expect(b.aktiv(130000), isFalse);
      b.position(47.0003, 8.0, 0, 140000); // gut 33 m vom Ruhepunkt
      expect(b.aktiv(140000), isTrue);

      final c = Bewegungsmelder()..position(47.0, 8.0, 0, 0);
      c.position(47.0, 8.0, 1.2, 200000); // schwimmt oder geht, ohne sich weit zu entfernen
      expect(c.aktiv(300000), isTrue);
    });

    test('anstossen hält aktiv (Bewegungssensor, Gewässer)', () {
      final b = Bewegungsmelder();
      b.anstossen(1000);
      expect(b.aktiv(100000), isTrue);
    });

    test('abstandM rechnet in Metern', () {
      expect(abstandM(47.0, 8.0, 47.001, 8.0), closeTo(111.2, 0.5));
    });
  });

  group('Abfrageintervall ohne Push', () {
    test('im Einsatz höchstens 15 s, mit tiefem Akku wie eingestellt', () {
      expect(abfrageIntervall(60, imEinsatz: true, akku: 80), 15);
      expect(abfrageIntervall(10, imEinsatz: true, akku: 80), 10);
      expect(abfrageIntervall(60, imEinsatz: true, akku: 10), 60);
    });

    test('ausserhalb von Einsätzen bei tiefem Akku länger, höchstens 60 s', () {
      expect(abfrageIntervall(15, imEinsatz: false, akku: 80), 15);
      expect(abfrageIntervall(15, imEinsatz: false, akku: 10), 30);
      expect(abfrageIntervall(60, imEinsatz: false, akku: 10), 60);
      expect(abfrageIntervall(15, imEinsatz: false, akku: 10, laedt: true), 15);
    });
  });

  group('Brücke incident/location', () {
    test('reicht den Akkustand vom Gerät weiter', () {
      final j = standortAnfrage({'lat': 47.0, 'lon': 8.0, 'acc': 9, 'manual': 0, 'akku': 37, 'laedt': 1});
      expect(j['akku'], 37);
      expect(j['akkuLaedt'], isTrue);
      expect(j['breite'], 47.0);
    });

    test('ohne Akku oder von Hand gesetzt kein Akkustand', () {
      expect(standortAnfrage({'lat': 47.0, 'lon': 8.0, 'manual': 0}).containsKey('akku'), isFalse);
      expect(standortAnfrage({'lat': 47.0, 'lon': 8.0, 'manual': 1, 'akku': 50}).containsKey('akku'), isFalse);
    });
  });
}
