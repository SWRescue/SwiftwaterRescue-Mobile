// Ausbildungen als Voraussetzung: Laden nur wenn eingeschaltet, Regeln, Sperren und Anzeige, eine Rückfrage für Ausbildung und Rang,
// Warteschlangen, Fahrten und Reservationen
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/fahrten.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/inc/ausbildungen.dart';
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/reservationen.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/uebergabe.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/ausbildungsmangel.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show Bruecke;
import 'package:swiftwater_rescue/neu/rangfrage.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'karte_attrappe.dart';
import 'raenge_test.dart' show anna, beat, direkt, einsatz, fue, g, ich, leitungOpt, rolle, stand, store, typA, typB, z;
import 'reservationen_test.dart' show bus, helm, jetzt, katalog, material, planungen;
import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const boot = 51, sanitaet = 52, seil = 53, alt = 54;

/// Ich: Boot gültig, Sanität abgelaufen; Anna: Boot und Seil
Map<String, dynamic> daten({bool an = true}) => {
      'an': an,
      'ausbildungen': [
        {'id': g(boot), 'name': 'Bootsführer', 'aktiv': true},
        {'id': g(sanitaet), 'name': 'Erste Hilfe', 'aktiv': true},
        {'id': g(seil), 'name': 'Seiltechnik', 'aktiv': true},
        {'id': g(alt), 'name': 'Altkurs', 'aktiv': false},
      ],
      'personen': [
        {'kontoId': g(ich), 'faehigkeiten': [g(boot)]},
        {'kontoId': g(anna), 'faehigkeiten': [g(boot), g(seil)]},
      ],
      'eigene': [
        {'faehigkeitId': g(boot), 'gueltig': true, 'gueltigBis': null},
        {'faehigkeitId': g(sanitaet), 'gueltig': false, 'gueltigBis': '2026-08-31'},
      ],
      'bedarfe': [
        bedarf('einrueckoption', direkt, [boot, sanitaet, seil], typ: typA),
        bedarf('einrueckoption', leitungOpt, [seil], typ: typA),
        bedarf('spezialrolle', rolle, [sanitaet, seil], typ: typA, eine: true),
        bedarf('fuehrung', typA, [seil]),
        bedarf('spezialrolle', rolle, [seil], typ: typB, nurAbloesung: true),
        bedarf('fuehrung', typB, [alt]),
      ],
    };

Map<String, dynamic> bedarf(String art, int id, List<int> f, {int? typ, bool eine = false, bool nurAbloesung = false}) => {
      'art': art,
      'id': g(id),
      'bedarf': {'faehigkeiten': [for (final x in f) g(x)], 'eineGenuegt': eine},
      'nurAbloesung': nurAbloesung,
      'einsatztypId': typ == null ? null : g(typ),
    };

const angaben = {
  'ausbildungen': [
    {'id': 'x', 'name': 'Seiltechnik', 'gueltigBis': null},
    {'id': 'y', 'name': 'Erste Hilfe', 'gueltigBis': '2020-08-31'},
  ],
  'eineGenuegt': false,
  'keineAusnahme': false,
};
const wasFehlt = 'Seiltechnik fehlt, Erste Hilfe abgelaufen am 31.08.2020';

