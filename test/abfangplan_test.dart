// Abfangplan der Einsatzleitung (SWRescue/SwiftwaterRescue#212): Rechnung, Kennwert wie im Web, Brücke, Fenster und Entwurf
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/abfang.dart';
import 'package:swiftwater_rescue/inc/abfang_calc.dart';
import 'package:swiftwater_rescue/inc/area.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' hide J;
import 'package:swiftwater_rescue/neu/ids.dart';

class _Map implements MapCtl {
  String? panel;
  @override
  void openPanel(String? p) => panel = p;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  // Gerader Fluss von West nach Ost auf 47° Nord, Punkte alle 0.01° (rund 760 m)
  RiverNet netz() => RiverNet.parse({
        'elements': [
          {
            'id': 1,
            'nodes': [for (var i = 0; i <= 10; i++) i + 1],
            'geometry': [for (var i = 0; i <= 10; i++) {'lat': 47.0, 'lon': 8 + i / 100}],
            'tags': {'name': 'Fluss'},
          },
        ],
      });
  SearchArea gebiet({num at = 1000, num now = 1100, double lon = 8.0, List<String> ids = const ['r1'], List<J> stops = const [], J? fa, bool laedt = false}) => searchArea(
      [
        {'lat': 47.0, 'lon': lon, 'at': at, 'names': ['Anna'], 'ids': ids},
      ],
      {srcKey(47, lon): NetSlot(r: 30000, net: netz(), loading: laedt)},
      1,
      now,
      const [],
      (_, _) async => {},
      () {},
      const [],
      stops,
      const [],
      fa);
  AbfStelle stelle(int id, double lon, {bool poi = false}) => AbfStelle(id, 'S$id', LatLng(47, lon), poi: poi);
  AbfRechnung rechnung(SearchArea a, List<AbfStelle> l, {double tempo = 1}) => AbfRechnung(a, tempo, .889, 1.333, '', l);
  const v = AbfVorgaben(reserveMin: 3, ruestMin: 5, umweg: 1.3, kmh: 50);
  J kraft(int id, double lon, {String st = 'free', num at = 1000}) => {'user_id': id, 'name': 'K$id', 'lat': 47.0, 'lon': lon, 'loc_at': at, 'st': st};

  test('Kennwert wie in der Web-App (Werte dort erzeugt)', () {
    AreaPart t(double lat, double lon, num at) => AreaPart('k', const [], LatLng(lat, lon), t: at);
    expect(abfBasis(t(47, 8, 1000), 1, 1.333, ''), 'b0lk8oof15');
    expect(abfBasis(t(47.0512345, 8.3098765, 1766520000), abfTempo(1.61, 15), 1.2, '1.610,2.345,0.000'), 'fl0pqd0ing');
    expect(abfBasis(t(46.9, 7.4, 1766520001), 2.5, 1.333, 'x' * 300), '1l1pkmvfkb9');
  });

  test('Geschwindigkeiten der Abschnitte wie im Web: alle mit drei Stellen, leer ohne gültigen', () {
    const pts = [[47, 8], [47, 8.1]];
    expect(abfAbschnitte([{'v': 1.5, 'pts': pts}, {'v': null, 'pts': pts}]), '1.500,0.000');
    expect(abfAbschnitte([{'v': 0, 'pts': pts}]), '');
    expect(abfAbschnitte(const []), '');
  });

  test('Stellen: Konzeptposten und feste Standorte, ohne Sperren und eigene Markierungen', () {
    final l = abfStellen([
      {'id': 1, 'kind': 'point', 'name': 'Posten', 'cc_id': 5, 'pts': [[47, 8.1]]},
      {'id': 2, 'kind': 'point', 'name': 'frei', 'pts': [[47, 8.1]]},
      {'id': 3, 'kind': 'line', 'cc_id': 5, 'pts': [[47, 8.1], [47, 8.2]]},
    ], [
      {'id': 4, 'name': 'Brücke', 'lat': 47, 'lon': 8.2},
      {'id': 5, 'name': 'Wehr', 'lat': 47, 'lon': 8.3},
    ], (f) => f['id'] == 5);
    expect([for (final s in l) (s.id, s.poi)], [(1, true), (4, false)]);
  });

  test('Wege: Spanne der Person, Reihenfolge, vorbei und nur flussabwärts bis zur Sperre', () {
    final a = gebiet(now: 2000), r = rechnung(a, [stelle(3, 8.05), stelle(2, 8.02), stelle(1, 8.001), stelle(9, 7.9)]);
    final w = abfWege(r, a.parts.single, 2000);
    expect([for (final x in w.wege) x.s.id], [2, 3]);
    expect([for (final x in w.vorbei) x.id], [1]);
    final x = w.wege.first, m = geoDist(const LatLng(47, 8), const LatLng(47, 8.02));
    expect(x.meter, closeTo(m, 2));
    expect(x.frueh, closeTo(1000 + m / 1.333, 3));
    expect(x.spaet, closeTo(1000 + m / .889, 3));
    final g = gebiet(stops: [{'lat': 47.0, 'lon': 8.03, 'pts': null, 'name': 'Wehr'}]);
    expect(g.reach(g.parts.single.key, const LatLng(47, 8.02)), isNotNull);
    expect(g.reach(g.parts.single.key, const LatLng(47, 8.05)), isNull);
  });

