// Glocke (SWRescue/SwiftwaterRescue#421): Zahl, Liste, Ziele, Push-Wahl, Brücke zur neuen API
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/i18n.dart' show I18n;
import 'package:swiftwater_rescue/inc/benachrichtigungen.dart';
import 'package:swiftwater_rescue/inc/einsatzmenue.dart';
import 'package:swiftwater_rescue/inc/massnahmen.dart';
import 'package:swiftwater_rescue/inc/terminumfragen.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/mitteilungen.dart';
import 'package:swiftwater_rescue/inc/reservationen.dart';
import 'package:swiftwater_rescue/inc/schichten.dart';
import 'package:swiftwater_rescue/inc/stellvertretung.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/push.dart';
import 'package:swiftwater_rescue/ungelesen.dart';

import 'karte_attrappe.dart';
import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const h1 = '0193f2a0-1111-7abc-8def-0123456789ab', h2 = '0193f2a0-2222-7abc-8def-0123456789ab', h3 = '0193f2a0-3333-7abc-8def-0123456789ab';
final jetzt = DateTime(2026, 12, 20, 15);

Map<String, dynamic> hinweis(String id, String art, String titel, {String text = '', String? schluessel, String? ziel, DateTime? zeit, bool gelesen = false}) => {
      'id': id, 'art': art, 'titel': titel, 'text': text, 'titelSchluessel': schluessel, 'textSchluessel': null, 'werte': <String, dynamic>{}, 'ziel': ziel, //
      'erstellt': (zeit ?? DateTime(2026, 12, 20, 8, 5)).toUtc().toIso8601String(), 'gelesen': gelesen ? jetzt.toUtc().toIso8601String() : null,
    };

Map<String, dynamic> antwort(List<Map<String, dynamic>> l, {bool weitere = false, int? ungelesen}) => {'ungelesen': ungelesen ?? l.where((x) => x['gelesen'] == null).length, 'weitere': weitere, 'benachrichtigungen': l};

/// merkt sich auch die Abfrage
class AbfrageApi extends TestApi {
  AbfrageApi(super.antworten);
  final abfragen = <Map<String, String>>[];
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) {
    if (route == 'hinweise') abfragen.add(query ?? {});
    return super.call(route, body: body, query: query, timeout: timeout);
  }
}

class Konto extends Account {
  Konto(String id, this._api) : super(id: id, base: 'https://example.invalid/o/$id/', username: 'u', token: 't');
  final Api _api;
  @override
  Api get api => _api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  IncStore store(TestApi api) => IncStore(TestKonto(api));
  setUp(() {
    glockenKonten.clear();
    ungelesenJeKonto.value = const {};
  });

  group('Anzahl', () {
    test('Neuer Server: Anzahl bekannt, Hinweise erscheinen nur noch an der Glocke', () async {
      final api = AbfrageApi({'hinweise': antwort([], ungelesen: 4)}), g = Glocke.von(store(api));
      await g.laden();
      expect(g.ungelesen, 4);
      expect(api.abfragen.single, {'anzahl': '0'});
      expect(glockenKonten, {'k'});
    });

    test('Älterer Server: keine Glocke, Hinweise bleiben Meldungen', () async {
      for (final status in [404, 501]) {
        final api = TestApi({'hinweise': antwort([], ungelesen: 4)}), g = Glocke.von(store(api));
        await g.laden();
        api.antworten['hinweise'] = ApiError('x', status);
        await g.laden();
        expect(g.da, isFalse);
        expect(glockenKonten, isEmpty);
      }
    });

    test('Ohne Netz bleibt der letzte Stand', () async {
      final api = TestApi({'hinweise': antwort([], ungelesen: 4)}), g = Glocke.von(store(api));
      await g.laden();
      api.antworten['hinweise'] = ApiError('Keine Verbindung zum Server');
      await g.laden();
      expect(g.ungelesen, 4);
    });
  });

  test('Nicht Dringendes gehört an die Glocke, Alarme und Meldungen aus dem Einsatz nie', () {
    String tag(String art, {String titel = 'T'}) => pushSchluessel(pushDaten({'art': art, 'mandant': 'sw', 'stufe': 'Normal', 'titel': titel, 'text': 'x'}), 'n1');
    for (final a in ['massnahme', 'terminumfrage', 'stellvertretung', 'sitzung', 'mitteilung', 'schicht', 'fahrzeug', 'material', 'dokument', 'ausbildung', 'budget', 'notfallkontakte', 'sicherheitsmeldung', 'bereitschaft', 'einrichtung', 'benachrichtigungen']) {
      expect(istGlocke(tag(a)), isTrue, reason: a);
    }
    expect(istGlocke(tag('fahrzeug', titel: 'Fahrzeug: Reservation freigegeben')), isTrue);
    for (final a in ['alarm', 'nachricht', 'auftrag', 'sos', 'totmann', 'rueckzug', 'raeumung', 'ende', 'test', 'nachsorge', 'nachsorge_anfrage', 'vorwarnung', 'verfuegbarkeit', 'unwetter', 'abloesung']) {
      expect(istGlocke(tag(a)), isFalse, reason: a);
    }
    expect(istGlocke(null), isFalse);
  });

