// Gefahrenkataster (SWRescue/SwiftwaterRescue#402): gemeinsame Testfälle mit Server und Web-App, Weg, Abfangplan, Brücke, Anzeige,
// Vorschlag, Vorschaubilder auf dem Gerät und Demo
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/aufraeumen.dart' show katasterOrdner, kontoOrdner;
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/inc/abfang_calc.dart';
import 'package:swiftwater_rescue/inc/gefahrenkataster.dart';
import 'package:swiftwater_rescue/inc/gefahrenkataster_fotos.dart';
import 'package:swiftwater_rescue/inc/gefahrenkataster_regeln.dart';
import 'package:swiftwater_rescue/inc/pois.dart' show placeArea, placePts;
import 'package:swiftwater_rescue/inc/rd.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/tresor.dart';

import 'hochwasser_attrappen.dart' hide stelle;

/// Beantwortet die Routen des Katasters
class _Api extends HwApi {
  _Api([this.antworten = const {}]);
  final Map<String, J> antworten;
  final bilder = <Map<String, String>>[];
  bool offline = false;
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    final r = await super.call(route, body: body, query: query, timeout: timeout);
    return antworten[route] ?? r;
  }

  @override
  Future<({List<int> daten, String typ})> datei(String route, Map<String, String> query, {Duration timeout = const Duration(seconds: 60)}) async {
    if (offline) throw ApiError('Keine Verbindung', 0);
    bilder.add({'route': route, ...query});
    return (daten: _jpeg(8, 6), typ: 'image/jpeg');
  }
}

class _Ablage implements SchluesselAblage {
  String? wert;
  @override
  Future<String?> lesen() async => wert;
  @override
  Future<void> schreiben(String w) async => wert = w;
}

Uint8List _jpeg(int b, int h, [void Function(img.Image)? dazu]) {
  final x = img.Image(width: b, height: h);
  img.fill(x, color: img.ColorRgb8(40, 90, 160));
  dazu?.call(x);
  return img.encodeJpg(x);
}

final _jetzt = DateTime.utc(2027, 1, 1, 12);
J _wehr({num? wert, int alter = 5, bool geschaetzt = false, String gruppe = 'Gefahr', String art = 'wehr', List<J>? stufen, DateTime? jetzt, List<J> fotos = const []}) => {
      'gruppe': gruppe, 'art': art, 'abschnitt': 'Aare', 'ufer': 'Links', 'beurteilung': null, 'stationId': 'S1', 'messgroesse': 'Abfluss', //
      'stufen': stufen ?? [{'ab': 40, 'beurteilung': 'Gefaehrlich'}, {'ab': '120', 'beurteilung': 'Lebensgefaehrlich'}], 'kontrolliert': '2026-11-20',
      'messwert': wert == null ? null : {'wert': wert, 'zeit': (jetzt ?? _jetzt).subtract(Duration(minutes: alter)).toIso8601String(), 'geschaetzt': geschaetzt},
      'fotos': fotos,
    };
