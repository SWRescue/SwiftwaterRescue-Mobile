// Ablösungsplanung (SWRescue/SwiftwaterRescue#216): Brücke, Regeln der Anzeige, Meldung, Demo, Fenster und eigene Meldung
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/inc/abloesung.dart';
import 'package:swiftwater_rescue/inc/status.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show abloesungAlt, abloesungsvorschlaegeAlt;
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/push.dart';

import 'karte_attrappe.dart';

const t0 = 1790000000;

/// Einsatz-App mit festem Stand; Aufrufe werden gemerkt statt gesendet
class _Store extends IncStore {
  _Store([Account? konto]) : super(konto ?? demoAccount());
  @override
  Future<void> poll() async {}
}

/// Feste Vorschläge zum Nachbieten; Aktionen werden gemerkt
class _Vorschlaege extends _Store {
  _Vorschlaege() : super(_Konto());
}

class _Konto extends Account {
  _Konto() : super(id: 'demo', base: 'https://example.invalid/', username: 'demo', token: 'demo');
  @override
  Api get api => _VorschlagApi();
}

class _VorschlagApi extends Api {
  _VorschlagApi() : super('https://example.invalid/');
  int einzeln = 1;
  final gesendet = <(String, J?)>[];
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (route != 'incident/relief/options') {
      gesendet.add((route, body));
      return {'ok': true};
    }
    return {
        'lead': 0,
        'people': <J>[],
        'invite': [
          {'id': 11, 'name': 'Gina Beispiel', 'invited': 0},
          {'id': 12, 'name': 'Hugo Muster', 'invited': 1},
        ],
        'single': einzeln,
        'avail': [
          {'h': 4, 'n': 2},
        ],
      };
  }
}

J person(int id, String name, {J? abl, int lp = 0, int rl = 0, int? rolle}) =>
    {'user_id': id, 'name': name, 'mode': 'direct', 'left_at': null, 'role_id': rolle, 'lp': lp, 'rl': rl, 'abl': ?abl};

J stand(List<J> kraefte, {Object? relief = 1, bool leitung = true, J? status}) => {
      'now': t0,
      'incident': {'id': 7, 'message': 'Test', 'kind_name': 'Einsatz', 'kind_color': '#ff4d2e'},
      'me': {'mode': 'direct', 'left_at': null},
      'can_manage': leitung,
      'features': {'status': status == null ? 0 : 1, 'task': 0, 'relief': ?relief},
      'status': status,
      'participants': kraefte,
    };