  group('Ziel', () {
    Widget? seite(Map<String, dynamic> x, IncStore s) => switch (hinweisziel(x)) { AppZiel(:final seite) => seite(s), _ => null };
    test('öffnet die Seite der App, wo es eine gibt', () {
      final s = store(TestApi({}));
      expect(seite(hinweis(h1, 'massnahme', 'a', ziel: 'meine-massnahmen'), s), isA<MassnahmenSeite>());
      expect(seite(hinweis(h1, 'terminumfrage', 'a', ziel: 'meine-terminumfragen/$h2'), s), isA<TerminumfragenSeite>());
      expect(seite(hinweis(h1, 'stellvertretung', 'a', ziel: 'stellvertretung'), s), isA<StellvertretungSeite>());
      expect(seite(hinweis(h1, 'mitteilung', 'a', ziel: 'mitteilungen'), s), isA<MitteilungenSeite>());
      expect(seite(hinweis(h1, 'schicht', 'a', ziel: 'uebersicht'), s), isA<MeineSchichtenSeite>());
      expect(seite(hinweis(h1, 'fahrzeug', 'a', schluessel: 'fahrzeug_reservation_ja', ziel: 'fahrzeuge/x'), s), isA<ReservationenSeite>());
    });

    test('sonst die Seite des Servers, ohne Ziel nichts', () {
      expect((hinweisziel(hinweis(h1, 'fahrzeug', 'a', schluessel: 'fahrzeug_schaden', ziel: 'schaeden/$h2')) as WebZiel).seite, 'schaeden/$h2');
      expect((hinweisziel(hinweis(h1, 'terminumfrage', 'Termin steht fest', ziel: 'uebersicht')) as WebZiel).seite, 'uebersicht');
      expect((hinweisziel(hinweis(h1, 'sitzung', 'a', schluessel: 'sitzung_freigabe', ziel: 'sitzungen/$h2')) as WebZiel).seite, 'sitzungen/$h2');
      expect(hinweisziel(hinweis(h1, 'budget', 'a')), isNull);
    });
  });

  test('Übersetzt werden nur feste Texte, nie Inhalte', () {
    I18n.setDict(jsonDecode(File('assets/i18n/fr.json').readAsStringSync()) as Map<String, dynamic>, 'fr');
    addTearDown(() => I18n.setDict({}, 'de'));
    final x = hinweis(h1, 'material', 'Material: Rückgabe fällig', text: 'Material', schluessel: 'material_rueckgabe');
    expect(hinweisText(x, 'titel'), isNot('Material: Rückgabe fällig'));
    expect(hinweisText(x, 'text'), 'Material');
    final u = {'text': '«Nachtübung»: bitte bis 20.04.2099 18:00 antworten.', 'textSchluessel': 'terminumfrage_text', 'werte': {'titel': 'Nachtübung', 'bis': '20.04.2099 18:00'}};
    expect(hinweisText(u, 'text'), allOf(contains('Nachtübung'), contains('20.04.2099 18:00'), isNot(contains('bitte'))));
    expect(hinweisText({'titel': 'Ausbildung', 'text': 'Boot: gültig bis 31.12.2026', 'textSchluessel': 'ausbildung_bis', 'werte': {'name': 'Boot', 'datum': '31.12.2026'}}, 'text'), allOf(contains('Boot'), contains('31.12.2026'), isNot(contains('gültig'))));
  });

  test('Texte zu Sitzungen stehen in jedem Wörterbuch', () {
    for (final sprache in ['en', 'fr', 'it']) {
      final d = jsonDecode(File('assets/i18n/$sprache.json').readAsStringSync()) as Map<String, dynamic>;
      for (final text in [
        'Einladung zu einer Sitzung', 'Eine Sitzung ist verschoben', 'Ein Protokoll ist freigegeben', 'Ein Protokoll wird korrigiert', //
        'Neue Person in einer Sitzungsart', 'Du findest alles unter «Sitzungen».', 'Sitzungen', 'Aus einer Sitzung',
      ]) {
        expect(d[text], isNotNull, reason: '$sprache: $text');
      }
    }
  });