  test('Schnellerer Abschnitt: Ankunft früher, Flussdistanz gleich', () {
    final fa = {'pct': 0, 'reaches': [{'id': 1, 'v': 2.0, 'pts': [[47.0, 8.0], [47.0, 8.1]]}]};
    final a = gebiet(fa: fa), w = a.reach(a.parts.single.key, const LatLng(47, 8.04))!;
    expect(w.d, closeTo(w.meter / 2, 2));
  });

  test('Vorschlag: zuerst bereite freie Kraft, Hand vor Auftrag vor Vorschlag, Fahrzeit vor Luftlinie', () {
    final a = gebiet(), r = rechnung(a, [stelle(7, 8.05)]), w = abfWege(r, a.parts.single, 1100).wege;
    final ppl = [kraft(1, 8.09), kraft(2, 8.06), kraft(3, 8.05, st: 'pause'), kraft(4, 8.05, at: 100)];
    final frei = abfFrei(ppl, {}, {'free'}, 1100);
    expect([for (final k in frei) k['user_id']], [1, 2]); // Pause und alter Standort fallen weg
    expect(abfFrei([kraft(5, 8, st: 'travel'), kraft(6, 8)], {6}, {'free'}, 1100).single['user_id'], 5);
    AbfZeile z({Map<int, int> hand = const {}, Map<String, num> zeit = const {}, List<J> tasks = const []}) =>
        abfTeams(w, kraefte: ppl, frei: frei, hand: hand, fahrzeiten: zeit, tasks: tasks, v: v, jetzt: 1100).single;
    expect([z().team!['user_id'], z().wahl, z().fahrzeit], [2, 'vorschlag', false]);
    expect([z(zeit: {'1|7': 1}).team!['user_id'], z(zeit: {'1|7': 1}).fahrzeit, z(zeit: {'1|7': 1}).bereit], [1, true, 1401.0]);
    expect([z(hand: {7: 1}).team!['user_id'], z(hand: {7: 1}).wahl], [1, 'hand']);
    final auftrag = {'id': 9, 'st': 'open', 'users': [{'id': 1}], 'abf': {'sid': 7}};
    expect([z(tasks: [auftrag]).team!['user_id'], z(tasks: [auftrag]).wahl], [1, 'auftrag']);
    expect(z(tasks: [{...auftrag, 'users': const []}]).team, isNull); // an Rolle oder Fahrzeug: kein Vorschlag
  });

  test('Ampel und Reserve: nie günstiger als gerechnet', () {
    expect([abfAmpel(-1, 3), abfAmpel(179, 3), abfAmpel(180, 3)], ['zuspaet', 'knapp', 'reicht']);
    expect([abfReserveTxt(119), abfReserveTxt(-61)], ['Reserve 1 min', 'bis 2 min nach der Person']);
  });

  test('Fristen: nur bei geänderten Grundlagen, sonst prüfen oder warten', () {
    final a = gebiet(), s = [stelle(7, 8.05)], basis = abfBasis(a.parts.single, 1, 1.333, '');
    J t(J abf, [String st = 'open']) => {'id': 9, 'st': st, 'abf': abf};
    final gut = {'sid': 7, 'teil': 'r1', 'basis': basis};
    final gleich = abfFristen(rechnung(a, s), [t(gut), {'id': 8, 'st': 'open'}]);
    expect([gleich.neu, gleich.pruefen], [isEmpty, isEmpty]);
    final neu = abfFristen(rechnung(a, s, tempo: 2), [t(gut)]).neu.single;
    expect([neu.id, neu.bisher], [9, basis]);
    expect(neu.bis, closeTo(1000 + geoDist(const LatLng(47, 8), const LatLng(47, 8.05)) / 2.666, 3));
    expect(abfFristen(rechnung(a, s, tempo: 2), [t(gut, 'done')]).neu, isEmpty);
    expect(abfFristen(rechnung(a, const []), [t(gut)]).pruefen, hasLength(1)); // Stelle entfernt
    expect(abfFristen(rechnung(a, s), [t({...gut, 'teil': 'r2'})]).pruefen, hasLength(1)); // Person gefunden
    // Der Server rechnet selbst: nichts senden, nichts warnen
    for (final r in [rechnung(a, s, tempo: 2), rechnung(a, const [])]) {
      final f = abfFristen(r, [t({...gut, 'srv': 1})]);
      expect([f.neu, f.pruefen], [isEmpty, isEmpty]);
    }
    // Warnung des Servers bleibt, bis die App eine neue Zeit hat
    expect(abfFristen(rechnung(a, s), [t({...gut, 'prf': 1})]).pruefen, hasLength(1));
    final ersatz = abfFristen(rechnung(a, s, tempo: 2), [t({...gut, 'prf': 1})]);
    expect([ersatz.neu, ersatz.pruefen], [hasLength(1), isEmpty]);
    final l = abfFristen(rechnung(gebiet(laedt: true), s, tempo: 2), [t(gut)]);
    expect([l.neu, l.pruefen], [isEmpty, isEmpty]); // Netz lädt noch
    expect(abfPart(a.parts, 'pls'), a.parts.single); // Rettling erst nach dem Auftrag erfasst
  });

