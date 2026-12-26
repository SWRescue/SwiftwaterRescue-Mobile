// Suchqualität (SWRescue/SwiftwaterRescue#215): gemeinsame Testfälle mit Server und Web-App, Rechnung je Uferseite, Brücke, Stand des Einsatzes,
// Angaben beim Erledigen (auch ohne Netz) und Anzeige der Stufen ohne Prozente.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/i18n.dart' show I18n;
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/suchangaben.dart';
import 'package:swiftwater_rescue/inc/suchqualitaet.dart';
import 'package:swiftwater_rescue/inc/swept.dart';
import 'package:swiftwater_rescue/inc/tasks.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' hide J;

final gemeinsam = jsonDecode(File('test/gemeinsam/suchqualitaet.json').readAsStringSync()) as J;
final vorgaben = jm(gemeinsam['vorgaben']);
final b = Suchbewertung.ausJson(vorgaben)!;

/// Gerade nach Norden; links liegt im Westen
LatLng punkt(num nord, [num ost = 0]) => LatLng(47 + nord / 111320, 8 + ost / 111320 / math.cos(47 * math.pi / 180));
List<SwSeg> segmente(int n) => [for (var i = 0; i < n; i++) SwSeg('1:$i', 1, i, [punkt(i * 50), punkt(i * 50 + 50)], 50)];
const langsam = Suchangaben(methode: 'fuss', sicht: 'gut', tempo: 'langsam');
Durchgang auftrag(num von, num bis, {List<String> seiten = const ['l'], Suchangaben? suche = langsam}) =>
    Durchgang(linie: [punkt(von), punkt(bis)], seiten: seiten, von: 1000, zeit: 5000, suche: suche);
SqPunkt spur(LatLng p, num zeit, [List<num> frueher = const []]) => (p: p, zeit: zeit, frueher: frueher);

/// Server des Tests: Fluss nach Norden, Absuche und Meldungen
class _Api extends Api {
  _Api() : super('https://example.invalid/o/sw/', 't');
  final rufe = <(String, J)>[];
  bool netz = true;
  J absuche = {'pts': <Object>[], 'segs': <Object>[]};
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    rufe.add((route, body ?? {}));
    if (route == 'overpass') {
      return {
        'elements': [
          {'id': 1, 'nodes': [for (var i = 0; i <= 10; i++) i + 1], 'geometry': [for (var i = 0; i <= 10; i++) {'lat': punkt(i * 100).latitude, 'lon': 8.0}], 'tags': {'name': 'Fluss'}},
        ],
      };
    }
    if (!netz) throw ApiError('Keine Verbindung');
    return route == 'incident/swept' ? absuche : {'ok': true};
  }
}

class _Konto extends Account {
  _Konto(this._api) : super(id: 'k', base: 'https://example.invalid/o/sw/', username: 'u', token: 't');
  final Api _api;
  @override
  Api get api => _api;
}

class _Store extends IncStore {
  _Store(this.server) : super(_Konto(server));
  final _Api server;
  @override
  Future<void> poll() async {}
}

final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
J erledigt({J? suche}) => {
      'id': 4, 'nr': 4, 'code': 'A4', 'title': 'Linkes Ufer', 'st': 'done', 'place': 'abschnitt', 'side': 'links', 'swept': 1, 'suche': suche, //
      'line': [[punkt(0).latitude, 8.0], [punkt(200).latitude, 8.0]], 'at': jetzt - 3600, 'taken_at': jetzt - 3000, 'closed_at': jetzt - 600,
    };
