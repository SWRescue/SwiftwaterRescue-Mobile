import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/umzug.dart';

void main() {
  test('Umzug mit Mandant ergibt die Organisationsseite', () {
    final z = umzugAus({
      'umzug': {'url': 'https://neu.example.ch', 'mandant': 'seeland'},
    });
    expect(z, isNotNull);
    expect(z!.anmeldung.toString(), 'https://neu.example.ch/o/seeland');
  });

  test('ohne Mandant die Startseite', () {
    final z = umzugAus({
      'umzug': {'url': 'https://neu.example.ch/app/'},
    });
    expect(z!.anmeldung.toString(), 'https://neu.example.ch/app/');
  });

  test('unsichere oder fehlende Angaben werden ignoriert', () {
    expect(umzugAus(null), isNull);
    expect(umzugAus({'version': '1.0'}), isNull);
    expect(umzugAus({'umzug': 'https://neu.example.ch'}), isNull);
    expect(umzugAus({'umzug': {'url': 'http://neu.example.ch'}}), isNull);
    expect(umzugAus({'umzug': {'url': 'javascript:alert(1)'}}), isNull);
    expect(umzugAus({'umzug': {'url': 'https://neu.example.ch', 'mandant': '../x'}})!.mandant, '');
  });

  test('lokal ist http erlaubt', () {
    expect(umzugAus({'umzug': {'url': 'http://localhost:5000/'}}), isNotNull);
  });
}
