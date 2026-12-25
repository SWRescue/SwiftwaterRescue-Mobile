// Schichten einer Planung und «Meine Schichten»: Anzeige, Aufrufe, Stand ohne Netz und Meldungen
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/i18n.dart' show I18n;
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/schichten.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart';

import 'karte_attrappe.dart';

const plan = '0193f2a0-1111-7abc-8def-0123456789ab', s1 = '0193f2a0-2222-7abc-8def-0123456789ab', s2 = '0193f2a0-3333-7abc-8def-0123456789ab';
const p1 = '0193f2a0-4444-7abc-8def-0123456789ab', p2 = '0193f2a0-5555-7abc-8def-0123456789ab';
final jetzt = DateTime(2026, 12, 26, 7);
String iso(int stunde, [int tag = 26]) => DateTime(2026, 12, tag, stunde).toUtc().toIso8601String();

class TestApi extends Api {
  TestApi(this.antworten) : super('https://example.invalid/o/sw/');
  final Map<String, Object> antworten;
  final aufrufe = <(String, Map<String, dynamic>?)>[];
  @override
  bool get neu => true;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add((route, body));
    final a = antworten[route];
    return a is Map<String, dynamic> ? a : throw a ?? ApiError('nicht erwartet: $route', 500);
  }
}

class TestKonto extends Account {
  TestKonto(this._api) : super(id: 'k', base: 'https://example.invalid/o/sw/', username: 'u', token: 't');
  final Api _api;
  @override
  Api get api => _api;
}

class _Speicher implements AusgangSpeicher {
  final werte = <String, String>{};
  @override
  Future<String?> lesen(String k) async => werte[k];
  @override
  Future<void> schreiben(String k, String? v) async => v == null ? werte.remove(k) : werte[k] = v;
}

Map<String, dynamic> dienst({String stand = 'fest', Object? da}) => {
      'planungId': plan, 'titel': 'Absuche Aare', 'schichtId': s1, 'schicht': 'Frühschicht', 'von': iso(8), 'bis': iso(12), 'posten': 'Bootsführer', 'stand': stand,
      'treffpunkt': 'Werkhof', 'bemerkung': null, 'funk': 'Kanal 3', 'abbruch': 'Gewitter', 'auftrag': 'Ufer absuchen', 'eingetroffen': da, 'einsatzId': null,
      'auftraege': [{'id': p2, 'titel': 'Ufer absuchen', 'bemerkung': 'zu zweit', 'abschnittId': p1}],
      'abschnitte': [{'id': p1, 'name': 'Abschnitt A', 'linie': [[47.0, 7.5], [47.01, 7.51]], 'laengeMeter': 1350, 'seite': 'links', 'bemerkung': null}],
      'karte': [{'id': p2, 'name': 'Einstieg', 'form': 'Punkt', 'punkte': [[47.0, 7.5]], 'farbe': '#ff0000', 'symbol': null},
        {'id': s2, 'name': 'Zone', 'form': 'Bereich', 'punkte': [[47.0, 7.5], [47.01, 7.5], [47.01, 7.51]], 'farbe': null, 'symbol': null}],
      'plan': [{'name': 'Bootsführer', 'personen': ['Anna Muster', 'Beat Beispiel']}],
      'unterlagen': [{'art': 'dokument', 'id': p1, 'titel': 'Merkblatt'}],
    };

Map<String, dynamic> schicht(String id, {String? stand, String? posten, String? antwort, int? platz, bool offen = true}) => {
      'id': id, 'name': id == s1 ? 'Früh' : 'Spät', 'von': iso(8), 'bis': iso(12), 'offen': offen, 'warnungen': <String>[], 'rueckmeldung': antwort, 'bemerkung': null, 'postenId': posten, 'stand': stand, 'wartelistenplatz': platz,
      'posten': [
        {'id': p1, 'name': 'Boot', 'ausbildung': null, 'frei': 2, 'sofortFest': false, 'sperre': null},
        {'id': p2, 'name': 'Ufer', 'ausbildung': null, 'frei': 0, 'sofortFest': false, 'sperre': null},
      ],
    };

