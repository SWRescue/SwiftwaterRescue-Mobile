// Auswahl des Aufgebots (start/options): Brücke, «Nachbieten» im Reiter «Leitung» und Startformular
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'karte_attrappe.dart';

typedef J = Map<String, dynamic>;

const typ = '0193f2a0-1111-7abc-8def-0123456789ab', einsatz = '0193f2a0-2222-7abc-8def-0123456789ab';
const boot = '0193f2a0-3333-7abc-8def-0123456789ab', ufer = '0193f2a0-4444-7abc-8def-0123456789ab';
const anna = '0193f2a0-5555-7abc-8def-0123456789ab', beat = '0193f2a0-6666-7abc-8def-0123456789ab';

J auswahl({bool alle = true, bool vorgabe = false, bool gruppen = true}) => {
      'gruppen': [
        if (gruppen) ...[
          {'id': boot, 'name': 'Boot', 'farbe': '#ff0000', 'vorausgewaehlt': vorgabe, 'mitglieder': 5, 'einsatzfaehig': 3},
          {'id': ufer, 'name': 'Ufer', 'farbe': '#00ff00', 'vorausgewaehlt': false, 'mitglieder': 2, 'einsatzfaehig': 2},
        ],
      ],
      'personen': [
        {'kontoId': anna, 'name': 'Anna Muster', 'einsatzfaehig': true},
        {'kontoId': beat, 'name': 'Beat Beispiel', 'einsatzfaehig': false, 'grund': 'Abwesend'},
      ],
      'alleErlaubt': alle, 'bezuege': <J>[], 'bezug': 'Kein',
    };

/// Brücke gegen einen nachgestellten Server; gemerkt werden die Aufrufe ausser der Einsatzkonfiguration
Future<void> mitServer(String sitzung, Future<void> Function(Api api, List<http.Request> anfragen, void Function(http.Response) antworte) tun) async {
  final anfragen = <http.Request>[];
  var antwort = http.Response('', 204);
  await http.runWithClient(() async {
    final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: sitzung)).text;
    await tun(Api('https://example.invalid/', token)..inc = Ids.zahl(einsatz)!, anfragen, (r) => antwort = r);
  }, () => MockClient((r) async {
        if (r.url.path.endsWith('/einsatzkonfiguration')) {
          return json({
            'einsatztypen': [
              {'id': typ, 'name': 'Einsatz', 'aktiv': true, 'einzelpersonen': true, 'gruppenVorauswahl': [boot, einsatz], 'gruppenAus': <String>[]},
            ],
          });
        }
        anfragen.add(r);
        return antwort;
      }));
}

http.Response json(Object o, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(o)), status, headers: {'content-type': 'application/json; charset=utf-8'});

/// Api mit festen Antworten; Aufrufe werden gemerkt
class _Api extends Api {
  _Api(this.optionen) : super('https://example.invalid/');
  final J optionen;
  final aufrufe = <(String, J?, Map<String, String>?)>[];
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add((route, body, query));
    return route == 'start/options' ? optionen : {'ok': true};
  }

  J? inhalt(String route) => aufrufe.where((a) => a.$1 == route).lastOrNull?.$2;
}

class _Konto extends Account {
  _Konto(this._api) : super(id: 'k', base: 'https://example.invalid/', username: 'u', token: 't');
  final Api _api;
  @override
  Api get api => _api;
}

class _Store extends IncStore {
  _Store(Api api) : super(_Konto(api));
  @override
  Future<void> poll() async {}
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final kind = Ids.zahl(typ)!, gBoot = Ids.zahl(boot)!, gUfer = Ids.zahl(ufer)!, pAnna = Ids.zahl(anna)!, pBeat = Ids.zahl(beat)!;

