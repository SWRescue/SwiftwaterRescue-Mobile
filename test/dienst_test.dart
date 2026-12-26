// Sicherungsdienst: Regeln, Brücke, Warteschlange, Postenkontrolle aus der Mitteilung, Fenster «Posten» und Demo mit Ernstfall.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/inc/dienst.dart';
import 'package:swiftwater_rescue/inc/dienst_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show dienstAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/note_aktion.dart';
import 'package:swiftwater_rescue/push.dart';

import 'karte_attrappe.dart';

const dienstId = '0198aaaa-0001-7000-8000-000000000001', ernstId = '0198aaaa-0002-7000-8000-000000000002';
const anna = '0198aaaa-0011-7000-8000-000000000011', beat = '0198aaaa-0012-7000-8000-000000000012';
const steg = '0198aaaa-0021-7000-8000-000000000021', bank = '0198aaaa-0022-7000-8000-000000000022';

class Lager extends IncStore {
  Lager() : super(demoAccount());
  final rufe = <(String, J)>[];
  bool abgelehnt = false;
  @override
  Future<void> poll() async {}
}

Map<String, dynamic> person(String id, String name, {bool da = true, bool ernst = false, bool keine = false}) =>
    {'kontoId': id, 'name': name, 'da': da, 'unbekannt': false, 'imErnstfall': ernst, 'keineAntwort': keine, 'seit': null, 'kontrolle': null};

Map<String, dynamic> dto({bool leitung = true, bool ernstfall = false, String? frage, String betrieb = 'offen', String? vorschlag}) => {
      'einsatzId': dienstId, 'titel': 'Schwimmanlass', 'imDienst': true, 'leitung': leitung, 'gefuehrtVon': 'Anna', 'funk': 'Kanal 3', //
      'betrieb': {'zustand': betrieb, 'grund': null, 'seit': '2026-12-24T10:00:00Z', 'vorschlag': vorschlag},
      'posten': [
        {
          'id': steg, 'nummer': '2', 'name': 'Steg', 'breite': 47.38, 'laenge': '8.54', 'umkreis': 40, 'stand': 'besetzt', 'anwesend': 1, 'noetig': 1, //
          'personen': [person(anna, 'Anna')], 'freie': [], 'naechsterWechsel': null, 'auftrag': 'Strömung beobachten',
        },
        {
          'id': bank, 'nummer': 3, 'name': 'Kiesbank', 'breite': 47.381, 'laenge': 8.541, 'umkreis': 40, 'stand': 'keine_antwort', 'anwesend': 1, 'noetig': 2, //
          'personen': [person(beat, 'Beat', keine: true)], 'freie': [{'id': 'f1', 'name': 'Gast', 'da': false}], 'naechsterWechsel': null, 'auftrag': null,
        },
      ],
      'mein': {'postenId': steg, 'name': '2 Steg', 'da': true, 'bis': null, 'danach': null, 'danachId': null, 'abloesung': null, 'wartetAufAbloesung': null, 'auftrag': null, 'kontrolleOffen': frage, 'kontrolleUm': null, 'imErnstfall': ernstfall},
      'zeitplan': [
        {'id': 'z1', 'zeit': '2026-12-24T12:00:00Z', 'text': 'Letzte im Ziel', 'zaehlkontrolle': true, 'zaehlung': {'gestartet': '10', 'imZiel': 8, 'abgemeldet': 1, 'differenz': 1, 'offen': true, 'zeit': null}},
      ],
      'grenzwerte': {'station': 'Limmat', 'werte': [{'art': 'abfluss', 'wert': null, 'zeit': null, 'stufe': 0, 'einschraenken': 120, 'sperren': 160}]},
      'kontrolleMin': 30, 'hilfearten': ['Krampf'], //
      'hilfeleistungen': [{'id': 'h1', 'postenId': steg, 'art': 'Krampf', 'anzahl': 2, 'anSanitaet': '1', 'bemerkung': null, 'zeit': '2026-12-24T10:30:00Z', 'eigene': true}],
      'ernstfaelle': [
        if (ernstfall) {'einsatzId': ernstId, 'meldung': 'Ernstfall am Posten 2 Steg', 'beginn': '2026-12-24T10:40:00Z', 'laeuft': true, 'fehlalarm': false, 'dabei': true, 'darfAufheben': true, 'personen': [anna]},
      ],
      'ernstfallMoeglich': true, 'anlass': null, 'personen': [], //
    };

