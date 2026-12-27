// Führungsuhr, Lagerapport und Pendenzen (SWRescue/SwiftwaterRescue#213): Brücke, Regeln, Meldung, Demo, Fenster und Nachrichten
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/inc/abfang_calc.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/fuehrungsuhr.dart';
import 'package:swiftwater_rescue/inc/fuehrungsuhr_regeln.dart';
import 'package:swiftwater_rescue/inc/msgs.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/suchqualitaet.dart';
import 'package:swiftwater_rescue/inc/suchstrecken.dart';
import 'package:swiftwater_rescue/inc/swept.dart';
import 'package:swiftwater_rescue/inc/uebergabe_regeln.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show fuehrungslageAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/push.dart';

const t0 = 1790000000;

class _Karte implements MapCtl {
  String? offen = 'cmd';
  @override
  void openPanel(String? p) => offen = p;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Nimmt Aktionen entgegen statt sie zu senden
class _Api extends Api {
  _Api() : super('https://example.invalid/');
  final gesendet = <(String, J?)>[];
  bool kaputt = false;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (kaputt) throw ApiError('Geht nicht', 400);
    gesendet.add((route, body));
    return {'ok': true};
  }
}

class _Konto extends Account {
  _Konto(this._a) : super(id: 'demo', base: 'https://example.invalid/', username: 'demo', token: 'demo');
  final _Api _a;
  @override
  Api get api => _a;
}

class _Store extends IncStore {
  _Store(this.netz) : super(_Konto(netz));
  final _Api netz;
  @override
  Future<void> poll() async {}
  void neu(J stand) {
    st = stand;
    ping();
  }
}

J person(int id, String name) => {'user_id': id, 'name': name, 'mode': 'direct', 'left_at': null, 'role_id': null};
J pend(String art, {String stufe = 'faellig', int? ref, num? since, num? due, List<J> people = const [], J v = const {}}) =>
    {'id': '$art:${ref ?? 0}', 'kind': art, 'lvl': stufe, 'since': since, 'due': due, 'ref': ref, 'people': people, 'v': v};
J auftrag(int id, {String st = 'open', List<Object> vehs = const [], List<Object>? line, String side = 'beide'}) => {
      'id': id, 'nr': id, 'code': 'A$id', 'title': 'Titel $id', 'st': st, 'place': line == null ? 'ohne' : 'abschnitt', 'line': line, 'side': side, 'users': [{'id': 2, 'name': 'Beat'}], 'roles': const <Object>[], 'vehs': vehs, //
    };
J lage({bool an = true, num? next, int every = 20, bool ruht = false, int n = 0, num? last, List<J> items = const [], List<J>? fields}) => {
      'clock': {'on': an ? 1 : 0, 'next': an ? next : null, 'every': every, 'rest': ruht ? 1 : 0, 'n': n, 'last': last},
      'items': items,
      'fields': fields ?? [for (final f in ['lage', 'absicht', 'auftraege', 'mittel', 'naechster']) {'id': f, 'name': null}],
    };
J stand(J? cmd, {bool leitung = true, List<J> tasks = const [], List<J> msgs = const [], List<int> ask = const []}) => {
      'now': t0,
      'incident': {'id': 7, 'message': 'Person im Wasser.', 'kind_name': 'Einsatz', 'kind_color': '#ff4d2e'},
      'me': {'mode': 'direct', 'left_at': null},
      'can_manage': leitung,
      'can_message': 1,
      'can_read_messages': 1,
      'features': {'msg': 1, 'task': 1, 'res': 1},
      'cmd': cmd,
      'tasks': tasks,
      'messages': msgs,
      'msg_ask': ask,
      'rescuees': <J>[],
      'participants': [person(1, 'Alex Demo'), person(2, 'Beat')],
    };

/// Abschnitte von 50 m nach Norden, hintereinander
List<SwSeg> kette(int n, {String weg = '1', double lon = 8}) {
  const schritt = 50 / 111320;
  final l = [for (var i = 0; i < n; i++) SwSeg('$weg:$i', int.parse(weg), i, [LatLng(47 + i * schritt, lon), LatLng(47 + (i + 1) * schritt, lon)], 50)];
  for (var i = 0; i + 1 < n; i++) {
    l[i].next.add(l[i + 1].k);
  }
  return l;
}

