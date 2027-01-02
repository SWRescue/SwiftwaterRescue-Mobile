// Brücke: Schichten, Reservationen, Übungsplan und Einsatzlage in der Form der App
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/push.dart';

import 'schichten_test.dart' show p1, plan, s1;

void main() {
  test('Pfade und Inhalt', () async {
    final anfragen = <(String, String, Object?)>[];
    final client = MockClient((r) async {
      anfragen.add((r.method, '${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}', r.body.isEmpty ? null : jsonDecode(r.body)));
      final liste = r.url.path.endsWith('/meine') || r.url.path.endsWith('/planungen') || r.url.path.endsWith('/fahrzeugreservationen');
      return http.Response.bytes(utf8.encode(liste ? '[]' : '{}'), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'schichten-test')).text;
      final api = Api('https://example.invalid/', token);
      Future<(String, String, Object?)> ruf(String route, {Map<String, dynamic>? body, Map<String, String>? query}) async {
        await api.call(route, body: body, query: query);
        return anfragen.last;
      }

      const ort = {'id': plan, 'schichtId': s1}, t = '/api/t/dev', schicht = '$t/planungen/$plan/schichten/$s1';
      void gleich((String, String, Object?) a, String m, String pfad, [Object? inhalt]) {
        expect((a.$1, a.$2), (m, pfad));
        expect(a.$3, inhalt);
      }

      gleich(await ruf('shift/mine'), 'GET', '$t/planungen/schichten/meine');
      gleich(await ruf('shift/plan', query: {'id': plan}), 'GET', '$t/planungen/$plan/schichten');
      gleich(await ruf('shift/signup', body: {...ort, 'postenId': p1}), 'PUT', '$schicht/anmeldung', {'postenId': p1});
      gleich(await ruf('shift/signup', body: {...ort, 'postenId': null}), 'PUT', '$schicht/anmeldung', {'postenId': null});
      gleich(await ruf('shift/reply', body: {...ort, 'wert': 'kann', 'bemerkung': ' ab 9 '}), 'PUT', '$schicht/rueckmeldung', {'wert': 'kann', 'bemerkung': 'ab 9'});
      gleich(await ruf('shift/confirm', body: {...ort, 'ja': false}), 'PUT', '$schicht/antwort', {'ja': false, 'bemerkung': null});
      gleich(await ruf('shift/arrived', body: {...ort, 'da': true}), 'PUT', '$schicht/eingetroffen', {'da': true});
      gleich(await ruf('res/plans'), 'GET', '$t/reservationen/planungen');
      gleich(await ruf('res/list'), 'GET', '$t/fahrzeugreservationen');
      gleich(await ruf('res/vehicles', query: {'von': 'a', 'bis': 'b'}), 'GET', '$t/fahrzeugreservationen/katalog?von=a&bis=b');
      gleich(await ruf('res/vehicles', query: {'von': 'a', 'bis': 'b', 'planung': plan}), 'GET', '$t/fahrzeugreservationen/katalog?von=a&bis=b&planung=$plan');
      gleich(await ruf('res/reserve', body: {'zweck': 'x'}), 'POST', '$t/fahrzeugreservationen', {'zweck': 'x'});
      gleich(await ruf('res/cancel', body: {'id': s1}), 'DELETE', '$t/fahrzeugreservationen/$s1');
      gleich(await ruf('res/ask', body: {'id': s1, 'text': ''}), 'POST', '$t/fahrzeugreservationen/$s1/absprache', {'text': null});
      gleich(await ruf('res/calendar', query: {'von': 'a', 'bis': 'b'}), 'GET', '$t/belegungsplan?von=a&bis=b');
      // Fremdes gelangt nie in einen Pfad
      final vorher = anfragen.length;
      await expectLater(api.call('shift/arrived', body: {'id': '../x', 'schichtId': s1, 'da': true}), throwsA(anything));
      expect(anfragen, hasLength(vorher));
    }, () => client);
  });

  test('Felder stehen im Vertrag', () {
    final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
    Iterable<Object?> felder(String n) => ((s[n] as Map)['properties'] as Map).keys;
    expect(felder('PlaneintragDto'), containsAll(['id', 'schichten', 'abgesagt']));
    expect(felder('MeinePlanungenDto'), contains('geleitet'));
    expect(felder('MeineRechteDto'), containsAll(['module', 'funktionen']));
    expect(felder('EinsatzDto'), containsAll(['unterbrochen', 'unterbrochenBis']));
    expect(felder('EinsatzKurzDto'), containsAll(['unterbrochen', 'unterbrochenBis']));
    expect(felder('RueckmeldungDto'), contains('imSekundaereinsatz'));
    expect(felder('MeinDienstDto'), containsAll([
      'planungId', 'titel', 'schichtId', 'schicht', 'von', 'bis', 'posten', 'stand', 'treffpunkt', 'bemerkung', 'funk', 'abbruch', 'auftrag', 'auftraege', 'abschnitte', 'unterlagen', 'plan', 'eingetroffen', 'karte', //
    ]));
    expect(felder('MitgliedschichtenDto'), containsAll(['darf', 'schluss', 'selbstAnmelden', 'rueckmelden', 'mehrereSchichten', 'schichten']));
    expect(felder('MitgliedschichtDto'), containsAll(['id', 'name', 'von', 'bis', 'offen', 'posten', 'warnungen', 'rueckmeldung', 'bemerkung', 'postenId', 'stand', 'wartelistenplatz']));
    expect(felder('FreierPostenDto'), containsAll(['id', 'name', 'ausbildung', 'frei', 'sperre']));
    expect(felder('SchichtanmeldungAnfrage'), ['postenId']);
    expect(felder('SchichtrueckmeldungAnfrage'), unorderedEquals(['wert', 'bemerkung']));
    expect(felder('SchichtantwortAnfrage'), unorderedEquals(['ja', 'bemerkung']));
    expect(felder('FahrzeugreservationAnfrage'), unorderedEquals(['fahrzeugIds', 'von', 'bis', 'zweck', 'privat', 'planungId', 'schichtId', 'kontoId', 'fahrerId', 'verbund', 'rangBestaetigt', 'ausbildungBestaetigt']));
    expect(felder('FahrzeugkatalogDto'), containsAll(['selbstbedienung', 'privatErlaubt', 'fuerAndere', 'fahrzeuge']));
    expect(felder('KatalogfahrzeugDto'), containsAll(['id', 'name', 'art', 'stand', 'hinweise', 'maxTage', 'ausbildung', 'ausbildungFehlt', 'verbund']));
    expect(felder('BelegungDto'), containsAll(['id', 'mittel', 'zweckart', 'status', 'von', 'bis', 'was', 'fuer', 'zweck', 'eigene', 'darfStornieren']));
  });

  test('Rückmeldungen: im Sekundäreinsatz', () {
    final r = rueckmeldungAlt({
      'ich': <String, dynamic>{},
      'rueckmeldungen': {
        'aufgeboten': 1, 'kommen': 0, 'spaeter': 0, 'kommenNicht': 0, 'offen': 1,
        'personen': [{'kontoId': p1, 'name': 'A', 'art': 'offen', 'imSekundaereinsatz': true}],
      },
    }, (_) => null);
    expect(((r['replies'] as Map)['people'] as List).single['in_sec'], 1);
  });

  test('Unterbrochener Einsatz', () {
    final t = DateTime(2026, 12, 26, 8).millisecondsSinceEpoch ~/ 1000;
    expect(pauseText({}), isNull);
    expect(pauseText({'paused': t}), 'Unterbrochen');
    expect(pauseText({'paused': t, 'paused_until': t}), 'Unterbrochen bis 26.12., 08:00');
  });

  test('Meldungen: Schicht und eigene Reservation, Übriges zum Fahrzeug bleibt', () {
    Map<String, dynamic> d(String art, String titel) => pushDaten({'art': art, 'mandant': 'dev', 'stufe': 'Leise', 'titel': titel});
    expect(istSchicht(pushSchluessel(d('schicht', 'Neue Schicht'), 'm1')), isTrue);
    for (final x in ['Fahrzeug: Reservation freigegeben', 'Vehicle: reservation declined', "Quelqu'un a besoin du véhicule que tu as réservé"]) {
      final r = d('fahrzeug', x);
      expect(istReservation(pushSchluessel(r, 'm1')), isTrue, reason: x);
      expect([r['silent'], r['crit'], r['hinweis']], ['1', '0', '1'], reason: 'bleibt still');
    }
    expect(d('fahrzeug', 'Fahrzeug: Schaden gemeldet')['tag'], 'fahrzeug');
    expect(istReservation('fahrzeug:m1'), isFalse);
  });
}
