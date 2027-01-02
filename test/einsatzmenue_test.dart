// Gliederung des Einsatzmenüs (SWRescue/SwiftwaterRescue#352): Reiter, Zeilen, Statuswahl
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/benachrichtigungen.dart';
import 'package:swiftwater_rescue/inc/einsatzmenue.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';

class _Api extends Api {
  _Api() : super('https://example.invalid/');
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async => {'ok': true};
}

class _Konto extends Account {
  _Konto() : super(id: 'demo', base: 'https://example.invalid/', username: 'demo', token: 'demo');
  final _api = _Api();
  @override
  Api get api => _api;
}

class _Store extends IncStore {
  _Store() : super(_Konto());
  @override
  Future<void> poll() async {}
}

class _Karte implements MapCtl {
  final offen = <String?>[];
  @override
  void openPanel(String? p, {int? msgTo, String? kontakt}) => offen.add(p);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

J st(String code) => {'code': code, 'name': 'Status $code', 'sys': code, 'color': '#16a34a', 'pick': 1};
final alle = [for (final c in ['travel', 'base', 'site', 'task', 'water', 'pause', 'relieved']) st(c)];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  group('Statuswahl', () {
    List<String> codes(List<J> l) => [for (final x in l) js(x['code'])];
    test('Zwei wahrscheinliche direkt, der Rest unter «Andere»', () {
      final w = statuswahl(alle[0], alle);
      expect(codes(w.direkt), ['site', 'base']);
      expect(codes(w.andere), ['task', 'water', 'pause', 'relieved']);
      expect(w.ausWasser, isNull);
    });
    test('Im Wasser: «Aus dem Wasser» hervorgehoben, dazu ein weiterer', () {
      final w = statuswahl(alle[4], alle);
      expect(w.ausWasser?['code'], 'site');
      expect(codes(w.direkt), ['task']);
      expect(codes(w.andere), isNot(contains('site')));
    });
    test('Ohne Status oder mit eigener Liste rücken die ersten nach', () {
      expect(codes(statuswahl(null, alle).direkt), ['travel', 'base']);
      final eigene = [st('a'), st('b'), st('c')];
      expect(codes(statuswahl(eigene[0], eigene).direkt), ['b', 'c']);
    });
    test('Ein automatischer Status lässt sich bestätigen', () {
      expect(codes(statuswahl(alle[2], alle).andere), isNot(contains('site')));
      expect(codes(statuswahl(alle[2], alle, automatisch: true).andere), contains('site'));
    });
  });