J _ort(int id, J? stelle, {double lat = 47, double lon = 8, String name = 'Mattewehr'}) =>
    {'id': id, 'guid': gid(id), 'cat_id': 1, 'name': name, 'lat': lat, 'lon': lon, 'pts': null, 'line': 0, 'active': 1, 'color': '#8a4b08', 'stelle': ?stelle};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Beurteilung', () {
    final g = jsonDecode(File('test/gemeinsam/stellenbeurteilung.json').readAsStringSync()) as J;
    for (final f in jl(g['faelle'])) {
      test('${f['name']}', () {
        final m = f['messwert'] as Map?;
        final u = stelleBeurteilen({
          'beurteilung': f['immer'],
          'stufen': f['stufen'],
          'messwert': m == null ? null : {'wert': m['wert'], 'geschaetzt': m['geschaetzt'], 'zeit': _jetzt.subtract(Duration(seconds: ((m['alterMinuten'] as num) * 60).round())).toIso8601String()},
        }, _jetzt);
        expect([u.beurteilung, u.grund], [f['erwartet']['beurteilung'], f['erwartet']['grund']]);
      });
    }

    test('Zahlen als Text, Ton und Werte', () {
      final u = stelleBeurteilen(_wehr(wert: 150), _jetzt);
      expect([u.beurteilung, u.ab, u.ton], ['Lebensgefaehrlich', 120, Stellenton.ernst]);
      expect([stellenwert('Abfluss', 120.0), stellenwert('Pegel', 1.25), stellenwert('PegelMeereshoehe', 502.3)], ['120 m³/s', '1.25 m', '502.3 m ü. M.']);
      expect(stellenurteil({'id': 1}), isNull);
    });
  });

  group('Weg und Abfangplan', () {
    const weg = [LatLng(47, 8), LatLng(47, 8.02)];
    List<int> ids(List<J> l, [Map<int, String> wirkung = const {}]) => [
          for (final w in warnungenAmWeg(l, weg, wirkung: (f) => wirkung[f['id']], form: (f) => (punkte: placePts(f), flaeche: placeArea(f)), jetzt: _jetzt)) ji(w.place['id'])!,
        ];

    test('Warnt vor jetzt gefährlichen Stellen und vor Sperren, höchstens 60 m neben dem Weg', () {
      expect(
          ids([
            _ort(1, _wehr(wert: 50), lat: 47.0004, lon: 8.01), // 45 m daneben
            _ort(2, _wehr(wert: 50), lat: 47.0007, lon: 8.01), // 78 m daneben
            _ort(3, _wehr(wert: 10), lon: 8.01), // nicht beurteilt
            _ort(4, null, lon: 8.01),
            _ort(5, null, lon: 8.01),
            _ort(6, _wehr(gruppe: 'Zugang', art: 'einstieg', wert: 50, stufen: [{'ab': 0, 'beurteilung': 'NichtBenutzbar'}]), lon: 8.01),
            _ort(7, _wehr(), lon: 8.01), // ohne Messwert gilt die strengste Stufe
          ], {5: 'Warnung'}),
          [1, 5, 7]);
    });

    test('Fläche um den Weg zählt, ein Punkt allein ist kein Weg', () {
      final f = {..._ort(1, _wehr(wert: 50)), 'pts': [[46.9, 7.9], [47.1, 7.9], [47.1, 8.1], [46.9, 8.1]]};
      expect(ids([f]), [1]);
      expect(warnungenAmWeg([f], const [LatLng(47, 8)], wirkung: (_) => null, form: (f) => (punkte: placePts(f), flaeche: true), jetzt: _jetzt), isEmpty);
    });

    test('Gefahren sind keine Posten, nicht benutzbare Zugänge bleiben mit Hinweis', () {
      final l = abfStellen(const [], [
        _ort(1, _wehr(wert: 1)),
        _ort(2, _wehr(gruppe: 'Zugang', art: 'ausstieg', wert: 50, stufen: [{'ab': 0, 'beurteilung': 'Benutzbar'}, {'ab': 40, 'beurteilung': 'NichtBenutzbar'}])),
        _ort(3, null),
      ], (_) => false, _jetzt);
      expect([for (final x in l) (x.id, x.nichtBenutzbar)], [(2, true), (3, false)]);
    });

    testWidgets('Flussdistanz nennt die Stelle mit ihrer Beurteilung', (t) async {
      final s = hwStore({...hwStand(), 'features': {'place': 1, 'rd': 1}, 'places': [_ort(1, _wehr(), lon: 8.01)]});
      final rd = RdState()
        ..a = weg.first
        ..b = weg.last
        ..path = weg
        ..dist = 1500
        ..step = 'done';
      await zeige(t, (k) => RdPanel(s: s, map: k, rd: rd));
      expect(find.text('⚠ Mattewehr: lebensgefährlich, kein aktueller Messwert'), findsOneWidget);
    });
  });

  group('Brücke', () {
    Future<List<(String, String, Object?)>> mit(Map<String, Object?> antworten, Future<void> Function(Api) tun, String sitzung) async {
      final rufe = <(String, String, Object?)>[];
      await http.runWithClient(() async {
        final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: sitzung)).text;
        await tun(Api('https://example.invalid/', token));
      }, () => MockClient((r) async {
            rufe.add((r.method, '${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}', r.body.isEmpty ? null : jsonDecode(r.body)));
            final a = antworten[r.url.path];
            return a == null ? http.Response('{}', r.method == 'GET' ? 404 : 200) : http.Response(jsonEncode(a), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }));
      return rufe;
    }

    const t = '/api/t/dev';
    test('Vorschlag, eigene Vorschläge und Bilder', () async {
      final rufe = await mit({'$t/ich/stellenvorschlaege': [{'id': gid(1), 'name': 'Wehr', 'zustand': 'Vorgeschlagen'}]}, (api) async {
        expect(jl((await api.call('kataster/vorschlaege'))['data']).single['name'], 'Wehr');
        await api.call('kataster/vorschlagen', body: {'name': 'Wehr', 'gruppe': 'Gefahr'});
        await api.datei('kataster/foto', {'stelle': gid(1), 'foto': gid(2), 't': '1'}).then<void>((_) {}, onError: (_) {});
        await api.datei('kataster/einsatzfoto', {'einsatz': gid(3), 'foto': gid(4)}).then<void>((_) {}, onError: (_) {});
        await expectLater(api.datei('kataster/foto', {'stelle': '../x', 'foto': gid(2)}), throwsA(anything));
      }, 'kataster-wege');
      final post = rufe.singleWhere((r) => r.$1 == 'POST');
      expect([post.$2, post.$3], ['$t/lage/stellen/vorschlaege', {'name': 'Wehr', 'gruppe': 'Gefahr'}]);
      expect([for (final r in rufe) r.$2], containsAll(['$t/lage/stellen/${gid(1)}/fotos/${gid(2)}?vorschau=true', '$t/einsaetze/${gid(3)}/fotos/${gid(4)}/bild']));
    });
  });

  group('Brücke ohne Einsatz', () {
    Future<J> stand(Map<String, Object?> dazu, String sitzung, List<String> rufe) async {
      const t = '/api/t/dev';
      final typ = gid(31);
      final antworten = <String, Object?>{
        '/api/konto/ich': {'id': konto(1), 'vorname': 'Anna', 'nachname': 'A', 'email': 'a@example.invalid'},
        '$t/meine-rechte': {'rechte': <String>[], 'name': 'Dev'},
        '$t/einsatzkonfiguration': {'funktionen': ['place'], 'einsatztypen': [{'id': typ, 'name': 'T', 'farbe': '#000000', 'kategorie': 'einsatz', 'aktiv': true, 'alarmstufe': 'Normal'}]},
        '$t/lage/einstellungen': <String, dynamic>{},
        '$t/einsaetze': <J>[],
        ...dazu,
      };
      late J st;
      await http.runWithClient(() async {
        final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: sitzung)).text;
        st = await Api('https://example.invalid/', token).call('incident/state', query: {'since': '0'});
      }, () => MockClient((r) async {
            rufe.add('${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}');
            final a = antworten[r.url.path];
            return a == null ? http.Response('{}', 404) : http.Response(jsonEncode(a), 200, headers: {'content-type': 'application/json; charset=utf-8'});
          }));
      return st;
    }

    test('Feste Standorte mit Angaben des Katasters; fehlen sie, kommt der Stand trotzdem', () async {
      final rufe = <String>[];
      final x = _wehr(wert: 50);
      final st = await stand({
        '/api/t/dev/lage/standorte': {
          'standorte': [{'id': gid(1), 'name': 'Mattewehr', 'breite': 47, 'laenge': 8, 'farbe': '#8a4b08', 'aktiv': true, 'stelle': x}],
          'kategorien': <J>[], 'eigenschaften': <J>[], //
        },
        '/api/t/dev/lage/standortcodes': {'codes': <J>[]},
      }, 'kataster-ohne', rufe);
      expect(st['incident'], isNull);
      final p = jl(st['places']).single;
      expect([p['name'], p['guid'], p['stelle']], ['Mattewehr', gid(1), x]);
      expect(rufe, contains('/api/t/dev/lage/standorte'));
      final ohne = await stand(const {}, 'kataster-ohne-2', rufe);
      expect([ohne['incident'], ohne['places']], [null, isEmpty]);
    });
  });

  group('Anzeige', () {
    testWidgets('Schild: Ring und Zeichen, was jetzt gefährlich ist, nicht Beurteiltes blass', (t) async {
      Future<void> schild(num wert) => t.pumpWidget(MaterialApp(home: Center(child: stellenSchild(const SizedBox(width: 20, height: 20), stelleBeurteilen(_wehr(wert: wert), _jetzt)))));
      await schild(10);
      expect(t.widget<Opacity>(find.byType(Opacity)).opacity, .55);
      await schild(50);
      expect(find.byKey(const ValueKey('stelle-warnung')), findsOneWidget);
      expect(find.text('!'), findsNothing);
      await schild(150);
      expect(find.byKey(const ValueKey('stelle-ernst')), findsOneWidget);
      expect(find.text('!'), findsOneWidget);
    });

    testWidgets('Stufen mit geltender Stufe, Fotos und Angaben', (t) async {
      final s = HwStore(_Api())..st = {...hwStand(), 'hydro': const <J>[]};
      s.hyAll = [{'id': 'S1', 'name': 'Bern', 'water': 'Aare'}];
      final x = _wehr(wert: 50, fotos: [{'id': gid(5), 'aufnahme': '2026-11-20T10:00:00Z', 'abfluss': 48}]), p = _ort(1, x), u = stelleBeurteilen(x, _jetzt);
      await zeige(t, (k) => ListView(children: stellenTeile(s, p, u)));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await t.pump();
      expect(find.text('gefährlich (gilt jetzt)'), findsOneWidget);
      expect(find.text('ab 120 m³/s'), findsOneWidget);
      expect(find.text('20.11.2026\n48 m³/s'), findsOneWidget);
      expect((s.netz as _Api).bilder.single, {'route': 'kataster/foto', 'stelle': gid(1), 'foto': gid(5), 't': '1'});
      expect(stellenAngaben(x).map((a) => a.$2), containsAll(['Aare', 'linkes Ufer', '20.11.2026']));
      expect(stellenHinweis(stelleBeurteilen(_wehr(), _jetzt)), 'Kein aktueller Messwert: Es gilt die strengste Stufe.');
      expect(stellenHinweis(u), '');
    });
  });

  group('Vorschlagen', () {
    J ohneEinsatz() => {'now': t0, 'incident': null, 'features': {'1': {'place': 1}}, 'places': <J>[]};

    testWidgets('Formular: Art als Name, Foto aus dem Einsatz, Fehler bleibt stehen', (t) async {
      final api = _Api(), s = HwStore(api)..st = ohneEinsatz();
      await zeige(t, (k) => StellenvorschlagSeite(s: s, ort: const LatLng(47.1, 8.2), einsatzfoto: {'einsatzId': gid(3), 'fotoId': gid(4)}));
      await t.pumpAndSettle();
      await t.tap(find.text('Zugang'));
      await t.pumpAndSettle();
      api.fehler = ApiError('Ausserhalb des Gebiets', 400);
      await t.tap(find.byKey(const Key('vorschlag-senden')));
      await t.pumpAndSettle();
      expect(find.text('Ausserhalb des Gebiets'), findsOneWidget);
      api.fehler = null;
      await t.tap(find.byKey(const Key('vorschlag-senden')));
      await t.pumpAndSettle();
      final (route, body) = api.gesendet.last;
      expect(route, 'kataster/vorschlagen');
      expect(body, {
        'gruppe': 'Zugang', 'art': 'einstieg', 'name': 'Einstieg', 'ufer': null, 'beschreibung': null, 'breite': 47.1, 'laenge': 8.2, 'fotos': isEmpty, //
        'einsatzfoto': {'einsatzId': gid(3), 'fotoId': gid(4)},
      });
    });

    testWidgets('Karte im Menü: Stand mit Grund, eigene Fotos; im Einsatz und auf altem Server nicht', (t) async {
      final api = _Api({
        'kataster/vorschlaege': {'data': [{'id': gid(1), 'name': 'Altes Wehr', 'gruppe': 'Gefahr', 'art': 'wehr', 'vorgeschlagen': '2026-12-30T10:00:00Z', 'zustand': 'Abgelehnt', 'grund': 'schon erfasst'}]},
        'kataster/einsatzfotos': {'fotos': [{'einsatzId': gid(3), 'fotoId': gid(4), 'lat': 47.0, 'lon': 8.0, 'aufnahme': '2026-12-31T10:00:00Z'}]},
      });
      final s = HwStore(api)..st = ohneEinsatz();
      await zeige(t, (k) => ListView(children: [?katasterKarte(s, k)]));
      await t.pumpAndSettle();
      for (final x in ['Altes Wehr', 'abgelehnt', 'Grund: schon erfasst', 'Ins Kataster übernehmen', 'Stelle vorschlagen']) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
      expect(katasterAn(HwStore(api)..st = {...hwStand(), 'features': {'place': 1}}), isFalse);
      final alt = _Api()..fehler = ApiError('unbekannt', 404);
      await zeige(t, (k) => KatasterKarte(key: UniqueKey(), s: HwStore(alt)..st = ohneEinsatz(), map: k));
      await t.pumpAndSettle();
      expect(find.text('Gefahrenkataster'), findsNothing);
    });

    test('Foto: höchstens 1600 px, kleine Vorschau, aufrecht, Aufnahmezeit, keine Metadaten', () {
      final roh = _jpeg(2000, 1000, (x) {
        x.exif.imageIfd['Orientation'] = 6;
        x.exif.imageIfd['Make'] = 'Kamera';
        x.exif.exifIfd['DateTimeOriginal'] = '2026:07:14 09:30:00';
        x.exif.gpsIfd['GPSLatitudeRef'] = 'N';
      });
      final f = katasterfotoAufbereiten(roh)!, b = img.decodeJpg(f.bild)!, v = img.decodeJpg(f.vorschau)!;
      expect([b.width, b.height, v.width, v.height], [800, 1600, 160, 320]);
      expect(f.aufnahme, DateTime(2026, 7, 14, 9, 30));
      expect([b.exif.isEmpty, latin1.decode(f.bild).contains('Kamera')], [true, false]);
      expect(katasterfotoAufbereiten(Uint8List.fromList([1, 2, 3])), isNull);
      expect(katasterfotoAufbereiten(_jpeg(20, 10))!.aufnahme, isNull);
    });
  });

  group('Vorschaubilder auf dem Gerät', () {
    late Directory wurzel;
    setUp(() {
      Tresor.zuruecksetzen(_Ablage());
      wurzel = Directory.systemTemp.createTempSync('kataster');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => wurzel.path);
      katasterBilderVergessen('k');
    });
    tearDown(() => wurzel.deleteSync(recursive: true));

    test('Nach dem Stand geladen, verschlüsselt, offline da; Entferntes verschwindet ohne Einsatz', () async {
      J stand(List<int> fotos, {bool einsatz = false}) =>
          {'incident': einsatz ? {'id': 7} : null, 'features': {'place': 1}, 'places': [_ort(1, _wehr(fotos: [for (final f in fotos) {'id': gid(f)}]))]};
      final api = _Api(), s = HwStore(api)..st = stand([5, 6]);
      await katasterBilderSync(s);
      await katasterBilderSync(s); // gleicher Stand lädt nicht nochmals
      expect([for (final b in api.bilder) b['foto']], [gid(5), gid(6)]);
      final ordner = Directory(katasterOrdner(wurzel.path, 'k'));
      List<String> da() => ordner.listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
      expect(da(), ['${gid(5)}.bin', '${gid(6)}.bin']);
      expect((ordner.listSync().first as File).readAsBytesSync().take(2), isNot([0xff, 0xd8]));
      api.offline = true;
      expect((await katasterBild(s, gid(1), gid(5), klein: true)).take(2), [0xff, 0xd8]);
      await expectLater(katasterBild(s, gid(1), gid(5)), throwsA(isA<ApiError>()));
      s.st = stand([5], einsatz: true);
      await katasterBilderSync(s);
      expect(da(), hasLength(2)); // im Einsatz nennt der Server vielleicht nur eine Auswahl
      s.st = stand([5]);
      await katasterBilderSync(s);
      expect(da(), ['${gid(5)}.bin']);
    });

    test('Beim Entfernen des Kontos gehen sie mit', () => expect(kontoOrdner('w', 'k'), contains(katasterOrdner('w', 'k'))));
  });

  test('Demo: Gefahrenstellen und Zugänge beurteilt, Vorschlag mit Foto aus dem Einsatz', () async {
    szenarien = [for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J)];
    for (final z in szenarien) {
      Demo.restart('bsp', szenario: z.id, vorlauf: 150);
      final l = jl((await Demo.i.call('incident/state'))['places']);
      for (final p in l.where((p) => p['stelle'] != null)) {
        final u = stellenurteil(p)!;
        expect([u.grund, u.beurteilung], ['Gemessen', istGefahr(p) ? 'Lebensgefaehrlich' : 'Benutzbar'], reason: '${z.id}: ${p['name']}');
      }
      expect({for (final p in l) p['id']}, hasLength(l.length));
      if (z.id == 'zuerich-limmat') expect(l.where(istGefahr).single['name'], 'Wehr Kraftwerk Letten');
    }
  });
}
