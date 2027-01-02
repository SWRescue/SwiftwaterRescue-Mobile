// Funkplan (SWRescue/SwiftwaterRescue#432): Regeln, Brücke, Meldung beim Kanalwechsel, Ansicht im Funkfenster und auf der Karte
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/i18n.dart' show I18n;
import 'package:swiftwater_rescue/inc/dienst_regeln.dart' show noteSchluessel;
import 'package:swiftwater_rescue/inc/funkplan_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/inc/voice.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/bruecke.dart' show funkKanal, funkRufnamen;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/push.dart' show pushDaten, pushSchluessel;

import 'karte_attrappe.dart';
import 'schichten_test.dart' show TestApi, TestKonto;

const e1 = '11111111-1111-4111-8111-111111111111', alle = '22222222-2222-4222-8222-222222222222', boot = '33333333-3333-4333-8333-333333333333';
const anna = '44444444-4444-4444-8444-444444444444', beat = '55555555-5555-4555-8555-555555555555';
final inc = Ids.zahl(e1)!, kAlle = Ids.zahl(alle)!, kBoot = Ids.zahl(boot)!, uAnna = Ids.zahl(anna)!, uBeat = Ids.zahl(beat)!;

J geraet(String? kanal, {String? ausweich, String? zone, String? gruppe, String? hinweis}) => {'kanal': kanal, 'ausweichkanal': ausweich, 'zone': zone, 'sprechgruppe': gruppe, 'hinweis': hinweis};

J kanal(String id, String name, {J? fg, bool nur = false, bool gw = false, bool sprechen = true}) =>
    {'id': id, 'name': name, 'hoeren': true, 'sprechen': sprechen, 'funkgeraet': fg, 'nurFunkgeraet': nur, 'gewechselt': gw};

final rufnamen = [
  {'kontoId': anna, 'name': 'Anna Muster', 'rufname': 'Reuss Leitung', 'quelle': 'Leitung', 'mehrfach': true},
  {'kontoId': beat, 'name': 'Beat Beispiel', 'rufname': 'Boot', 'quelle': 'Fahrzeug'},
];

/// Funk in der Form der App, aus der Antwort des Servers
J funk(List<J> kanaele, {bool leitung = false, List<J>? rn, bool konferenz = true, bool durchsagen = true}) => {
      'ch': [for (final k in kanaele) funkKanal(k)],
      ...funkRufnamen({'rufnamen': rn ?? rufnamen, 'stand': '2026-01-02T13:02:00Z'}),
      'items': <J>[], 'ann': durchsagen ? 1 : 0, 'conf': konferenz ? 1 : 0, 'conf_list': <J>[], 'max_s': 60, 'listen': 0,
      if (leitung) ...{'all_ch': [for (final k in kanaele) {...funkKanal(k), 'on': 1}], 'guests': 1, 'guest_speak': 1, 'guest_links': <J>[]},
    };

J stand(J voice) => {
      'incident': {'id': inc, 'message': 'Übung', 'kind_name': 'Einsatz'}, 'features': {'voice': 1}, 'participants': <J>[], 'voice': voice, 'msg_level': 'normal', //
      'me': {'id': 1, 'user_id': uAnna, 'left_at': null, 'mode': 'direct'}, 'alarm': false, 'level': 'high',
    };

/// Spielt einen Stand vor statt abzufragen
class _Store extends IncStore {
  _Store(super.acc);
  int abfragen = 0;
  @override
  Future<void> poll() async => abfragen++;
  @override
  int get uid => uAnna;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final meldungen = <(String, String)>[];