  test('Tage heissen heute, gestern oder wie das Datum', () {
    expect(tagTitel(DateTime(2026, 12, 20, 0, 1), jetzt), 'Heute');
    expect(tagTitel(DateTime(2026, 12, 19, 23, 59), jetzt), 'Gestern');
    expect(tagTitel(DateTime(2026, 12, 1), jetzt), '01.12.2026');
  });

  group('Liste', () {
    Future<IncStore> seite(WidgetTester t, TestApi api) async {
      await hoch(t);
      final s = store(api);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: BenachrichtigungenSeite(s: s, uhr: () => jetzt)));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('nach Tagen; Öffnen allein liest nichts, Antippen schon', (t) async {
      final api = TestApi({
        'hinweise': antwort([hinweis(h1, 'budget', 'Gesuch abgelehnt'), hinweis(h2, 'budget', 'Alt', zeit: DateTime(2026, 12, 19, 9), gelesen: true)]),
        'hinweise/gelesen': {'ungelesen': 0},
      });
      final s = await seite(t, api);
      expect(find.text('Heute'), findsOneWidget);
      expect(find.text('Gestern'), findsOneWidget);
      expect(find.text('08:05'), findsOneWidget);
      expect(find.text('Ungelesen (1)'), findsOneWidget);
      expect(api.aufrufe.where((a) => a.$1 == 'hinweise/gelesen'), isEmpty);
      await t.tap(find.text('Gesuch abgelehnt'));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$1, 'hinweise/gelesen');
      expect(api.aufrufe.last.$2, {'ids': [h1]});
      expect(Glocke.von(s).ungelesen, 0);
      expect(find.text('Ungelesen (0)'), findsOneWidget);
      await t.tap(find.text('Alt'));
      await t.pumpAndSettle();
      expect(api.aufrufe.where((a) => a.$1 == 'hinweise/gelesen'), hasLength(1));
    });

    testWidgets('ohne Netz bleibt der Eintrag ungelesen', (t) async {
      final s = await seite(t, TestApi({'hinweise': antwort([hinweis(h1, 'budget', 'Gesuch abgelehnt')]), 'hinweise/gelesen': ApiError('Keine Verbindung zum Server')}));
      await t.tap(find.text('Gesuch abgelehnt'));
      await t.pumpAndSettle();
      expect(Glocke.von(s).ungelesen, 1);
      expect(t.widget<Text>(find.text('Gesuch abgelehnt')).style?.fontWeight, FontWeight.bold);
    });

    testWidgets('Filter, ältere und «Alle als gelesen»', (t) async {
      final alt = hinweis(h1, 'budget', 'Erster'), api = AbfrageApi({'hinweise': antwort([alt], weitere: true), 'hinweise/gelesen': {'ungelesen': 0}});
      await seite(t, api);
      api.antworten['hinweise'] = antwort([hinweis(h3, 'budget', 'Zweiter')]);
      await t.tap(find.text('Ältere anzeigen'));
      await t.pumpAndSettle();
      expect(api.abfragen.last, {'vor': alt['erstellt']});
      expect(find.text('Erster'), findsOneWidget);
      expect(find.text('Zweiter'), findsOneWidget);
      expect(find.text('Ältere anzeigen'), findsNothing);
      await t.tap(find.textContaining('Ungelesen ('));
      await t.pumpAndSettle();
      expect(api.abfragen.last, {'ungelesen': '1'});
      api.antworten['hinweise'] = antwort([]);
      await t.tap(find.text('Alle als gelesen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.where((a) => a.$1 == 'hinweise/gelesen').single.$2, {'alle': true});
      expect(find.text('Du hast alles gelesen.'), findsOneWidget);
    });

    testWidgets('lädt bei einem neuen Hinweis neu und nennt Fehler', (t) async {
      final api = TestApi({'hinweise': antwort([])});
      await seite(t, api);
      expect(find.text('Zurzeit gibt es keine Benachrichtigungen.'), findsOneWidget);
      api.antworten['hinweise'] = antwort([hinweis(h1, 'budget', 'Neu')]);
      benachrichtigungStand.value++;
      await t.pumpAndSettle();
      expect(find.text('Neu'), findsOneWidget);
      api.antworten['hinweise'] = ApiError('Keine Verbindung zum Server');
      benachrichtigungStand.value++;
      await t.pumpAndSettle();
      expect(find.text('Erneut versuchen'), findsOneWidget);
      expect(find.text('Neu'), findsOneWidget);
    });
  });