J laufend() => {...erledigt(), 'st': 'taken', 'swept': 0, 'sweep': 1, 'closed_at': null, 'mine': 1, 'taken_by': {'id': 1, 'name': 'Alex'}};
J stand({Object? bewertung, bool suche = true, List<J>? tasks}) => {
      'incident': {'id': 7, 'flow_ms': 1.0, 'lat': 47.0, 'lon': 8.0},
      'features': {'area': 1, 'swept': 1, 'task': 1},
      'sources': [{'lat': 47.0, 'lon': 8.0, 'at': jetzt - 600}],
      'now': jetzt, 'participants': <J>[], 'tasks': tasks ?? [erledigt(suche: langsam.toJson())], //
      'swept': {'v': 'a', 'm': 30, 'h': 2},
      if (suche) 'suche': {'tempi': vorgaben['tempi'], 'bewertung': bewertung, 'durchgaenge': <J>[]},
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  group('Gemeinsame Testfälle', () {
    for (final f in jl(gemeinsam['durchgang'])) {
      test('Durchgang: ${f['name']}', () => expect(b.durchgang(Suchangaben.ausJson(f['suche'])), f['prozent']));
    }
    for (final f in jl(gemeinsam['gesamt'])) {
      test('Gesamt: ${f['name']}', () {
        expect(sqGesamt((f['durchgaenge'] as List).cast<num>()), f['prozent']);
        expect(b.stufe(f['prozent'] as num), f['stufe']);
      });
    }
    for (final f in jl(gemeinsam['abschnitt'])) {
      test('Abschnitt: ${f['name']}', () {
        num min(Object? v) => (v as num) * 60;
        final d = sqDurchgaenge(
            b,
            [
              for (final a in jl(f['auftraege'])) Durchgang(von: min(a['von']), zeit: min(a['zeit']), suche: Suchangaben.ausJson(a['suche'])),
              for (final m in jl(f['marken'])) Durchgang.marke(min(m['zeit']), Suchangaben.ausJson(m['suche'])),
            ],
            (f['zeiten'] as List).map(min),
            f['zurueckgesetzt'] == null ? null : min(f['zurueckgesetzt']));
        expect(d, f['durchgaenge']);
      });
    }
    for (final f in jl(gemeinsam['tempo'])) {
      test('Tempo: ${f['name']}', () => expect(tempoStufe(Tempogrenze.liste(vorgaben['tempi']), js(f['methode']), (f['meter'] as num) / (f['sekunden'] as num)), f['tempo']));
    }
  });

  // Dieselben Lagen und Werte wie in den Tests der Web-App
  group('Rechnung je Abschnitt', () {
    test('je Uferseite und nur auf der Strecke des Auftrags', () {
      final q = sqRechnen(segmente(4), const [], const {}, [auftrag(0, 100)], 0, b);
      expect([q['1:0']!['l']!.durchgaenge, q['1:0']!['l']!.stufe], [[60], 1]);
      expect([q['1:0']!['r']!.durchgaenge, q['1:0']!['r']!.stufe], [isEmpty, null]);
      expect(q['1:3']!['l']!.durchgaenge, isEmpty);
    });

    test('Spuren ausserhalb der Aufträge, auch frühere; Zurücksetzen', () {
      final p = [spur(punkt(25, -20), 90000, [2000, 50000])];
      var q = sqRechnen(segmente(2), p, const {}, [auftrag(0, 50)], 0, b);
      expect(q['1:0']!['l']!.durchgaenge, [60, 20, 20]);
      expect(q['1:0']!['r']!.durchgaenge, isEmpty);
      q = sqRechnen(segmente(2), p, {'1:0': const SqMarke(zeit: 60000, abgesucht: false)}, [auftrag(0, 50)], 0, b);
      expect(q['1:0']!['l']!.durchgaenge, [20]);
      q = sqRechnen(segmente(2), p, {'1:0:l': const SqMarke(zeit: 90000, abgesucht: true, zurueckgesetzt: 60000)}, [auftrag(0, 50)], 0, b);
      expect(q['1:0']!['l']!.durchgaenge, [20], reason: 'danach wieder markiert, das Zurücksetzen gilt weiter');
    });

    test('Angaben an Marken von Hand für die gemeldete Seite', () {
      final m = SqMarke(zeit: 9000, abgesucht: true, angaben: [Durchgang.marke(9000, const Suchangaben(methode: 'boot', sicht: 'gut', tempo: 'langsam'))]);
      final q = sqRechnen(segmente(2), const [], {'1:0:r': m}, const [], 0, b);
      expect([q['1:0']!['r']!.durchgaenge, q['1:0']!['l']!.durchgaenge, q['1:1']!['r']!.durchgaenge], [[62], isEmpty, isEmpty]);
    });

    test('bewertet genau die Abschnitte, die auch als abgesucht gelten', () {
      final p = [spur(punkt(30, 12), 10), spur(punkt(120, -25), 20), spur(punkt(180, 60), 20)];
      final segs = sweptCalc(segmente(6), [for (final x in p) [x.p.latitude, x.p.longitude, x.zeit, 1]], {'1:5:w': [5, 1, 1]}, 10);
      final q = sqRechnen(segs, p, {'1:5:w': const SqMarke(zeit: 5, abgesucht: true)}, const [], 10, b);
      expect(segs.any((s) => s.sides['l']!.at != null), isTrue);
      for (final s in segs) {
        for (final u in swSides) {
          expect(q[s.k]![u]!.durchgaenge.isNotEmpty, s.sides[u]!.at != null, reason: '${s.k} $u');
        }
      }
    });

    test('Tempo aus der Spur, ohne Pausen und nur mit genügend Punkten', () {
      final linie = [punkt(0), punkt(1000)], s = [for (var i = 0; i < 11; i++) (p: punkt(i * 20), zeit: 1000 + i * 40)];
      expect(tempoAusSpur(linie, s, 0, 30), closeTo(.5, .01));
      expect(tempoAusSpur(linie, [...s, (p: punkt(200), zeit: 9000)], 0, 30), closeTo(.5, .01));
      expect(tempoAusSpur(linie, s.take(3), 0, 30), isNull);
      expect(tempoAusSpur(linie, s, 5000, 30), isNull);
    });
  });

  group('Brücke', () {
    test('Suche der Lage: ohne Funktion nichts, ohne Freigabe keine Bewertung', () {
      expect(sucheAlt(null), isNull);
      final r = sucheAlt({'tempi': vorgaben['tempi'], 'bewertung': null, 'durchgaenge': <J>[]})!;
      expect(Suchbewertung.ausJson(r['bewertung']), isNull);
      expect(Tempogrenze.liste(r['tempi']).single.schnellAb, 1.2);
      final d = jl(sucheAlt({
        'durchgaenge': [
          {'linie': [[47, 8], ['47.1', 8]], 'seite': 'rechts', 'von': '2026-12-26T10:00:00Z', 'zeit': '2026-12-26T10:10:00Z', 'suche': null},
        ],
      })!['durchgaenge']).single;
      expect([d['line'], d['side'], (d['at'] as int) - (d['von'] as int)], [[[47, 8], [47.1, 8]], 'rechts', 600]);
    });

    test('Zahlen als Text; bestätigt nur mit Zeitpunkt', () {
      final t = Suchbewertung.ausJson({
        'richtwerte': [{'methode': 'fuss', 'sicht': 'gut', 'tempo': 'langsam', 'prozent': '60'}],
        'standard': '20',
        'stufen': [{'name': 'a', 'farbe': '#111111', 'ab': '0'}, {'name': 'b', 'farbe': '#222222', 'ab': '50'}],
        'bestaetigt': '2026-12-26T10:00:00Z',
      })!;
      expect([t.durchgang(langsam), t.stufe(60), t.bestaetigt, b.bestaetigt], [60, 1, true, false]);
    });

    test('Absuche mit früheren Zeiten, Zurücksetzen und Angaben', () {
      final r = absucheAlt({
        'punkte': [{'breite': 47, 'laenge': 8, 'zeit': '2026-12-26T10:00:00Z', 'kontoId': null, 'frueher': ['2026-12-26T08:00:00Z']}, {'breite': 47, 'laenge': 9, 'zeit': '2026-12-26T10:00:00Z', 'kontoId': null}],
        'abschnitte': [
          {'schluessel': '1:0:l', 'zeit': '2026-12-26T10:00:00Z', 'abgesucht': true, 'kontoId': null, 'zurueckgesetzt': '2026-12-26T09:00:00Z', 'angaben': [{'zeit': '2026-12-26T10:00:00Z', 'suche': {'methode': 'boot'}}]},
        ],
      });
      final p = (r['pts'] as List).cast<List>(), x = (r['segs'] as List).single as List;
      expect([(p[0][2] as int) - ((p[0][4] as List).single as int), p[1][4]], [7200, isEmpty]);
      expect([x.take(3).toList(), (x[1] as int) - (jm(x[4])['rst'] as int), jl(jm(x[4])['angaben']).single['suche']], [['1:0:l', x[1], 1], 3600, {'methode': 'boot'}]);
    });

    test('Angaben am Auftrag', () {
      final t = jl(auftraegeAlt({'auftraege': [{'id': '0193f2a0-1111-7abc-8def-0123456789ab', 'suche': langsam.toJson()}]})['tasks']).single;
      expect(suchangabenText(Suchangaben.ausJson(t['suche'])!), 'Sicht gut · zu Fuss · Tempo langsam');
    });
  });

  group('Stand des Einsatzes', () {
    Future<_Store> laden(J st, [J? absuche]) async {
      final s = _Store(_Api())..st = st;
      if (absuche != null) s.server.absuche = absuche;
      await s.sweptSync();
      await Future<void>.delayed(Duration.zero); // Gewässernetz da, neu gerechnet
      expect(s.swSegs, isNotEmpty);
      return s;
    }

    test('Bewertung des Servers: Stufe je Seite aus dem erledigten Auftrag', () async {
      final s = await laden(stand(bewertung: vorgaben));
      expect([s.swStufe('1:0', 'l')?.name, s.swStufe('1:0', 'r')], ['mittel', null]);
      // zweite Suche mit dem Boot, von Hand mit Angaben gemeldet: 60 % und 62 % zusammen
      final zeit = jetzt - 60;
      final z = await laden(stand(bewertung: vorgaben), {'pts': <Object>[], 'segs': [['1:0:l', zeit, 1, 1, {'frueher': <int>[], 'rst': null, 'angaben': [{'at': zeit, 'suche': {'methode': 'boot', 'sicht': 'gut', 'tempo': 'langsam'}}]}]]});
      expect([z.swQual!['1:0']!['l']!.durchgaenge, z.swStufe('1:0', 'l')!.name], [[60, 62], 'hoch']);
    });

    test('Ohne Bewertung oder ohne Funktion keine Stufen; fällt sie weg, verschwinden sie', () async {
      for (final st in [stand(), stand(suche: false)]) {
        final s = await laden(st);
        expect([s.swBewertung, s.swQual, s.swStufe('1:0', 'l'), s.swSegs.first.sides['l']!.at], [null, null, null, isNotNull]);
      }
      final s = await laden(stand(bewertung: vorgaben));
      s.st = stand();
      await s.sweptSync();
      expect(s.swStufe('1:0', 'l'), isNull);
    });

    test('Mit Bewertung lädt die App alle Zeilen, damit nachgelieferte Zeiten zählen', () async {
      final s = await laden(stand(bewertung: vorgaben), {'pts': [[47.0, 8.0, jetzt, 1, <int>[]]], 'segs': <Object>[]});
      s.st = {...stand(bewertung: vorgaben), 'swept': {'v': 'b', 'm': 30, 'h': 2}};
      await s.sweptSync();
      expect([for (final (r, x) in s.server.rufe) if (r == 'incident/swept') x['since']], [0, 0]);
    });

    test('Tempo nur für die Person, die übernommen hat', () async {
      final a = laufend(), pts = [for (var i = 0; i < 11; i++) [punkt(i * 20).latitude, 8.0, jetzt - 2000 + i * 40, 1, <int>[]]];
      final s = await laden(stand(tasks: [a]), {'pts': pts, 'segs': <Object>[]});
      s.me = {'id': 1};
      expect(await s.sucheTempo(a), closeTo(.5, .02));
      s.me = {'id': 2};
      expect(await s.sucheTempo(a), isNull);
    });
  });

  group('Erledigen', () {
    Future<_Store> oeffnen(WidgetTester t, {bool angaben = true, bool suche = true, J? a}) async {
      t.view.physicalSize = const Size(390 * 2, 1400 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final s = _Store(_Api())
        ..st = stand(suche: suche)
        ..me = {'id': 1};
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => taskDone(c, s, a ?? laufend(), angaben: angaben), child: const Text('auf'))))));
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      return s;
    }

    Future<void> senden(WidgetTester t) async {
      await t.tap(find.widgetWithText(FilledButton, 'Erledigt melden'));
      await t.pumpAndSettle();
    }

    testWidgets('drei Tipps, nochmals tippen nimmt zurück', (t) async {
      final s = await oeffnen(t);
      for (final k in ['suche-sicht-gut', 'suche-methode-fuss', 'suche-tempo-schnell', 'suche-tempo-schnell']) {
        await t.tap(find.byKey(Key(k)));
        await t.pump();
      }
      await senden(t);
      final (r, x) = s.server.rufe.single;
      expect([r, x['suche']], ['incident/task/status', {'methode': 'fuss', 'sicht': 'gut', 'tempo': null, 'eingeschraenkt': false}]);
    });

    testWidgets('ohne Angaben geht nichts mit', (t) async {
      final s = await oeffnen(t);
      await senden(t);
      expect(s.server.rufe.single.$2.containsKey('suche'), isFalse);
    });

    testWidgets('ohne Netz wartet der Auftrag samt Angaben', (t) async {
      final s = await oeffnen(t);
      s.server.netz = false;
      await t.tap(find.byKey(const Key('suche-eingeschraenkt')));
      await t.pump();
      await senden(t);
      final e = AusgangEintrag.ausJson(jsonDecode(jsonEncode(s.ausgang.eintraege.single)) as J);
      expect([e.art, e.body['suche'], e.body['erfasst_um']], ['auftrag', {'methode': null, 'sicht': null, 'tempo': null, 'eingeschraenkt': true}, isNotNull]);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 10));
    });

    testWidgets('keine Fragen in der Anfahrt, ohne Abschnitt und ohne die Funktion', (t) async {
      await oeffnen(t, angaben: false);
      expect([find.text('Erledigt melden'), find.byType(SuchangabenFeld)], [findsOneWidget, findsNothing]);
      await t.pumpWidget(const SizedBox());
      await oeffnen(t, suche: false);
      expect(find.byType(SuchangabenFeld), findsNothing);
      await t.pumpWidget(const SizedBox());
      await oeffnen(t, a: {...laufend(), 'place': 'ohne'});
      expect(find.byType(SuchangabenFeld), findsNothing);
    });

    testWidgets('Vorschlag des Tempos je Methode, die Wahl von Hand geht vor', (t) async {
      Suchangaben? w;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SuchangabenFeld(ms: .4, grenzen: Tempogrenze.liste(vorgaben['tempi']), onChanged: (v) => w = v))));
      Future<void> tippen(String k) async {
        await t.tap(find.byKey(Key('suche-$k')));
        await t.pump();
      }

      expect(find.text('aus der Spur: 1.4 km/h'), findsOneWidget);
      await tippen('methode-boot');
      expect([w!.methode, w!.tempo], ['boot', null]);
      await tippen('methode-fuss');
      expect([w!.methode, w!.tempo], ['fuss', 'langsam']);
      await tippen('tempo-schnell');
      expect(w!.tempo, 'schnell');
      await tippen('tempo-schnell');
      expect(w!.tempo, isNull);
      await tippen('methode-fuss');
      expect(w, isNull);
    });
  });

  group('Anzeige', () {
    String alles(WidgetTester t) => [for (final x in t.widgetList<RichText>(find.byType(RichText))) x.text.toPlainText()].join('\n');

    testWidgets('Stufen mit Namen und Hinweis bei unbestätigten Werten, nie Prozente', (t) async {
      final q = sqRechnen(segmente(1), const [], const {}, [auftrag(0, 50)], 0, b)['1:0']!;
      Widget seite(Suchbewertung x) => MaterialApp(home: Scaffold(body: Column(children: [StufenLegende(b: x), ...stufenJeSeite(x, q)])));
      await t.pumpWidget(seite(b));
      expect(find.text('⚠ Werte nicht bestätigt'), findsNWidgets(2));
      expect(alles(t), allOf(contains('Linkes Ufer: mittel · Durchgänge: 1'), contains('noch nicht abgesucht'), isNot(contains('%')), isNot(contains('60'))));
      expect(find.textContaining('Rechtes Ufer'), findsNothing);
      await t.tap(find.byType(StufenLegende));
      await t.pump();
      expect(find.textContaining('keine Garantie'), findsNWidgets(2));
      await t.pumpWidget(seite(Suchbewertung.ausJson({...vorgaben, 'bestaetigt': '2026-12-26T10:00:00Z'})!));
      expect(find.textContaining('nicht bestätigt'), findsNothing);
    });

    testWidgets('Übersetzt mit dem Wortlaut der Web-App, Namen der Stufen bleiben', (t) async {
      I18n.setDict(jsonDecode(File('assets/i18n/fr.json').readAsStringSync()) as J, 'fr');
      addTearDown(() => I18n.setDict({}, 'de'));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: Column(children: [StufenLegende(b: b), SuchangabenFeld(ms: .4, onChanged: (_) {})])))));
      for (final x in ['bonne', 'à pied', 'lente', 'd’après la trace : 1.4 km/h', '⚠ Valeurs non confirmées', 'pas encore fouillé', 'mittel']) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
    });

    test('jeder feste Text steht in allen Wörterbüchern', () {
      final texte = {
        for (final m in RegExp(r"'((?:Sicht|Methode|Tempo)(?:: [^']+)?|Stellen[^']+|Drei Tipps[^']+|z\. B\. Geb[^']+|Richtwerte zum[^']+|Werte nicht[^']+|noch nicht[^']+|Suchqualität)'").allMatches(File('lib/inc/suchangaben.dart').readAsStringSync())) m[1]!,
        'aus der Spur: {0} km/h', 'Durchgänge: {0}', //
      };
      expect(texte.length, 22);
      for (final l in ['en', 'fr', 'it']) {
        final d = jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map;
        expect(texte.where((x) => !d.containsKey(x)), isEmpty, reason: l);
      }
    });
  });
}
