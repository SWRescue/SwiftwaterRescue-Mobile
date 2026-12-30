// Rangsystem: Laden nur wenn eingeschaltet, Regeln, Sperren und Anzeige, Ausnahme über die Brücke, Warteschlangen, Notfallübernahme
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
import 'package:swiftwater_rescue/inc/menu.dart';
import 'package:swiftwater_rescue/inc/raenge.dart';
import 'package:swiftwater_rescue/inc/reservationen.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/uebergabe.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show Bruecke;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/rangfrage.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'karte_attrappe.dart';
import 'reservationen_test.dart' show bus, helm, jetzt, katalog, material, planungen;
import 'schichten_test.dart' show TestApi, TestKonto, hoch;

String g(int n) => '0193f2a0-${n.toString().padLeft(4, '0')}-7abc-8def-0123456789ab';
int z(int n) => Ids.zahl(g(n))!;

const einsatz = 7001, ich = 1, anna = 2, beat = 3, typA = 11, typB = 12, soldat = 21, offizier = 22, gleich = 23, direkt = 31, leitungOpt = 32, rolle = 41, chef = 42;

/// Ich: Soldat, Anna: Offizier, Beat: ohne Rang
Map<String, dynamic> daten({bool an = true}) => {
      'an': an,
      'raenge': [
        {'id': g(offizier), 'name': 'Offizier', 'kuerzel': 'Of', 'stufe': '20', 'aktiv': true},
        {'id': g(gleich), 'name': 'Fachoffizier', 'kuerzel': 'FOf', 'stufe': 20, 'aktiv': true},
        {'id': g(soldat), 'name': 'Soldat', 'kuerzel': 'Sdt', 'stufe': 10, 'aktiv': true},
      ],
      'personen': [
        {'kontoId': g(ich), 'rangId': g(soldat)},
        {'kontoId': g(anna), 'rangId': g(offizier)},
      ],
      'mindestraenge': [
        {'art': 'einrueckoption', 'id': g(direkt), 'rangId': g(offizier), 'einsatztypId': g(typA)},
        {'art': 'einrueckoption', 'id': g(leitungOpt), 'rangId': g(offizier), 'einsatztypId': g(typA)},
        {'art': 'spezialrolle', 'id': g(rolle), 'rangId': g(gleich), 'einsatztypId': g(typA)},
        {'art': 'fuehrung', 'id': g(typA), 'rangId': g(offizier), 'einsatztypId': null},
      ],
    };

class _Store extends IncStore {
  _Store(Api api) : super(TestKonto(api));
  @override
  Future<void> poll() async {}
}

J fue({int? id, int? dep, bool may = true}) =>
    {'id': id == null ? null : z(id), 'name': id == null ? null : 'Anna Muster', 'since': 1790000000, 'dep': dep == null ? null : z(dep), 'ver': 3, 'may': may ? 1 : 0};

J stand({int typ = typA, bool dabei = false, bool leitung = false, J? fuehrung}) => {
      'now': 1790000000,
      'incident': {'id': einsatz, 'message': 'Test', 'kind_id': z(typ), 'kind': {'id': z(typ), 'name': 'Einsatz', 'sec': 0}, 'kind_name': 'Einsatz'},
      'me': dabei ? {'mode': 'direct', 'left_at': null, 'role_id': null} : null,
      'can_manage': leitung,
      'features': <String, dynamic>{},
      'participants': <J>[],
      'fue': fuehrung ?? fue(id: anna, may: false),
    };