  setUp(() {
    meldungen.clear();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    for (final k in ['dexterous.com/flutter/local_notifications', 'ch.swiftwaterrescue/sys']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(k), (c) async {
        if (c.method == 'show') meldungen.add(('${((c.arguments as Map)['platformSpecifics'] as Map)['tag']}', '${(c.arguments as Map)['body']}'));
        return c.method == 'initialize' ? true : null;
      });
    }
  });

  group('Brücke', () {
    test('Kanal mit und ohne Angaben', () {
      expect(funkKanal(kanal(alle, 'Alle', fg: geraet('3', ausweich: '5', zone: '2'), gw: true)),
          {'id': kAlle, 'name': 'Alle', 'speak': 1, 'fg': {'kanal': '3', 'ausweich': '5', 'zone': '2', 'gruppe': null, 'hinweis': null}, 'gw': 1});
      expect(funkKanal(kanal(boot, 'Boot', nur: true)), {'id': kBoot, 'name': 'Boot', 'speak': 0, 'nur': 1}, reason: 'nur am Funkgerät: nie sprechen');
    });

    test('Ein älterer Server ohne die Felder ändert nichts', () {
      expect(funkKanal({'id': alle, 'name': 'Alle', 'hoeren': true, 'sprechen': true}), {'id': kAlle, 'name': 'Alle', 'speak': 1});
      expect(funkRufnamen({'an': true}), isEmpty);
      expect(hatFunkplan({'ch': [{'id': 1, 'name': 'Alle', 'speak': 1}], 'all_ch': <J>[]}), isFalse);
      expect(fgVon({'id': 1}), isNull);
    });

    test('Rufnamen und Stand', () {
      final r = funkRufnamen({'rufnamen': rufnamen, 'stand': '2026-01-02T13:02:00Z'});
      expect(r['stand'], DateTime.utc(2026, 1, 2, 13, 2).millisecondsSinceEpoch ~/ 1000);
      expect((r['rn'] as List).first, {'uid': uAnna, 'name': 'Anna Muster', 'rufname': 'Reuss Leitung', 'q': 'Leitung', 'mf': 1});
    });

    test('Wechseln, zurücksetzen, Rufname und Ablehnung', () async {
      final anfragen = <(String, String, Object?)>[];
      await http.runWithClient(() async {
        final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'funkplan-test')).text;
        final api = Api('https://example.invalid/', token);
        // Abgelehnte Durchsage: in Worten, was gilt
        await expectLater(api.call('incident/voice', body: {'inc': inc, 'ch': kBoot, 'data': '', 'dur': 900}),
            throwsA(isA<ApiError>().having((f) => f.message, 'Text', contains('nur am Funkgerät')).having((f) => f.offline, 'offline', isFalse)));
        await api.call('incident/voice/device', body: {'ch': kAlle, 'fg': {'kanal': ' 5 ', 'ausweich': '', 'zone': '2', 'gruppe': 'A', 'hinweis': null}});
        await api.call('incident/voice/device', body: {'ch': kAlle, 'fg': null});
        await api.call('incident/voice/callsign', body: {'uid': uBeat, 'rufname': ' Boot 2 '});
        await api.call('incident/voice/callsign', body: {'uid': uBeat, 'rufname': ''});
      }, () => MockClient((r) async {
            if (r.url.path.endsWith('/durchsagen')) {
              return http.Response.bytes(utf8.encode(jsonEncode({'title': 'x', 'code': 'funk.nur_funkgeraet'})), 409, headers: {'content-type': 'application/problem+json; charset=utf-8'});
            }
            anfragen.add((r.method, r.url.path, jsonDecode(r.body)));
            return http.Response('', 204);
          }));
      const p = '/api/t/dev/einsaetze/$e1';
      expect(anfragen.map((x) => (x.$1, x.$2)), [
        ('PUT', '$p/funk/kanaele/$alle/funkgeraet'), ('PUT', '$p/funk/kanaele/$alle/funkgeraet'), //
        ('PUT', '$p/einsatzkraefte/$beat/rufname'), ('PUT', '$p/einsatzkraefte/$beat/rufname'),
      ]);
      expect(anfragen.map((x) => x.$3), [
        {'funkgeraet': {'kanal': '5', 'ausweichkanal': null, 'zone': '2', 'sprechgruppe': 'A', 'hinweis': null}}, {'funkgeraet': null}, {'rufname': 'Boot 2'}, {'rufname': null}, //
      ]);
    });
  });

  group('Regeln', () {
    J k(String? kanal, {String? zone, String? ausweich, bool gw = false}) => funkKanal({'id': alle, 'name': 'Alle', 'sprechen': true, 'funkgeraet': geraet(kanal, zone: zone, ausweich: ausweich), 'gewechselt': gw});
    J v(J kanal) => {'rn': <J>[], 'ch': [kanal]};
    Future<List<String>> danach(J a, J b) async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      expect(await kanalwechselPruefen('k', inc, v(a)), isEmpty, reason: 'der erste Stand ist kein Wechsel');
      return [for (final w in await kanalwechselPruefen('k', inc, v(b))) w.text];
    }

    test('Text der Einstellung, kurz für die Karte', () {
      final g = fgVon(funkKanal(kanal(alle, 'Alle', fg: geraet('3', ausweich: '5', zone: '2', gruppe: 'A', hinweis: 'laut'))));
      expect(geraetText(g), 'Kanal 3 · Ausweichkanal 5 · Zone 2 · Sprechgruppe A');
      expect(geraetText(g, kurz: true), 'Kanal 3 · Zone 2');
      expect(geraetText(null), '');
      expect(fgVon(funkKanal(kanal(alle, 'Alle', fg: geraet(null)))), isNull, reason: 'lauter leere Felder');
    });

    test('Gemeldet werden Kanal und Zone, sonst nichts', () async {
      expect(await danach(k('3'), k('5', gw: true)), ['Am Funkgerät neu Kanal 5 statt Kanal 3.']);
      expect(await danach(k('3', zone: '1'), k('3', zone: '2', gw: true)), ['Am Funkgerät neu Kanal 3 · Zone 2 statt Kanal 3 · Zone 1.']);
      expect(await danach(k('5', gw: true), k('3')), ['Am Funkgerät neu Kanal 3 statt Kanal 5.'], reason: 'zurückgesetzt');
      expect(await danach(k(null), k('5', gw: true)), ['Am Funkgerät neu Kanal 5 statt Kanal –.']);
      expect(await danach(k('3', ausweich: '4'), k('3', ausweich: '6', gw: true)), isEmpty);
      expect(await danach(k('3'), k('5')), isEmpty, reason: 'Änderung in der Verwaltung, nicht im Einsatz');
    });

    test('Jeder Wechsel einmal, je Einsatz getrennt; ein neu gehörter Kanal ist keiner', () async {
      await kanalwechselPruefen('k', inc, v(k('3')));
      await kanalwechselPruefen('k', 99, v(k('7')));
      expect(await kanalwechselPruefen('k', inc, v(k('5', gw: true))), hasLength(1));
      expect(await kanalwechselPruefen('k', inc, v(k('5', gw: true))), isEmpty);
      expect(await kanalwechselPruefen('k', inc, {'rn': <J>[], 'ch': [k('5', gw: true), funkKanal(kanal(boot, 'Boot', fg: geraet('9'), gw: true))]}), isEmpty);
      expect(await kanalwechselPruefen('k', inc, {'ch': [k('8', gw: true)]}), isEmpty, reason: 'älterer Server');
    });
  });

  group('Push', () {
    J daten(String titel) => pushDaten({'art': 'funk_kanalwechsel', 'mandant': 'dev', 'stufe': 'Hoch', 'titel': titel, 'text': 'T', 'einsatzId': e1, 'schluessel': 'funk_kanalwechsel'});

    test('Dieselbe Meldung wie in der App, in jeder Sprache, mit Stufe «Hoch»', () {
      for (final t in ['Funkgerät: «Boot: Süd» wechselt', 'Radio: “Boot: Süd” is changing', 'Radio : « Boot: Süd » change', 'Radio: «Boot: Süd» cambia']) {
        final d = daten(t);
        expect(d['tag'], fwTag(inc, 'Boot: Süd'));
        expect([d['stay'], d['crit'], d['fw']], ['1', '0', '1']);
        expect(pushSchluessel(d, 'n1'), d['tag']);
      }
      expect(daten('Funkgerät: «Alle» wechselt')['tag'], isNot(daten('Funkgerät: «Boot» wechselt')['tag']));
      expect(noteSchluessel('${fwTag(inc, 'Boot: Süd')}:1234'), fwTag(inc, 'Boot: Süd'));
    });
  });

  group('Meldung', () {
    final vorher = funk([kanal(alle, 'Alle', fg: geraet('3'))]), nachher = funk([kanal(alle, 'Alle', fg: geraet('5'), gw: true)]);

    test('Offene App: Vollbild mit altem und neuem Kanal, nur einmal', () async {
      final s = _Store(TestKonto(TestApi({})));
      for (final v in [vorher, nachher, nachher]) {
        await s.vx.onState(s.st = stand(v));
        await pumpEventQueue();
      }
      expect(s.alarm?.title, 'Funkgerät: «Alle» wechselt');
      expect(s.alarm?.body, 'Am Funkgerät neu Kanal 5 statt Kanal 3.');
      expect(s.alarm?.lvl, 'high');
      expect(s.alarmQ, isEmpty);
      expect(meldungen, [(fwTag(inc, 'Alle'), 'Am Funkgerät neu Kanal 5 statt Kanal 3.')]);
    });

    test('Kritische Nachrichten des Einsatztyps: auch der Wechsel ist kritisch', () async {
      final s = _Store(TestKonto(TestApi({})));
      for (final v in [vorher, nachher]) {
        await s.vx.onState(s.st = {...stand(v), 'msg_level': 'crit'});
        await pumpEventQueue();
      }
      expect(s.alarm?.lvl, 'crit');
    });

    test('Wer selbst wechselt, erhält keine Meldung', () async {
      final a = TestApi({'incident/voice/device': <String, dynamic>{'ok': true}}), s = _Store(TestKonto(a));
      await s.vx.onState(s.st = stand(vorher));
      await pumpEventQueue();
      expect(await s.vx.geraetWechseln(kAlle, {'kanal': '5'}), isTrue);
      expect(a.aufrufe.last.$1, 'incident/voice/device');
      await s.vx.onState(s.st = stand(nachher));
      await pumpEventQueue();
      expect(s.alarm, isNull);
      // Nur der Ausweichkanal: kein Wechsel, ein fremder danach meldet sich
      expect(await s.vx.geraetWechseln(kAlle, {'kanal': '5', 'ausweich': '6'}), isTrue);
      await s.vx.onState(s.st = stand(funk([kanal(alle, 'Alle', fg: geraet('9'), gw: true)])));
      await pumpEventQueue();
      expect(s.alarm?.body, 'Am Funkgerät neu Kanal 9 statt Kanal 5.');
    });

    test('Überwachung: meldet nur ohne offene App, danach schweigt die App', () async {
      Future<void> abfragen(J v) => pollOne(TestKonto(TestApi({'incident/state': stand(v)})));
      await abfragen(vorher);
      await setForeground('k');
      await abfragen(nachher);
      expect(meldungen, isEmpty, reason: 'die offene App meldet es selbst');
      await setForeground(null);
      await abfragen(nachher);
      await abfragen(nachher);
      expect(meldungen, [(fwTag(inc, 'Alle'), 'Am Funkgerät neu Kanal 5 statt Kanal 3.')]);
      final s = _Store(TestKonto(TestApi({})));
      await s.vx.onState(s.st = stand(nachher));
      await pumpEventQueue();
      expect(s.alarm, isNull);
    });
  });

  group('Ansicht', () {
    Future<_Store> zeigen(WidgetTester t, J voice, {TestApi? api, Widget Function(BuildContext, IncStore)? bau, double breite = 360}) async {
      t.view.physicalSize = Size(breite, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = _Store(TestKonto(api ?? TestApi({})))..st = stand(voice);
      await t.runAsync(() => s.vx.onState(s.st!));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => bau?.call(c, s) ?? VoicePanel(s: s, map: KarteAttrappe())))));
      await t.pump();
      return s;
    }

    Widget karte(BuildContext c, IncStore s) => Align(alignment: Alignment.bottomLeft, child: voiceFab(c, s.vx) ?? const Text('keine Tasten'));
    final plan = [kanal(alle, 'Alle', fg: geraet('3', ausweich: '5', zone: '2', hinweis: 'Lautstärke prüfen'), gw: true), kanal(boot, 'Bootskanal', fg: geraet('7'), nur: true, sprechen: false)];

    Future<void> tippen(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    testWidgets('Funkfenster: Gerätekanal bei Konferenz und Durchsagen, ohne den Kanal nur am Funkgerät', (t) async {
      final s = await zeigen(t, funk(plan));
      expect(find.textContaining('Kanal 3 · Ausweichkanal 5 · Zone 2'), findsOneWidget);
      expect(find.text('Lautstärke prüfen'), findsOneWidget);
      expect(find.text('Für diesen Einsatz gewechselt'), findsOneWidget);
      expect(s.vx.confChs.map((k) => k['name']), ['Alle']);
      await tippen(t, find.text('Durchsagen'));
      expect(find.textContaining('Kanal 3 · Ausweichkanal 5 · Zone 2'), findsOneWidget);
      expect(s.vx.annChs.map((k) => k['name']), ['Alle']);
      expect(t.takeException(), isNull);
    });

    testWidgets('Funkplan: eigener Rufname, alle Rufnamen, Stand und nichts zum Bedienen', (t) async {
      await zeigen(t, funk(plan), breite: 320);
      await tippen(t, find.text('Funkplan'));
      expect(find.descendant(of: find.byKey(const Key('eigener-rufname')), matching: find.text('Reuss Leitung')), findsOneWidget);
      expect(find.text('Rufnamen im Einsatz (2)'), findsOneWidget);
      expect(find.text('Beat Beispiel'), findsOneWidget);
      expect(find.text('Bootskanal'), findsOneWidget);
      expect(find.text('Nur am Funkgerät: in der App weder Durchsagen noch Live-Konferenz'), findsOneWidget);
      expect(find.textContaining('Stand '), findsOneWidget);
      expect(find.text('Mehrere haben denselben Rufnamen'), findsNothing);
      expect(find.text('Kanal am Gerät wechseln'), findsNothing);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('Ohne Netz bleibt der letzte Stand', (t) async {
      final s = await zeigen(t, funk(plan));
      s.offline = true;
      await tippen(t, find.text('Funkplan'));
      expect(find.text('Kein Netz: letzter bekannter Stand.'), findsOneWidget);
      expect(find.text('Boot'), findsOneWidget);
    });

    testWidgets('Einsatzleitung: Kanal wechseln, zurücksetzen und Rufnamen setzen', (t) async {
      final a = TestApi({'incident/voice/device': <String, dynamic>{'ok': true}, 'incident/voice/callsign': <String, dynamic>{'ok': true}});
      await zeigen(t, funk([kanal(alle, 'Alle', fg: geraet('3', gruppe: 'A'), gw: true)], leitung: true), api: a, breite: 320);
      await tippen(t, find.text('Funkplan'));
      expect(find.byKey(const Key('rufnamen-mehrfach')), findsOneWidget);
      await tippen(t, find.byKey(Key('kanalwechsel-$kAlle')));
      await t.enterText(find.byKey(const Key('geraet-kanal')), ' ');
      await t.pump();
      await tippen(t, find.widgetWithText(FilledButton, 'Wechseln'));
      expect(a.aufrufe, isEmpty, reason: 'ohne Kanal nicht');
      expect(find.text('Der Kanal am Funkgerät fehlt.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('geraet-kanal')), '8');
      await t.enterText(find.byKey(const Key('geraet-zone')), '2');
      await t.pump();
      await tippen(t, find.widgetWithText(FilledButton, 'Wechseln'));
      await tippen(t, find.byKey(Key('kanalwechsel-zurueck-$kAlle')));
      await tippen(t, find.text('Zurücksetzen'));
      await tippen(t, find.byKey(Key('rufname-aendern-$uBeat')));
      await t.enterText(find.byKey(const Key('rufname-feld')), 'Boot 2');
      await tippen(t, find.text('Speichern'));
      expect(find.byKey(Key('rufname-zurueck-$uBeat')), findsNothing, reason: 'nicht von der Leitung gesetzt');
      await tippen(t, find.byKey(Key('rufname-zurueck-$uAnna')));
      expect(a.aufrufe.where((x) => x.$1.startsWith('incident/voice/')).map((x) => x.$2), [
        {'ch': kAlle, 'fg': {'kanal': '8', 'ausweich': '', 'zone': '2', 'gruppe': 'A', 'hinweis': null}}, {'ch': kAlle, 'fg': null}, //
        {'uid': uBeat, 'rufname': 'Boot 2'}, {'uid': uAnna, 'rufname': ''},
      ]);
      expect(t.takeException(), isNull);
    });

    testWidgets('Nur am Funkgerät: keine Taste, keine Konferenz, kein Gastlink, auch für die Leitung', (t) async {
      final nur = [kanal(boot, 'Bootskanal', fg: geraet('7'), nur: true)];
      final a = TestApi({}), s = await zeigen(t, funk(nur, leitung: true), api: a, bau: karte);
      expect(find.text('keine Tasten'), findsOneWidget);
      expect(s.vx.on, isTrue, reason: 'der Funkplan bleibt erreichbar');
      await s.vx.confJoin(kBoot);
      await s.vx.recStart(kBoot);
      expect(a.aufrufe, isEmpty);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: VoicePanel(s: s, map: KarteAttrappe()))));
      expect(find.text('Dein Rufname'), findsOneWidget);
      expect(find.text('Durchsagen'), findsNothing);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => ListView(children: voiceLeadCards(c, s))))));
      expect(find.text('+ Link für Externe'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('Karte: Gerätekanal unter der Sprechtaste', (t) async {
      await zeigen(t, funk(plan), bau: karte);
      expect(find.byKey(const Key('karte-funkgeraet')), findsOneWidget);
      expect(find.text('📻 Kanal 3\nZone 2'), findsOneWidget);
      expect(find.byKey(const Key('karte-konferenz-funkgeraet')), findsNothing, reason: 'erst in der Konferenz');
      expect(t.takeException(), isNull);
    });

    testWidgets('Ältere Server: kein Funkplan und keine leeren Anzeigen', (t) async {
      final alt = {...funk([{'id': alle, 'name': 'Alle', 'hoeren': true, 'sprechen': true}], leitung: true)}..remove('rn')..remove('stand');
      final s = await zeigen(t, alt);
      expect(s.vx.plan, isFalse);
      expect(find.text('Funkplan'), findsNothing);
      expect(find.byIcon(Icons.settings_input_antenna), findsNothing);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => karte(c, s)))));
      expect(find.byKey(const Key('karte-funkgeraet')), findsNothing);
      expect(find.byType(PttButton), findsOneWidget);
    });

    testWidgets('Neuer Server ohne Angaben: für Einsatzkräfte kein Funkplan', (t) async {
      final s = await zeigen(t, funk([kanal(alle, 'Alle')], rn: [{'kontoId': anna, 'name': 'Anna Muster', 'rufname': 'Anna Muster', 'quelle': 'Name'}]));
      expect(s.vx.plan, isFalse);
      expect(find.text('Funkplan'), findsNothing);
    });
  });

  for (final l in ['en', 'fr', 'it']) {
    test('Meldung und Ansicht sind übersetzt: $l', () async {
      I18n.setDict(jsonDecode(await rootBundle.loadString('assets/i18n/$l.json')) as Map<String, dynamic>, l);
      addTearDown(() => I18n.setDict({}, 'de'));
      const w = Kanalwechsel(1, 'Boot', '3', '5');
      for (final t in ['Funkplan', 'Dein Rufname', 'Für diesen Einsatz gewechselt', 'Rufnamen im Einsatz (2)', 'Mehrere haben denselben Rufnamen', 'Kein Netz: letzter bekannter Stand.']) {
        expect(I18n.tr(t), isNot(t), reason: t);
      }
      expect(I18n.tr(w.titel), isNot(contains('wechselt')));
      expect(w.text, isNot(contains('statt')));
      expect(fwKanal(I18n.tr(w.titel)), 'Boot');
      expect(I18n.tr(const Kanalwechsel(1, 'x', 'Alle', 'Boot').text), allOf(contains('Alle'), contains('Boot')), reason: 'Werte am Gerät nie übersetzen');
    });
  }
}