  group('Menü', () {
    late IncStore s;
    late _Karte karte;
    Future<void> zeige(WidgetTester t, {bool leitung = true, Size groesse = const Size(420, 1600), double schrift = 1}) async {
      t.view.physicalSize = groesse;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final k = {'id': 5, 'name': 'Einsatz', 'color': '#c62828', 'alarm': 'crit', 'sec': 0};
      karte = _Karte();
      s = _Store()
        ..me = {'id': 1, 'name': 'A', 'kinds': [k]}
        ..st = {
          'now': 1790000000,
          'incident': {'id': 7, 'message': 'Person im Wasser', 'kind_id': 5, 'kind': k, 'kind_name': 'Einsatz', 'aufgebot': {'all': 0}},
          'me': {'mode': 'direct', 'left_at': null},
          'can_manage': leitung,
          'features': {'res': 1, 'rd': 1, 'poi': 1, 'msg': 1},
          'participants': <J>[],
          'rescuees': [{'id': 3, 'rescued_at': null}],
          'log': <J>[],
          'kinds': [k],
        };
      await t.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(size: groesse, textScaler: TextScaler.linear(schrift)),
              child: Scaffold(body: IncMenu(s: s, map: karte, openPrefs: () {}, plsPick: (_, {res}) async {})))));
      await t.pump();
    }

    Future<void> tippe(WidgetTester t, String key) async {
      await t.ensureVisible(find.byKey(Key(key)));
      await t.tap(find.byKey(Key(key)));
      await t.pumpAndSettle();
    }

    testWidgets('Beim ersten Öffnen «Ich», danach der zuletzt gewählte Reiter', (t) async {
      await zeige(t);
      expect(find.byKey(const Key('einsatz-verlassen')), findsOneWidget);
      await tippe(t, 'reiter-lage');
      expect(find.byKey(const Key('einsatz-verlassen')), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: karte, openPrefs: () {}, plsPick: (_, {res}) async {}))));
      await t.pump();
      expect(find.byKey(const Key('zeile-res')), findsOneWidget);
    });

    testWidgets('Zeilen öffnen das Fenster der Karte, das Log eine Seite', (t) async {
      await zeige(t);
      await tippe(t, 'reiter-lage');
      expect(find.descendant(of: find.byKey(const Key('zeile-res')), matching: find.text('1')), findsOneWidget);
      await tippe(t, 'zeile-res');
      await tippe(t, 'reiter-werkzeuge');
      await tippe(t, 'zeile-rd');
      expect(karte.offen, ['res', 'rd']);
      await tippe(t, 'reiter-lage');
      await tippe(t, 'zeile-log');
      expect(find.widgetWithText(AppBar, 'Einsatzlog'), findsOneWidget);
    });

    testWidgets('«Leitung» nur mit Rechten; Beenden steht zuunterst', (t) async {
      await zeige(t, leitung: false);
      expect(find.byKey(const Key('reiter-leitung')), findsNothing);
      await zeige(t);
      await tippe(t, 'reiter-leitung');
      final unten = t.getTopLeft(find.byKey(const Key('einsatz-beenden'))).dy;
      for (final z in t.widgetList<MZeile>(find.byType(MZeile))) {
        expect(t.getTopLeft(find.byWidget(z)).dy, lessThanOrEqualTo(unten));
      }
    });

    testWidgets('Fehlende Fliessgeschwindigkeit: rote 1 an Zeile und Reitern, «Jetzt zu tun» führt hin', (t) async {
      await zeige(t);
      expect(reiterZahlen(s), (lage: 1, werkzeuge: 0, leitung: 0), reason: 'ohne Suchgebiet kein Hinweis');
      s.st!['can_flow'] = 1;
      (s.st!['features'] as Map)['area'] = 1;
      expect(reiterZahlen(s), (lage: 1, werkzeuge: 1, leitung: 1));
      expect(menueZahl(s), 2, reason: 'am Menüknopf zählt sie einmal');
      s.st!['can_manage'] = false;
      expect(menueZahl(s), 2, reason: 'ohne den Reiter «Leitung» steht sie unter «Werkzeuge»');
      s.st!['can_manage'] = true;
      await tippe(t, 'reiter-leitung');
      await tippe(t, 'jetzt-fliess');
      expect(find.descendant(of: find.byKey(const Key('reiter-werkzeuge')), matching: find.text('1')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('zeile-fliess')), matching: find.text('fehlt')), findsOneWidget);
      expect(find.text('Setzen & berechnen'), findsOneWidget);
      (s.st!['incident'] as Map)['flow_ms'] = 1.2;
      expect(reiterZahlen(s), (lage: 1, werkzeuge: 0, leitung: 0));
    });

    testWidgets('Im Einsatz stehen die Benachrichtigungen nur unter «⋯»', (t) async {
      await zeige(t);
      await tippe(t, 'menue-mehr');
      expect(find.textContaining('Benachrichtigungen'), findsNothing, reason: 'älterer Server');
      await t.tapAt(const Offset(5, 1500));
      await t.pumpAndSettle();
      Glocke.von(s).setzen(3);
      await t.pump();
      expect(find.byKey(const Key('glocke')), findsNothing);
      await tippe(t, 'menue-mehr');
      expect(find.text('Benachrichtigungen (3)'), findsOneWidget);
    });

    testWidgets('Schmal und mit grosser Schrift läuft nichts über', (t) async {
      await zeige(t, groesse: const Size(320, 1600), schrift: 1.6);
      for (final r in ['lage', 'werkzeuge', 'leitung', 'ich']) {
        await tippe(t, 'reiter-$r');
        expect(t.takeException(), isNull, reason: r);
      }
    });
  });
}