IncStore store(Api api, {J? st, bool raenge = true}) => _Store(api)
  ..me = {'id': z(ich), 'name': 'Alex Demo'}
  ..raenge = raenge ? Raenge.ausJson(daten()) : Raenge.aus
  ..modes = [
    {'id': z(direkt), 'code': 'direct', 'name': 'Direkt', 'counts': 1, 'share_location': 1, 'lead_rights': 0, 'active': 1, 'sec': 0},
    {'id': z(leitungOpt), 'code': 'lead', 'name': 'Kommando', 'counts': 1, 'share_location': 1, 'lead_rights': 1, 'active': 1, 'sec': 0},
  ]
  ..roles = [
    {'id': z(rolle), 'name': 'Taucher', 'is_lead': 0, 'sec': 0},
    {'id': z(chef), 'name': 'Bootsführer', 'is_lead': 1, 'sec': 0},
  ]
  ..st = st ?? stand();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });
  tearDown(() => rangFrage = null);

  group('Regeln', () {
    final r = Raenge.ausJson(daten());

    test('aus: nichts ist bekannt, nichts gesperrt', () {
      for (final j in [null, <String, dynamic>{}, daten(an: false), 'x']) {
        final x = Raenge.ausJson(j);
        expect([x.an, x.von(z(ich)), x.mindestrang('fuehrung', z(typA)), x.fehltFuer('fuehrung', z(typA), z(beat))], [false, null, null, null]);
      }
    });

    test('Stufen: gleiche Stufe genügt, ohne Rang zu tief; Zahl und GUID sind dasselbe', () {
      expect(r.fehltFuer('spezialrolle', z(rolle), z(anna), z(typA)), isNull);
      expect(r.fehltFuer('spezialrolle', g(rolle), g(ich), g(typA))?.name, 'Fachoffizier');
      expect(r.fehltFuer('fuehrung', z(typA), z(beat))?.name, 'Offizier');
    });

    test('Vorgabe gilt nur für ihren Einsatztyp', () {
      expect(r.mindestrang('einrueckoption', z(direkt), z(typA))?.name, 'Offizier');
      expect(r.mindestrang('einrueckoption', z(direkt), z(typB)), isNull);
      expect(r.mindestrang('einrueckoption', z(direkt)), isNull);
      expect(r.mindestrang('uebung', z(typA)), isNull, reason: 'Führen und Übung leiten sind getrennt');
    });

    test('Sperre: offen mit Leitungsrechten und für eine Leitungsfunktion, solange niemand führt', () {
      Rang? zu({bool leitung = false, bool funktion = false, bool niemand = false}) =>
          r.gesperrt('einrueckoption', z(direkt), z(typA), person: z(ich), leitung: leitung, leitungsfunktion: funktion, niemandFuehrt: niemand);
      expect(zu(), isNotNull);
      expect(zu(funktion: true), isNotNull);
      expect(zu(niemand: true), isNotNull);
      expect(zu(funktion: true, niemand: true), isNull);
      expect(zu(leitung: true), isNull);
    });

    test('Ranglücke: Namen bleiben, wie sie sind', () {
      expect(rangLuecke(null), isNull);
      expect(rangLuecke({'person': '{1}', 'rang': null, 'noetig': 'Offizier', 'bestaetigtVon': 'Anna Muster'}), '⚠ {1}: ohne Rang, nötig ist mindestens Offizier. Ausnahme von Anna Muster.');
    });
  });

  group('Laden', () {
    test('nur eingeschaltet; ein Fehler lässt den letzten Stand', () async {
      final api = TestApi({'ranks': {'data': daten()}});
      final s = _Store(api)..me = {'id': z(ich)};
      await s.raengeLaden();
      expect([api.aufrufe, s.raenge.an], [isEmpty, false]);
      s.me = {'id': z(ich), 'ranks': 1};
      await s.raengeLaden();
      expect([api.aufrufe.single.$1, s.raenge.von(z(ich))?.kuerzel], ['ranks', 'Sdt']);
      api.antworten['ranks'] = ApiError('weg', 404);
      await s.raengeLaden();
      expect(s.raenge.an, isTrue);
      api.antworten['ranks'] = {'data': daten(an: false)};
      await s.raengeLaden();
      expect(s.raenge.an, isFalse);
    });
  });

  group('Brücke', () {
    http.Response json(Object j, [int status = 200]) => http.Response.bytes(utf8.encode(jsonEncode(j)), status);
    http.Response nein(String code, int status) => json({'code': code, 'title': 'Titel', 'rang': 'Offizier', 'rangId': g(offizier)}, status);

    /// Schreibende Anfragen beantwortet [schreiben]
    Future<List<http.Request>> mit(String name, http.Response Function(http.Request r) schreiben, Future<void> Function(Api api) tun) async {
      final anfragen = <http.Request>[];
      await http.runWithClient(() async {
        final token = NeuToken(name, Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'raenge-$name')).text;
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
    http.Response server(http.Request r) =>
        r.url.query.contains('rangBestaetigt=true') || (r.body.startsWith('{') && jsonDecode(r.body)['rangBestaetigt'] == true) ? json({}) : nein('rang.bestaetigen', 409);

    test('Ausnahme mit Ja: dieselbe Anfrage mit rangBestaetigt', () async {
      final gefragt = <String>[];
      rangFrage = (r) async {
        gefragt.add(r);
        return true;
      };
      final a = await mit('ja', server, (api) => api.call('incident/role/set', body: body));
      expect(gefragt, ['Offizier']);
      expect(a, hasLength(2));
      expect([a[0].method, a[0].url], [a[1].method, a[1].url]);
      expect(jsonDecode(a[1].body), {...jsonDecode(a[0].body) as Map, 'rangBestaetigt': true});
      expect(jsonDecode(a[0].body), isNot(contains('rangBestaetigt')));
    });

    test('Abbrechen und ohne Oberfläche: nur eine Anfrage, Fehler mit Code', () async {
      for (final frage in <Future<bool> Function(String)?>[(_) async => false, null]) {
        rangFrage = frage;
        ApiError? f;
        final a = await mit('nein${frage == null}', server, (api) async => f = await fehler(api.call('incident/role/set', body: body)));
        expect(a, hasLength(1));
        expect([f?.status, f?.code, f?.message], [409, codeRangBestaetigen, rangFehler[codeRangBestaetigen]]);
      }
    });

    test('ohne Inhalt als Query-Parameter', () async {
      rangFrage = (_) async => true;
      final a = await mit('leer', server, (api) => api.call('incident/relief/clear', body: {'user_id': z(anna)}));
      expect(a.last.method, 'DELETE');
      expect(a.last.url.queryParameters, {'rangBestaetigt': 'true'});
    });

    test('zu tief: gesperrt, keine Rückfrage, verständlicher Text', () async {
      rangFrage = (_) async => fail('keine Rückfrage');
      ApiError? f;
      final a = await mit('tief', (_) => nein('rang.zu_tief', 403), (api) async => f = await fehler(api.call('incident/role/set', body: body)));
      expect(a, hasLength(1));
      expect(f?.message, 'Dein Rang genügt dafür nicht. Die Leitung kann dich trotzdem einsetzen.');
    });

    test('ohneRangfrage lässt den Fehler durch', () async {
      rangFrage = (_) async => fail('keine Rückfrage');
      ApiError? f;
      await mit('still', server, (api) async => f = await fehler(ohneRangfrage(() => api.call('incident/role/set', body: body))));
      expect(f?.code, codeRangBestaetigen);
    });

    test('Notfallübernahme: eine Anfrage ohne Angabe zum Rang', () async {
      rangFrage = (_) async => fail('keine Rückfrage');
      final a = await mit('notfall', (_) => json({}), (api) => api.call('incident/lead/take', body: {'ver': 3, 'emergency': 1}));
      expect(jsonDecode(a.single.body), {'fassung': 3, 'notfall': true});
    });

    test('Ränge kommen vom Endpunkt der Organisation', () async {
      final a = await mit('dev', (_) => json(daten()), (api) async => expect(Raenge.ausJson((await api.call('ranks'))['data']).an, isTrue));
      expect('${a.single.method} ${a.single.url.path}', 'GET /api/t/dev/raenge');
    });

    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('RaengeDto'), containsAll(['an', 'raenge', 'personen', 'mindestraenge']));
      expect(f('RangKurz'), containsAll(['id', 'name', 'kuerzel', 'stufe']));
      expect(f('RangPersonDto'), containsAll(['kontoId', 'rangId']));
      expect(f('MindestrangDto'), containsAll(['art', 'id', 'rangId', 'einsatztypId']));
      expect(f('MeineRechteDto'), contains('rangsystem'));
      expect(f('RanglueckeDto'), containsAll(['person', 'rang', 'noetig', 'bestaetigtVon']));
      expect(f('ScanDto'), contains('rangAusnahme'));
      for (final n in ['FreierPostenDto', 'KatalogfahrzeugDto', 'KatalogartikelDto']) {
        expect(f(n), contains('mindestrangId'), reason: n);
      }
    });
  });

  group('Warteschlangen', () {
    test('Ausgang: die Rückfrage hält nichts auf, nichts geht verloren oder wird bestätigt', () async {
      final a = Ausgang('k');
      final t = DateTime.now().millisecondsSinceEpoch;
      await a.vormerken(AusgangEintrag('join', 'incident/join', {'mode': 'direct'}, t, 'join'));
      await a.vormerken(AusgangEintrag('nachricht', 'incident/message', {}, t + 1));
      final gesendet = <String>[];
      Future<void> senden(AusgangEintrag e) async {
        gesendet.add(e.art);
        expect(await rangausnahme('x'), isFalse);
        if (e.art == 'join') throw ApiError('x', 409, null, codeRangBestaetigen);
      }

      rangFrage = (_) async => true;
      final r = await a.abarbeiten(senden);
      expect([r.rueckfragen.single.art, r.gesendet.single.art, r.abgelehnt], ['join', 'nachricht', isEmpty]);
      expect((await a.abarbeiten(senden)).rueckfragen, isEmpty, reason: 'fragt nicht doppelt');
      expect(gesendet, ['join', 'nachricht']);
      final neu = Ausgang('k');
      await neu.laden();
      expect(neu.eintraege.single.art, 'join', reason: 'übersteht einen Neustart');
    });

    for (final ja in [true, false]) {
      test('vorgemerkte Annahme: ${ja ? 'Ja sendet' : 'Abbrechen meldet und streicht'}', () async {
        final api = _RangApi(ja);
        final s = _Store(api)..me = {'id': z(ich)};
        final meldungen = <String>[];
        s.toasts.stream.listen((x) => meldungen.add(x.text));
        await s.ausgang.vormerken(AusgangEintrag('join', 'incident/join', {'mode': 'direct'}, DateTime.now().millisecondsSinceEpoch, 'join'));
        await s.ausgangSenden();
        await pumpEventQueue();
        expect(api.gefragt, 1);
        expect(s.ausgang.anzahl, 0);
        expect(s.ausgangN, 0);
        expect(meldungen, ja ? isEmpty : [contains(rangFehler[codeRangBestaetigen])]);
      });
    }

    test('Fahrt: Trotzdem speichern bestätigt den Rang, sonst nichts', () {
      expect(mitBestaetigung({}, {codeRangBestaetigen}), {'trotzdemSpeichern': false, 'ohneAusbildung': false, 'rangBestaetigt': true});
      expect(mitBestaetigung({}, {codeAusbildung}), {'trotzdemSpeichern': false, 'ohneAusbildung': true});
      expect([wartendeFrage(codeRangBestaetigen), wartendeFrage('x')], [isNotNull, isNull]);
    });
  });

  group('Oberfläche', () {
    Future<void> menue(WidgetTester t, IncStore s) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: IncMenu(s: s, map: KarteAttrappe(), openPrefs: () {}, plsPick: (_, {res}) async {}))));
      await t.pump();
    }

    bool offen(WidgetTester t, String name) => t.widget<FilledButton>(find.ancestor(of: find.textContaining(name), matching: find.byType(FilledButton))).onPressed != null;

    testWidgets('Annehmen: «ab …» und Sperre; je Einsatztyp', (t) async {
      final s = store(TestApi({}));
      await menue(t, s);
      expect(find.textContaining('🔒 ab Rang Offizier'), findsNWidgets(2));
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [false, false]);
      expect(find.textContaining('genügt dein Rang (Soldat) nicht'), findsOneWidget);
      s.st = stand(fuehrung: fue());
      s.ping();
      await t.pump();
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [false, true], reason: 'niemand führt');
      s.st = stand(typ: typB);
      s.ping();
      await t.pump();
      expect(find.textContaining('ab Rang'), findsNothing);
      expect([offen(t, 'Direkt'), offen(t, 'Kommando')], [true, true]);
    });

    testWidgets('Rangsystem aus: nichts von Rängen', (t) async {
      for (final dabei in [false, true]) {
        await menue(t, store(TestApi({}), st: stand(dabei: dabei), raenge: false));
        expect(find.textContaining('Rang'), findsNothing);
        expect(find.textContaining('🔒'), findsNothing);
      }
    });

    testWidgets('Spezialrolle: zu tiefe gesperrt; nach Abbrechen steht der bisherige Wert', (t) async {
      final api = TestApi({'incident/role': ApiError('nein', 409, null, codeRangBestaetigen)});
      final s = store(api, st: stand(dabei: true));
      await menue(t, s);
      await t.tap(find.byKey(const Key('kopf-details')));
      await t.pumpAndSettle();
      expect(find.text('Anna Muster (Of)'), findsOneWidget, reason: 'Kürzel bei der führenden Person');
      await t.tap(find.byType(DropdownButtonFormField<int?>));
      await t.pumpAndSettle();
      final zu = t.widgetList<DropdownMenuItem<int?>>(find.byType(DropdownMenuItem<int?>)).where((x) => !x.enabled).map((x) => x.value).toSet();
      expect(zu, {z(rolle)});
      expect(find.text('🔒 Taucher (ab Rang Fachoffizier)'), findsWidgets);
      await t.tap(find.text('Bootsführer').last);
      await t.pumpAndSettle();
      expect(api.aufrufe.where((a) => a.$1 == 'incident/role').single.$2, {'role_id': z(chef)});
      expect(t.state<FormFieldState<int?>>(find.byType(DropdownButtonFormField<int?>)).value, isNull);
    });

    testWidgets('Übernehmen: Hinweis zum Rang, im Notfall nicht', (t) async {
      await hoch(t);
      final s = store(TestApi({}), st: stand(leitung: true, fuehrung: fue(id: anna, dep: ich)));
      await t.pumpWidget(MaterialApp(home: Scaffold(body: FuePanel(s: s, map: KarteAttrappe()))));
      await t.pump();
      expect(find.text('Anna Muster (Offizier)'), findsOneWidget);
      expect(find.textContaining('Nötig ist mindestens «Offizier»'), findsOneWidget);
      s.st = stand(leitung: true, fuehrung: fue(id: anna));
      s.ping();
      await t.pump();
      expect(find.byKey(const Key('fue-notfall')), findsOneWidget);
      expect(find.textContaining('Nötig ist'), findsNothing);
    });

    testWidgets('Reservieren: unter dem Mindestrang nur mit Freigabe', (t) async {
      await hoch(t);
      final k = katalog(), a = material();
      jl(k['fahrzeuge']).firstWhere((f) => f['id'] == bus)['mindestrangId'] = g(offizier);
      jl(a['artikel']).single['mindestrangId'] = g(soldat);
      final s = store(TestApi({'res/plans': planungen, 'trips/mine': {'personen': <dynamic>[]}, 'res/vehicles': k, 'material/catalog': a}));
      await t.pumpWidget(MaterialApp(home: ReservierenSeite(s: s, uhr: jetzt)));
      await t.pumpAndSettle();
      expect(find.text('⚠ erst ab Rang Offizier, sonst nur mit Freigabe'), findsOneWidget);
      expect(find.text('Beantragen'), findsNothing);
      await t.tap(find.byKey(const ValueKey('fahrzeug-$bus')));
      await t.pump();
      expect(find.text('Beantragen'), findsOneWidget);
      expect(find.byKey(const ValueKey('mehr-$helm')), findsOneWidget);
    });
  });

  test('Wörterbücher: jeder Text ist in allen Sprachen da', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    const offizier = Rang('Qx', 'Q', 1);
    final texte = <String Function()>[
      () => rangAb(offizier), () => rangNoetig(offizier), () => rangFreigabe(offizier), () => rangFrageText('Qx'), () => rangFrageText(''), () => rangGesperrtText(null), () => rangGesperrtText(offizier),
      () => rangLuecke({'person': 'Qx', 'rang': null, 'noetig': 'Qz', 'bestaetigtVon': 'Qy'})!, () => tr('Mein Rang'), () => tr('Noch kein Rang erfasst.'), () => tr('Rang zu tief'), () => tr('Ausnahme bestätigen'),
      () => tr('⚠ Dein Rang genügt nicht. Als zuständige Person kannst du die Ausnahme selbst bestätigen.'),
      () => tr('Dein Rang genügt nicht. Reserviere es, damit die Zuständigen die Ausnahme freigeben.'),
      for (final t in rangFehler.values) () => tr(t),
    ];
    I18n.setDict({}, 'de');
    final de = [for (final f in texte) f()];
    for (final l in ['en', 'fr', 'it']) {
      I18n.setDict(jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>, l);
      for (final (i, f) in texte.indexed) {
        expect(f(), isNot(de[i]), reason: l);
        expect(f(), isNot(anyOf(contains('{'), contains('Rang'))), reason: l);
        if (de[i].contains('Qx')) expect(f(), contains('Qx'), reason: '$l: ${de[i]}');
      }
    }
  });
}

/// Server, der für die Annahme eine Ausnahme verlangt; fragt wie die Brücke
class _RangApi extends TestApi {
  _RangApi(bool ja) : super({}) {
    rangFrage = (_) async {
      gefragt++;
      return ja;
    };
  }
  int gefragt = 0;
  @override
  bool get neu => false;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (route == 'incident/join' && !await rangausnahme('Offizier')) throw ApiError(rangFehler[codeRangBestaetigen]!, 409, null, codeRangBestaetigen);
    return {'ok': true};
  }
}
