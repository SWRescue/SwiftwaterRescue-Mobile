// Kartenknöpfe der Person (SWRescue/SwiftwaterRescue#352): Regeln, Seite zum Auswählen und Sortieren, Sprung ins Menü
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/kartenknoepfe.dart';
import 'package:swiftwater_rescue/inc/kartenknoepfe_regeln.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show Bruecke;
import 'package:swiftwater_rescue/neu/ids.dart';

class _Api extends Api {
  _Api() : super('https://example.invalid/');
  final gesendet = <J>[];
  J stand = {};
  bool netz = true;
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (!netz) throw ApiError('Keine Verbindung zum Server', 0);
    if (route == 'me/knoepfe') return {'knoepfe': stand};
    if (route != 'me/knoepfe/set') return {'ok': true};
    gesendet.add(body!);
    return {'wahl': {...body}..remove('geraet')};
  }
}

class _Konto extends Account {
  _Konto(this._api) : super(id: 'demo', base: 'https://example.invalid/', username: 'demo', token: 'demo');
  final _Api _api;
  @override
  Api get api => _api;
}

class _Store extends IncStore {
  _Store(_Api a) : super(_Konto(a));
  @override
  Future<void> poll() async {}
}

class _Karte implements MapCtl {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Regeln', () {
    const vorgabe = ['fotos', 'funk'];
    test('Gespeichert wird nur die Abweichung von der Vorgabe', () {
      var w = const Knopfwahl().umgeheftet(vorgabe, 'fotos').umgeheftet(vorgabe, 'log');
      expect([w.zusaetzlich, w.entfernt], [['log'], ['fotos']]);
      expect(w.wirksam(vorgabe), {'funk', 'log'});
      w = w.umgeheftet(vorgabe, 'fotos').umgeheftet(vorgabe, 'log');
      expect([...w.zusaetzlich, ...w.entfernt], isEmpty);
    });

    test('Eigene Reihenfolge, Neues am Schluss, unbekannte Codes bleiben', () {
      final w = Knopfwahl.aus({'zusaetzlich': ['assistent', 'log'], 'entfernt': <String>[], 'reihenfolge': ['log', 'assistent', 'fotos']});
      expect([for (final a in angeheftet(w, vorgabe)) a.code], ['log', 'fotos', 'funk']);
      final n = w.sortiert(['funk', 'log', 'fotos']);
      expect(n.reihenfolge, ['funk', 'log', 'fotos', 'assistent']);
      expect(n.zusaetzlich, ['assistent', 'log']);
    });

    test('Ohne eigene Reihenfolge gilt die des Menüs', () {
      expect([for (final a in angeheftet(const Knopfwahl(zusaetzlich: ['log']), vorgabe)) a.code], ['fotos', 'log', 'funk']);
    });

    test('Jeder Code kommt nur einmal vor', () {
      expect({for (final a in knopfarten) a.code}, hasLength(knopfarten.length));
    });

