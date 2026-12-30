// Einsatzort (SWRescue/SwiftwaterRescue#246): Regeln, Meldung im Standardformat, Brücke, Demo, Adressfeld, Startformular und Ändern
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/einsatzort.dart';
import 'package:swiftwater_rescue/inc/einsatzort_regeln.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/bruecke.dart' show adresssucheAlt, ortAlt, ortNeu;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

const typ = '0193f2a0-1111-7abc-8def-0123456789ab', einsatz = '0193f2a0-2222-7abc-8def-0123456789ab';
const a = LatLng(47.48, 8.21), nah = LatLng(47.481, 8.21), fern = LatLng(47.50, 8.21);

J vorschlag(String adr, {bool own = true, bool off = true, bool nr = true}) =>
    {'adr': adr, 'region': 'AG', 'nr': nr ? 1 : 0, 'lat': a.latitude, 'lon': a.longitude, 'off': off ? 1 : 0, 'own': own ? 1 : 0};
J suche({List<J> list = const [], J? p}) => {'p': p, 'list': list, 'reg': ['AG'], 'load': <String>[]};

/// Api mit wählbaren Antworten; Aufrufe werden gemerkt
class _Api extends Api {
  _Api() : super('https://example.invalid/');
  final aufrufe = <(String, J?)>[];
  final antworten = <String, FutureOr<J> Function(J body)>{};
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add((route, body));
    final f = antworten[route];
    return f == null ? {'ok': true} : await f(body ?? {});
  }

  J? inhalt(String route) => aufrufe.where((x) => x.$1 == route).lastOrNull?.$2;
  Iterable<String> get routen => aufrufe.map((x) => x.$1);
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

/// Karte, auf der man immer denselben Punkt antippt
class _Karte implements MapCtl {
  _Karte(this.punkt, this.ctx);
  final LatLng punkt;
  @override
  final BuildContext ctx;
  final hinweise = <String>[];
  @override
  Future<LatLng?> pickPoint(String hint) async {
    hinweise.add(hint);
    return punkt;
  }

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

http.Response json(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

/// Startet über die Brücke; funktionen: was der Server kennt
Future<List<http.Request>> starten(String sitzung, List<String> funktionen, J body) async {
  final anfragen = <http.Request>[];
  await http.runWithClient(() async {
    final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: sitzung)).text;
    final api = Api('https://example.invalid/', token);
    await api.call('start/options', query: {'kind': '${Ids.zahl(typ)}'}); // wie im Startformular, lädt die Einsatzkonfiguration
    await api.call('incident/start', body: {'kind_id': Ids.zahl(typ), 'message': 'M', 'invite_all': 1, ...body});
  }, () => MockClient((r) async {
        if (r.url.path.endsWith('/einsatzkonfiguration')) {
          return json({
            'funktionen': funktionen,
            'einsatztypen': [
              {'id': typ, 'name': 'Einsatz', 'aktiv': true},
            ],
          });
        }
        if (r.method == 'GET') return json({'gruppen': <J>[], 'personen': <J>[], 'alleErlaubt': true});
        anfragen.add(r);
        return json({'id': einsatz});
      }));
  return anfragen;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Regeln', () {
    test('Verschobener Punkt: Die Adresse bleibt nur in der Nähe', () {
      const o = Ort(adr: 'Demoweg 1', p: a, quelle: Ortsquelle.adresse, obj: 'Bootshaus');
      expect(o.mitPunkt(nah).adr, 'Demoweg 1');
      expect([o.mitPunkt(fern).adr, o.mitPunkt(fern).obj], ['', 'Bootshaus']);
      expect(const Ort(adr: 'Freitext').mitPunkt(fern).adr, 'Freitext', reason: 'ohne bisherigen Punkt gehört der Text dazu');
    });

