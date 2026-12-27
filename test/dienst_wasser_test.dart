// Sicherungsdienst am See: Wind, Zählung, Räumung mit eigener Meldung, Richtung zeigen, Suche am See und Demo.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/inc/dienst.dart';
import 'package:swiftwater_rescue/inc/fuehrungsuhr_regeln.dart';
import 'package:swiftwater_rescue/inc/see.dart';
import 'package:swiftwater_rescue/inc/see_fenster.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/inc/wasser_regeln.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show dienstAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/push.dart';

import 'karte_attrappe.dart';

const dienstId = '0198bbbb-0001-7000-8000-000000000001', boot = '0198bbbb-0021-7000-8000-000000000021', start = '0198bbbb-0022-7000-8000-000000000022';
const anna = '0198bbbb-0011-7000-8000-000000000011', raeumId = '0198bbbb-0031-7000-8000-000000000031';
const jetzt = 1766574000; // 2025-12-24 11:00 UTC

class Lager extends IncStore {
  Lager() : super(demoAccount());
  @override
  Future<void> poll() async {}
}

Map<String, dynamic> stand([int s = 0, int z = 0, int ab = 0, int auf = 0, int weg = 0]) => {'gestartet': '$s', 'imZiel': z, 'abgemeldet': ab, 'aufgenommen': auf, 'abgegeben': weg};

Map<String, dynamic> dto({
  bool leitung = false,
  bool raeumung = false,
  String raeum = raeumId,
  int rest = 12,
  List<String> funktionen = const ['zonen', 'strecke', 'wetter', 'messung', 'zaehlung', 'raeumung', 'ausstieg', 'betrieb'],
  double? boeen = 13.6,
  bool offen = false,
  String gewaesser = 'see',
}) =>
    {
      'einsatzId': dienstId, 'titel': 'Seeüberquerung', 'imDienst': true, 'leitung': leitung, 'gefuehrtVon': 'Beat', 'funk': 'Kanal 4', 'gewaesser': gewaesser, 'funktionen': funktionen, //
      'art': {'id': null, 'vorgabe': 'seeueberquerung', 'name': null},
      'betrieb': {'zustand': 'offen', 'grund': null, 'seit': '2025-12-24T10:00:00Z', 'vorschlag': null},
      'posten': [
        {
          'id': boot, 'nummer': 1, 'name': 'Boot Zone A', 'breite': 47.35, 'laenge': 8.54, 'umkreis': 40, 'stand': 'ausserhalb', 'anwesend': 1, 'noetig': 1, //
          'personen': [{'kontoId': anna, 'name': 'Anna', 'da': true}], 'freie': <Object>[], 'auftrag': null,
          'boot': {'art': 'boot', 'zone': [[47.351, 8.539], [47.351, 8.541], [47.349, 8.541]], 'fahrzeug': 'Limmat 2', 'plaetze': '4', 'lage': 'aussen', 'aussenSeit': '2025-12-24T10:50:00Z', 'kontrolle': null},
          'zahlen': stand(0, 0, 0, 2, 1),
        },
        {'id': start, 'nummer': 2, 'name': 'Start', 'breite': 47.352, 'laenge': 8.536, 'umkreis': 40, 'stand': 'besetzt', 'anwesend': 1, 'noetig': 1, 'personen': <Object>[], 'freie': <Object>[], 'boot': null, 'zahlen': stand(20, 5, 1)},
      ],
      'mein': {'postenId': boot, 'name': '1 Boot Zone A', 'da': true, 'kontrolleOffen': null, 'kontrolleUm': '2025-12-24T11:20:00Z', 'aufWasser': true, 'imErnstfall': false},
      'zeitplan': [{'id': 'z1', 'zeit': '2025-12-24T12:00:00Z', 'text': 'Letzte im Ziel', 'zaehlkontrolle': true, 'zaehlung': null}],
      'grenzwerte': {'station': null, 'werte': [{'art': 'boeen', 'wert': boeen, 'stufe': 1, 'einschraenken': 12.86, 'sperren': 16.98}, {'art': 'sturmwarnleuchte', 'wert': 1, 'stufe': 1, 'einschraenken': 1, 'sperren': 2}]},
      'kontrolleMin': 20, 'hilfearten': ['Krampf'], 'hilfeleistungen': <Object>[], 'ernstfaelle': <Object>[], 'ernstfallMoeglich': true, 'personen': <Object>[], //
      'karte': {
        'strecke': [[47.352, 8.536], [47.351, 8.55]], 'streckeM': 1100, 'fahrrinnen': [{'id': 'f', 'name': 'Kursschiff', 'linie': [[47.36, 8.54], [47.34, 8.55]]}], //
        'ausstiegsstellen': [{'id': 'a', 'name': 'Steg Enge', 'breite': 47.357, 'laenge': 8.536}], 'wassergebiet': null,
      },
      'wind': {'mittel': 8.3, 'boeen': boeen, 'richtung': 270, 'einheit': 'kmh', 'leuchte': 1, 'leuchteZeit': '2025-12-24T10:45:00Z', 'station': {'id': 'x', 'name': 'Messstation'}, 'zeit': '2025-12-24T10:55:00Z', 'zurStrecke': 'quer'},
      'messungen': [
        {'id': 'm1', 'quelle': 'station', 'postenId': null, 'zeit': '2025-12-24T10:40:00Z', 'werte': {'mittelwind': 7, 'boeen': 11}},
        {'id': 'm2', 'quelle': 'hand', 'postenId': boot, 'zeit': '2025-12-24T10:50:00Z', 'werte': {'boeen': 13.6, 'wellen': .2}},
      ],
      'zaehlung': {'zaehlt': 'personen', 'stand': stand(20, 5, 1, 2, 1), 'imWasser': rest, 'anBord': 1, 'offen': offen, 'geklaert': false},
      'raeumung': raeumung
          ? {
              'id': raeum, 'beginn': '2025-12-24T10:58:00Z', 'grund': 'Gewitter', 'von': 'Beat', 'rest': rest, //
              'posten': [
                {'postenId': boot, 'name': 'Boot Zone A', 'auftrag': 'zone', 'ausstieg': 'Steg Enge', 'ausstiegM': 420, 'leer': null, 'obenOffen': <String>[]},
                {'postenId': start, 'name': 'Start', 'auftrag': 'start', 'ausstieg': null, 'ausstiegM': null, 'leer': '2025-12-24T10:59:00Z', 'obenOffen': <String>[]},
              ],
            }
          : null,
    };

