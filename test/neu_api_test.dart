import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/neu/api.dart';

Map<String, dynamic> _token(String zugriff, DateTime bis) => {
  'zugriffstoken': zugriff,
  'zugriffstokenGueltigBis': bis.toUtc().toIso8601String(),
  'erneuerungstoken': 'erneuern-$zugriff',
  'sitzungId': 's1',
};

http.Response _json(Object j, [int status = 200]) => http.Response(
  jsonEncode(j),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  final jetzt = DateTime.utc(2026, 12, 8, 10);
  final spaeter = jetzt.add(const Duration(minutes: 15));

  test(
    'Anmeldung ohne Zwei-Faktor liefert Tokens und meldet sie zum Speichern',
    () async {
      Tokens? gespeichert;
      late Map<String, dynamic> gesendet;
      final api = NeueApi(
        'https://beispiel.ch',
        uhr: () => jetzt,
        gespeichert: (t) => gespeichert = t,
        client: MockClient((r) async {
          expect(r.url.toString(), 'https://beispiel.ch/api/konto/anmelden');
          gesendet = jsonDecode(r.body) as Map<String, dynamic>;
          return _json({
            'token': _token('a1', spaeter),
            'zweiFaktorVorgang': null,
          });
        }),
      );

      final a = await api.anmelden('anna', 'geheim', geraet: 'Test');

      expect(a.brauchtCode, isFalse);
      expect(gesendet['geraeteart'], 'App');
      expect(gespeichert?.zugriff, 'a1');
    },
  );

  test(
    'Anmeldung mit Zwei-Faktor verlangt den Code im zweiten Schritt',
    () async {
      final api = NeueApi(
        'https://beispiel.ch/',
        uhr: () => jetzt,
        client: MockClient((r) async {
          if (r.url.path.endsWith('/zwei-faktor')) {
            expect(jsonDecode(r.body), {'vorgang': 'v1', 'code': '123456'});
            return _json(_token('a2', spaeter));
          }
          return _json({'token': null, 'zweiFaktorVorgang': 'v1'});
        }),
      );

      final a = await api.anmelden('anna', 'geheim');
      expect(a.brauchtCode, isTrue);
      await api.zweiFaktor(a.zweiFaktorVorgang!, '123 456');
      expect(api.tokens?.zugriff, 'a2');
    },
  );

  test('sendet die abgelegte Gerätekennung mit und merkt sich eine neue', () async {
    final ablage = <String, String>{'anna': 'k-alt'};
    final gesendet = <Object?>[];
    var antwort = <String, dynamic>{..._token('a1', spaeter)};
    final api = NeueApi(
      'https://beispiel.ch',
      uhr: () => jetzt,
      geraetLesen: (name) async => ablage[name],
      geraetMerken: (name, kennung) async => ablage[name] = kennung,
      client: MockClient((r) async {
        gesendet.add((jsonDecode(r.body) as Map<String, dynamic>)['geraetekennung']);
        return _json({'token': antwort, 'zweiFaktorVorgang': null});
      }),
    );

    // Bekanntes Gerät: Der Server schickt keine Kennung, die alte bleibt.
    await api.anmelden('anna', 'geheim');
    expect(gesendet.last, 'k-alt');
    expect(ablage['anna'], 'k-alt');

    // Neues Gerät für ein anderes Konto: nichts zu senden, die neue Kennung wird abgelegt.
    antwort = {..._token('a2', spaeter), 'geraetekennung': 'k-neu'};
    await api.anmelden('beat', 'geheim');
    expect(gesendet.last, isNull);
    expect(ablage, {'anna': 'k-alt', 'beat': 'k-neu'});

    // Die Abmeldung lässt die Kennung stehen.
    await api.abmelden();
    expect(ablage['beat'], 'k-neu');
  });

  test('merkt sich die Gerätekennung auch nach dem zweiten Faktor', () async {
    final ablage = <String, String>{};
    final api = NeueApi(
      'https://beispiel.ch',
      uhr: () => jetzt,
      geraetLesen: (name) async => throw StateError('Speicher gesperrt'),
      geraetMerken: (name, kennung) async => ablage[name] = kennung,
      client: MockClient((r) async {
        if (r.url.path.endsWith('/zwei-faktor')) {
          return _json({..._token('a3', spaeter), 'geraetekennung': 'k-2fa'});
        }
        expect((jsonDecode(r.body) as Map<String, dynamic>)['geraetekennung'], isNull);
        return _json({'token': null, 'zweiFaktorVorgang': 'v1'});
      }),
    );

    final a = await api.anmelden('anna', 'geheim');
    await api.zweiFaktor(a.zweiFaktorVorgang!, '123456');

    expect(ablage, {'anna': 'k-2fa'});
  });

  test('liest Organisationen und Einsätze mit Bearer-Token', () async {
    final api = NeueApi(
      'https://beispiel.ch',
      uhr: () => jetzt,
      tokens: Tokens.ausJson(_token('a1', spaeter)),
      client: MockClient((r) async {
        expect(r.headers['Authorization'], 'Bearer a1');
        if (r.url.path == '/api/konto/ich') {
          return _json({
            'id': 'k1',
            'anmeldename': 'anna',
            'name': 'Anna',
            'zweiFaktorAktiv': false,
            'passwortWechselNoetig': false,
            'sprache': 'de',
            'organisationen': [
              {
                'id': 'o1',
                'kennung': 'sww',
                'name': 'Wasserrettung',
                'eingeladen': false,
                'zweiFaktorNoetig': false,
              },
              {
                'id': 'o2',
                'kennung': 'neu',
                'name': 'Eingeladen',
                'eingeladen': true,
                'zweiFaktorNoetig': false,
              },
              {
                'id': 'o3',
                'kennung': 'streng',
                'name': 'Mit 2FA',
                'eingeladen': false,
                'zweiFaktorNoetig': true,
              },
            ],
          });
        }
        expect(r.url.path, '/api/t/sww/einsaetze');
        return _json([
          {
            'id': 'e1',
            'einsatztypId': 't1',
            'typname': 'Wasserrettung',
            'typfarbe': '#d1301d',
            'kategorie': 'Primaer',
            'meldung': 'Person in der Aare',
            'alarmzeit': '2026-12-08T09:55:00Z',
            'beendet': null,
            'teilnehmend': true,
            'aufgeboten': true,
            'teilnehmende': 4,
          },
        ]);
      }),
    );

    final ich = await api.ich();
    expect(ich.waehlbar.map((o) => o.kennung), ['sww']);
    final liste = await api.einsaetze('sww');
    expect(liste.single.laufend, isTrue);
    expect(liste.single.teilnehmende, 4);
  });

  test('erneuert ein abgelaufenes Token vor der Anfrage', () async {
    final pfade = <String>[];
    final api = NeueApi(
      'https://beispiel.ch',
      uhr: () => jetzt,
      tokens: Tokens.ausJson(
        _token('alt', jetzt.subtract(const Duration(minutes: 1))),
      ),
      client: MockClient((r) async {
        pfade.add(r.url.path);
        if (r.url.path == '/api/konto/erneuern') {
          expect(jsonDecode(r.body), {'erneuerungstoken': 'erneuern-alt'});
          return _json(_token('neu', spaeter));
        }
        expect(r.headers['Authorization'], 'Bearer neu');
        return _json(<Object>[]);
      }),
    );

    await api.einsaetze('sww');
    expect(pfade, ['/api/konto/erneuern', '/api/t/sww/einsaetze']);
  });

  test('meldet Fehlercodes aus ProblemDetails und verwirft Tokens bei abgelehnter Erneuerung', () async {
    final api = NeueApi(
      'https://beispiel.ch',
      uhr: () => jetzt,
      tokens: Tokens.ausJson(_token('a1', spaeter)),
      client: MockClient((r) async {
        if (r.url.path == '/api/konto/erneuern') {
          return _json({
            'title': 'Abgelaufen',
            'code': 'anmeldung.sitzung_abgelaufen',
          }, 401);
        }
        return _json({'title': 'Nicht angemeldet'}, 401);
      }),
    );

    await expectLater(
      api.einsaetze('sww'),
      throwsA(
        isA<ApiFehler>().having(
          (f) => f.code,
          'code',
          'anmeldung.sitzung_abgelaufen',
        ),
      ),
    );
    expect(api.tokens, isNull);
  });

  test('meldet fehlende Verbindung als offline', () async {
    final api = NeueApi(
      'https://beispiel.ch',
      client: MockClient((r) async => throw http.ClientException('weg')),
    );
    await expectLater(
      api.anmelden('a', 'b'),
      throwsA(
        isA<ApiFehler>().having(
          (f) => f.schluessel,
          'schluessel',
          'fehler.allgemein.offline',
        ),
      ),
    );
  });
}