    test('LS folgt dem Einsatzort, ausser sie liegt anderswo', () {
      expect(lsWahl(null, ort: true, bezug: false), LsWahl.ort);
      expect(lsWahl(null, ort: true, bezug: true), LsWahl.ohne);
      expect(lsWahl(LsWahl.eigen, ort: true, bezug: true), LsWahl.eigen);
      expect(lsWahl(null, ort: false, bezug: false), LsWahl.eigen);
      expect([lsFolgt(null, null), lsFolgt(a, a), lsFolgt(a, fern), lsFolgt(null, a), lsFolgt(a, null)], [true, true, false, false, false]);
      expect([neueLs(true, a, null), neueLs(true, a, a), neueLs(false, a, null), neueLs(true, null, a)], [a, null, null, null]);
    });

    test('Anzeige: Adresse, sonst Koordinaten, sonst Objekt; nichts doppelt', () {
      expect(ortText({'adr': 'Demoweg 1', 'lat': a.latitude, 'lon': a.longitude}, 'lv95'), 'Demoweg 1');
      expect(ortText({'adr': '', 'lat': a.latitude, 'lon': a.longitude}, 'none'), '47.48000, 8.21000');
      expect(ortZeile({'adr': '', 'obj': 'Bootshaus', 'zus': 'Tor 2'}, 'lv95'), 'Bootshaus, Tor 2');
      expect(ortZeile({'adr': 'Musterdorf, Demoweg 1', 'obj': 'Bootshaus', 'zus': 'Tor 2'}, 'lv95'), 'Musterdorf, Demoweg 1, Bootshaus, Tor 2');
      expect(ortZeile(null, 'lv95'), '');
    });

    test('Ohne jede Angabe gibt es keinen Einsatzort', () {
      expect(const Ort(adr: '  ').inhalt, isNull);
      expect(const Ort(obj: 'Bootshaus').inhalt, {'adr': '', 'lat': null, 'lon': null, 'obj': 'Bootshaus', 'zus': ''});
    });