void main() {
  const anna = '0193f2a0-2222-7abc-8def-0123456789ab', beat = '0193f2a0-3333-7abc-8def-0123456789ab';
  const el = '0193f2a0-4444-7abc-8def-0123456789ab', boot = '0193f2a0-5555-7abc-8def-0123456789ab';
  const rollen = [
    {'id': el, 'name': 'Einsatzleitung', 'leitung': true},
    {'id': boot, 'name': 'Rettungsboot', 'leitung': false},
  ];

  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);

  group('Brücke', () {
    test('Stand einer Einsatzkraft', () {
      final r = abloesungAlt({
        'spezialrolleId': boot,
        'leitung': false,
        'abloesung': {
          'stufe': 'bald', 'seit': '2026-12-25T10:00:00Z', 'faellig': '2026-12-25T12:00:00Z', 'gewuenscht': '2026-12-25T11:40:00Z', //
          'durchKontoId': beat, 'durch': 'Beat Beispiel', 'durchDabei': true, 'durchEta': '2026-12-25T12:10:00Z', 'rechtzeitig': false, 'auftraegeUebergeben': true, 'ueberHoechstdauer': true,
        },
      }, rollen);
      final a = r['abl'] as Map;
      expect([r['lp'], r['rl']], [0, 0]);
      expect([a['st'], a['by'], a['by_name'], a['ok'], a['tasks'], a['over']], ['bald', Ids.zahl(beat), 'Beat Beispiel', false, 1, 1]);
      expect((a['due'] as int) - (a['since'] as int), 7200);
      expect(a['pause'], isNull);
    });

    test('Leitungsposten: Spezialrolle mit Leitungsrechten oder Leitung ohne Spezialrolle', () {
      (Object?, Object?) lp(String? rolle, bool leitung) {
        final r = abloesungAlt({'spezialrolleId': rolle, 'leitung': leitung}, rollen);
        return (r['lp'], r['rl']);
      }

      expect(lp(el, true), (1, 1));
      expect(lp(null, true), (1, 0));
      expect(lp(boot, true), (0, 0)); // gewöhnlicher Posten, Leitungsrechte anderswoher
      expect(lp(boot, false), (0, 0));
      expect(lp(null, false), (0, 0));
    });

    test('Älterer Server ohne die Felder', () {
      expect(abloesungAlt({'spezialrolleId': null, 'leitung': false}, null), {'lp': 0, 'rl': 0});
      expect(abloesungsvorschlaegeAlt({}), {'lead': 0, 'skills': [], 'people': [], 'invite': [], 'single': 0, 'avail': []});
    });

    test('Vorschläge, auch mit Zahlen als Text', () {
      final v = abloesungsvorschlaegeAlt({
        'leitung': false,
        'faehigkeiten': ['Bootsführung'],
        'personen': [
          {'kontoId': anna, 'name': 'Anna Muster', 'grund': 'schicht', 'dabei': false, 'ab': '2026-12-25T14:00:00Z', 'ueberHoechstdauer': true},
        ],
        'nachbieten': [
          {'kontoId': beat, 'name': 'Beat Beispiel', 'aufgeboten': true},
        ],
        'einzelpersonen': true,
        'verfuegbar': [
          {'stunden': '4', 'anzahl': 2},
        ],
      });
      expect((v['people'] as List).single, containsPair('id', Ids.zahl(anna)));
      expect((v['people'] as List).single, containsPair('over', 1));
      expect((v['invite'] as List).single, containsPair('invited', 1));
      expect(v['single'], 1);
      expect(v['avail'], [
        {'h': 4, 'n': 2},
      ]);
    });

    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('AbloesungstandDto'),
          containsAll(['stufe', 'seit', 'faellig', 'pauseSeit', 'gewuenscht', 'durchKontoId', 'durch', 'durchEta', 'rechtzeitig', 'auftraegeUebergeben', 'ueberHoechstdauer', 'schichtBis']));
      expect(f('AbloesungsvorschlaegeDto'), containsAll(['leitung', 'faehigkeiten', 'personen', 'nachbieten', 'einzelpersonen', 'verfuegbar']));
      expect(f('AbloesungsvorschlagDto'), containsAll(['kontoId', 'name', 'grund', 'ab', 'eta', 'rechtzeitig', 'ueberHoechstdauer', 'schichtBis']));
      expect(f('NachbietvorschlagDto'), containsAll(['kontoId', 'name', 'aufgeboten', 'schichtBis']));
      expect(f('VerfuegbarInDto'), containsAll(['stunden', 'anzahl']));
      expect(f('AbloesungAnfrage'), unorderedEquals(['durchKontoId', 'sofort', 'auftraegeUebergeben', 'rangBestaetigt', 'ausbildungBestaetigt']));
      expect(f('NachbietenAnfrage'), containsAll(['alle', 'gruppen', 'personen']));
      expect(f('RolleImEinsatzDto'), containsAll(['id', 'leitung']));
    });
  });

  test('Nachbieten: Pfad, Inhalt und Meldung bei einem älteren Server', () async {
    final anfragen = <(String, String, Object?)>[];
    http.Response antwort = http.Response('', 204);
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'nachbieten-test')).text;
      final api = Api('https://example.invalid/', token)..inc = Ids.zahl(el)!;
      Future<J> ruf() => api.call('incident/invite/add', body: {'groups': const <int>[], 'persons': [Ids.zahl(anna), Ids.zahl(beat)]});
      Future<String> fehler() async {
        try {
          await ruf();
          return '';
        } on ApiError catch (e) {
          return e.message;
        }
      }

      await ruf();
      expect((anfragen.single.$1, anfragen.single.$2), ('POST', '/api/t/dev/einsaetze/$el/nachbieten'));
      expect(anfragen.single.$3, {'alle': false, 'gruppen': <String>[], 'personen': [anna, beat]});
      antwort = http.Response('Not Found', 404); // Endpunkt fehlt
      expect(await fehler(), 'Dieser Server kennt das Nachbieten noch nicht.');
      antwort = http.Response(jsonEncode({'code': 'einsatz.unbekannt', 'title': 'Diesen Einsatz gibt es nicht.'}), 404); // Fehler des Endpunkts selbst
      expect(await fehler(), 'Diesen Einsatz gibt es nicht.');
    }, () => MockClient((r) async {
          anfragen.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
          return antwort;
        }));
  });

  group('Regeln der Anzeige', () {
    final kraefte = [
      person(1, 'Zoe', abl: {'st': 'ok', 'due': t0 + 9000}),
      person(2, 'Ohne Richtwert'),
      person(3, 'Bald', abl: {'st': 'bald', 'due': t0 + 600}),
      person(4, 'Fällig', abl: {'st': 'faellig', 'due': t0 - 60}),
      person(5, 'Wunsch', abl: {'st': null, 'wish': t0 - 30}),
      person(6, 'Geplant', abl: {'st': 'bald', 'due': t0 + 300, 'by': 1, 'by_name': 'Zoe'}),
      {...person(7, 'Weg', abl: {'st': 'faellig', 'due': t0 - 900}), 'left_at': t0 - 5},
    ];

    test('Reihenfolge nach Dringlichkeit, Ausgetretene fehlen', () => expect(ablListe(kraefte).map((p) => p['user_id']), [4, 5, 6, 3, 1, 2]));
    test('Zähler: nur, was noch nicht geplant ist', () => expect(ablOffen(kraefte), 3));

    test('Stand als Text; unbekannte Stufen zeigen nie den Schlüssel', () {
      expect(ablText({'st': 'faellig', 'due': t0}), 'Ablösung fällig seit ${fmtHM(t0)}');
      expect(ablText({'st': 'pause', 'pause': t0}), 'In Pause seit ${fmtHM(t0)}');
      expect(ablText({'st': 'schicht', 'shift_to': t0}), 'Schicht endet um ${fmtHM(t0)}');
      expect(ablText({'st': 'neue_stufe'}), isNull);
      expect(ablText(null), isNull);
    });

    test('Andere Person: ohne Vorgeschlagene und ohne Spezialrollen mit Leitungsrechten, mit Leitenden auf gewöhnlichem Posten', () {
      final l = [person(1, 'A'), person(2, 'B', lp: 1, rl: 1), person(3, 'C', lp: 1), person(4, 'D'), person(5, 'E')];
      expect(ablAndere(l, 1, [4]).map((p) => p['user_id']), [3, 5]);
    });
  });

  test('Meldung: ruhiger Hinweis mit eigener Überschrift, jede zählt', () {
    final d = pushDaten({'art': 'abloesung', 'mandant': 'dev', 'stufe': 'Normal', 'titel': 'Einsatz', 'text': 'Anna Muster braucht eine Ablösung', 'einsatzId': anna});
    expect([d['t'], d['b'], d['crit'], d['stay'], d['hinweis'], d['rep']], ['Ablösung', 'Anna Muster braucht eine Ablösung', '0', '0', '1', '1']);
    expect(pushSchluessel(d, 'n1'), 'abloesung:n1');
  });

  test('Wörterbücher: jeder Text der Ablösung ist in allen Sprachen da', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    for (final l in ['en', 'fr', 'it']) {
      I18n.setDict(jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>, l);
      for (final t in [
        'Ablösung', 'Ablösungen', 'Ablösung um 14:05', 'Ablösung bald: 14:05', 'Ablösung fällig seit 14:05', 'In Pause seit 14:05', 'Schicht endet um 14:05', 'im Dienst seit 14:05', //
        'Ohne Richtwert', 'Einsatzleitung bitte übergeben.', 'über der Höchstdauer', 'Ablösen …', 'Bittet seit 14:05 um Ablösung', 'braucht Ablösung', 'Ablösung geplant durch',
        'trifft um 14:05 ein', 'trifft erst nach dem Ablauf ein', 'Nötige Ausbildung', 'Ablösen durch', 'nächste Schicht', 'nächste Schicht ab 14:05', 'kennt die Rolle', 'hat die Ausbildung',
        'Schicht bis 14:05', 'Keine passende Person frei.', 'Andere Person', 'Laufende Aufträge mitgeben', 'Jetzt ablösen', 'Planen', 'Planung absagen', 'Meldung entfernen', 'Abgelöst.',
        'Ablösung geplant.', 'Passende nachbieten', 'nächste 4 h: 2 verfügbar', 'schon aufgeboten', 'Niemand Passendes verfügbar.', 'Ausgewählte nachbieten', 'Nachgeboten.',
        'Bei diesem Einsatztyp lassen sich nur Gruppen nachbieten: Reiter «Leitung», Karte «Aufgebot».', 'Dieser Server kennt das Nachbieten noch nicht.',
        'Ich brauche eine Ablösung', 'Der Einsatzleitung gemeldet um 14:05', 'Zurücknehmen', 'Die Einsatzleitung wird übergeben, nicht abgelöst.',
        'Die Person ist im Wasser. Zuerst die Wasserzeit beenden, dann ablösen.', 'Ablösen kann nur eine andere Person, die am Einsatz teilnimmt.',
        'Richtwerte deiner Organisation, gezählt ab der Ankunft oder seit der letzten Pause. Die Entscheidung bleibt bei dir.', //
      ]) {
        expect(tr(t), isNot(t), reason: '$l: $t');
        expect(tr(t), isNot(contains('{')), reason: '$l: $t');
        if (t.contains('14:05')) expect(tr(t), contains('14:05'), reason: '$l: $t');
      }
    }
  });

  group('Oberfläche', () {
    late _Store s;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      s = _Store()
        ..me = {'id': 1}
        ..roles = [
          {'id': 2, 'name': 'Rettungsboot', 'is_lead': 0},
        ]
        ..modes = [
          {'code': 'direct', 'name': 'Direkt', 'counts': 1, 'share_location': 1, 'lead_rights': 0},
        ];
    });

    Future<void> zeige(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: w)));
      await t.pump();
    }

    test('Nur mit eingeschalteter Funktion und für die Einsatzleitung', () {
      s.st = stand([]);
      expect([ablAn(s), ablLeitung(s)], [true, true]);
      s.st = stand([], leitung: false);
      expect([ablAn(s), ablLeitung(s)], [true, false]);
      for (final aus in [0, null]) { // null: älterer Server kennt die Funktion nicht
        s.st = stand([], relief: aus);
        expect(ablAn(s), isFalse);
      }
      s.st = {'incident': null, 'features': {}};
      expect(ablAn(s), isFalse);
    });

    testWidgets('Fenster: Stand, Hinweis bei Leitungsposten statt Knopf', (t) async {
      s.st = stand([
        person(1, 'Alex Demo', rolle: 2, abl: {'st': 'bald', 'due': t0 + 600, 'since': t0 - 6600}),
        person(2, 'Anna Muster', lp: 1, rl: 1),
        person(3, 'Beat Beispiel', abl: {'st': null, 'wish': t0}),
      ]);
      await zeige(t, AblPanel(s: s, map: KarteAttrappe()));
      expect(find.text('Ablösen …'), findsNWidgets(2)); // auch man selbst, nicht die Einsatzleitung
      expect(find.text('Einsatzleitung bitte übergeben.'), findsOneWidget);
      expect(find.text('✋ Bittet seit ${fmtHM(t0)} um Ablösung'), findsOneWidget);
      expect(find.text('Ablösung bald: ${fmtHM(t0 + 600)} · im Dienst seit ${fmtHM(t0 - 6600)}'), findsOneWidget);
      expect(t.getTopLeft(find.byKey(const ValueKey('abloesung-3'))).dy, lessThan(t.getTopLeft(find.byKey(const ValueKey('abloesung-1'))).dy));
    });

    testWidgets('Eigene Meldung in «Mein Status» und nur mit der Funktion', (t) async {
      final status = {
        'list': [
          {'code': 'site', 'name': 'Vor Ort', 'sys': 'site', 'color': '#16a34a', 'pick': 1},
        ],
        'p': <String, dynamic>{},
      };
      s.st = stand([person(1, 'Alex Demo')], leitung: false, status: status);
      await zeige(t, SingleChildScrollView(child: StCard(s, KarteAttrappe())));
      expect(find.text('✋ Ich brauche eine Ablösung'), findsOneWidget);
      s.st = stand([person(1, 'Alex Demo', abl: {'wish': t0, 'by_name': 'Beat Beispiel'})], leitung: false, status: status);
      await zeige(t, SingleChildScrollView(key: UniqueKey(), child: StCard(s, KarteAttrappe())));
      expect(find.text('Zurücknehmen'), findsOneWidget);
      expect(find.text('✋ Der Einsatzleitung gemeldet um ${fmtHM(t0)}'), findsOneWidget);
      s.st = stand([person(1, 'Alex Demo')], leitung: false, status: status, relief: null);
      await zeige(t, SingleChildScrollView(key: UniqueKey(), child: StCard(s, KarteAttrappe())));
      expect(find.byKey(const Key('abloesung-wunsch')), findsNothing);
    });

    testWidgets('Bedienen: «Jetzt ablösen» nur durch Teilnehmende, Planen geht auch mit anderen', (t) async {
      s.st = stand([
        person(1, 'Alex Demo', abl: {'st': 'bald', 'due': t0 + 600, 'by': 9, 'by_name': 'Noch Unterwegs'}), // geplant mit jemandem, der noch nicht dabei ist
        person(2, 'Anna Muster', lp: 1, rl: 1),
        person(3, 'Beat Beispiel'),
      ]);
      await t.runAsync(() async {
        Demo.restart('bsp', vorlauf: 1200);
        await s.api.call('incident/join', body: {'mode': 'direct'});
        await s.api.call('incident/role', body: {'role_id': 2}); // Konto 1 der Demo auf einem gewöhnlichen Posten
      });
      await zeige(t, AblPanel(s: s, map: KarteAttrappe()));
      await t.runAsync(() async {
        await t.tap(find.text('Ablösen …').first);
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await t.pump();
      bool an(String text) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>())).enabled;
      expect([an('Jetzt ablösen'), an('Planen'), an('Planung absagen')], [false, true, true]);
      await t.tap(find.byKey(const Key('abloesung-andere')));
      await t.pumpAndSettle();
      expect(find.text('Anna Muster'), findsOneWidget); // nur die Karte: Wer die Rolle der Einsatzleitung hat, fehlt in der Auswahl
      await t.tap(find.text('Beat Beispiel').last);
      await t.pumpAndSettle();
      expect([an('Jetzt ablösen'), an('Planen')], [true, true]);
    });

    testWidgets('Nachbieten: auswählen, Knopf, schon Aufgebotene gesperrt; ohne Einzelpersonen nur der Hinweis', (t) async {
      s = _Vorschlaege()
        ..me = {'id': 1}
        ..st = stand([person(3, 'Beat Beispiel')]);
      final v = s.api as _VorschlagApi;
      bool an(String text) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>())).enabled;
      CheckboxListTile zeile(int id) => t.widget(find.byKey(ValueKey('nachbieten-$id')));
      Future<void> oeffnen() async {
        await t.tap(find.text('Ablösen …'));
        await t.pumpAndSettle();
      }

      await zeige(t, AblPanel(s: s, map: KarteAttrappe()));
      await oeffnen();
      expect([zeile(11).onChanged != null, zeile(12).onChanged != null], [true, false]);
      expect(find.text('schon aufgeboten'), findsOneWidget);
      expect(an('Ausgewählte nachbieten'), isFalse);
      await t.tap(find.text('Gina Beispiel'));
      await t.pump();
      expect([zeile(11).value, an('Ausgewählte nachbieten')], [true, true]);
      await t.tap(find.text('Ausgewählte nachbieten'));
      await t.pumpAndSettle();
      expect(v.gesendet.single.$1, 'incident/invite/add');
      expect(v.gesendet.single.$2, {'groups': <int>[], 'persons': [11]});
      expect(find.text('Ausgewählte nachbieten'), findsNothing); // Auswahl geschlossen, Vorschläge werden neu geladen

      await oeffnen();
      expect(zeile(11).value, isFalse); // Auswahl beginnt leer
      await oeffnen(); // schliessen
      v.einzeln = 0;
      await oeffnen();
      expect(zeile(11).onChanged, isNull);
      expect(find.text('Ausgewählte nachbieten'), findsNothing);
      expect(find.textContaining('nur Gruppen nachbieten'), findsOneWidget);
    });
  });

  group('Demo', () {
    final api = demoAccount().api;
    Future<J> c(String r, [J? b]) => api.call(r, body: b);
    Future<List<J>> kraefte() async => jl((await c('incident/state'))['participants']);
    J von(List<J> l, int id) => l.firstWhere((p) => p['user_id'] == id);
    Future<int?> fehler(String r, J b) async {
      try {
        await c(r, b);
        return null;
      } on ApiError catch (e) {
        return e.status;
      }
    }

    test('Melden, zurücknehmen, planen, absagen und ablösen', () async {
      Demo.restart('bsp', vorlauf: 1200);
      await c('incident/join', {'mode': 'direct'});
      final ich = ji(((await c('me'))['me'] as Map)['id'])!;
      var l = await kraefte();
      final posten = l.firstWhere((p) => p['user_id'] != ich && p['role_id'] != null && p['lp'] == 0), a = ji(posten['user_id'])!, rolle = posten['role_id'];
      final b = ji(l.firstWhere((p) => p['user_id'] != ich && p['user_id'] != a && p['rl'] == 0)['user_id'])!;

      await c('incident/relief/wish');
      expect(jm(von(await kraefte(), ich)['abl'])['wish'], isNotNull);
      await c('incident/relief/clear', {'user_id': ich});
      expect(ablVon(von(await kraefte(), ich))?['wish'], isNull);

      expect((await c('incident/relief/options', {'user_id': a}))['lead'], 0);
      await c('incident/relief/set', {'user_id': a, 'by': b, 'now': 0, 'tasks': 0});
      expect(jm(von(await kraefte(), a)['abl'])['by'], b);
      await c('incident/relief/clear', {'user_id': a});
      expect(ablVon(von(await kraefte(), a))?['by'], isNull);

      await c('incident/relief/set', {'user_id': a, 'by': b, 'now': 1, 'tasks': 0});
      l = await kraefte();
      expect([von(l, a)['role_id'], von(l, b)['role_id']], [null, rolle]);
      expect(((await c('incident/state'))['status']['p'] as Map)['$a']['st'], 'relieved');
    });

    test('Nachbieten: danach als aufgeboten markiert, nicht zweimal', () async {
      Demo.restart('bsp', vorlauf: 1200);
      await c('incident/join', {'mode': 'direct'});
      final a = ji((await kraefte()).firstWhere((p) => p['lp'] == 0)['user_id'])!;
      Future<List<J>> liste() async => jl((await c('incident/relief/options', {'user_id': a}))['invite']);
      final x = (await liste()).first['id'], vorher = ji(jm((await c('incident/state'))['replies'])['open'])!;
      await c('incident/invite/add', {'groups': <int>[], 'persons': [x]});
      expect([for (final p in await liste()) p['invited']], [1, 0]);
      expect(jm((await c('incident/state'))['replies'])['open'], vorher + 1);
      expect(await fehler('incident/invite/add', {'groups': <int>[], 'persons': [x]}), isNotNull);
    });

    test('Leitungsposten bleiben gesperrt, die Rolle der Einsatzleitung geht nicht verloren', () async {
      Demo.restart('bsp', vorlauf: 1200);
      await c('incident/join', {'mode': 'direct'});
      final ich = ji(((await c('me'))['me'] as Map)['id'])!;
      final a = ji((await kraefte()).firstWhere((p) => p['user_id'] != ich && p['lp'] == 0)['user_id'])!;
      expect(von(await kraefte(), ich)['lp'], 1); // leitet ohne Spezialrolle
      expect(await fehler('incident/relief/set', {'user_id': ich, 'by': a, 'now': 1}), 409);
      await c('incident/role', {'role_id': 2});
      expect(von(await kraefte(), ich)['lp'], 0); // gewöhnlicher Posten: ablösbar, auch durch sich selbst ausgelöst
      expect(await fehler('incident/relief/set', {'user_id': ich, 'by': a, 'now': 1}), isNull);
      await c('incident/role/set', {'user_id': a, 'role_id': 1});
      await c('incident/role', {'role_id': 2});
      expect(await fehler('incident/relief/set', {'user_id': ich, 'by': a, 'now': 1}), 409);
    });
  });
}
