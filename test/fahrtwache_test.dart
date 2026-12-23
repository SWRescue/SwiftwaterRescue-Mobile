// Erkennung von Fahrten ausserhalb von Einsätzen: Messlogik und Meldung
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/fahrtwache.dart';

const a = 'AAAA|1|2', b = 'AAAA|1|3';

/// Fährt nach Norden, ein Punkt alle 10 s
class _Weg {
  _Weg(this.m);
  final Fahrtmesser m;
  int t = 1000000;
  double lat = 47.4;
  ErkannteFahrt? ergebnis;

  void fahren(int sekunden, double tempo, {String? beacon = a, int rssi = -60, double genau = 10}) {
    for (var s = 0; s < sekunden; s += 10) {
      t += 10000;
      lat += tempo * 10 / 111195;
      if (beacon != null && s % 50 == 0) m.sichtung({beacon: rssi}, t);
      ergebnis ??= m.punkt(lat, 9.37, genau, t);
    }
  }
}

void main() {
  test('Fahrt mit Halt an der Ampel, Ende nach drei Minuten Stillstand', () {
    final m = Fahrtmesser(), w = _Weg(m);
    m.sichtung({a: -60}, w.t);
    m.punkt(w.lat, 9.37, 10, w.t);
    final start = w.t;
    w
      ..fahren(300, 14)
      ..fahren(60, 0)
      ..fahren(300, 14);
    final an = w.t;
    expect(w.ergebnis, isNull);
    w.fahren(200, 0);
    final f = w.ergebnis!;
    expect([f.beacon, f.beginn, f.ende], [a, start, an]);
    expect(f.streckeM, closeTo(8400, 20));
    expect(f.fahrzeitS, 600);
    expect(m.faehrt, isFalse);
  });

  test('zu Fuss, zu kurz oder ohne Beacon zählt nicht', () {
    for (final (dauer, tempo, beacon) in [(900, 1.5, a as String?), (30, 12.0, a as String?), (600, 14.0, null)]) {
      final w = _Weg(Fahrtmesser())
        ..fahren(20, 0, beacon: beacon)
        ..fahren(dauer, tempo, beacon: beacon)
        ..fahren(300, 0, beacon: beacon);
      expect(w.ergebnis, isNull, reason: '$dauer s mit $tempo m/s, $beacon');
    }
  });

  test('ausgestiegen und mit dem Zug weiter: Ende bei der letzten Sichtung', () {
    final w = _Weg(Fahrtmesser())
      ..fahren(20, 0)
      ..fahren(300, 14);
    final aus = w.t;
    w.fahren(600, 30, beacon: null);
    expect(w.ergebnis!.ende - aus, lessThanOrEqualTo(Fahrtmesser.frischMs));
    expect(w.ergebnis!.streckeM, lessThan(8000));
  });

  test('das mitfahrende Fahrzeug zählt, nicht das kurz gesehene', () {
    final m = Fahrtmesser(), w = _Weg(m);
    m.sichtung({a: -65, b: -50}, w.t);
    w.fahren(20, 0, beacon: null);
    w
      ..fahren(400, 14)
      ..fahren(250, 0);
    expect(w.ergebnis!.beacon, a);
  });

  test('Boot: langsamer und kürzer', () {
    final w = _Weg(Fahrtmesser()..wasser = {a})
      ..fahren(20, 0)
      ..fahren(100, 3)
      ..fahren(250, 0);
    expect(w.ergebnis!.streckeM, closeTo(300, 5));
  });

  test('ungenaue Standorte und Sprünge zählen nicht', () {
    final m = Fahrtmesser(), w = _Weg(m)..fahren(20, 0);
    w.fahren(100, 14, genau: 500);
    expect(m.faehrt, isFalse);
    expect(m.punkt(48.4, 9.37, 10, w.t + 10000), isNull);
    expect(m.faehrt, isFalse);
  });

  test('Meldung enthält nur das Ergebnis, die Ortsabfrage nur eine gerundete Stelle', () {
    const f = ErkannteFahrt('AAAA|1|2', 0, 600000, 1234.56, 540.4, (lat: 47.42345, lon: 9.37654), (lat: 47.5, lon: 9.4));
    expect(f.anfrage('St. Gallen', null), {
      'uuid': 'AAAA',
      'major': 1,
      'minor': 2,
      'beginn': '1970-01-01T00:00:00.000Z',
      'ende': '1970-01-01T00:10:00.000Z',
      'streckeM': 1235.0,
      'fahrzeitS': 540.0,
      'von': 'St. Gallen',
      'ziel': null,
    });
    expect(ortschaftUri(f.von).queryParameters['geometry'], '9.38,47.42');
    expect(
        ortschaftAus({
          'results': [
            {
              'attributes': {'langtext': 'St. Gallen'},
            },
          ],
        }),
        'St. Gallen');
    expect(ortschaftAus({'results': []}), isNull);
  });

  test('Pause wächst, wenn das Fahrzeug nur nebenan steht', () {
    expect([for (final n in [1, 2, 3, 4, 9]) wachPause(n).inMinutes], [2, 4, 8, 15, 15]);
  });
}