class _Store extends IncStore {
  _Store(Api api) : super(TestKonto(api));
  @override
  Future<void> poll() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() => rangFrage = ausbildungFrage = null);

  group('Regeln', () {
    final a = Ausbildungen.ausJson(daten()), heute = DateTime(2026, 12, 26);

    test('aus: nichts ist bekannt, nichts nötig', () {
      for (final j in [null, <String, dynamic>{}, daten(an: false), 'x']) {
        final x = Ausbildungen.ausJson(j);
        expect([x.an, x.von(z(anna)), x.text('fuehrung', z(typA)), x.fehltMir('fuehrung', z(typA)), x.erfuellt(z(beat), 'fuehrung', z(typA))], [false, isEmpty, '', null, true]);
      }
    });

    test('Text: alle mit Komma, eine genügt mit Schrägstrich, je Einsatztyp', () {
      expect(a.text('einrueckoption', z(direkt), z(typA)), 'Bootsführer, Erste Hilfe, Seiltechnik');
      expect(a.text('spezialrolle', g(rolle), g(typA)), 'Erste Hilfe / Seiltechnik');
      expect(a.text('einrueckoption', z(direkt), z(typB)), '');
    });

    test('Nur für die Ablösung oder deaktiviert: schränkt nichts ein', () {
      expect([a.text('spezialrolle', z(rolle), z(typB)), a.text('fuehrung', z(typB))], ['', '']);
      expect(a.fehltMir('fuehrung', z(typB)), isNull);
    });

    test('Was mir fehlt; der letzte Tag gilt noch', () {
      expect(a.fehltMir('einrueckoption', z(direkt), z(typA), heute)!.text(heute), 'Erste Hilfe abgelaufen am 31.08.2026, Seiltechnik fehlt');
      final b = Ausbildungen.ausJson(daten()..['eigene'] = [{'faehigkeitId': g(seil), 'gueltig': true, 'gueltigBis': '2026-12-26'}]);
      expect(b.fehltMir('fuehrung', z(typA), null, heute), isNull);
      expect(b.fehltMir('spezialrolle', z(rolle), z(typA), heute), isNull, reason: 'eine genügt');
      expect(b.fehltMir('fuehrung', z(typA), null, DateTime(2026, 12, 27))?.fehlend.single.bis, '2026-12-26', reason: 'ohne Netz weitergerechnet');
    });

    test('Andere: erfüllt nur, was bekannt ist', () {
      expect([for (final p in [anna, beat]) a.erfuellt(z(p), 'spezialrolle', z(rolle), z(typA))], [true, false]);
      expect(a.erfuellt(z(anna), 'einrueckoption', z(direkt), z(typA)), isFalse);
      expect(a.von(z(anna)), ['Bootsführer', 'Seiltechnik']);
    });

    test('Mangel und Lücke: Namen bleiben, wie sie sind', () {
      final m = Ausbildungsmangel.ausJson({...angaben, 'eineGenuegt': true, 'rang': 'Offizier'})!;
      expect(m.text(), '$wasFehlt (eine genügt)');
      expect(m.frage, allOf(contains('«Offizier»'), contains(wasFehlt)));
      expect(Ausbildungsmangel.ausJson(jsonDecode(jsonEncode(m)))!.frage, m.frage, reason: 'übersteht das Speichern');
      expect(Ausbildungsmangel.ausJson({'fehlend': [{'name': '{1}', 'gueltigBis': '2999-01-31'}]})!.text(), '{1} nur gültig bis 31.01.2999');
      expect([Ausbildungsmangel.ausJson(null), Ausbildungsmangel.ausJson({'ausbildungen': <Object>[]}), ausbildungLuecke(null)], [null, null, null]);
      expect(ausbildungLuecke({'person': 'Anna Muster', 'fehlt': 'Boot', 'bestaetigtVon': 'Beat Muster'}), '⚠ Anna Muster: Boot. Ausnahme von Beat Muster.');
      expect(ausbildungLuecke({'person': 'Anna Muster', 'fehlt': 'x', 'bestaetigungNoetig': true, ...angaben}), '⚠ Anna Muster: $wasFehlt. Die Ausnahme ist nochmals zu bestätigen.');
    });
  });

  test('Laden: nur eingeschaltet; ein Fehler lässt den letzten Stand', () async {
    final api = TestApi({'quals': {'data': daten()}});
    final s = _Store(api)..me = {'id': z(ich)};
    await s.voraussetzungenLaden();
    expect([api.aufrufe, s.ausbildungen.an], [isEmpty, false]);
    s.me = {'id': z(ich), 'quals': 1};
    await s.voraussetzungenLaden();
    expect([api.aufrufe.single.$1, s.ausbildungen.von(z(ich))], ['quals', ['Bootsführer']]);
    api.antworten['quals'] = ApiError('weg', 404);
    await s.voraussetzungenLaden();
    expect(s.ausbildungen.an, isTrue);
    api.antworten['quals'] = {'data': daten(an: false)};
    await s.voraussetzungenLaden();
    expect(s.ausbildungen.an, isFalse);
  });

  group('Brücke', () {
    http.Response json(Object j, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(j)), status);
    http.Response nein(String code, int status, {bool rang = false}) => json({'code': code, 'title': 'Titel', ...angaben, if (rang) 'rang': 'Offizier'}, status);

    Future<List<http.Request>> mit(String name, http.Response Function(http.Request r) schreiben, Future<void> Function(Api api) tun) async {
      final anfragen = <http.Request>[];
      await http.runWithClient(() async {
        final token = NeuToken(name, Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'ausb-$name')).text;
        final api = Api('https://example.invalid/', token);
        Bruecke.fuer(api.base, token)!.einsatz = g(einsatz);
        await tun(api);
      }, () => MockClient((r) async {
        anfragen.add(r);
        return schreiben(r);
      }));
      return anfragen;
    }

    Future<ApiError?> fehler(Future<Object?> f) async {
      try {
        await f;
        return null;
      } on ApiError catch (e) {
        return e;
      }
    }

    final body = {'user_id': z(anna), 'role_id': z(rolle)};
    http.Response Function(http.Request r) server({bool rang = false}) => (r) {
          final j = r.body.startsWith('{') ? jsonDecode(r.body) as Map : const {};
          return j['ausbildungBestaetigt'] == true && (!rang || j['rangBestaetigt'] == true) ? json({}) : nein('ausbildung.bestaetigen', 409, rang: rang);
        };

    for (final rang in [false, true]) {
      test('Ausnahme mit Ja${rang ? ', dazu der Rang: eine Rückfrage für beides' : ''}', () async {
        final gefragt = <Ausbildungsmangel>[];
        rangFrage = (_) async => fail('keine zweite Rückfrage');
        ausbildungFrage = (m) async {
          gefragt.add(m);
          return true;
        };
        final a = await mit('ja$rang', server(rang: rang), (api) => api.call('incident/role/set', body: body));
        expect([gefragt.single.text(), gefragt.single.rang], [wasFehlt, rang ? 'Offizier' : null]);
        expect(a, hasLength(2));
        expect([a[0].method, a[0].url], [a[1].method, a[1].url]);
        expect(jsonDecode(a[1].body), {...jsonDecode(a[0].body) as Map, 'ausbildungBestaetigt': true, if (rang) 'rangBestaetigt': true});
      });
    }

    test('Abbrechen, ohne Oberfläche und beim Nachsenden: nur eine Anfrage, Fehler sagt, was fehlt', () async {
      for (final (n, frage) in <Future<bool> Function(Ausbildungsmangel)?>[(_) async => false, null, (_) async => fail('keine Rückfrage')].indexed) {
        ausbildungFrage = frage;
        ApiError? f;
        final a = await mit('nein$n', server(), (api) async {
          Future<Object?> los() => api.call('incident/role/set', body: body);
          f = await fehler(n == 2 ? ohneRangfrage(los) : los());
        });
        expect(a, hasLength(1));
        expect([f?.status, f?.code, f?.message, f?.mangel?.text()], [409, codeAusbildungBestaetigen, 'Es fehlt eine nötige Ausbildung: $wasFehlt. Ohne Bestätigung wurde nichts geändert.', wasFehlt]);
      }
    });

    test('gesperrt: keine Rückfrage, verständlicher Text', () async {
      ausbildungFrage = (_) async => fail('keine Rückfrage');
      ApiError? f;
      final a = await mit('zu', (_) => nein('ausbildung.fehlt', 403), (api) async => f = await fehler(api.call('incident/role/set', body: body)));
      expect(a, hasLength(1));
      expect(f?.message, 'Dafür fehlt die nötige Ausbildung: $wasFehlt.');
    });

    test('Fahrt starten: beide Bestätigungen kommen an, ohne Rang steht nichts davon', () async {
      final a = await mit('fahrt', (_) => json({'id': g(1)}), (api) async {
        await api.call('trips/start', body: {'fahrzeugId': g(2), 'ohneAusbildung': true, 'rangBestaetigt': true});
        await api.call('trips/start', body: {'fahrzeugId': g(2), 'ohneAusbildung': false});
      });
      expect(jsonDecode(a[0].body), containsPair('ohneAusbildung', true));
      expect(jsonDecode(a[0].body), containsPair('rangBestaetigt', true));
      expect(jsonDecode(a[1].body), isNot(contains('rangBestaetigt')));
    });

    test('Ausbildungen kommen vom Endpunkt der Organisation', () async {
      final a = await mit('dev', (_) => json(daten()), (api) async => expect(Ausbildungen.ausJson((await api.call('quals'))['data']).an, isTrue));
      expect('${a.single.method} ${a.single.url.path}', 'GET /api/t/dev/ausbildungen');
    });

    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('AusbildungenDto'), containsAll(['an', 'ausbildungen', 'personen', 'eigene', 'bedarfe']));
      expect(f('FaehigkeitKurz'), containsAll(['id', 'name', 'aktiv']));
      expect(f('AusbildungenPersonDto'), containsAll(['kontoId', 'faehigkeiten']));
      expect(f('EigeneAusbildungDto'), containsAll(['faehigkeitId', 'gueltig', 'gueltigBis']));
      expect(f('BedarfDto'), containsAll(['art', 'id', 'bedarf', 'nurAbloesung', 'einsatztypId']));
      expect(f('Ausbildungsbedarf'), containsAll(['faehigkeiten', 'eineGenuegt']));
      expect(f('Ausbildungsmangel'), containsAll(['fehlend', 'eineGenuegt', 'keineAusnahme']));
      expect(f('FehlendeAusbildung'), containsAll(['name', 'gueltigBis']));
      expect(f('AusbildungslueckeDto'), containsAll(['person', 'fehlt', 'bestaetigtVon', 'bestaetigungNoetig', 'keineAusnahme', 'ausbildungen']));
      expect(f('MeineRechteDto'), contains('ausbildungen'));
      expect(f('EinsatzkraftDto'), containsAll(['ausbildungen', 'ausbildungFehlt']));
      expect(f('EinsatzausbildungDto'), contains('name'));
      for (final n in ['KatalogfahrzeugDto', 'KatalogartikelDto']) {
        expect(f(n), contains('mangel'), reason: n);
      }
      for (final n in ['FreierPostenDto', 'MeinDienstDto', 'FahrzeugwahlDto']) {
        expect(f(n), contains('ausbildungFehlt'), reason: n);
      }
      for (final n in ['ReservationDto', 'FahrzeugreservationDto', 'BelegungDto', 'FahrtDto']) {
        expect(f(n), contains('ausbildung'), reason: n);
      }
      for (final n in ['AnnehmenAnfrage', 'SpezialrolleAnfrage', 'AbloesungAnfrage', 'UebergabeAnbietenAnfrage', 'FuehrungUebernehmenAnfrage', 'StellvertretungAnfrage', 'ReservationAnfrage', 'FahrzeugreservationAnfrage', 'SelbstausleiheAnfrage']) {
        expect(f(n), containsAll(['ausbildungBestaetigt', 'rangBestaetigt']), reason: n);
      }
      expect(f('FahrtStartenAnfrage'), containsAll(['ohneAusbildung', 'rangBestaetigt']));
    });
  });

  group('Warteschlangen', () {
    test('Ausgang: wartet auf die Antwort, bestätigt nie von selbst', () async {
      final a = Ausgang('k');
      await a.vormerken(AusgangEintrag('join', 'incident/join', {'mode': 'direct'}, DateTime.now().millisecondsSinceEpoch, 'join'));
      ausbildungFrage = (_) async => true;
      final r = await a.abarbeiten((e) async {
        expect(await ausbildungsausnahme(Ausbildungsmangel.ausJson(angaben)), isFalse);
        throw ApiError('x', 409, null, codeAusbildungBestaetigen);
      });
      expect([r.rueckfragen.single.art, r.gesendet, r.abgelehnt], ['join', isEmpty, isEmpty]);
    });

    test('Fahrt: Frage nennt Ausbildung und Rang, ein Ja bestätigt beides', () {
      final m = Ausbildungsmangel.ausJson({...angaben, 'rang': 'Offizier'});
      expect(fahrtFrage(codeAusbildung, m), m!.frage);
      expect(fahrtFrage(codeAusbildung, null), fahrtRueckfragen[codeAusbildung], reason: 'älterer Server');
      expect(mitBestaetigung({}, bestaetigteCodes(codeAusbildung, m)), {'trotzdemSpeichern': false, 'ohneAusbildung': true, 'rangBestaetigt': true});
      expect(bestaetigteCodes(codeAusbildung, Ausbildungsmangel.ausJson(angaben)), {codeAusbildung});
      final e = PufferEintrag('fahrt', {}, 1)
        ..code = codeAusbildung
        ..fehler = 'x'
        ..mangel = m;
      final wieder = PufferEintrag.ausJson(jsonDecode(jsonEncode(e.toJson())) as J);
      expect(wartendeFrage(wieder.code, wieder.mangel), m.frage);
    });
  });

  group('Oberfläche', () {
    IncStore mitAusbildungen(TestApi api, {J? st}) => store(api, st: st, raenge: false)..ausbildungen = Ausbildungen.ausJson(daten());

    Future<void> menue(WidgetTester t, IncStore s) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: KarteAttrappe(), openPrefs: () {}, plsPick: (_, {res}) async {}))));
      await t.pump();
    }

    bool offen(WidgetTester t, String name) => t.widget<FilledButton>(find.ancestor(of: find.textContaining(name), matching: find.byType(FilledButton))).onPressed != null;

    testWidgets('Annehmen: nötige Ausbildung und Sperre; je Einsatztyp', (t) async {
      final s = mitAusbildungen(TestApi({}));
      await menue(t, s);
      expect(find.textContaining('🔒 Ausbildung: Bootsführer, Erste Hilfe, Seiltechnik'), findsOneWidget);
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [false, false]);
      expect(find.text(ausbildungGesperrtText()), findsOneWidget);
      expect(find.textContaining('Rang'), findsNothing);
      s.st = stand(fuehrung: fue());
      s.ping();
      await t.pump();
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [false, true], reason: 'niemand führt');
      s.st = stand(typ: typB);
      s.ping();
      await t.pump();
      expect(find.textContaining('Ausbildung'), findsNothing);
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [true, true]);
    });

    testWidgets('Leitung übernehmen: Hinweis, was mir fehlt', (t) async {
      await hoch(t);
      final s = mitAusbildungen(TestApi({}), st: stand(leitung: true, fuehrung: fue(id: anna, dep: ich)));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: FuePanel(s: s, map: KarteAttrappe()))));
      await t.pump();
      expect(find.text('⚠ Dafür braucht es eine Ausbildung: Seiltechnik fehlt. Es geht nur mit bestätigter Ausnahme.'), findsOneWidget);
    });

    testWidgets('Einsatzkraft: Ausbildungen, und was für die Funktion fehlt', (t) async {
      expect(ausbildungZeilen({}), isEmpty);
      await t.pumpWidget(MaterialApp(home: Column(children: ausbildungZeilen({'quals': ['Bootsführer', 'Seiltechnik'], 'qual_miss': 'Erste Hilfe'}))));
      expect(find.text('🎓 Bootsführer, Seiltechnik'), findsOneWidget);
      expect(find.text('⚠ Ausbildung fehlt: Erste Hilfe'), findsOneWidget);
    });

    for (final keine in [false, true]) {
      testWidgets('Reservieren: ${keine ? 'ohne Ausnahme gesperrt' : 'nur mit Freigabe'}', (t) async {
        await hoch(t);
        final k = katalog(), a = material(), mangel = {'fehlend': angaben['ausbildungen'], 'eineGenuegt': false, 'keineAusnahme': keine};
        jl(k['fahrzeuge']).firstWhere((f) => f['id'] == bus).addAll({'mangel': mangel, 'ausbildungFehlt': true});
        jl(a['artikel']).single.addAll({'mangel': mangel, 'faehigkeitFehlt': true});
        final s = store(TestApi({'res/plans': planungen, 'trips/mine': {'personen': <dynamic>[]}, 'res/vehicles': k, 'material/catalog': a}), raenge: false);
        await t.pumpWidget(MaterialApp(home: ReservierenSeite(s: s, uhr: jetzt)));
        await t.pumpAndSettle();
        expect(find.text('⚠ $wasFehlt. ${keine ? 'Eine Ausnahme ist nicht möglich.' : 'Es braucht eine Freigabe.'}'), findsNWidgets(2));
        expect(t.widget<IconButton>(find.byKey(const ValueKey('mehr-$helm'))).onPressed == null, keine);
        expect(t.widget<CheckboxListTile>(find.descendant(of: find.byKey(const ValueKey('fahrzeug-$bus')), matching: find.byType(CheckboxListTile), matchRoot: true)).onChanged == null, keine);
        if (keine) return;
        await t.tap(find.byKey(const ValueKey('fahrzeug-$bus')));
        await t.pump();
        expect(find.text('Beantragen'), findsOneWidget);
      });
    }
  });

  test('Wörterbücher: jeder Text ist in allen Sprachen da', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    Ausbildungsmangel m({bool eine = false, bool keine = false, String? rang}) =>
        Ausbildungsmangel(const [(name: 'Qx', bis: null), (name: 'Qy', bis: '2020-01-31'), (name: 'Qz', bis: '2999-01-31')], eineGenuegt: eine, keineAusnahme: keine, rang: rang);
    final a = Ausbildungen.ausJson(daten());
    final texte = <String Function()>[
      () => m().text(), () => m(eine: true).text(), () => m().frage, () => m(rang: 'Qr').frage, () => ausbildungNoetig('Qx'), ausbildungGesperrtText,
      () => ausbildungReservation(m()), () => ausbildungReservation(m(keine: true)),
      () => ausbildungLuecke({'person': 'Qp', 'fehlt': 'Qx', 'bestaetigungNoetig': true})!, () => ausbildungLuecke({'person': 'Qp', 'fehlt': 'Qx', 'bestaetigungNoetig': true, 'keineAusnahme': true})!,
      () => a.hinweis('fuehrung', z(typA), z(ich), ich: true)!, () => a.hinweis('fuehrung', z(typA), z(beat), ich: false)!,
      () => trMit('Ausbildung fehlt: {0}', ['Qx']), () => trMit('Dir fehlt: {0}', ['Qx']), () => tr('Dein Platz gilt als offen, bis die Leitung ihn bestätigt.'),
      () => tr('⚠ Dir fehlt die nötige Ausbildung. Als zuständige Person kannst du die Ausnahme selbst bestätigen.'),
      for (final c in [codeAusbildungBestaetigen, codeAusbildungFehlt]) ...[() => tr(ausbildungFehlerText(c, null)!), () => ausbildungFehlerText(c, m())!],
    ];
    I18n.setDict({}, 'de');
    final de = [for (final f in texte) f()];
    for (final l in ['en', 'fr', 'it']) {
      I18n.setDict(jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>, l);
      for (final (i, f) in texte.indexed) {
        expect(f(), isNot(de[i]), reason: l);
        expect(f(), isNot(anyOf(contains('{'), contains('Ausbildung'), contains('fehlt'), contains('Ausnahme'))), reason: l);
        if (de[i].contains('Qx')) expect(f(), contains('Qx'), reason: '$l: ${de[i]}');
      }
    }
  });
}