  group('Push-Wahl', () {
    Map<String, dynamic> wahl(String b, bool push, {bool aenderbar = true, bool verwaltung = false}) => {'bereich': b, 'push': push, 'aenderbar': aenderbar, 'verwaltung': verwaltung};
    Future<void> zeigen(WidgetTester t, TestApi api) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: PushWahl(api: api)))));
      await t.pumpAndSettle();
    }

    testWidgets('je Bereich; Gesperrtes lässt sich nicht ändern, Unbekanntes fehlt', (t) async {
      final api = TestApi({'hinweise/push': {'bereiche': [wahl('mitteilungen', true, aenderbar: false), wahl('budget', false), wahl('sitzungen', true), wahl('bereitschaft', false, verwaltung: true), wahl('kuenftig', true)]}});
      await zeigen(t, api);
      expect(find.byType(SwitchListTile), findsNWidgets(4));
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('push-sitzungen'))).onChanged, isNotNull);
      expect(find.text('Aufgaben in der Verwaltung'), findsOneWidget);
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('push-mitteilungen'))).onChanged, isNull);
      api.antworten['hinweise/push'] = {'bereiche': [wahl('budget', true)]};
      await t.tap(find.text('Budget und Spesen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$1, 'hinweise/push');
      expect(api.aufrufe.last.$2, {'bereich': 'budget', 'push': true});
      expect(t.widget<SwitchListTile>(find.byKey(const ValueKey('push-budget'))).value, isTrue);
      expect(find.text('Aufgaben in der Verwaltung'), findsNothing);
    });

    testWidgets('älterer Server: Schalter der Mitteilungen; ohne Netz nichts', (t) async {
      await zeigen(t, TestApi({'hinweise/push': ApiError('x', 404), 'news/meldung': {'eingeschaltet': true, 'abschaltenErlaubt': true}}));
      expect(find.text('Bei neuen Mitteilungen eine Meldung erhalten'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await zeigen(t, TestApi({'hinweise/push': ApiError('Keine Verbindung zum Server')}));
      expect(find.byType(SwitchListTile), findsNothing);
    });
  });

  Future<IncStore> menue(WidgetTester t, {int? ungelesen, double breite = 360}) async {
    t.view.physicalSize = Size(breite, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = store(TestApi({}));
    s.me = {'name': 'Anna Muster', 'my_runs': 'own', 'perms': ['users']};
    s.st = <String, dynamic>{};
    Glocke.von(s).setzen(ungelesen);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(width: breite * .92, child: IncMenu(s: s, map: KarteAttrappe(), openPrefs: () {}, plsPick: (_, {res}) async {})))));
    await t.pump();
    return s;
  }

  group('Menü', () {
    testWidgets('Glocke mit Anzahl in der Kopfzeile, auch auf schmalen Handys', (t) async {
      for (final b in <double>[320, 360, 800]) {
        await menue(t, ungelesen: 120, breite: b);
        expect(find.byTooltip('Benachrichtigungen, 120 ungelesen'), findsOneWidget);
        expect(find.text('99+'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    });

    testWidgets('ohne Ungelesene keine Zahl, bei einem älteren Server keine Glocke', (t) async {
      final s = await menue(t, ungelesen: 0);
      expect(find.byTooltip('Benachrichtigungen'), findsOneWidget);
      expect(find.text('0'), findsNothing);
      Glocke.von(s).setzen(null);
      await t.pump();
      expect(find.byKey(const Key('glocke')), findsNothing);
    });
  });

  group('Andere Konten', () {
    Future<void> laden(List<Account> l, {String? ohne, Duration abstand = Duration.zero}) => ungelesenLaden(ohne: ohne, abstand: abstand, konten: () async => l);

    test('fragt nur aktive, angemeldete Konten, das offene nicht; ohne Netz bleibt der letzte Stand', () async {
      final a = AbfrageApi({'hinweise': antwort([], ungelesen: 2)}), b = AbfrageApi({'hinweise': antwort([], ungelesen: 5)});
      final aus = AbfrageApi({}), ab = AbfrageApi({}), offen = AbfrageApi({});
      final l = [Konto('a', a), Konto('b', b), Konto('aus', aus)..active = false, Konto('ab', ab)..loggedOut = true, Konto('offen', offen)];
      ungelesenJeKonto.value = {'offen': 1, 'entfernt': 9};
      await laden(l, ohne: 'offen');
      expect(ungelesenJeKonto.value, {'offen': 1, 'a': 2, 'b': 5});
      expect([...aus.abfragen, ...ab.abfragen, ...offen.abfragen], isEmpty);
      a.antworten['hinweise'] = ApiError('Keine Verbindung zum Server');
      b.antworten['hinweise'] = ApiError('x', 404);
      await laden(l, ohne: 'offen');
      expect(ungelesenJeKonto.value, {'offen': 1, 'a': 2});
      await laden(l, ohne: 'offen', abstand: const Duration(minutes: 1));
      expect(a.abfragen, hasLength(2), reason: 'nicht öfter als nötig');
    });

    test('Ungelesenes im offenen Konto zählt nicht als anderswo', () {
      ungelesenJeKonto.value = {'k': 3, 'a': 0};
      expect(ungelesenAnderswo('k'), isFalse);
      ungelesenSetzen('a', 1);
      expect(ungelesenAnderswo('k'), isTrue);
    });

    testWidgets('Punkt am Wechselsymbol im Menü', (t) async {
      await menue(t, ungelesen: 3);
      bool punkt() => t.widget<Badge>(find.byKey(const Key('wechsel-punkt'))).isLabelVisible;
      expect(punkt(), isFalse);
      ungelesenSetzen('a', 1);
      await t.pump();
      expect(punkt(), isTrue);
      expect(find.byTooltip('Konten / Server wechseln: Ungelesenes in einer anderen Organisation'), findsOneWidget);
    });

    testWidgets('Kontenliste nennt die Anzahl und öffnet die Liste', (t) async {
      var n = 0;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: UngeleseneZeile(konto: 'a', tippen: () => n++))));
      expect(find.byType(Icon), findsNothing);
      ungelesenSetzen('a', 4);
      await t.pump();
      await t.tap(find.text('Benachrichtigungen, 4 ungelesen'));
      expect(n, 1);
    });
  });

  testWidgets('Zahl am Menü: höchstens 99+', (t) async {
    await t.pumpWidget(const MaterialApp(home: Column(children: [MZahl(99), MZahl(100, farbe: glockenBlau, rand: true)])));
    expect(find.text('99'), findsOneWidget);
    expect(find.text('99+'), findsOneWidget);
  });

  group('Brücke', () {
    final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'benachrichtigungen-test')).text;

    test('übersetzt Liste, Gelesen und Wahl', () async {
      final anfragen = <(String, String, String)>[];
      final client = MockClient((r) async {
        anfragen.add((r.method, '${r.url}'.replaceFirst('https://example.invalid/api/t/dev/ich/benachrichtigungen', ''), r.body));
        final Object a = r.url.path.endsWith('/push') ? [{'bereich': 'budget', 'push': true, 'aenderbar': true, 'verwaltung': false}] : antwort([], ungelesen: 1);
        return http.Response(jsonEncode(a), 200);
      });
      await http.runWithClient(() async {
        final api = Api('https://example.invalid/', token);
        expect((await api.call('hinweise', query: {'anzahl': '0'}))['ungelesen'], 1);
        await api.call('hinweise', query: {'ungelesen': '1', 'vor': '2026-12-20T08:05:00+00:00'});
        await api.call('hinweise/gelesen', body: {'ids': [h1]});
        await api.call('hinweise/gelesen', body: {'alle': true});
        expect((await api.call('hinweise/push'))['bereiche'], hasLength(1));
        await api.call('hinweise/push', body: {'bereich': 'budget', 'push': true});
        expect(anfragen, [
          ('GET', '?anzahl=0', ''),
          ('GET', '?ungelesen=true&vor=2026-12-20T08%3A05%3A00%2B00%3A00', ''),
          ('POST', '/gelesen', jsonEncode({'ids': [h1], 'alle': false})),
          ('POST', '/gelesen', jsonEncode({'ids': <String>[], 'alle': true})),
          ('GET', '/push', ''),
          ('PUT', '/push', jsonEncode({'bereich': 'budget', 'push': true})),
        ]);
      }, () => client);
    });

    test('Ziele bleiben auf dem Server der Organisation', () {
      final b = Bruecke.fuer('https://example.invalid/', token)!;
      expect(b.webPfad('ziel.html#schaeden/$h1'), 'o/dev/schaeden/$h1');
      expect(b.webPfad('ziel.html#dokumente?eintrag=$h1'), 'o/dev/dokumente?eintrag=$h1');
      expect(b.webPfad('ziel.html#/konto/notfallkontakte'), 'konto/notfallkontakte');
      expect(b.webPfad('ziel.html#//fremd.example'), 'fremd.example');
      expect(b.webPfad('admin.html#meine'), 'o/dev/meine-einsaetze');
    });
  });
}