Lager lager(Map<String, dynamic> d, {bool leitung = false}) {
  final a = dienstAlt(d)!;
  return Lager()
    ..st = {
      'incident': {'id': a['inc'], 'message': 'Seeüberquerung', 'kind_name': 'Sicherungsdienst', 'alarm_at': jetzt - 3600},
      'me': {'mode': 'direct', 'left_at': null, 'user_id': 1},
      'can_manage': leitung ? 1 : 0, 'now': jetzt, 'participants': <J>[], 'dienst': a, //
    };
}

void main() {
  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Regeln', () {
    final d = dienstAlt(dto(raeumung: true))!;

    test('Wind in der gewählten Einheit, Eingabe zurück in m/s', () {
      expect([windText(10), windText(10, 'kn'), windText(10, 'ms'), windText(null)], ['36 km/h', '19 kn', '10 m/s', '–']);
      expect(ausEingabe('boeen', '36,0', 'kmh'), closeTo(10, 1e-9));
      expect(ausEingabe('wellen', '20'), .2);
      expect([ausEingabe('boeen', '', 'kmh'), ausEingabe('sicht', 'x')], [null, null]);
      expect([windrose(0), windrose(350), windrose(90), windrose(225)], ['N', 'N', 'O', 'SW']);
    });

    test('Ausgeschaltetes gilt nicht; ein älterer Server kennt nur die bisherigen Funktionen', () {
      expect(dAn(d, 'raeumung'), isTrue);
      expect(dAn(dienstAlt(dto(funktionen: const ['betrieb'])), 'raeumung'), isFalse);
      expect(dFunktionenFuer(d), isNot(contains('pegel')));
      final alt = dienstAlt(dto()..remove('funktionen')..remove('gewaesser'))!;
      expect([for (final f in dFunktionen.keys) if (dAn(alt, f)) f], ['pegel', 'wetter', 'betrieb']);
    });

    test('Räumung: eigener Auftrag, offene Zonen, Text wie der Push', () {
      expect(raeumungFuer(d), (Ids.zahl(dienstId), raeumId));
      expect(meineRaeumung(d)!['auf'], 'zone');
      expect(nichtLeer(d), 1);
      expect(raeumText(d), 'Deine Zone räumen, Ausstieg bei Steg Enge (420 m). Grund: Gewitter');
      expect(freiePlaetze({'plaetze': 4}, 2, 1), 3);
      expect(freiePlaetze({'plaetze': null}, 2, 1), isNull);
    });

    test('Verlauf: Rauten von Hand, Grenzwerte in der Einheit der Anzeige', () {
      final b = windbild(dienstAlt(dto())!, jetzt - 3600, jetzt)!;
      expect(b.punkte.where((p) => p.hand).single.wert, closeTo(48.96, .1));
      expect([for (final g in b.grenzen) g.kritisch], [false, true]);
      expect(b.hoch, greaterThanOrEqualTo(b.grenzen.last.wert));
      expect(windbild(dienstAlt(dto()..['messungen'] = <Object>[])!, jetzt - 3600, jetzt), isNull);
    });

    test('Pendenzen am See: Titel, Zeile und Fenster', () {
      Pendenz p(String art, [Map<String, String> w = const {}, num? f]) => Pendenz.vomServer({'id': art, 'kind': art, 'lvl': 'faellig', 'v': w, 'due': f});
      expect(pendTitel(p('zaehlung_offen', {'n': '3'})), 'Zählung geht nicht auf: Differenz 3');
      expect(pendDetail(p('messung', {'arten': 'boeen,wassertemperatur'})), 'Böen · Wassertemperatur');
      expect(pendDetail(p('kursschiff', {'text': 'Kurs 12', 'name': 'Kursschiff'})), endsWith('Kurs 12 · Kursschiff'));
      for (final a in ['kursschiff', 'messung', 'zaehlkontrolle', 'zaehlung_offen']) {
        expect(pendTitel(p(a)), isNot(contains('Web-App')), reason: a);
        expect(pendFenster(p(a))?.$1, 'dienst', reason: a);
      }
    });
  });

  group('Warteschlange', () {
    test('Eigene Zahlen, Messungen und «Zone leer» warten, was die Leitung für andere meldet nicht', () {
      expect(ausgangArt('incident/dienst/zahl', {'inc': dienstId, 'art': 'gestartet', 'n': 1})?.$2, isNull, reason: 'jede zählt');
      expect(ausgangArt('incident/dienst/zahl', {'inc': dienstId}), isNotNull);
      expect(ausgangArt('incident/dienst/messung', {'inc': dienstId}), isNotNull);
      expect(ausgangArt('incident/dienst/raeumung/leer', {'inc': dienstId, 'leer': 1}), isNotNull);
      expect(ausgangArt('incident/dienst/raeumung/leer', {'inc': dienstId, 'leer': 1, 'posten': start}), isNull);
      expect(ausgangArt('incident/peilung', {'inc': dienstId}), isNotNull);
      for (final r in ['raeumung', 'raeumung/ende', 'einstellungen', 'zahl/klaeren']) {
        expect(ausgangArt('incident/dienst/$r', {'inc': dienstId}), isNull, reason: r);
      }
    });
  });

  group('Meldung der Räumung', () {
    test('Push: eigene Art und eigener Schlüssel, nie der Rückzugsalarm', () {
      final d = {'art': 'raeumung', 'mandant': 'x', 'einsatzId': dienstId, 'bezug': raeumId, 'schluessel': 'k', 'stufe': 'Kritisch', 'titel': 'Teilnehmende ans Ufer', 'text': 'Deine Zone räumen'};
      final p = pushDaten(d);
      expect(p['tag'], raeumTag(Ids.zahl(dienstId)!));
      expect(p['tag'], isNot(startsWith('rueckzug')));
      expect(istRaeum(p['tag']!), isTrue);
    });
  });

  group('Oberfläche', () {
    Future<void> zeigen(WidgetTester t, Lager s, Widget Function(BuildContext) bau, {double breite = 360, double schrift = 1}) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(breite, 9000);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(size: Size(breite, 9000), textScaler: TextScaler.linear(schrift)),
              child: Scaffold(body: ListenableBuilder(listenable: s, builder: (c, _) => bau(c))))));
    }

    Finder k(String key) => find.byKey(Key(key));

    testWidgets('Räumung auf dem Boot: Auftrag, Zähler, Zone leer; schmal mit grosser Schrift', (t) async {
      final s = lager(dto(raeumung: true));
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()), breite: 320, schrift: 1.4);
      expect(t.takeException(), isNull);
      for (final x in ['raeumung', 'raeumung-rest', 'raeumung-auftrag', 'zahl-plus-aufgenommen', 'zahl-plus-abgegeben', 'raeumung-boot-voll', 'raeumung-leer']) {
        expect(k(x), findsWidgets, reason: x);
      }
      expect(find.textContaining('Steg Enge, 420 m'), findsOneWidget);
      expect(find.text('noch 3 Plätze'), findsOneWidget);
      expect(find.text('1 von 2 Zonen leer'), findsOneWidget);
      for (final x in ['raeumung-beenden', 'raeumung-funk-$start', 'dienst-einstellungen']) {
        expect(k(x), findsNothing, reason: x);
      }
    });

    testWidgets('Leitung: auslösen braucht einen Grund, beenden fragt bei offenen Zonen nach', (t) async {
      final s = lager(dto(leitung: true), leitung: true);
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()));
      await t.tap(k('raeumung-oeffnen'));
      await t.pumpAndSettle();
      expect(find.text('Der Betrieb wird dabei gesperrt.'), findsOneWidget);
      // ohne Grund bleibt der Dialog offen und sagt, was fehlt
      await t.tap(find.widgetWithText(FilledButton, 'Teilnehmende ans Ufer holen'));
      await t.pumpAndSettle();
      expect(find.text('Bitte einen Grund angeben.'), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();

      final r = lager(dto(leitung: true, raeumung: true), leitung: true);
      await zeigen(t, r, (_) => DienstPanel(s: r, map: KarteAttrappe()));
      expect(k('raeumung-funk-$start'), findsOneWidget);
      expect(k('raeumung-funk-$boot'), findsNothing, reason: 'die eigene Zone hat den grossen Knopf');
      await t.tap(k('raeumung-beenden'));
      await t.pumpAndSettle();
      expect(find.text('Trotzdem beenden?'), findsOneWidget);
      expect(find.textContaining('1 Zonen sind nicht leer gemeldet.'), findsOneWidget);
    });

    testWidgets('Ausgeschaltetes erscheint nirgends', (t) async {
      final s = lager(dto(leitung: true, funktionen: const [])..['wind'] = null..['zaehlung'] = null..['grenzwerte'] = null..['karte'] = null, leitung: true);
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()));
      for (final x in ['wind', 'messung-neu', 'zahl-wasser', 'raeumung-oeffnen', 'dienst-grund', 'leuchte']) {
        expect(k(x), findsNothing, reason: x);
      }
      expect(find.text('Betrieb'), findsNothing);
      expect(k('dienst-ernstfall'), findsOneWidget, reason: 'der Ernstfall ist immer an');
      expect(k('dienst-einstellungen'), findsOneWidget);
    });

    testWidgets('Alter Wind gilt nicht als in Ordnung', (t) async {
      final s = lager(dto(boeen: null));
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()));
      expect(find.descendant(of: k('wind'), matching: find.text('kein aktueller Wert')), findsOneWidget);
      expect(find.textContaining('⚠ Böen: kein aktueller Wert'), findsOneWidget);
    });

    testWidgets('Verlauf, Messung und Zählen lassen sich öffnen', (t) async {
      final s = lager(dto(offen: true));
      await zeigen(t, s, (_) => DienstPanel(s: s, map: KarteAttrappe()), breite: 320, schrift: 1.4);
      await t.tap(find.text('Verlauf und Quellen'));
      await t.pumpAndSettle();
      expect(find.textContaining('von Hand · 1 Boot Zone A'), findsOneWidget);
      await t.tap(find.text('Zählen'));
      await t.pumpAndSettle();
      expect(find.text('mein Posten: 2'), findsOneWidget);
      expect(find.text('⚠ Die Zahl geht nicht auf.'), findsOneWidget);
      await t.tap(k('messung-neu'));
      await t.pumpAndSettle();
      expect(k('messung-leuchte-1'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Band der Räumung ist gelb und führt zum Fenster', (t) async {
      final s = lager(dto(raeumung: true));
      await zeigen(t, s, (c) => dienstBand(c, s, KarteAttrappe(), null) ?? const SizedBox());
      expect(t.widget<Material>(k('dienst-raeumung')).color, raeumGelb);
      expect(find.text('Noch im Wasser: 12'), findsOneWidget);
      expect(k('dienst-raeumung-knopf'), findsOneWidget);
    });

    testWidgets('Suche am See: zwei Peilungen ergeben die Sichtung, Radius nur für die Leitung', (t) async {
      final s = lager(dto(leitung: true, raeumung: true), leitung: true);
      jm(s.st!['incident']).addAll({'lat': 47.351, 'lon': 8.545});
      final ziel = const LatLng(47.351, 8.545), a = seeZiel(ziel, 180, 300), b = seeZiel(ziel, 270, 300);
      s.st!['peil'] = [
        {'id': 'p1', 'name': 'Anna', 'posten': '1 Boot Zone A', 'lat': a.latitude, 'lon': a.longitude, 'acc': 5, 'r': 0, 'd': null, 'at': jetzt - 60, 'mine': 1},
        {'id': 'p2', 'name': 'Beat', 'posten': null, 'lat': b.latitude, 'lon': b.longitude, 'acc': 5, 'r': 90, 'd': null, 'at': jetzt - 30, 'mine': 0},
      ];
      await zeigen(t, s, (_) => SeePanel(s: s, map: KarteAttrappe()), breite: 320, schrift: 1.4);
      expect(t.takeException(), isNull);
      expect(find.text('Letzte Sichtung aus 2 Peilungen'), findsOneWidget);
      expect(seeDistanz(s.sichtung!.punkt!, ziel), lessThan(20));
      expect(k('see-als-ls'), findsOneWidget);
      expect(k('radius-100'), findsOneWidget);
      // Eine weglassen: Es bleibt eine Richtung ohne Punkt
      await t.tap(k('peilung-p2'));
      await t.pump();
      expect(s.sichtung!.art, SichtungArt.eine);
      expect(k('see-als-ls'), findsNothing);
      s.st!['can_manage'] = 0;
      await zeigen(t, s, (_) => SeePanel(s: s, map: KarteAttrappe()));
      expect(k('radius-100'), findsNothing);
      expect(k('see-nachbieten'), findsNothing);
    });

    testWidgets('Richtung zeigen: ohne Kompass von Hand, ohne Standort gesperrt', (t) async {
      final s = lager(dto());
      await zeigen(t, s, (_) => SeePanel(s: s, map: KarteAttrappe()));
      await t.tap(k('richtung-zeigen'));
      await t.pump();
      expect(k('peilung-grad'), findsOneWidget);
      expect(find.text('⚠ Dein Standort fehlt. Schalte die Ortung ein.'), findsOneWidget);
      expect(t.widget<FilledButton>(k('peilung-senden')).onPressed, isNull);
    });
  });

  group('Demo Seeüberquerung', () {
    late Api api;
    Future<J> st() => api.call('incident/state', query: {'oth': '1'});
    Future<J> dienst() async => jm((await st())['dienst']);
    Future<J> tun(String r, [J b = const {}]) async => api.call('incident/dienst/$r', body: {'inc': (await dienst())['g'], ...b});
    setUp(() async {
      Demo.restart('bsp', vorlauf: 260, szenario: 'zuerich-seeueberquerung');
      api = demoAccount().api..inc = 0;
      await api.call('incident/join', body: {'mode': 'direct'});
      await api.call('incident/lead/take', body: {'v': 0, 'emergency': 1}).catchError((_) => <String, dynamic>{});
    });

    test('Zonen, Wind, Zählung und Karte', () async {
      final d = await dienst(), p = {for (final x in jl(d['posten'])) x['nr']: x};
      expect((d['gew'], dSee(d)), ('see', true));
      expect(jm(p[1]!['boot'])['zone'], hasLength(4));
      expect(p[4]!['st'], isNot('reserve'), reason: 'die Begleitung hat keinen festen Ort');
      expect(jn(jm(d['wind'])['boeen']), greaterThan(10));
      final z = jm(d['zahl']);
      expect(z['start'], 180);
      expect(z['wasser'], 180 - 2 - 1 - (z['ziel'] as int));
      expect(jl(jm(d['karte'])['aus']), hasLength(3));
      expect(jl(jm(d['gw'])['werte']).map((w) => w['art']), containsAll(['boeen', 'sturmwarnleuchte']));
      final see = Seeflaeche.liste((await api.call('geo/seen', body: const {}))['seen']);
      expect(see.single.enthaelt(const LatLng(47.3519, 8.547)), isTrue);
    });

    test('Messen, zählen, räumen, beenden', () async {
      if (jb((await dienst())['lead']) == false) fail('Im Demo führt man selbst');
      await tun('messung', {'id': 'm', 'werte': {'boeen': 20.0, 'leuchte': 2}});
      var d = await dienst();
      expect((jm(d['wind'])['boeen'], jm(d['wind'])['leuchte']), (20.0, 2));
      expect(jm(d['betrieb'])['vor'], 'gesperrt');
      await expectLater(tun('messung', {'id': 'n', 'werte': {'boeen': 3, 'mittelwind': 9}}), throwsA(isA<ApiError>()));
      final vorher = jm(d['zahl'])['wasser'] as int;
      for (var i = 0; i < 2; i++) {
        await tun('zahl', {'id': 'z', 'art': 'gestartet', 'n': 5}); // Wiederholung zählt nicht doppelt
      }
      expect(jm((await dienst())['zahl'])['wasser'], vorher + 5);
      await tun('raeumung', {'id': raeumId, 'grund': 'Gewitter'});
      d = await dienst();
      expect(raeumungFuer(d)?.$2, raeumId);
      expect(jm(d['betrieb'])['st'], 'gesperrt');
      final a = jl(dRaeumung(d)!['posten']).first;
      expect((a['auf'], a['leer'], a['aus']), ('zone', null, 'Start Mythenquai'));
      await tun('raeumung/leer', {'leer': 1, 'posten': a['id']});
      expect(jl(dRaeumung(await dienst())!['posten']).first['leer'], isNotNull);
      await tun('raeumung/ende', {'ok': 1});
      d = await dienst();
      expect(dRaeumung(d), isNull);
      expect(jb(jm(d['zahl'])['offen']), isTrue, reason: 'beendet mit offenem Rest');
    });

    test('Funktionen ausschalten blendet aus, die Daten bleiben', () async {
      await tun('einstellungen', {'fkt': ['wetter']});
      var d = await dienst();
      expect([d['zahl'], jm(d['karte'])['strecke'], jl(d['posten']).first['boot']], [null, null, null]);
      await tun('einstellungen', {'fkt': ['wetter', 'zaehlung'], 'einheit': 'kn'});
      d = await dienst();
      expect((jm(d['zahl'])['start'], jm(d['wind'])['einheit']), (180, 'kn'));
    });

    test('Peilung und Suchradius', () async {
      await api.call('incident/peilung', body: {'inc': null, 'id': 'p', 'lat': 47.35, 'lon': 8.54, 'acc': 5, 'r': 45, 'd': 200});
      await api.call('incident/suchradius', body: {'m': 150});
      final s = await st();
      expect(jl(s['peil']).single['mine'], 1);
      expect(s['see_r'], 150);
      await expectLater(api.call('incident/suchradius', body: {'m': 5}), throwsA(isA<ApiError>()));
    });
  });
}