Map<String, dynamic> schichten(List<Map<String, dynamic>> l, {bool mehrere = false, bool selbst = true, bool melden = true}) =>
    {'id': plan, 'titel': 'T', 'ort': null, 'darf': true, 'schluss': null, 'selbstAnmelden': selbst, 'rueckmelden': melden, 'mehrereSchichten': mehrere, 'leitung': [], 'schichten': l};

Future<void> hoch(WidgetTester t) async {
  t.view.physicalSize = const Size(1000, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Eintreffen ab zwei Stunden vorher bis zum Ende, nur fest eingeteilt', () {
    expect(eintreffenMoeglich(dienst(), DateTime(2026, 12, 26, 5, 59)), isFalse);
    expect(eintreffenMoeglich(dienst(), DateTime(2026, 12, 26, 6)), isTrue);
    expect(eintreffenMoeglich(dienst(), DateTime(2026, 12, 26, 12)), isFalse);
    expect(eintreffenMoeglich(dienst(stand: 'angefragt'), jetzt), isFalse);
    expect(eintreffenMoeglich(dienst(da: iso(7)), jetzt), isFalse);
    expect(schichtZeit(iso(8), iso(12)), 'Sa 26.12. 08:00 – 12:00');
    expect(schichtZeit(iso(22), iso(4, 27)), 'Sa 26.12. 22:00 – So 27.12. 04:00');
  });

  testWidgets('Meine Schichten: «Ich bin da» ist gross und meldet; der Plan zeigt Karte und Personen', (t) async {
    await hoch(t);
    final api = TestApi({'shift/mine': {'data': [dienst()]}, 'shift/arrived': {'ok': true}});
    await t.pumpWidget(MaterialApp(home: MeineSchichtenSeite(s: IncStore(TestKonto(api)), ablage: SchichtenAblage('k', speicher: _Speicher()), uhr: () => jetzt)));
    await t.pumpAndSettle();
    for (final x in ['Bootsführer', 'Werkhof', 'Kanal 3', 'Gewitter', 'Abschnitt A: Ufer absuchen – zu zweit']) {
      expect(find.text(x), findsOneWidget, reason: x);
    }
    final da = find.byKey(const ValueKey('da-$s1'));
    expect(t.getSize(da).height, greaterThanOrEqualTo(64));
    await t.tap(find.text('Einsatzplan ansehen'));
    await t.pump();
    expect(find.byType(PlanKarte), findsOneWidget);
    expect(find.text('Anna Muster, Beat Beispiel'), findsOneWidget);
    expect(find.text('Abschnitt A: 1.4 km, linkes Ufer'), findsOneWidget);
    await t.tap(da);
    await t.pump();
    expect(api.aufrufe.firstWhere((a) => a.$1 == 'shift/arrived').$2, {'id': plan, 'schichtId': s1, 'da': true});
  });

  testWidgets('Meine Schichten: bestätigen, absagen erst nach Rückfrage', (t) async {
    await hoch(t);
    final api = TestApi({'shift/mine': {'data': [dienst(stand: 'angefragt')]}, 'shift/confirm': {'ok': true}});
    await t.pumpWidget(MaterialApp(home: MeineSchichtenSeite(s: IncStore(TestKonto(api)), ablage: SchichtenAblage('k', speicher: _Speicher()), uhr: () => jetzt)));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('da-$s1')), findsNothing);
    await t.tap(find.byKey(const ValueKey('nein-$s1')));
    await t.pumpAndSettle();
    await t.tap(find.text('Zurück'));
    await t.pumpAndSettle();
    expect(api.aufrufe.where((a) => a.$1 == 'shift/confirm'), isEmpty);
    await t.tap(find.byKey(const ValueKey('ja-$s1')));
    await t.pumpAndSettle();
    expect(api.aufrufe.where((a) => a.$1 == 'shift/confirm').single.$2, {'id': plan, 'schichtId': s1, 'ja': true});
  });

  testWidgets('Ohne Netz gilt der letzte Stand mit Zeitangabe, vergangene Schichten fehlen', (t) async {
    await hoch(t);
    final ablage = SchichtenAblage('k', speicher: _Speicher());
    await ablage.merken([dienst(), {...dienst(), 'schichtId': s2, 'von': iso(1), 'bis': iso(5)}], DateTime(2026, 12, 25, 18, 30));
    final api = TestApi({'shift/mine': ApiError('Keine Verbindung')});
    await t.pumpWidget(MaterialApp(home: MeineSchichtenSeite(s: IncStore(TestKonto(api)), ablage: ablage, uhr: () => jetzt)));
    await t.pumpAndSettle();
    expect(find.text('Keine Verbindung. Stand: Fr 25.12. 18:30'), findsOneWidget);
    expect(find.byKey(const ValueKey('dienst-$s1')), findsOneWidget);
    expect(find.byKey(const ValueKey('dienst-$s2')), findsNothing);
  });

  testWidgets('Fehler des Servers zeigt keinen alten Stand', (t) async {
    final ablage = SchichtenAblage('k', speicher: _Speicher());
    await ablage.merken([dienst()], jetzt);
    await t.pumpWidget(MaterialApp(home: MeineSchichtenSeite(s: IncStore(TestKonto(TestApi({'shift/mine': ApiError('Kein Zugriff', 403)}))), ablage: ablage, uhr: () => jetzt)));
    await t.pumpAndSettle();
    expect(find.text('Kein Zugriff'), findsOneWidget);
    expect(find.byKey(const ValueKey('dienst-$s1')), findsNothing);
  });

  testWidgets('Schichten: anmelden, volle Posten auf die Warteliste, wechseln und abmelden', (t) async {
    await hoch(t);
    final api = TestApi({'shift/plan': schichten([schicht(s1)]), 'shift/signup': schichten([schicht(s1, stand: 'angemeldet', posten: p1), schicht(s2)])});
    await t.pumpWidget(MaterialApp(home: SchichtenSeite(s: IncStore(TestKonto(api)), planungId: plan, titel: 'Absuche')));
    await t.pumpAndSettle();
    expect(find.text('Freie Plätze: 2'), findsOneWidget);
    expect(find.text('voll'), findsOneWidget);
    expect(find.text('Warteliste'), findsOneWidget);
    await t.tap(find.text('Anmelden'));
    await t.pumpAndSettle();
    expect(api.aufrufe.last.$2, {'id': plan, 'schichtId': s1, 'postenId': p1});
    expect(find.text('✓ Du bist angemeldet'), findsOneWidget);
    // nur eine Schicht erlaubt: in der zweiten Schicht kein Knopf
    expect(find.descendant(of: find.byKey(const ValueKey('schicht-$s2')), matching: find.text('Anmelden')), findsNothing);
    await t.tap(find.text('Abmelden'));
    await t.pumpAndSettle();
    expect(api.aufrufe.last.$2, {'id': plan, 'schichtId': s1, 'postenId': null});
  });

  testWidgets('Schichten: Wartelistenplatz, Rückmeldung geben und zurücknehmen', (t) async {
    await hoch(t);
    final api = TestApi({'shift/plan': schichten([schicht(s1, stand: 'warteliste', posten: p2, platz: 3), schicht(s2, antwort: 'kann')]), 'shift/reply': schichten([schicht(s2)])});
    await t.pumpWidget(MaterialApp(home: SchichtenSeite(s: IncStore(TestKonto(api)), planungId: plan, titel: 'Absuche')));
    await t.pumpAndSettle();
    expect(find.text('Warteliste, Platz 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('kann-$s1')), findsNothing, reason: 'schon dabei');
    await t.tap(find.byKey(const ValueKey('kann-$s2')));
    await t.pumpAndSettle();
    expect(api.aufrufe.last.$2, {'id': plan, 'schichtId': s2, 'wert': null, 'bemerkung': null});
    await t.tap(find.byKey(const ValueKey('notfalls-$s2')));
    await t.pumpAndSettle();
    expect(api.aufrufe.last.$2, {'id': plan, 'schichtId': s2, 'wert': 'notfalls', 'bemerkung': null});
  });

  testWidgets('Auf Englisch heisst «Anmelden» bei einer Schicht nicht «Log in»', (t) async {
    await hoch(t);
    I18n.setDict(jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map<String, dynamic>, 'en');
    addTearDown(() => I18n.setDict({}, 'de'));
    await t.pumpWidget(MaterialApp(home: SchichtenSeite(s: IncStore(TestKonto(TestApi({'shift/plan': schichten([schicht(s1)])}))), planungId: plan, titel: 'Absuche')));
    await t.pumpAndSettle();
    expect(find.text('Sign up'), findsOneWidget);
    expect(find.text('Boot'), findsOneWidget, reason: 'Inhalte der Leitung bleiben');
  });

  testWidgets('Ein Alarm schliesst die Seite samt offenem Dialog', (t) async {
    await hoch(t);
    final s = _Store(TestKonto(TestApi({'shift/mine': {'data': [dienst()]}})));
    await t.pumpWidget(const MaterialApp(home: Text('Karte')));
    t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute(builder: (_) => MeineSchichtenSeite(s: s, ablage: SchichtenAblage('k', speicher: _Speicher()), uhr: () => jetzt)));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('nein-$s1')));
    await t.pumpAndSettle();
    expect(find.text('Wirklich absagen?'), findsOneWidget);
    s.alarm = AlarmItem('Alarm', '', 'i:1', 'crit');
    s.melden();
    await t.pumpAndSettle();
    expect(find.text('Karte'), findsOneWidget);
    expect(find.text('Wirklich absagen?'), findsNothing);
  });

  group('Menü', () {
    Future<void> menue(WidgetTester t, Map<String, dynamic> st, {Object? module}) async {
      await hoch(t);
      final s = IncStore(TestKonto(TestApi({})))
        ..me = {'name': 'A', 'module': module, 'kinds': <dynamic>[]}
        ..st = {'incident': null, ...st};
      await t.pumpWidget(MaterialApp(home: IncMenu(s: s, map: KarteAttrappe(), openPrefs: () {}, plsPick: (_, {res}) async {})));
      await t.pump();
    }

    final eintrag = {'id': 5, 'guid': plan, 'title': 'Absuche', 'at': 1798272000, 'end': null, 'su': {'may': 1, 'open': 1, 'yes': 0, 'no': 0}};
    final st = {
      'ex_sched': [{...eintrag, 'shifts': 3}, {...eintrag, 'id': 6, 'title': 'Alt', 'shifts': 0, 'cancelled': 1}],
      'ex_led': [{'id': 7, 'title': 'Später', 'sec': 1, 'at': null}],
      'ex_plans': <dynamic>[],
    };

    testWidgets('mit Schichten keine einfache Anmeldung, Abgesagte ohne Anmeldung, Geleitete ohne Startknopf', (t) async {
      await menue(t, st);
      expect(find.text('Schichten ansehen'), findsOneWidget);
      expect(find.text('Ich nehme teil'), findsNothing);
      expect(find.text('Abgesagt'), findsOneWidget);
      expect(find.textContaining('Später · Sekundäreinsatz, ohne Alarm · Datum noch offen'), findsOneWidget);
      expect(find.text('Starten'), findsNothing);
      expect(find.text('Meine Schichten'), findsOneWidget);
    });

    testWidgets('ohne das Modul «Planungen» fehlen Übungsplan und Schichten', (t) async {
      await menue(t, st, module: ['material']);
      expect(find.text('Schichten ansehen'), findsNothing);
      expect(find.text('Meine Schichten'), findsNothing);
      expect(find.text('Reservationen'), findsOneWidget);
    });
  });

  test('Meldung einer Schicht führt zu «Meine Schichten»', () {
    expect(istSchicht('schicht'), isTrue);
    expect(istSchicht('schicht:m1'), isTrue);
    expect(istSchicht('i:5'), isFalse);
    expect(istSchicht(null), isFalse);
  });
}

class _Store extends IncStore {
  _Store(super.acc);
  void melden() => notifyListeners();
}