Lager lager(Map<String, dynamic> d, {bool imErnstfall = false}) {
  final a = dienstAlt(d)!, id = imErnstfall ? Ids.zahl(ernstId) : a['inc'];
  return Lager()
    ..st = {
      'incident': {'id': id, 'message': 'Schwimmanlass', 'kind_name': 'Sicherungsdienst', if (imErnstfall) 'dienst': a['inc']},
      'me': {'mode': 'direct', 'left_at': null, 'user_id': 1},
      'now': 1766570400,
      'participants': <J>[],
      'dienst': a,
    };
}

void main() {
  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Brücke und Regeln', () {
    test('Stand des Servers, Zahlen auch als Text', () {
      expect(dienstAlt(null), isNull);
      final d = dienstAlt(dto(ernstfall: true))!;
      expect((d['inc'], d['g'], d['lead'], d['ef_may']), (Ids.zahl(dienstId), dienstId, 1, 1));
      final p = jl(d['posten']);
      expect((p[0]['nr'], p[0]['lon'], dPosten(p[1])), (2, 8.54, '3 Kiesbank'));
      expect((jm(d['plan'][0])['z'] as J)['start'], 10);
      expect(jl(d['hilfe']).single['san'], 1);
      expect(dErnstfall(d)!['inc'], Ids.zahl(ernstId));
      expect(dPersonen(dErnstfall(d)), {Ids.zahl(anna)});
      expect(dOffen(d), 1);
    });

    test('Posten, die durch die Verteilung leer würden', () {
      final d = dienstAlt(dto())!;
      expect(dLeerDurch(d, {Ids.zahl(anna)!}).map(dPosten), ['2 Steg']);
      expect(dLeerDurch(d, {Ids.zahl(beat)!}).map(dPosten), ['3 Kiesbank']);
      expect(dLeerDurch(d, {}), isEmpty);
      expect(dKraefte(d).map((k) => k.name), ['Anna', 'Beat']);
    });

    test('Fehlender Messwert bleibt ein Strich, Kennungen des Geräts sind gültig', () {
      expect(dWert('abfluss', null), '–');
      expect(dWert('abfluss', 120), '120.0 m³/s');
      final a = geraeteId(), b = geraeteId();
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(a), isTrue);
      expect(a == b, isFalse);
    });
  });

  group('Brücke zum Server', () {
    // antwortet je Pfad; alles Übrige kennt der Server nicht
    Future<List<(String, String, Object?)>> mit(Map<String, Object?> antworten, Future<void> Function(Api) tun, String sitzung) async {
      final rufe = <(String, String, Object?)>[];
      await http.runWithClient(() async {
        final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: sitzung)).text;
        await tun(Api('https://example.invalid/', token));
      }, () => MockClient((r) async {
            rufe.add((r.method, r.url.path, r.body.isEmpty ? null : jsonDecode(r.body)));
            final a = antworten[r.url.path];
            return a == null ? http.Response('{}', r.method == 'GET' ? 404 : 200) : http.Response(jsonEncode(a), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }));
      return rufe;
    }

    test('Jede Handlung geht mit ihren Angaben zum richtigen Einsatz', () async {
      const p = '/api/t/dev/einsaetze/$dienstId/dienst', e = '/api/t/dev/einsaetze/$ernstId/dienst';
      final a = Ids.zahl(anna)!, b = Ids.zahl(beat)!;
      final rufe = await mit({'$p/ernstfall': {'einsatzId': ernstId, 'neu': true}}, (api) async {
        Future<J> tun(String r, [J body = const {}, String inc = dienstId]) => api.call('incident/dienst/$r', body: {'inc': inc, ...body});
        final r = await tun('ernstfall', {'id': steg, 'text': null, 'erfasst_um': '2026-12-24T10:00:00.000Z'});
        expect((r['id'], r['neu']), (Ids.zahl(ernstId), 1));
        await tun('kontrolle');
        await tun('kontrolle', {'user_id': b});
        await tun('posten', {'da': 1, 'posten': steg});
        await tun('betrieb', {'st': 'gesperrt', 'grund': 'Gewitter'});
        await tun('hilfe', {'id': bank, 'art': 'Krampf', 'n': 2, 'san': 1, 'bem': null});
        await tun('hilfe/weg', {'id': bank});
        await tun('zaehlung', {'id': steg, 'start': 3, 'ziel': 2, 'ab': 1, 'ok': 0});
        await tun('zurueck');
        await tun('text', {'text': 'Person im Wasser'}, ernstId);
        await tun('kraefte', {'hin': [a], 'zurueck': [b]}, ernstId);
        await tun('fehlalarm', const {}, ernstId);
      }, 'dienst-wege');
      expect(rufe.map((r) => (r.$1, r.$2)), [
        ('POST', '$p/ernstfall'), ('POST', '$p/kontrolle'), ('POST', '$p/kontrolle'), ('POST', '$p/posten'), ('PUT', '$p/betrieb'), ('POST', '$p/hilfeleistungen'), //
        ('DELETE', '$p/hilfeleistungen/$bank'), ('PUT', '$p/zeitplan/$steg/zaehlung'), ('POST', '$p/rueckkehr'),
        ('POST', '$e/ernstfall/meldung'), ('POST', '$e/ernstfall/kraefte'), ('POST', '$e/ernstfall/fehlalarm'),
      ]);
      expect(rufe[0].$3, {'id': steg, 'postenId': null, 'zeit': '2026-12-24T10:00:00.000Z', 'text': null});
      expect(rufe[2].$3, {'kontoId': beat});
      expect(rufe[3].$3, {'da': true, 'postenId': steg, 'kontoId': null, 'freieId': null});
      expect(rufe[7].$3, {'gestartet': 3, 'imZiel': 2, 'abgemeldet': 1, 'geklaert': false});
      expect(rufe[10].$3, {'zumErnstfall': [anna], 'zurueck': [beat]});
    });

    test('Teilnahme an Dienst und Ernstfall; einen Dienst startet man nicht von Hand', () async {
      const t = '/api/t/dev', typ = '0198aaaa-0031-7000-8000-000000000031', typ2 = '0198aaaa-0032-7000-8000-000000000032';
      J einsatz(String id, String typId, String zeit, String? dienst) =>
          {'id': id, 'meldung': id == dienstId ? 'Dienst' : 'Ernstfall', 'alarmzeit': zeit, 'einsatztypId': typId, 'typname': 'T', 'typfarbe': '#000000', 'kategorie': 'einsatz', 'teilnehmend': true, 'aufgeboten': true, 'dienstId': dienst};
      final d = einsatz(dienstId, typ, '2026-12-24T08:00:00Z', null), e = einsatz(ernstId, typ2, '2026-12-24T10:00:00Z', dienstId);
      J lage(J x) => {'einsatz': x, 'ich': {'teilnehmend': true, 'leitung': true}, 'dienst': dto(ernstfall: true), 'kraefte': <J>[]};
      J typJ(String id, bool dienst) => {'id': id, 'name': 'T', 'farbe': '#000000', 'kategorie': 'einsatz', 'aktiv': true, 'alarmstufe': 'Normal', 'sicherungsdienst': dienst};
      await mit({
        '/api/konto/ich': {'id': anna, 'vorname': 'Anna', 'nachname': 'A', 'email': 'a@example.invalid'},
        '$t/meine-rechte': {'rechte': ['inc_lead'], 'name': 'Dev'},
        '$t/einsatzkonfiguration': {'einsatztypen': [typJ(typ, true), typJ(typ2, false)]},
        '$t/lage/einstellungen': <String, dynamic>{},
        '$t/einsaetze': [d, e],
        '$t/einsaetze/$dienstId': lage(d),
        '$t/einsaetze/$ernstId': lage(e),
        '$t/einsaetze/$dienstId/sicherheit': {
          'rueckzug': {'id': steg, 'art': 'wasser', 'grund': 'pegel', 'ausgeloest': '2026-12-24T10:00:00Z', 'ich': {'stand': 'keine'}, 'sicher': 0, 'alle': 1, 'personen': <J>[]},
        },
      }, (api) async {
        // ohne Wahl zeigt die App den Ernstfall, gewählt den Dienst; die eigene Teilnahme gilt jeweils dem gezeigten
        var s = await api.call('incident/state', query: {'oth': '1'});
        expect((jm(s['incident'])['id'], jm(s['incident'])['dienst'], jm(s['my_inc'])['id'], s['level']), (Ids.zahl(ernstId), Ids.zahl(dienstId), Ids.zahl(ernstId), 'crit'));
        expect(jm(s['dienst'])['inc'], Ids.zahl(dienstId));
        expect(s['rz_inc'], Ids.zahl(dienstId), reason: 'Rückzugsalarm im Dienst, während der Ernstfall angezeigt wird');
        api.inc = Ids.zahl(dienstId)!;
        s = await api.call('incident/state', query: {'oth': '1'});
        expect((jm(s['incident'])['id'], jm(s['my_inc'])['id']), (Ids.zahl(dienstId), Ids.zahl(dienstId)));
        expect([for (final k in jl(s['kinds'])) (k['id'], k['can'])], [(Ids.zahl(typ), 0), (Ids.zahl(typ2), 1)]);
      }, 'dienst-stand');
    });
  });

  group('Warteschlange', () {
    test('Der Ernstfall geht mit dem Notruf zuerst, ohne einer zu sein', () {
      final l = [for (final a in ['hilfe', 'rueckzug', 'ernstfall']) AusgangEintrag(a, 'r', const {}, 1)]..sort((a, b) => a.rang - b.rang);
      expect([for (final e in l) e.art], ['ernstfall', 'rueckzug', 'hilfe']);
      expect(l.first.notruf, isFalse);
    });

    test('Eigenes wartet, was die Leitung für andere meldet nicht', () {
      expect(ausgangArt('incident/dienst/ernstfall', {'inc': dienstId}), ('ernstfall', 'ernstfall:$dienstId'));
      expect(ausgangArt('incident/dienst/kontrolle', {'inc': dienstId}), (pkArt, '$pkArt:$dienstId'));
      expect(ausgangArt('incident/dienst/kontrolle', {'inc': dienstId, 'user_id': 5}), isNull);
      expect(ausgangArt('incident/dienst/posten', {'inc': dienstId, 'da': 1}), ('posten', 'posten:$dienstId'));
      expect(ausgangArt('incident/dienst/posten', {'inc': dienstId, 'frei': 'f1'}), isNull);
      expect(ausgangArt('incident/dienst/hilfe', {}), ('hilfe', null)); // jede zählt
      expect(ausgangArt('incident/dienst/fehlalarm', {}), isNull);
      for (final r in ['ernstfall', 'hilfe']) {
        expect(ausgangBody('incident/dienst/$r', {}, DateTime.utc(2026, 12, 24, 10), 0)['erfasst_um'], '2026-12-24T10:00:00.000Z');
      }
    });
  });

  group('Postenkontrolle', () {
    const daten = {'art': 'kontrolle', 'mandant': 'x', 'einsatzId': dienstId, 'bezug': dienstId, 'schluessel': 'k', 'stufe': 'Hoch', 'knoepfe': 'ok', 'titel': 'Alles in Ordnung?', 'text': '2 Steg'};

    test('App, Überwachung und Push ersetzen dieselbe Meldung', () {
      final f = pkOffen(dienstAlt(dto(frage: '2026-12-24T10:30:00Z')))!, id = Ids.zahl(dienstId)!;
      expect(noteSchluessel(f.$1), pkTag(id));
      expect(pushDaten(daten)['tag'], pkTag(id));
      expect(noteSchluessel('i:5'), 'i:5');
      expect(pkOffen(dienstAlt(dto())), isNull);
      // die nächste Frage ist eine neue
      expect(pkOffen(dienstAlt(dto(frage: '2026-12-24T11:00:00Z')))!.$1 == f.$1, isFalse);
    });

    test('Knopf ist nie gesperrt und antwortet zum richtigen Dienst', () {
      final b = pushBezug(daten)!;
      expect((b.art, b.einsatz), (pkArt, dienstId));
      expect(noteKnoepfe(b, const []), [aktOk]);
      expect([for (final k in noteKategorien(push: false)) k.identifier], contains('push_ok'));
      final e = noteEintrag(aktOk, b, DateTime.utc(2026, 12, 24, 10))!;
      expect((e.route, e.body['inc'], e.schluessel), ('incident/dienst/kontrolle', dienstId, '$pkArt:$dienstId'));
      expect(noteEintrag(aktOk, const NoteBezug(dienstId, 'auftrag', steg), DateTime.utc(2026)), isNull);
    });
  });

  test('Dienst und Ernstfall gehören zusammen, andere Einsätze nicht', () {
    final s = lager(dto(ernstfall: true), imErnstfall: true);
    expect(s.imErnstfall, isTrue);
    expect(s.dienstVerbund({'id': 1}, {'id': 2, 'dienst': 1}), isTrue);
    expect(s.dienstVerbund({'id': 2, 'dienst': 1}, {'id': 1}), isTrue);
    expect(s.dienstVerbund({'id': 1}, {'id': 2, 'dienst': 3}), isFalse);
    expect(s.dienstVerbund({'id': 1}, {'id': 2}), isFalse);
  });

  group('Oberfläche', () {
    Future<void> zeigen(WidgetTester t, Lager s, Widget Function(BuildContext) bau, {double breite = 360, double schrift = 1}) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(breite, 6000);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(size: Size(breite, 6000), textScaler: TextScaler.linear(schrift)),
              child: Scaffold(body: ListenableBuilder(listenable: s, builder: (c, _) => bau(c))))));
    }

    testWidgets('Fenster für die Leitung, auch schmal mit grosser Schrift', (t) async {
      final s = lager(dto(ernstfall: true, vorschlag: 'gesperrt'));
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()), breite: 320, schrift: 1.4);
      expect(t.takeException(), isNull);
      for (final k in ['dienst-zurueck', 'dienst-ernstfall', 'dienst-fehlalarm', 'dienst-verteilen', 'dienst-betrieb-gesperrt', 'dienst-posten-2', 'dienst-posten-3', 'dienst-zaehlen-0']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      expect(find.text('Per Funk in Ordnung'), findsOneWidget);
      expect(find.textContaining('kein aktueller Wert'), findsOneWidget);
      expect(find.text('⚠ Differenz der Zählung: 1'), findsOneWidget);
      // Anna ist beim Ernstfall; geht auch Beat, wird die Kiesbank leer
      await t.tap(find.byKey(Key('dienst-geht-${Ids.zahl(beat)}')));
      await t.pump();
      expect(find.text('⚠ 3 Kiesbank wird leer.'), findsOneWidget);
    });

    testWidgets('Ohne Leitung keine Eingriffe für andere', (t) async {
      final s = lager(dto(leitung: false));
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()));
      expect(find.byKey(const Key('dienst-am-posten')), findsOneWidget);
      expect(find.text('Posten verlassen'), findsOneWidget);
      expect(find.byKey(const Key('dienst-ernstfall')), findsOneWidget);
      for (final x in ['Per Funk da', 'Per Funk weg', 'Per Funk in Ordnung', 'Zählkontrolle', 'Betrieb sperren']) {
        expect(find.text(x), findsNothing, reason: x);
      }
    });

    testWidgets('Der Ernstfall braucht zwei Sekunden Halten', (t) async {
      final s = lager(dto());
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()));
      await t.tap(find.byKey(const Key('dienst-ernstfall')));
      await t.pump(const Duration(seconds: 3));
      expect(s.ernstfallWartet, isFalse);
      expect(s.letzterFehler, isNull);
    });

    testWidgets('Band: Frage, Wechsel in beide Richtungen, Betrieb', (t) async {
      final s = lager(dto(ernstfall: true, frage: '2026-12-24T10:30:00Z', betrieb: 'gesperrt'));
      await zeigen(t, s, (c) => dienstBand(c, s, KarteAttrappe(), null) ?? const SizedBox());
      for (final k in ['dienst-kontrolle-knopf', 'dienst-zum-ernstfall-knopf', 'dienst-betrieb']) {
        expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      }
      final e = lager(dto(ernstfall: true), imErnstfall: true);
      await zeigen(t, e, (c) => dienstBand(c, e, KarteAttrappe(), null) ?? const SizedBox());
      expect(find.byKey(const Key('dienst-zum-dienst-knopf')), findsOneWidget);
      expect(find.byKey(const Key('dienst-zum-ernstfall')), findsNothing);
    });

    testWidgets('Ohne Sicherungsdienst kein Band', (t) async {
      final s = Lager()..st = {'incident': {'id': 1}};
      await zeigen(t, s, (c) => dienstBand(c, s, KarteAttrappe(), null) ?? const Text('leer'));
      expect(find.text('leer'), findsOneWidget);
    });
  });

  group('Demo', () {
    late Api api;
    Future<J> st() => api.call('incident/state', query: {'oth': '1'});
    Future<J> dienst() async => jm((await st())['dienst']);
    Future<J> tun(String r, [J b = const {}]) async => api.call('incident/dienst/$r', body: {'inc': (await dienst())['g'], ...b});
    setUp(() async {
      Demo.restart('bsp', vorlauf: 200, szenario: 'zuerich-sicherungsdienst');
      api = demoAccount().api..inc = 0;
      await api.call('incident/join', body: {'mode': 'direct'});
    });

    test('Posten, Hilfeleistung, Betrieb und Zählkontrolle', () async {
      var d = await dienst();
      expect(jl(d['posten']).length, 5);
      expect((d['me'] as J)['da'], 0);
      await tun('posten', {'da': 1});
      await tun('hilfe', {'id': 'x', 'art': 'Krampf', 'n': 2, 'san': 1, 'bem': null});
      await tun('hilfe', {'id': 'x', 'art': 'Krampf', 'n': 2, 'san': 1, 'bem': null}); // Wiederholung
      await tun('betrieb', {'st': 'gesperrt', 'grund': 'Gewitter'});
      await tun('zaehlung', {'id': 'demo-zeile-1', 'start': 10, 'ziel': 8, 'ab': 1, 'ok': 0});
      d = await dienst();
      expect((d['me'] as J)['da'], 1);
      expect(jl(d['hilfe']).length, 1);
      expect((d['betrieb'] as J)['st'], 'gesperrt');
      expect(jm(jl(d['plan'])[1]['z'])['offen'], 1);
    });

    test('Postenkontrolle: fragt nach, die Antwort schliesst sie', () async {
      final alt = Demo.pkNach;
      addTearDown(() => Demo.pkNach = alt);
      Demo.pkNach = 0;
      await tun('posten', {'da': 1});
      expect(pkOffen(await dienst()), isNotNull);
      await tun('kontrolle');
      expect(pkOffen(await dienst()), isNull);
    });

    test('Ernstfall als zweiter Einsatz: wechseln, verteilen, zurück, Fehlalarm', () async {
      final d0 = await dienst(), id0 = ji(d0['inc'])!;
      final r = await tun('ernstfall', {'id': geraeteId(), 'text': null});
      expect(r['neu'], 1);
      expect((await tun('ernstfall', {'id': geraeteId(), 'text': null}))['id'], r['id']);
      final id1 = r['id'] as int;
      // ohne Wahl bleibt der Dienst angezeigt, gewählt erscheint der Ernstfall
      expect(((await st())['incident'] as J)['id'], id0);
      api.inc = id1;
      var s = await st();
      expect((s['incident'] as J)['id'], id1);
      expect((s['incident'] as J)['dienst'], id0);
      expect(jl(s['incidents']).map((x) => x['id']), [id0, id1]);
      expect(jm(s['my_inc'])['id'], id1);
      expect(jm(jm(s['dienst'])['me'])['ef'], 1);
      final andere = dKraefte(jm(s['dienst'])).firstWhere((k) => k.id != demoAccount().uid).id;
      await tun('kraefte', {'hin': [andere], 'zurueck': <int>[]});
      expect(dPersonen(dErnstfall(await dienst())), contains(andere));
      await tun('zurueck');
      s = await st();
      expect(jm(jm(s['dienst'])['me'])['ef'], 0);
      expect(jm(s['my_inc'])['id'], id0); // am Dienst nimmt man weiterhin teil
      await tun('fehlalarm');
      s = await st();
      expect((s['incident'] as J)['id'], id0);
      expect(dErnstfall(jm(s['dienst'])), isNull);
      expect(jl(jm(s['dienst'])['ef']).single['fehl'], 1);
      await expectLater(tun('text', {'text': 'x'}), throwsA(isA<ApiError>()));
    });

    test('Andere Szenarien haben keinen Dienst', () async {
      Demo.restart('bsp', vorlauf: 150);
      final s = await st();
      expect(s['dienst'], isNull);
      expect(s.containsKey('incidents'), isFalse);
      await expectLater(api.call('incident/dienst/posten', body: {'da': 1}), throwsA(isA<ApiError>()));
    });
  });
}