    // Gleiche Fälle wie in der Web-App und auf dem Server
    test('Meldung im Standardformat', () {
      final zeit = DateTime(2026, 9, 2, 6, 55);
      String m(String? f, String gruppen, String adresse) => standardmeldung(f, zeit: zeit, typ: 'Flussrettung', gruppen: gruppen, adresse: adresse);
      expect(m(null, 'Boot, Taucher', 'Musterdorf, Demoweg 1'), '02.09.2026 06:55; Flussrettung; Boot, Taucher; Musterdorf, Demoweg 1;');
      expect(m('  ', '', ' '), '02.09.2026 06:55; Flussrettung;');
      expect(m('{Einsatztyp}, {Adresse}', '', ''), 'Flussrettung');
      expect(m('Alarm; Ort: {Adresse}; {Zeit}', '', ''), 'Alarm; 06:55');
      expect(m('{Adresse}', '', ''), '');
      expect(standardmeldung(null, typ: 'Übung'), 'Übung;');
      expect(standardmeldung('{Gruppen}', gruppen: 'x' * 600).length, 500);
    });
  });

  group('Brücke', () {
    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('Einsatzort'), unorderedEquals(['adresse', 'breite', 'laenge', 'objekt', 'zusatz']));
      expect(f('EinsatzStartenAnfrage'), containsAll(['plsBreite', 'plsLaenge', 'einsatzort']));
      for (final n in ['EinsatzLageDto', 'EinsatzKurzDto']) {
        expect(f(n), contains('einsatzort'), reason: n);
      }
      expect(f('EinsatztypDto'), contains('meldungsformat'));
      expect(f('EinsatzeinstellungenDto'), contains('meldungsformat'));
      expect(f('AdresssucheAnfrage'), ['text']);
      expect(f('AdresssucheDto'), containsAll(['punkt', 'vorschlaege', 'regionen', 'laedt']));
      expect(f('AdressvorschlagDto'), containsAll(['adresse', 'strasse', 'nummer', 'plz', 'ort', 'region', 'breite', 'laenge', 'offiziell', 'eigene']));
      expect(f('NaechsteAdresseDto'), containsAll(['adresse', 'meter']));
    });

    test('Einsatzort und Vorschläge in der Form der App', () {
      final o = ortAlt({'adresse': 'Demoweg 1', 'breite': '47.48', 'laenge': 8.21, 'objekt': null, 'zusatz': 'Tor 2'})!;
      expect(o, {'adr': 'Demoweg 1', 'lat': 47.48, 'lon': 8.21, 'obj': '', 'zus': 'Tor 2'});
      expect(ortNeu(o), {'adresse': 'Demoweg 1', 'breite': 47.48, 'laenge': 8.21, 'objekt': null, 'zusatz': 'Tor 2'});
      expect([ortAlt(null), ortNeu(null)], [null, null]);
      final r = adresssucheAlt({
        'punkt': null, 'regionen': ['AG'], 'laedt': <String>[], //
        'vorschlaege': [
          {'adresse': 'Musterdorf, Demoweg', 'strasse': 'Demoweg', 'nummer': null, 'plz': '0000', 'ort': 'Musterdorf', 'region': 'AG', 'breite': 47.48, 'laenge': 8.21, 'offiziell': false, 'eigene': true},
        ],
      });
      final v = jl(r['list']).single;
      expect([v['adr'], v['region'], v['nr'], v['off'], v['own']], ['Musterdorf, Demoweg', 'AG', 0, 0, 1]);
    });

    final body = {'lat': 47.48, 'lon': 8.21, 'ort': {'adr': 'Demoweg 1', 'lat': 47.48, 'lon': 8.21, 'obj': '', 'zus': ''}};
    test('Start: Einsatzort und LS gehen direkt mit', () async {
      final r = await starten('ort-neu', ['ort'], body);
      final b = jsonDecode(r.single.body) as J;
      expect([b['plsBreite'], b['plsLaenge'], jm(b['einsatzort'])['adresse']], [47.48, 8.21, 'Demoweg 1']);
    });

    test('Start am älteren Server: ohne unbekannte Felder, LS wird nachgetragen', () async {
      final r = await starten('ort-alt', ['area'], body);
      expect((jsonDecode(r.first.body) as J).keys, isNot(anyOf(contains('plsBreite'), contains('einsatzort'))));
      expect([r.last.method, r.last.url.path], ['PUT', '/api/t/dev/einsaetze/$einsatz/pls']);
    });
  });

  test('Demo: starten, Ziel, ändern und entfernen', () async {
    final api = demoAccount().api;
    Future<J> lage() async => jm((await api.call('incident/state', body: {}))['incident']);
    if ((await lage()).isNotEmpty) await api.call('incident/end', body: {});
    await api.call('incident/start', body: {'kind_id': 1, 'message': 'M', 'lat': a.latitude, 'lon': a.longitude, 'ort': const Ort(adr: 'Demoweg 1', p: a).inhalt});
    await api.call('incident/join', body: {'mode': 'direct'});
    await api.call('incident/role', body: {'role_id': 1}); // Einsatzleitung
    expect(jm((await lage())['ort'])['adr'], 'Demoweg 1');
    await api.call('incident/ort', body: const Ort(p: fern).inhalt);
    final i = await lage();
    expect([llOf(jm(i['ort'])), llOf(i)], [fern, a], reason: 'die LS bleibt');
    await api.call('incident/ort', body: {'clear': 1});
    expect((await lage())['ort'], isNull);
    expect(jm((await api.call('adresse/suchen', body: {'text': '47.5, 8.2'}))['p'])['lat'], 47.5);
    await api.call('incident/end', body: {});
  });

  group('Oberfläche', () {
    final k = {
      'id': 5, 'name': 'Einsatz', 'persons': 1, 'can': 1, 'alarm': 'high', 'alarm_name': 'Hoch', 'sec': 0, 'grp_off': <int>[], 'grp_def': <int>[], 'fmt': '{Einsatztyp}; {Gruppen}; {Adresse};', //
      'features': {'ort': 1},
    };
    final optionen = {
      'kinds': [{...k, 'grp_def': [1]}],
      'groups': [{'id': 1, 'name': 'Boot', 'color': '#ff0000', 'n': 5, 'na': 2}],
      'people': <J>[], 'start': {'5': null}, 'add': {'5': null}, 'start_all': 0, 'ext': <J>[], 'parents': <J>[], //
    };

    late BuildContext ctx;
    Future<void> tippe(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await t.pumpAndSettle();
    }

    Future<Ort> Function() feld(WidgetTester t, _Api api, {Ort start = const Ort()}) {
      var w = start;
      return () async {
        await t.pumpWidget(MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: StatefulBuilder(builder: (c, ss) => Adressfeld(s: _Store(api), wert: w, onChanged: (o) => ss(() => w = o)))))));
        await t.pump();
        return w;
      };
    }

    testWidgets('Adressfeld: Vorschlag wählen, späte Antwort zählt nicht', (t) async {
      final api = _Api(), spaet = Completer<J>();
      api.antworten['adresse/suchen'] = (b) => b['text'] == 'Alter Text' ? spaet.future : suche(list: [vorschlag('Musterdorf, Demoweg 1'), vorschlag('Anderswo, Fernweg', own: false, off: false, nr: false)]);
      final wert = feld(t, api);
      await wert();
      await t.enterText(find.byType(TextField), 'abc');
      await t.pump(const Duration(seconds: 1));
      expect(api.aufrufe, isEmpty, reason: 'erst ab vier Zeichen');
      await t.enterText(find.byType(TextField), 'Alter Text');
      await t.pump(const Duration(seconds: 1));
      await t.enterText(find.byType(TextField), 'Demoweg');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      spaet.complete(suche());
      await t.pump();
      expect(find.text('Musterdorf, Demoweg 1'), findsOneWidget);
      expect(find.text('AG'), findsOneWidget);
      expect(find.text('Weitere Regionen'), findsOneWidget);
      expect(find.textContaining('ohne Hausnummer, Mitte der Strasse · nicht offiziell'), findsOneWidget);
      await tippe(t, find.text('Musterdorf, Demoweg 1'));
      expect(find.text('Musterdorf, Demoweg 1'), findsOneWidget);
      expect(find.textContaining('Punkt gesetzt'), findsOneWidget);
      expect(find.text('Weitere Regionen'), findsNothing);
    });

    testWidgets('Adressfeld: Koordinaten, nächste Adresse erst auf Knopfdruck', (t) async {
      final api = _Api();
      api.antworten['adresse/suchen'] = (_) => suche(p: {'lat': a.latitude, 'lon': a.longitude});
      api.antworten['adresse/naechste'] = (_) => {'adr': 'Musterdorf, Demoweg 1', 'm': 12};
      await feld(t, api)();
      await t.enterText(find.byType(TextField), '47.48, 8.21');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.textContaining('Koordinaten erkannt'), findsOneWidget);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, '47.48, 8.21');
      expect(find.textContaining('12 m entfernt'), findsOneWidget);
      await tippe(t, find.text('Adresse übernehmen'));
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text, 'Musterdorf, Demoweg 1');
      expect(find.text('Adresse übernehmen'), findsNothing);
    });

    testWidgets('Adressfeld: gestörte Suche lässt den Freitext stehen', (t) async {
      final api = _Api();
      api.antworten['adresse/suchen'] = (_) => throw ApiError('weg', 500);
      await feld(t, api)();
      await t.enterText(find.byType(TextField), 'Beim Steg');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(find.textContaining('Die Adresssuche antwortet nicht'), findsOneWidget);
      expect(find.textContaining('ohne Standort'), findsOneWidget);
    });

    /// Menü mit einer Karte, auf der man immer [fern] antippt
    Future<(_Api, _Store)> menue(WidgetTester t, {J? inc, bool leitung = true, J? kind}) async {
      t.view.physicalSize = const Size(1000, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final api = _Api()..antworten['start/options'] = (_) => optionen;
      api.antworten['adresse/naechste'] = (_) => {'adr': null, 'm': null};
      final s = _Store(api)
        ..me = {'id': 1, 'name': 'A', 'kinds': [kind ?? k]}
        ..st = {
          'now': 1790000000,
          'incident': inc == null ? null : {'id': 7, 'message': 'Test', 'kind_id': 5, 'kind': k, 'kind_name': 'Einsatz', 'aufgebot': {'all': 0}, 'alarm_at': 1789999000, 'pls_at': 1789999500, ...inc},
          'me': {'mode': 'direct', 'left_at': null}, 'can_manage': leitung,
          'features': inc == null ? {'5': {'ort': 1}} : {'ort': 1},
          'participants': <J>[], 'kinds': [kind ?? k], //
        };
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return IncMenu(s: s, map: _Karte(fern, c), openPrefs: () {}, plsPick: (_, {res}) async {});
      }))));
      await t.pump();
      return (api, s);
    }

    TextField meldung(WidgetTester t) => t.widget<TextField>(find.widgetWithText(TextField, 'Meldung'));

    testWidgets('Start: Meldung folgt Aufgebot und Adresse, LS wie Einsatzort', (t) async {
      final (api, _) = await menue(t);
      await tippe(t, find.text('Einsatz starten'));
      expect(meldung(t).controller!.text, 'Einsatz; Boot;');
      await t.enterText(find.widgetWithText(TextField, 'Adresse oder Koordinaten'), 'Demoweg 1');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(meldung(t).controller!.text, 'Einsatz; Boot; Demoweg 1;');
      await tippe(t, find.text('Auf der Karte setzen'));
      expect(find.textContaining('Punkt gesetzt'), findsOneWidget);
      await tippe(t, find.text('Alarm auslösen'));
      final b = api.inhalt('incident/start')!;
      expect([b['message'], b['lat'], b['lon'], b['groups']], ['Einsatz; Boot; Demoweg 1;', fern.latitude, fern.longitude, [1]]);
      expect([jm(b['ort'])['adr'], jm(b['ort'])['lat']], ['Demoweg 1', fern.latitude]);
    });

    testWidgets('Start: eigene Meldung bleibt, lässt sich zurücksetzen; Einsatzort und LS sind freiwillig', (t) async {
      final (api, _) = await menue(t);
      await tippe(t, find.text('Einsatz starten'));
      await t.enterText(find.widgetWithText(TextField, 'Meldung'), 'Eigene');
      await t.pump();
      await t.enterText(find.widgetWithText(TextField, 'Adresse oder Koordinaten'), 'abc');
      await t.pump();
      expect(meldung(t).controller!.text, 'Eigene');
      await tippe(t, find.text('Standardmeldung wiederherstellen'));
      expect(meldung(t).controller!.text, 'Einsatz; Boot; abc;');
      await t.enterText(find.widgetWithText(TextField, 'Adresse oder Koordinaten'), '');
      await t.pump();
      await tippe(t, find.text('Alarm auslösen'));
      final b = api.inhalt('incident/start')!;
      expect([b.containsKey('ort'), b.containsKey('lat')], [false, false]);
    });

    testWidgets('Start am älteren Server: kein Einsatzort, keine vorgeschlagene Meldung', (t) async {
      await menue(t, kind: {...k, 'fmt': null, 'features': <String, dynamic>{}});
      await tippe(t, find.text('Einsatz starten'));
      expect(find.text('Einsatzort (freiwillig)'), findsNothing);
      expect(meldung(t).controller!.text, '');
      expect(find.widgetWithText(TextField, '{LS} (optional)'), findsNothing); // das Kürzel ist eingesetzt
      expect(find.widgetWithText(OutlinedButton, 'Karte'), findsOneWidget);
    });

    final ort = const Ort(adr: 'Demoweg 1', p: a, obj: 'Bootshaus').inhalt!;
    testWidgets('Im Einsatz: alle sehen ihn, nur die Leitung ändert', (t) async {
      await menue(t, inc: {'ort': ort}, leitung: false);
      await tippe(t, find.byKey(const Key('kopf-ort')));
      final karte = find.byKey(const Key('einsatzort'));
      expect(find.descendant(of: karte, matching: find.text('Demoweg 1')), findsOneWidget);
      expect(find.descendant(of: karte, matching: find.text('Bootshaus')), findsOneWidget);
      expect(find.descendant(of: karte, matching: find.textContaining('Navigieren')), findsOneWidget);
      expect(find.descendant(of: karte, matching: find.text('Ändern')), findsNothing);
    });

    testWidgets('Ändern: LS am selben Punkt rückt mit und behält ihren Zeitpunkt', (t) async {
      final (api, _) = await menue(t, inc: {'ort': ort, 'lat': a.latitude, 'lon': a.longitude});
      await tippe(t, find.byKey(const Key('kopf-ort')));
      await tippe(t, find.descendant(of: find.byKey(const Key('einsatzort')), matching: find.text('Ändern')));
      await tippe(t, find.text('Auf der Karte verschieben'));
      expect(find.textContaining('Ersetzt die bisherige'), findsOneWidget);
      await tippe(t, find.text('Speichern'));
      final o = api.inhalt('incident/ort')!;
      expect([o['adr'], o['lat'], o['obj']], ['', fern.latitude, 'Bootshaus']);
      expect(api.inhalt('incident/pls'), {'lat': fern.latitude, 'lon': fern.longitude, 'at': 1789999500});
    });

    testWidgets('Ändern: LS an anderer Stelle bleibt; Entfernen fragt nach', (t) async {
      final (api, _) = await menue(t, inc: {'ort': ort, 'lat': fern.latitude, 'lon': fern.longitude});
      await tippe(t, find.byKey(const Key('kopf-ort')));
      final aendern = find.descendant(of: find.byKey(const Key('einsatzort')), matching: find.text('Ändern'));
      await tippe(t, aendern);
      await tippe(t, find.text('Speichern'));
      expect(api.routen, isNot(contains('incident/pls')));
      await tippe(t, aendern);
      await tippe(t, find.text('Einsatzort entfernen'));
      await tippe(t, find.text('Entfernen'));
      expect(api.inhalt('incident/ort'), {'clear': 1});
    });

    testWidgets('Wechselt der Einsatz, wird nicht in den anderen geschrieben', (t) async {
      final (api, s) = await menue(t, inc: {'ort': ort});
      await tippe(t, find.byKey(const Key('kopf-ort')));
      await tippe(t, find.descendant(of: find.byKey(const Key('einsatzort')), matching: find.text('Ändern')));
      jm(s.st!['incident'])['id'] = 8;
      s.st = {...s.st!, 'incident': {...jm(s.st!['incident']), 'id': 8}};
      await tippe(t, find.text('Speichern'));
      expect(api.routen, isNot(contains('incident/ort')));
    });

    testWidgets('Adresse suchen: Marke auf der Karte dieses Geräts', (t) async {
      final (api, s) = await menue(t, inc: {'ort': null});
      api.antworten['adresse/suchen'] = (_) => suche(list: [vorschlag('Musterdorf, Demoweg 1')]);
      await tippe(t, find.byKey(const Key('reiter-werkzeuge')));
      await tippe(t, find.text('Adresse suchen'));
      await t.enterText(find.widgetWithText(TextField, 'Adresse oder Koordinaten'), 'Demoweg');
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      await tippe(t, find.text('Musterdorf, Demoweg 1'));
      await tippe(t, find.text('Auf der Karte zeigen'));
      expect(s.gesucht!.p, a);
      expect(ctx.mounted, isTrue);
      expect(api.routen, isNot(contains('incident/ort')));
    });

    test('Ansicht: Einsatzort nur, wenn der Server ihn kennt', () {
      final s = _Store(_Api())..st = {'incident': {'id': 7, 'ort': ort}, 'features': {'ort': 1}};
      expect([s.ortOn, s.ort != null, s.viewCats().any((v) => v.$1 == 'ort')], [true, true, true]);
      s.st = {'incident': {'id': 7}, 'features': <String, dynamic>{}};
      expect([s.ortOn, s.viewCats().any((v) => v.$1 == 'ort')], [false, false]);
    });
  });
}