    test('Die Brücke übersetzt den Einsatztyp der Vorgabe', () {
      const typ = '0198c0de-0000-7000-8000-000000000001';
      final k = Bruecke.kartenknoepfeAlt({
        'vorgaben': [
          {'einsatztypId': typ, 'knoepfe': ['fotos']},
        ],
        'handy': {'zusaetzlich': ['log']},
        'computer': <String, dynamic>{},
      });
      expect(k['vorgaben'], {'${Ids.zahl(typ)}': ['fotos']});
      expect(Knopfwahl.aus(k['handy']).zusaetzlich, ['log']);
    });
  });

  group('Oberfläche', () {
    late _Api api;
    late IncStore s;
    void aufbauen({bool kennt = true}) {
      final k = {'id': 5, 'name': 'Einsatz', 'color': '#c62828', 'alarm': 'crit', 'sec': 0};
      api = _Api()
        ..stand = {
          'vorgaben': {'5': ['fotos', 'distanz']},
          'handy': {'zusaetzlich': ['log'], 'entfernt': <String>[], 'reihenfolge': <String>[]},
          'computer': <String, dynamic>{},
        };
      s = _Store(api)
        ..me = {'id': 1, 'name': 'A', 'kinds': [k], if (kennt) 'knoepfe': api.stand}
        ..st = {
          'now': 1790000000,
          'incident': {'id': 7, 'message': 'Person im Wasser', 'kind_id': 5, 'kind': k, 'kind_name': 'Einsatz', 'aufgebot': {'all': 0}},
          'me': {'mode': 'direct', 'left_at': null},
          'can_manage': true,
          'features': {'res': 1, 'rd': 1, 'poi': 1, 'msg': 1},
          'participants': <J>[],
          'rescuees': <J>[],
          'log': <J>[],
          'kinds': [k],
        };
    }

    void bild(WidgetTester t, Size g) {
      t.view.physicalSize = g;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
    }

    Future<void> seite(WidgetTester t, {Size groesse = const Size(400, 800)}) async {
      bild(t, groesse);
      aufbauen();
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => knoepfeAnpassen(c, s), child: const Text('auf')))));
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
    }

    Future<void> tippe(WidgetTester t, Key k) async {
      await t.ensureVisible(find.byKey(k));
      await t.tap(find.byKey(k));
      await t.pumpAndSettle();
    }

    List<String> folge(WidgetTester t) {
      final l = [
        for (final a in knopfarten)
          if (find.byKey(Key('griff-${a.code}')).evaluate().isNotEmpty) (a.code, t.getTopLeft(find.byKey(Key('griff-${a.code}'))).dy),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      return [for (final x in l) x.$1];
    }

    testWidgets('Sortieren mit Pfeil und Ziehen, Speichern sendet beides', (t) async {
      await seite(t);
      await t.tap(find.text('Sortieren (3)'));
      await t.pumpAndSettle();
      expect(folge(t), ['fotos', 'log', 'distanz']);
      expect(find.text('in diesem Einsatz nicht verfügbar'), findsOneWidget, reason: 'Fotos sind ausgeschaltet');
      await tippe(t, const Key('ab-fotos'));
      expect(folge(t), ['log', 'fotos', 'distanz']);
      final zug = await t.startGesture(t.getCenter(find.byKey(const Key('griff-distanz'))));
      await t.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 8; i++) {
        await zug.moveBy(const Offset(0, -20));
        await t.pump(const Duration(milliseconds: 50));
      }
      await zug.up();
      await t.pumpAndSettle();
      expect(folge(t), ['distanz', 'log', 'fotos']);
      await tippe(t, const Key('knoepfe-speichern'));
      expect(api.gesendet.single, {'geraet': 'handy', 'zusaetzlich': ['log'], 'entfernt': <String>[], 'reihenfolge': ['distanz', 'log', 'fotos']});
      expect(find.byType(KnoepfePage), findsNothing);
      expect(s.knopfwahl('handy').reihenfolge, ['distanz', 'log', 'fotos']);
    });

    testWidgets('Auswählen, «Zurück zur Vorgabe» und Abbrechen', (t) async {
      await seite(t);
      await t.tap(find.byKey(const Key('knopf-markierungen')));
      await t.pumpAndSettle();
      expect(find.text('Sortieren (4)'), findsOneWidget);
      await tippe(t, const Key('knoepfe-vorgabe'));
      expect(find.text('Sortieren (2)', skipOffstage: false), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(api.gesendet, isEmpty);
      expect(s.knopfwahl('handy').zusaetzlich, ['log']);
    });

    testWidgets('Scheitert das Speichern, bleibt die Seite offen; ohne Netz öffnet sie nicht', (t) async {
      await seite(t);
      api.netz = false;
      await tippe(t, const Key('knoepfe-speichern'));
      expect(find.byType(KnoepfePage), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      expect(find.byType(KnoepfePage), findsNothing);
      expect(s.knopfwahl('handy').zusaetzlich, ['log']);
    });

    testWidgets('Tablet speichert für den Computer; schmal und mit grosser Schrift läuft nichts über', (t) async {
      await seite(t, groesse: const Size(900, 1200));
      await tippe(t, const Key('knoepfe-speichern'));
      expect(api.gesendet.single['geraet'], 'computer');
      bild(t, const Size(320, 640));
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpAndSettle();
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('Sortieren (3)'), 100, scrollable: find.byType(Scrollable).first);
      await t.pumpAndSettle();
      await t.tap(find.text('Sortieren (3)'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });

    testWidgets('Ein Kartenknopf ohne Fenster öffnet das Menü bei seiner Zeile', (t) async {
      bild(t, const Size(400, 500));
      aufbauen();
      s.st!['features'] = {...jm(s.st!['features']), 'pub': 1};
      expect(knopfziele(s)['oeffentlich']?.menue, ('leitung', 'oeffentlich'));
      menueSprung(s, 'leitung', 'oeffentlich');
      await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: _Karte(), openPrefs: () {}, plsPick: (_, {res}) async {}))));
      await t.pumpAndSettle();
      final y = t.getTopLeft(find.byKey(const Key('zeile-oeffentlich'))).dy;
      expect(y, inInclusiveRange(0, 450));
    });

    testWidgets('Die Zeile im Menü fehlt auf einem Server ohne Kartenknöpfe', (t) async {
      bild(t, const Size(400, 1600));
      for (final kennt in [true, false]) {
        aufbauen(kennt: kennt);
        menueSprung(s, 'werkzeuge', '');
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: _Karte(), openPrefs: () {}, plsPick: (_, {res}) async {}))));
        await t.pump();
        expect(find.byKey(const Key('zeile-knoepfe')), kennt ? findsOneWidget : findsNothing);
      }
    });
  });
}