  group('Brücke', () {
    test('Felder und Parameter stehen im Vertrag', () {
      final v = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
      Iterable<Object?> f(String s) => (((v['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
      expect(f('AufgebotOptionenDto'), containsAll(['gruppen', 'personen', 'alleErlaubt']));
      expect(f('AufgebotGruppeDto'), containsAll(['id', 'name', 'farbe', 'vorausgewaehlt', 'mitglieder', 'einsatzfaehig']));
      expect(f('AufgebotPersonDto'), containsAll(['kontoId', 'name', 'einsatzfaehig']));
      final p = (((v['paths'] as Map)['/api/t/{mandant}/einsatztypen/{id}/aufgebot'] as Map)['get'] as Map)['parameters'] as List;
      expect([for (final x in p) (x as Map)['name']], contains('einsatz'));
    });

    test('Starten: Gruppen, Personen und Rechte des Einsatztyps', () => mitServer('start', (api, anfragen, antworte) async {
          antworte(json(auswahl(vorgabe: true)));
          var o = await api.call('start/options', query: {'kind': '$kind'});
          expect(anfragen.single.url.path, '/api/t/dev/einsatztypen/$typ/aufgebot');
          expect(anfragen.single.url.hasQuery, isFalse);
          expect(o['groups'], [
            {'id': gBoot, 'name': 'Boot', 'color': '#ff0000', 'n': 5, 'na': 2},
            {'id': gUfer, 'name': 'Ufer', 'color': '#00ff00', 'n': 2, 'na': 0},
          ]);
          expect(o['people'], [
            {'id': pAnna, 'name': 'Anna Muster', 'absent': 0},
            {'id': pBeat, 'name': 'Beat Beispiel', 'absent': 1},
          ]);
          expect(o['start'], {'$kind': null});
          expect((o['kinds'] as List).single['grp_def'], [gBoot], reason: 'nur Gruppen, die man aufbieten darf');
          expect(o['start_all'], 0);

          antworte(json(auswahl()));
          expect((await api.call('start/options', query: {'kind': '$kind'}))['start_all'], 1);

          antworte(json(auswahl(alle: false)));
          o = await api.call('start/options', query: {'kind': '$kind'});
          expect([o['start'], o['start_all']], [{'$kind': [gBoot, gUfer]}, 0]);
        }));

    test('Starten geht ohne Auswahl weiter, wenn der Server sie nicht liefert', () => mitServer('start-ohne', (api, anfragen, antworte) async {
          for (final a in [http.Response('Not Found', 404), json({'code': 'einsatz.start_verboten', 'title': 'Nein'}, 403)]) {
            antworte(a);
            final o = await api.call('start/options', query: {'kind': '$kind'});
            expect([o['groups'], o['start_all'], (o['kinds'] as List).length], [<J>[], 0, 1]);
          }
        }));

    test('Nachbieten: mit dem Einsatz, Fehler werden gemeldet', () => mitServer('add', (api, anfragen, antworte) async {
          Future<String> fehler() async {
            try {
              await api.call('start/options', query: {'kind': '$kind', 'add': '1'});
              return '';
            } on ApiError catch (e) {
              return e.message;
            }
          }

          antworte(json(auswahl(alle: false)));
          final o = await api.call('start/options', query: {'kind': '$kind', 'add': '1'});
          expect(anfragen.single.url.queryParameters, {'einsatz': einsatz});
          expect(o['add'], {'$kind': [gBoot, gUfer]});
          antworte(json({'code': 'einsatz.keine_leitung', 'title': 'Nur die Einsatzleitung darf das.'}, 403));
          expect(await fehler(), 'Nur die Einsatzleitung darf das.');
          antworte(http.Response('Not Found', 404));
          expect(await fehler(), 'Dieser Server kennt das Nachbieten noch nicht.');
        }));
  });

  group('Anzeige', () {
    final k = {'id': 5, 'name': 'Einsatz', 'persons': 1, 'can': 1, 'alarm': 'high', 'alarm_name': 'Hoch', 'sec': 0, 'grp_off': <int>[], 'grp_def': <int>[], 'features': <String, dynamic>{}};
    J optionen({List<int>? erlaubt, bool gruppen = true, int alle = 0, List<int> vorgabe = const []}) => {
          'kinds': [{...k, 'grp_def': vorgabe}],
          'groups': [
            if (gruppen) ...[
              {'id': 1, 'name': 'Boot', 'color': '#ff0000', 'n': 5, 'na': 2},
              {'id': 2, 'name': 'Ufer', 'color': '#00ff00', 'n': 2, 'na': 0},
            ],
          ],
          'people': [{'id': 11, 'name': 'Anna Muster', 'absent': 0}],
          'start': {'5': erlaubt}, 'add': {'5': erlaubt}, 'start_all': alle, 'ext': <J>[], 'parents': <J>[],
        };

    Future<_Api> menue(WidgetTester t, J o, {bool laeuft = true}) async {
      t.view.physicalSize = const Size(1000, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final api = _Api(o);
      final s = _Store(api)
        ..me = {'id': 1, 'name': 'A', 'kinds': [k]}
        ..st = {
          'now': 1790000000,
          'incident': !laeuft ? null : {'id': 7, 'message': 'Test', 'kind_id': 5, 'kind': k, 'kind_name': 'Einsatz', 'aufgebot': {'all': 0}},
          'me': {'mode': 'direct', 'left_at': null},
          'can_manage': laeuft,
          'features': <String, dynamic>{},
          'participants': <J>[],
          'kinds': [k],
        };
      await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: KarteAttrappe(), openPrefs: () {}, plsPick: (_, {res}) async {}))));
      await t.pump();
      return api;
    }

    Future<void> tippe(WidgetTester t, Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Finder kreuz(String text) => find.descendant(of: find.ancestor(of: find.textContaining(text, findRichText: true), matching: find.byType(Row)).first, matching: find.byType(Checkbox));
    Future<void> nachbieten(WidgetTester t) async {
      await tippe(t, find.text('Leitung'));
      await tippe(t, find.byKey(const Key('zeile-aufgebot')));
      await tippe(t, find.widgetWithText(OutlinedButton, 'Nachbieten'));
    }

    testWidgets('Nachbieten: Gruppe wählen und senden', (t) async {
      final api = await menue(t, optionen());
      await nachbieten(t);
      expect(api.aufrufe.last.$3, {'kind': '5', 'add': '1'});
      await tippe(t, find.widgetWithText(FilledButton, 'Nachbieten'));
      expect(api.inhalt('incident/invite/add'), isNull, reason: 'ohne Auswahl nichts senden');
      await tippe(t, kreuz('Boot'));
      await tippe(t, find.widgetWithText(FilledButton, 'Nachbieten'));
      expect(api.inhalt('incident/invite/add'), {'groups': [1], 'persons': <int>[]});
    });

    testWidgets('Nachbieten ohne Recht auf Gruppen: nur Einzelpersonen', (t) async {
      final api = await menue(t, optionen(erlaubt: [], gruppen: false));
      await nachbieten(t);
      expect(find.text('Du darfst bei «Einsatz» keine Einsatzgruppe aufbieten.'), findsOneWidget);
      expect(find.textContaining('Ohne Auswahl werden alle'), findsNothing);
      await tippe(t, find.textContaining('+ Anna Muster'));
      await tippe(t, find.widgetWithText(FilledButton, 'Nachbieten'));
      expect(api.inhalt('incident/invite/add'), {'groups': <int>[], 'persons': [11]});
    });

    Future<void> starten(WidgetTester t) async {
      await tippe(t, find.text('Einsatz starten'));
      await t.enterText(find.widgetWithText(TextField, 'Meldung'), 'Person in der Aare');
    }

    testWidgets('Starten: ohne Vorauswahl sind alle angekreuzt; ganz ohne Auswahl kein Alarm', (t) async {
      final api = await menue(t, optionen(alle: 1), laeuft: false);
      await starten(t);
      expect(api.aufrufe.last.$3, {'kind': '5'});
      await tippe(t, kreuz('Alle aufbietbaren'));
      await tippe(t, find.text('Alarm auslösen'));
      expect(api.inhalt('incident/start'), isNull);
      await tippe(t, kreuz('Alle aufbietbaren'));
      await tippe(t, find.text('Alarm auslösen'));
      final b = api.inhalt('incident/start')!;
      expect([b['invite_all'], b['groups'], b['message']], [1, null, 'Person in der Aare']);
    });

    testWidgets('Starten mit Vorauswahl: nur diese Gruppe', (t) async {
      final api = await menue(t, optionen(vorgabe: [1]), laeuft: false);
      await starten(t);
      await tippe(t, find.text('Alarm auslösen'));
      final b = api.inhalt('incident/start')!;
      expect([b['invite_all'], b['groups'], b['persons']], [null, [1], <int>[]]);
    });

    testWidgets('Starten ohne gelieferte Auswahl bleibt möglich', (t) async {
      final api = await menue(t, {...optionen(gruppen: false), 'people': <J>[], 'start': <String, dynamic>{}}, laeuft: false);
      await starten(t);
      await tippe(t, find.text('Alarm auslösen'));
      final b = api.inhalt('incident/start')!;
      expect([b.containsKey('groups'), b.containsKey('persons'), b.containsKey('invite_all')], [false, false, false]);
    });
  });
}