  test('Brücke: Verknüpfung mit dem Abfangplan lesen und nur mit Frist senden', () {
    const g = '0193f2a0-7777-7abc-8def-0123456789ab', a = '0193f2a0-1111-7abc-8def-0123456789ab';
    final t = (auftraegeAlt({'auftraege': [{'id': a, 'abfang': {'stelleId': g, 'teil': 'pls', 'basis': 'x1'}}]})['tasks'] as List).single as Map;
    expect(t['abf'], {'sid': Ids.zahl(g), 'teil': 'pls', 'basis': 'x1'});
    J v(J mehr) => ((auftraegeAlt({'auftraege': [{'id': a, 'abfang': {'stelleId': g, 'teil': 'pls', 'basis': 'x1', ...mehr}}]})['tasks'] as List).single as Map)['abf'] as J;
    expect(v({'server': true, 'pruefen': false}), {'sid': Ids.zahl(g), 'teil': 'pls', 'basis': 'x1', 'srv': 1});
    expect(v({'server': false, 'pruefen': true}), {'sid': Ids.zahl(g), 'teil': 'pls', 'basis': 'x1', 'prf': 1});
    final abf = {'sid': Ids.zahl(g), 'teil': 'pls', 'basis': 'x1'};
    expect(auftragAnfrage({'title': 'P', 'ready': 1766520000, 'abf': abf})['abfang'], {'stelleId': g, 'teil': 'pls', 'basis': 'x1'});
    expect(auftragAnfrage({'title': 'P', 'ready': 1766520000}).containsKey('abfang'), isFalse);
  });

  group('Fenster', () {
    IncStore laden() {
      final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000, s = IncStore(demoAccount());
      s.st = {
        'incident': {'id': 1, 'flow_ms': 1.0},
        'features': {'area': 1, 'place': 1, 'task': 1},
        'can_manage': true,
        'abf': {'res': 3, 'prep': 5, 'det': 1.3, 'kmh': 50, 'd0': .889, 'd1': 1.333, 'ok': 1},
        'flow_area': {'pct': 0, 'reaches': const []},
        'participants': [kraft(1, 8.05, at: jetzt), kraft(2, 8.09, at: jetzt)],
        'places': [{'id': 7, 'name': 'Brücke Au', 'lat': 47.0, 'lon': 8.05}],
        'status': {'list': [{'code': 'free', 'avail': 1}], 'p': const {}},
        'tasks': const [],
      };
      s.area = gebiet(at: jetzt - 60, now: jetzt);
      return s;
    }

    testWidgets('zeigt Stelle, Ampel und Vorschlag; der Auftrag ist vorausgefüllt', (t) async {
      t.view.physicalSize = const Size(390 * 3, 844 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final s = laden();
      await t.pumpWidget(MaterialApp(home: Scaffold(body: AbfangPanel(s: s, map: _Map()))));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.text('Brücke Au'), findsOneWidget);
      expect(find.text('reicht'), findsOneWidget);
      expect(find.text('Vorschlag: K1'), findsOneWidget);
      expect(find.textContaining('Luftlinie'), findsWidgets);

      final z = s.abfPlan()!.stellen.single, d = abfDraft(s, z)!;
      expect(d['title'], 'Posten beziehen: Brücke Au');
      expect((d['ready'] as int) % 60, 0);
      expect(d['ready'] as int, lessThanOrEqualTo(z.w.frueh));
      expect((d['abf'] as Map)['teil'], 'r1');

      await t.ensureVisible(find.text('Auftrag erteilen'));
      await t.tap(find.text('Auftrag erteilen'));
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
      expect(t.takeException(), isNull);
      expect(find.text('Posten beziehen: Brücke Au'), findsOneWidget);
      expect(find.textContaining('Bereit bis '), findsOneWidget);
      expect(find.textContaining('Aus dem Abfangplan'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('Warnung des Servers erscheint auch ohne LS', (t) async {
      final s = laden();
      s.area = null;
      s.st!['tasks'] = [{'id': 9, 'st': 'open', 'code': 'A1', 'title': 'Posten', 'abf': {'sid': 7, 'teil': 'pls', 'basis': 'x', 'prf': 1}}];
      await t.pumpWidget(MaterialApp(home: Scaffold(body: AbfangPanel(s: s, map: _Map()))));
      await t.pump();
      expect(find.textContaining('A1: Posten'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('ohne Vorgaben des Servers kein Plan', (t) async {
      final s = laden();
      s.st!.remove('abf');
      expect([s.abf, s.abfPlan(), s.abfStand()], [null, null, null]);
    });
  });
}