Map<String, Map<String, Suchqualitaet>> qual(List<SwSeg> l, int? Function(int i, String seite) stufe) => {
      for (final (i, s) in l.indexed)
        s.k: {for (final u in swSides) u: Suchqualitaet(stufe(i, u) == null ? const [] : const [40], stufe(i, u))},
    };

void main() {
  const anna = '0193f2a0-2222-7abc-8def-0123456789ab', einsatz = '0193f2a0-4444-7abc-8def-0123456789ab';

  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);

  group('Brücke', () {
    test('Uhr, Pendenzen und Felder; älterer Server ohne Feld', () {
      expect(fuehrungslageAlt(null), isNull);
      final r = fuehrungslageAlt({
        'uhr': {'an': true, 'naechster': '2026-12-25T10:20:00Z', 'alleMin': '15', 'ruht': false, 'rapporte': 2, 'letzter': '2026-12-25T10:05:00Z'},
        'pendenzen': [
          {
            'id': 'antwort:x', 'art': 'antwort', 'stufe': 'faellig', 'seit': '2026-12-25T10:00:00Z', 'faellig': null, 'bezugId': einsatz, //
            'personen': [{'kontoId': anna, 'name': 'Anna', 'stand': 'gesehen'}], 'werte': {'text': 'Wo bist du?'},
          },
        ],
        'felder': [{'id': 'lage', 'name': null}, {'id': 'f1', 'name': 'Wetter'}],
      })!;
      final u = jm(r['clock']), p = jl(r['items']).single;
      expect([u['on'], u['every'], u['rest'], u['n'], u['next'] - u['last']], [1, 15, 0, 2, 900]);
      expect([p['kind'], p['ref'], jl(p['people']).single['id'], p['v']['text']], ['antwort', Ids.zahl(einsatz), Ids.zahl(anna), 'Wo bist du?']);
      expect(jl(r['fields']).map(rapportFeldName), ['Lage', 'Wetter']);
    });

    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('EinsatzLageDto'), contains('fuehrungslage'));
      expect(f('FuehrungslageDto'), containsAll(['uhr', 'pendenzen', 'felder']));
      expect(f('FuehrungsuhrDto'), containsAll(['an', 'naechster', 'alleMin', 'ruht', 'rapporte', 'letzter']));
      expect(f('PendenzDto'), containsAll(['id', 'art', 'stufe', 'seit', 'faellig', 'bezugId', 'personen', 'werte']));
      expect(f('PendenzpersonDto'), containsAll(['kontoId', 'name', 'stand']));
      expect(f('Rapportfeld'), containsAll(['id', 'name']));
      expect(f('FuehrungsuhrAnfrage'), unorderedEquals(['aktion', 'minuten']));
      expect(f('LagerapportAnfrage'), unorderedEquals(['felder', 'naechsterMin', 'alsNachricht', 'titel']));
      expect(f('LagerapportFeldDto'), unorderedEquals(['id', 'name', 'text']));
      expect(f('FuehrungsnotizAnfrage'), unorderedEquals(['text', 'faellig']));
      expect(f('FuehrungsnotizAendernAnfrage'), unorderedEquals(['aktion', 'faellig']));
      expect(f('NachrichtAnfrage'), contains('antwortVerlangt'));
      expect(f('NachrichtDto'), contains('antwortVerlangt'));
    });
  });

  group('Regeln', () {
    test('Restzeit zählt nach Ablauf mit Minus weiter', () {
      expect([restzeit(t0 + 275, t0), restzeit(t0, t0), restzeit(t0 - 61, t0), restzeit(t0 + 3875, t0)], ['04:35', '00:00', '−01:01', '1:04:35']);
    });

    test('Dringendes zuoberst, innerhalb der Stufe das Älteste', () {
      Pendenz p(String id, String stufe, [num? seit]) => Pendenz(id: id, art: 'x', stufe: stufe, seit: seit);
      expect(pendGeordnet([p('h', 'hinweis', 1), p('b', 'faellig', 9), p('a', 'faellig', 5), p('d', 'dringend', 99)]).map((x) => x.id), ['d', 'a', 'b', 'h']);
    });

    test('Marke: Hinweis, Dauer, Termin und Verspätung', () {
      String m(String stufe, {num? seit, num? due}) => pendMarke(Pendenz(id: 'x', art: 'x', stufe: stufe, seit: seit, faellig: due), t0);
      expect(m('hinweis', due: t0 + 600), 'Hinweis');
      expect(m('dringend', seit: t0 - 390), '6 min');
      expect(m('faellig', seit: t0 - 390, due: t0 + 90), 'in 2 min');
      expect(m('faellig', seit: t0 - 390, due: t0 - 5), 'fällig');
      expect(m('faellig', seit: t0 - 660, due: t0 - 660), '11 min'); // Eintreffzeit
      expect(m('faellig'), 'fällig');
    });

    test('Jede Art des Servers hat einen Titel, eine unbekannte bleibt sichtbar', () {
      for (final art in [
        'auftrag_offen', 'bereit_bis', 'antwort', 'an_leitung', 'lebenszeichen', 'verbindung', 'eintreffen', 'schicht_fehlt', 'schicht_uebergabe', 'fahrzeug', 'abloesung', 'uebergabe', //
        'niemand_fuehrt', 'posten', 'abfang_offen', 'abfang_zu_spaet', 'ufer_ohne_auftrag', 'suche_gering',
      ]) {
        expect(pendTitel(Pendenz(id: art, art: art, stufe: 'faellig')), isNot(startsWith('Weitere Pendenz')), reason: art);
      }
      expect(pendTitel(const Pendenz(id: 'n', art: 'neue_art', stufe: 'faellig')), startsWith('Weitere Pendenz'));
      expect(pendTitel(const Pendenz(id: 'n', art: 'abloesung', stufe: 'faellig', werte: {'name': 'Anna'})), 'Anna bittet um Ablösung');
      expect(pendDetail(const Pendenz(id: 'n', art: 'posten', stufe: 'faellig', werte: {'stand': 'unbesetzt'})), 'unbesetzt');
    });

    test('Eigene Pendenz verschieben und Uhrzeit nur in der Zukunft', () {
      expect([notizVerschoben(t0 + 300, t0), notizVerschoben(t0 - 300, t0), notizVerschoben(null, t0)], [t0 + 900, t0 + 600, t0 + 600]);
      final j = DateTime(2026, 12, 31, 23, 50);
      expect([notizTermin(23, 55, j), notizTermin(0, 10, j), notizTermin(8, 0, j)], [DateTime(2026, 12, 31, 23, 55), DateTime(2027, 1, 1, 0, 10), DateTime(2027, 1, 1, 8)]);
    });

    test('Rapport: Vorschlag aus der Lage, ohne Angaben kurz', () {
      final v = rapportVorschlag(
          meldung: 'Person im Wasser. ',
          rettlinge: [{'rescued_at': null}, {'rescued_at': 5}],
          geraet: {'m': 1240, 'l': 40, 'r': 0},
          auftraege: [auftrag(2, st: 'taken'), auftrag(1), auftrag(3, st: 'done')],
          an: (a) => 'Beat',
          kraefte: [person(1, 'A'), {...person(2, 'B'), 'anf': {'m': 'frei'}}, {...person(3, 'C'), 'left_at': 9}],
          externe: 2,
          fahrzeuge: ['Boot 1']);
      expect(v['lage'], 'Person im Wasser. 1 vermisst, 1 gerettet. Suchgebiet 1.2 km. Abgesucht: linkes Ufer 40 %, rechtes Ufer 0 %.');
      expect(v['auftraege'], 'A1 Titel 1: Beat (noch nicht übernommen); A2 Titel 2: Beat');
      expect(v['mittel'], '1 im Einsatz, 1 unterwegs, 2 Externe, Fahrzeuge: Boot 1');
      expect(v.containsKey('absicht'), isFalse);
      final leer = rapportVorschlag(meldung: '', an: (_) => '');
      expect([leer['lage'], leer['auftraege'], leer['mittel']], ['', 'Keine laufenden Aufträge', '0 im Einsatz']);
      expect(rapportVorschlag(meldung: 'x' * 3000, an: (_) => '')['lage']!.length, rapportFeldMax);
      expect(rapportTakte(15), [10, 15, 20, 30]);
    });

    test('Übergabe: Punkte zu Rapport und Pendenzen haben einen Text', () {
      expect(uePunktText(uePunkt('offenes', 'notiz', {'text': 'Polizei anrufen'}), 'ms'), 'Notiz: Polizei anrufen');
      for (final art in ['rapport', 'notiz_bis', 'notizen_weitere']) {
        expect(uePunktText(uePunkt('offenes', art, {}), 'ms'), isNot(startsWith('Weitere Angabe')), reason: art);
      }
    });
  });

  group('Gerätependenzen', () {
    AbfZeile z(String name, {String? ampel, bool mit = false}) => AbfZeile(AbfWeg(AbfStelle(1, name, const LatLng(47, 8)), 100, 0, 0), ampel: ampel, task: mit ? {'id': 1} : null);

    test('Abfangplan: nur ein Auftrag besetzt eine Stelle', () {
      final l = geraetependenzen(plan: [z('B1', ampel: 'zuspaet', mit: true), z('B2', ampel: 'zuspaet'), z('B3'), z('B4'), z('B5'), z('B6', ampel: 'reicht', mit: true)]);
      expect(l.map((p) => (p.art, p.stufe, p.w('n'), p.w('namen'))), [('abfang_zu_spaet', 'dringend', '1', 'B1'), ('abfang_offen', 'faellig', '4', 'B2, B3, B4 …')]);
      expect(geraetependenzen(), isEmpty);
    });

    test('Ufer ohne Auftrag und geringe Suche, je Art eine Pendenz; Reste unter 100 m zählen nicht', () {
      final segs = kette(6), q = qual(segs, (i, u) => u == 'l' ? null : (u == 'r' ? 0 : null));
      final strecken = suchstrecken(segs, q, const []);
      expect(strecken.map((s) => (s.seite, s.stufe, s.meter)), unorderedEquals([('l', null, 300.0), ('r', 0, 300.0)])); // Wasser nie abgesucht: keine Strecke
      var l = geraetependenzen(strecken: strecken, segs: segs);
      expect(l.map((p) => (p.art, p.stufe, p.w('m'))), [('ufer_ohne_auftrag', 'faellig', '300'), ('suche_gering', 'hinweis', '300')]);
      // Auftrag über die ersten fünf Abschnitte links: Der Rest von 50 m genügt nicht
      final linie = [for (final p in [segs.first.pts.first, segs[4].pts.last]) [p.latitude, p.longitude]];
      l = geraetependenzen(strecken: strecken, segs: segs, auftraege: [auftrag(1, st: 'taken', line: linie, side: 'links')]);
      expect(l.map((p) => p.art), ['suche_gering']);
      l = geraetependenzen(strecken: strecken, segs: segs, auftraege: [auftrag(1, st: 'done', line: linie, side: 'links')]);
      expect(l.length, 2); // ein abgeschlossener Auftrag deckt nichts mehr
    });

    test('Strecken: lohnendste zuerst, nahe bei der Sichtung vor weiter weg', () {
      final segs = [...kette(4), ...kette(4, weg: '2', lon: 8.05)];
      final l = suchstrecken(segs, qual(segs, (i, u) => u == 'l' ? null : 1), [const LatLng(47, 8.05)]);
      expect([l.first.seite, l.first.stufe, l.first.segs.first.k], ['l', null, '2:0']);
    });

    test('Verlauf in Fliessrichtung, bei Verzweigungen der längste Zug, auch im Kreis', () {
      final segs = kette(4), arm = SwSeg('9:0', 9, 0, [segs[1].pts.first, const LatLng(47.0005, 8.0003)], 30);
      segs[0].next.add(arm.k);
      final r = streckenlinie([arm, ...segs.reversed]);
      expect([r.meter, r.linie.length, r.linie.first, r.linie.last], [200, 5, segs.first.pts.first, segs.last.pts.last]);
      final a = SwSeg('3:0', 3, 0, const [LatLng(47, 8), LatLng(47.0004, 8)], 45), b = SwSeg('3:1', 3, 1, const [LatLng(47.0004, 8), LatLng(47, 8)], 45);
      a.next.add(b.k);
      b.next.add(a.k);
      expect(streckenlinie([a, b]).linie, isNotEmpty);
      expect(streckenlinie(const []).meter, 0);
    });

    test('Langes Gewässer ohne Überlauf', () => expect(streckenlinie(kette(8000)).meter, 400000));
  });

  test('Meldungen: ruhig, jede zählt, auch bei offener App', () {
    for (final art in ['lagerapport', 'pendenz']) {
      final d = pushDaten({'art': art, 'mandant': 'dev', 'stufe': 'Leise', 'titel': 'T', 'text': 'X', 'einsatzId': einsatz});
      expect([d['tag'], d['rep'], d['hinweis'], d['silent'], d['crit']], [art, '1', '1', '1', '0']);
    }
  });

  group('Fenster', () {
    late _Store s;
    late _Karte karte;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      karte = _Karte();
      s = _Store(_Api())
        ..me = {'id': 1}
        ..modes = [
          {'code': 'direct', 'name': 'Direkt', 'counts': 1, 'share_location': 1, 'lead_rights': 0},
        ];
    });
    num jetzt() => DateTime.now().millisecondsSinceEpoch / 1000;

    Future<void> zeige(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(900, 4000);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: w)));
      await t.pump();
    }

    Future<void> tippe(WidgetTester t, String key) async {
      await t.tap(find.byKey(Key(key)));
      await t.pump();
      await t.pump();
    }

    test('Fehlt bei älterem Server, ohne Leitungsrechte und nach dem Einsatz', () {
      s.st = stand(null);
      expect([fuhrVon(s), fuhrPendenzen(s)], [null, isEmpty]);
      s.st = stand(lage(), leitung: false);
      expect(fuhrVon(s), isNull);
      s.st = stand(lage());
      expect(fuhrVon(s), isNotNull);
      (s.st!['incident'] as J)['ended_at'] = t0;
      expect(fuhrVon(s), isNull);
    });

    testWidgets('Uhr: Restzeit, verschieben, ausschalten; aus mit Wahl des Takts; ruht', (t) async {
      s.st = stand(lage(next: jetzt() + 275, every: 15, n: 2, last: t0));
      await zeige(t, FuehrungPanel(s: s, map: karte));
      expect(find.byKey(const Key('cmd-rest')), findsOneWidget);
      expect(find.text('Nächster Lagerapport (alle 15 min)'), findsOneWidget);
      await tippe(t, 'cmd-plus');
      await tippe(t, 'cmd-aus');
      s.neu(stand(lage(an: false, every: 15)));
      await t.pump();
      expect(find.text('Die Führungsuhr ist aus.'), findsOneWidget);
      await tippe(t, 'cmd-an-15');
      expect(s.netz.gesendet.map((x) => (x.$2!['do'], x.$2!['min'])), [('move', 5), ('off', null), ('on', 15)]);
      s.neu(stand(lage(ruht: true)));
      await t.pump();
      expect(find.byKey(const Key('cmd-plus')), findsNothing);
      expect(find.text('Die Führungsuhr ruht, solange der Einsatz unterbrochen ist.'), findsOneWidget);
    });

    testWidgets('Rapport: vorausgefüllt, Entwurf überlebt das Schliessen, bei Fehlern bleibt er', (t) async {
      s.st = stand(lage(next: jetzt() + 100));
      await zeige(t, FuehrungPanel(s: s, map: karte));
      await tippe(t, 'cmd-rapport');
      expect(find.text('Lagerapport 1'), findsOneWidget);
      await t.enterText(find.byKey(const Key('cmd-feld-absicht')), 'Unterlauf absuchen');
      await zeige(t, const SizedBox());
      await zeige(t, FuehrungPanel(s: s, map: karte));
      expect(find.text('Unterlauf absuchen'), findsOneWidget);
      s.netz.kaputt = true;
      await tippe(t, 'cmd-speichern');
      expect(find.byKey(const Key('cmd-speichern')), findsOneWidget);
      s.netz.kaputt = false;
      await tippe(t, 'cmd-speichern');
      expect(find.byKey(const Key('cmd-speichern')), findsNothing);
      final (route, b) = s.netz.gesendet.single;
      expect([route, b!['next'], b['all'], b['title']], ['incident/cmd/report', null, 0, 'Lagerapport {nummer}']); // unveränderter Takt
      expect(jl(b['fields']).map((f) => (f['id'], f['text'])), [
        ('lage', 'Person im Wasser.'), ('absicht', 'Unterlauf absuchen'), ('auftraege', 'Keine laufenden Aufträge'), ('mittel', '2 im Einsatz'), ('naechster', ''), //
      ]);
    });

    testWidgets('Rapport: andere Zeit, an alle; ohne das Feld bleibt die Uhr', (t) async {
      s.st = stand(lage(next: jetzt() + 100));
      await zeige(t, FuehrungPanel(s: s, map: karte));
      await tippe(t, 'cmd-rapport');
      await tippe(t, 'cmd-naechster-0');
      await tippe(t, 'cmd-alle');
      await tippe(t, 'cmd-speichern');
      expect([s.netz.gesendet.last.$2!['next'], s.netz.gesendet.last.$2!['all']], [0, 1]);
      s.neu(stand(lage(an: false, fields: [{'id': 'f1', 'name': 'Wetter'}])));
      await t.pump();
      await tippe(t, 'cmd-rapport');
      await tippe(t, 'cmd-speichern');
      expect(s.netz.gesendet.length, 1); // leer: nichts gesendet
      await t.enterText(find.byKey(const Key('cmd-feld-f1')), 'Regen');
      await tippe(t, 'cmd-speichern');
      expect(s.netz.gesendet.last.$2!['next'], isNull);
    });

    testWidgets('Pendenzen: Aktionen je Art', (t) async {
      s.st = stand(
          lage(items: [
            pend('auftrag_offen', stufe: 'dringend', ref: 4, since: jetzt() - 400, people: [{'id': 2, 'name': 'Beat', 'st': 'gesehen'}], v: {'kuerzel': 'A4', 'titel': 'Titel 4'}),
            pend('antwort', ref: 5, since: jetzt() - 400, people: [{'id': 2, 'name': 'Beat', 'st': 'zurueck'}], v: {'text': 'Wo?'}),
            pend('an_leitung', stufe: 'dringend', ref: 6, people: [{'id': 2, 'name': 'Beat'}], v: {'name': 'Beat', 'text': 'Boot leckt'}),
            pend('fahrzeug', ref: 8, v: {'name': 'Boot 1', 'text': 'Motor'}),
            pend('abloesung', ref: 2, people: [{'id': 2, 'name': 'Beat'}], v: {'name': 'Beat'}),
            pend('neue_art', stufe: 'neu', v: {'x': '1'}),
          ]),
          tasks: [auftrag(4), auftrag(9, st: 'taken', vehs: [8])]);
      await zeige(t, FuehrungPanel(s: s, map: karte));
      expect(find.text('Pendenzen (6)'), findsOneWidget);
      for (final x in ['A4 Titel 4', 'Beat (gesehen)', 'Beat (Kann nicht)', '«Boot leckt»', 'Weitere Pendenz: bitte in der Web-App ansehen.']) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
      await tippe(t, 'pend-erneut-auftrag_offen:4');
      await tippe(t, 'pend-erneut-antwort:5');
      await tippe(t, 'pend-genuegt-antwort:5');
      expect(s.netz.gesendet, [
        ('incident/task/status', {'id': 4, 'action': 'erinnern'}), ('incident/message/answer', {'id': 5}), ('incident/message/answer', {'id': 5, 'done': 1}), //
      ].map((x) => predicate<(String, J?)>((y) => y.$1 == x.$1 && jsonEncode(y.$2) == jsonEncode(x.$2))));
      await tippe(t, 'pend-fenster-abloesung:2');
      expect(karte.offen, 'abl');
      await tippe(t, 'pend-antworten-an_leitung:6');
      expect([karte.offen, s.msgAn], ['msgs', 2]);
      await tippe(t, 'pend-ersatz-fahrzeug:8');
      await t.pumpAndSettle();
      expect(find.text('Auftrag A9 ändern'), findsOneWidget);
    });

    testWidgets('Platz auf einem schmalen Handy, auch mit grosser Schrift', (t) async {
      s.st = stand(
          lage(next: jetzt() - 4000, n: 3, last: t0, items: [
            pend('auftrag_offen', stufe: 'dringend', ref: 4, since: jetzt() - 4000, people: [{'id': 2, 'name': 'Beat', 'st': 'gesehen'}], v: {'kuerzel': 'A4', 'titel': 'Ein langer Titel mit vielen Wörtern'}),
            pend('notiz', stufe: 'hinweis', ref: 3, v: {'text': 'Polizei', 'name': 'Anna'}),
          ]),
          tasks: [auftrag(4)]);
      t.view.physicalSize = const Size(640, 1136);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: Builder(builder: (c) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(1.6)), child: FuehrungPanel(s: s, map: karte))))));
      await tippe(t, 'cmd-rapport');
      await t.ensureVisible(find.byKey(const Key('cmd-notiz')));
      await tippe(t, 'cmd-notiz');
      expect(t.takeException(), isNull);
    });

    testWidgets('Eigene Pendenz: notieren mit Termin, erledigen, verschieben', (t) async {
      s.st = stand(lage(items: [pend('notiz', stufe: 'hinweis', ref: 3, v: {'text': 'Polizei', 'name': 'Anna'})]));
      await zeige(t, FuehrungPanel(s: s, map: karte));
      expect(find.text('Polizei'), findsOneWidget);
      await tippe(t, 'pend-erledigt-notiz:3');
      await tippe(t, 'pend-plus-notiz:3');
      await tippe(t, 'cmd-notiz');
      await t.enterText(find.byKey(const Key('cmd-notiz-text')), ' Funk prüfen ');
      await t.pump();
      await t.tap(find.text('in 30 min'));
      await t.pump();
      await tippe(t, 'cmd-notiz-speichern');
      final l = s.netz.gesendet;
      expect(l.map((x) => x.$1), ['incident/cmd/note/set', 'incident/cmd/note/set', 'incident/cmd/note']);
      expect(l[0].$2, {'id': 3, 'done': 1});
      expect((l[1].$2!['due'] as num) - jetzt(), closeTo(600, 5));
      expect(l[2].$2!['text'], 'Funk prüfen');
      expect((l[2].$2!['due'] as num) - jetzt(), closeTo(1800, 5));
      expect(find.byKey(const Key('cmd-notiz')), findsOneWidget);
    });

    testWidgets('Nachrichten: Haken nur mit dem Fenster «Führung», Vermerk und «Verstanden» beim Empfänger', (t) async {
      J msg(int id, int von) => {'id': id, 'from_user': von, 'from_name': 'P$von', 'text': 'Wo bist du?', 'created': t0 + id, 'recipients': null};
      s.st = stand(lage());
      await zeige(t, MsgsPanel(s: s, map: karte));
      await tippe(t, 'msg-antwort');
      await t.enterText(find.byType(TextField), 'Alles klar?');
      await t.tap(find.text('Senden'));
      await t.pump();
      expect(s.netz.gesendet.single.$2, {'text': 'Alles klar?', 'to': <int>[], 'ask': 1});
      s.msgs.add(msg(1, 2));
      s.neu(stand(null, leitung: false, ask: [1]));
      await t.pump();
      expect([find.byKey(const Key('msg-antwort')).evaluate().length, find.text('↩ Antwort verlangt').evaluate().length], [0, 1]);
      await t.tap(find.byKey(const ValueKey('msg-ok-1')));
      await t.pump();
      expect(s.netz.gesendet.last.$2, {'text': 'Verstanden: «Wo bist du?»', 'to': <int>[], 'lead': 1});
      s.msgs.add(msg(2, 1)); // geantwortet
      s.ping();
      await t.pump();
      expect(find.byKey(const ValueKey('msg-ok-1')), findsNothing);
    });
  });

  group('Demo', () {
    final api = demoAccount().api;
    Future<J> c(String r, [J? b]) => api.call(r, body: b);
    Future<J> f() async => jm((await c('incident/state'))['cmd']);
    Future<int?> fehler(String r, J b) async {
      try {
        await c(r, b);
        return null;
      } on ApiError catch (e) {
        return e.status;
      }
    }

    test('Uhr, Rapport, eigene Pendenz und verlangte Antwort', () async {
      Demo.fueAngebotNach = Demo.fueAntwortNach = 100000;
      Demo.restart('bsp', vorlauf: 1200);
      await c('incident/join', {'mode': 'direct'});
      expect(jb(jm((await f())['clock'])['on']), isTrue);
      await c('incident/cmd/clock', {'do': 'off'});
      expect(jb(jm((await f())['clock'])['on']), isFalse);
      expect(await fehler('incident/cmd/clock', {'do': 'move', 'min': 5}), 409);
      await c('incident/cmd/clock', {'do': 'on', 'min': 10});
      final vorher = jm((await f())['clock'])['next'] as int;
      await c('incident/cmd/clock', {'do': 'move', 'min': 5});
      expect((jm((await f())['clock'])['next'] as int) - vorher, 300);
      expect(await fehler('incident/cmd/report', {'fields': [{'id': 'lage', 'name': 'Lage', 'text': ' '}]}), 400);
      await c('incident/cmd/report', {'fields': [{'id': 'lage', 'name': 'Lage', 'text': 'Ruhig'}], 'next': 0, 'all': 1, 'title': 'Lagerapport {nummer}'});
      final st = await c('incident/state');
      expect([jm(jm(st['cmd'])['clock'])['n'], jm(jm(st['cmd'])['clock'])['on']], [1, 0]);
      expect(jl(st['messages']).map((m) => m['text']), contains('Lagerapport 1\nLage: Ruhig'));
      expect(await fehler('incident/cmd/note', {'text': 'x', 'due': 5}), 400);
      await c('incident/cmd/note', {'text': 'Polizei anrufen'});
      final n = jl((await f())['items']).firstWhere((p) => p['kind'] == 'notiz');
      expect([n['lvl'], n['v']['text']], ['hinweis', 'Polizei anrufen']);
      await c('incident/cmd/note/set', {'id': n['ref'], 'done': 1});
      expect(await fehler('incident/cmd/note/set', {'id': n['ref'], 'done': 1}), 404);
      await c('incident/message', {'text': 'Bitte melden', 'to': <int>[], 'ask': 1});
      final ask = (await c('incident/state'))['msg_ask'] as List;
      expect(ask.length, 1);
      await c('incident/message/answer', {'id': ask.single, 'done': 1});
      expect((await c('incident/state'))['msg_ask'], isEmpty);
    });
  });

  test('Wörterbücher: jeder Text ist in allen Sprachen da', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    final fest = <String>{
      for (final f in ['lib/inc/fuehrungsuhr.dart', 'lib/inc/fuehrungsuhr_regeln.dart'])
        for (final m in RegExp(r"(?:Text|Mut|tr|toast|PanelHead)\('([^'$]{4,})'").allMatches(File(f).readAsStringSync())) m.group(1)!,
      for (final m in RegExp(r"(?:smallBtn\(|k\('[a-z]+', )'([^'$]{4,})'").allMatches(File('lib/inc/fuehrungsuhr.dart').readAsStringSync())) m.group(1)!,
      'Führung', 'Lage', 'Absicht', 'Aufträge', 'Mittel', 'Nächster Rapport', 'Weiteres', 'Keiner', 'Hinweis', 'fällig', 'linkes Ufer', 'rechtes Ufer', 'im Wasser', 'Abfangplan', 'Ablösungen', 'Einsatzleitung', //
      'Posten', 'Auftrag nicht übernommen', '«Bereit bis» gefährdet', 'Noch keine Antwort auf deine Nachricht', 'Niemand führt den Einsatz', 'Weitere Pendenz: bitte in der Web-App ansehen.', 'Der Lagerapport steht im Einsatzlog.',
      'Auftrag: Suche', 'Auftrag: Zweitsuche', 'Antwort verlangen', '↩ Antwort verlangt', 'Verstanden', 'Antwort gesendet.', 'Erinnerung gesendet.', 'Nachricht erneut gesendet.', 'Zustellung unbekannt',
      'noch nicht zugestellt', 'Kann nicht', 'Notiz', 'Suchgebiet', 'Fahrzeuge', 'Keine laufenden Aufträge',
    };
    const muster = [
      'Qx wartet auf eine Antwort', 'Kein Lebenszeichen von Qx', 'Qx auf Anfahrt: keine Verbindung', 'Qx noch nicht eingetroffen', 'Schicht «Qx»: 3 nicht eingetroffen', 'Schicht «Qx»: Übergabe fällig', //
      'Qx ist gesperrt', 'Qx: Ablösung fällig', 'Qx bittet um Ablösung', 'Qx hat die Übergabe noch nicht bestätigt', 'Posten Qx', 'Abfangstellen ohne Auftrag: 3', 'Abfangstellen, Team zu spät: 3',
      'Uferabschnitte ohne Auftrag: 3', 'Suche nochmals prüfen: 3 Abschnitte', 'zusammen 300 m', 'in 7 min', 'Alle 20 min', 'Nächster Lagerapport (alle 20 min)', 'Lagerapport 3 um 14:05',
      'Lagerapport 3', 'Pendenzen (3)', 'Suche linkes Ufer', 'Zweitsuche linkes Ufer', 'Suche linkes Ufer bei Qx', 'Zweitsuche linkes Ufer bei Qx', '2 vermisst, 1 gerettet', '4 im Einsatz', '4 unterwegs',
      '4 Externe', 'Nächster Lagerapport 14:05', '3 weitere Notizen',
    ];
    for (final l in ['en', 'fr', 'it']) {
      I18n.setDict(jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>, l);
      // gleich geschrieben in einer der Sprachen
      expect([for (final t in [...fest, ...muster]) if (tr(t) == t) t], isEmpty, reason: l);
      for (final t in muster) {
        for (final w in ['Qx', '14:05', '20', '300']) {
          if (t.contains(w)) expect(tr(t), contains(w), reason: '$l: $t');
        }
        expect(tr(t), isNot(matches(RegExp(r'\{|linkes Ufer'))), reason: '$l: $t');
      }
    }
  });
}
