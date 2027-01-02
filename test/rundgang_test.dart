// Rundgänge der Rekognoszierung (SWRescue/SwiftwaterRescue#403): Warteschlange und letzter Stand auf dem Gerät, Karte, Liste, Kontrolle
// einer Stelle, Kalender, Hinweis im Blatt einer Stelle und Brücke
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/aufraeumen.dart' show kontoOrdner;
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/inc/gefahrenkataster.dart' show stellenHochwasser;
import 'package:swiftwater_rescue/inc/rundgang.dart';
import 'package:swiftwater_rescue/inc/rundgang_ablage.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/web.dart' show rundgangAusAdresse;
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestKonto, hoch;

typedef J = Map<String, dynamic>;

String gid(int n) => '0190a000-0000-7000-8000-${n.toString().padLeft(12, '0')}';
final rid = gid(100);
final bild = Uint8List.fromList(img.encodeJpg(img.Image(width: 4, height: 3)));

J stelle(int n, {bool hoch = false, J? kontrolle, String? seit}) => {
      'id': gid(n), 'name': 'Stelle $n', 'beschreibung': 'Kehrwasser links', 'gruppe': 'Gefahr', 'art': 'wehr', 'ufer': 'Links', 'breite': 47.0 + n / 1000, 'laenge': 7.5, //
      'abfluss': 12.4, 'abflussZeit': DateTime.now().toUtc().toIso8601String(), 'ueberSchwelle': hoch, 'zuletzt': null, 'hochwasserOhneKontrolle': seit, 'letztesFoto': null, 'kontrolle': kontrolle,
    };

J rundgang({String stand = 'Geplant', int erledigt = 0}) => {
      'id': rid, 'name': 'Aare Nord', 'beginn': '2027-03-01T09:00:00', 'bemerkung': 'Treffpunkt Werkhof', 'stand': stand, 'streckeM': 900.0, 'stellen': [gid(3), gid(1), gid(2)], 'erledigt': erledigt, //
      'personen': [{'id': gid(50), 'name': 'Anna Muster'}, {'id': gid(51), 'name': 'Beat Beispiel'}],
    };

J detail({bool eingeteilt = true, List<J>? stellen}) => {'rundgang': rundgang(), 'eingeteilt': eingeteilt, 'stellen': stellen ?? [stelle(3), stelle(1), stelle(2)]};

J kontrolle(J b) => {'id': b['id'], 'stelleId': b['stelleId'], 'zeit': b['zeit'], 'von': 'Anna Muster', 'ergebnis': b['ergebnis'], 'bemerkung': b['bemerkung'], 'abfluss': 12.4};

/// Server mit einem Rundgang; [netz] false = Funkloch, [ablehnen] = Antwort auf eine Kontrolle
class _Server extends Api {
  _Server([J? d]) : d = d ?? detail(), super('https://example.invalid/');
  J d;
  bool netz = true;
  ApiError? ablehnen;
  final kontrollen = <J>[];
  @override
  bool get neu => true;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (!netz) throw ApiError('Keine Verbindung zum Server');
    switch (route) {
      case 'rundgaenge':
        return {'data': [d['rundgang']]};
      case 'rundgang':
        return jsonDecode(jsonEncode(d)) as J;
      case 'rundgang/kontrolle':
        if (ablehnen case final e?) throw e;
        kontrollen.add(body!);
        for (final s in d['stellen'] as List) {
          if (s['id'] == body['stelleId']) s['kontrolle'] = kontrolle(body);
        }
        return kontrolle(body);
      default:
        throw ApiError('nicht erwartet: $route', 500);
    }
  }
}

class _Speicher implements AusgangSpeicher {
  final werte = <String, String>{};
  bool voll = false;
  @override
  Future<String?> lesen(String k) async => werte[k];
  @override
  Future<void> schreiben(String k, String? v) async {
    if (voll && v != null) throw const FormatException('voll');
    v == null ? werte.remove(k) : werte[k] = v;
  }
}

class _Fotos implements Kontrollfotos {
  final werte = <String, String>{};
  bool voll = false;
  @override
  Future<void> schreiben(String name, String base64) async => voll ? throw const FormatException('voll') : werte[name] = base64;
  @override
  Future<String?> lesen(String name) async => werte[name];
  @override
  Future<void> loeschen(String name) async => werte.remove(name);
  @override
  Future<List<String>> namen() async => werte.keys.toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Speicher ablage;
  late _Fotos fotos;
  late DateTime jetzt;
  Rundgangspeicher neu() => Rundgangspeicher('k', speicher: ablage, fotos: fotos, uhr: () => jetzt);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ablage = _Speicher();
    fotos = _Fotos();
    jetzt = DateTime.utc(2027, 3, 1, 9);
  });

  Kontrollentwurf entwurf(Rundgangspeicher sp, int n, {String ergebnis = 'Unveraendert', String text = '', int bilder = 0}) => sp.entwurf(rid, gid(n))
    ..ergebnis = ergebnis
    ..bemerkung = text
    ..fotos = [for (var i = 0; i < bilder; i++) (bild: bild, vorschau: bild, aufnahme: jetzt)];

  group('Warteschlange', () {
    test('mit Netz sofort beim Server, mit Kennung und Zeit des Geräts, ohne Standort', () async {
      final sp = neu(), api = _Server(), x = entwurf(sp, 1, ergebnis: 'Veraendert', text: ' Baum im Wehr ', bilder: 2);
      expect(await sp.erfassen(api, rid, gid(1), x, skew: 60), isTrue);
      final b = api.kontrollen.single;
      expect((b['id'], b['stelleId'], b['ergebnis'], b['bemerkung'], b['zeit']), (x.id, gid(1), 'Veraendert', 'Baum im Wehr', '2027-03-01T09:01:00.000Z'));
      expect(b['fotos'], [for (var i = 0; i < 2; i++) {'bild': base64Encode(bild), 'vorschau': base64Encode(bild), 'aufnahme': '2027-03-01T09:01:00.000Z'}]);
      expect(b.keys, unorderedEquals(['rundgang', 'id', 'stelleId', 'ergebnis', 'bemerkung', 'zeit', 'fotos']));
      expect(fotos.werte, isEmpty);
      expect(sp.entwurf(rid, gid(1)).id, isNot(x.id)); // nochmals kontrollieren ist eine neue Kontrolle
    });

    test('ohne Netz wartet es über einen Neustart hinweg und geht mit derselben Kennung und Zeit hinaus', () async {
      var sp = neu();
      final api = _Server()..netz = false, x = entwurf(sp, 1, bilder: 1);
      expect(await sp.erfassen(api, rid, gid(1), x), isFalse);
      expect(sp.wartend(rid).keys, [gid(1)]);
      expect(fotos.werte, hasLength(2));
      expect(ablage.werte[ausgangSchluessel(rundgangAusgangKonto('k'))], isNot(contains(base64Encode(bild)))); // Fotos liegen daneben
      jetzt = jetzt.add(const Duration(days: 13));
      sp = neu();
      api.netz = true;
      expect((await sp.nachsenden(api)).gesendet, hasLength(1));
      expect((api.kontrollen.single['id'], api.kontrollen.single['zeit']), (x.id, '2027-03-01T09:00:00.000Z'));
      expect((api.kontrollen.single['fotos'] as List), hasLength(1));
      expect([sp.wartend(rid), fotos.werte], [isEmpty, isEmpty]);
    });

    test('nach 14 Tagen verfällt es samt Fotos, anderes schon nach 24 Stunden', () async {
      final sp = neu(), api = _Server()..netz = false;
      await sp.erfassen(api, rid, gid(1), entwurf(sp, 1, bilder: 1));
      final a = Ausgang('k', speicher: _Speicher(), uhr: () => jetzt);
      await a.vormerken(AusgangEintrag('status', 'r', {}, jetzt.millisecondsSinceEpoch));
      await a.vormerken(AusgangEintrag(ausgangRundgang, 'r', {}, jetzt.millisecondsSinceEpoch));
      jetzt = jetzt.add(const Duration(hours: 25));
      await a.abarbeiten((e) async => throw ApiError('weg'));
      expect(a.eintraege.map((e) => e.art), [ausgangRundgang]);
      jetzt = jetzt.add(const Duration(days: 14));
      api.netz = true;
      await sp.nachsenden(api);
      expect([api.kontrollen, fotos.werte], [isEmpty, isEmpty]);
    });

    test('eine neuere Kontrolle derselben Stelle ersetzt die wartende', () async {
      final sp = neu(), api = _Server()..netz = false;
      await sp.erfassen(api, rid, gid(1), entwurf(sp, 1, bilder: 1));
      await sp.erfassen(api, rid, gid(1), entwurf(sp, 1, ergebnis: 'NichtMehrDa'));
      await sp.erfassen(api, rid, gid(2), entwurf(sp, 2));
      api.netz = true;
      await sp.nachsenden(api, sofort: true);
      expect(api.kontrollen.map((b) => (b['stelleId'], b['ergebnis'])), [(gid(1), 'NichtMehrDa'), (gid(2), 'Unveraendert')]);
      expect(fotos.werte, isEmpty);
    });

    test('abgemeldet oder gleichzeitig gesendet: Es wartet weiter', () async {
      final sp = neu(), api = _Server();
      for (final e in [ApiError('Bitte neu anmelden', 401), ApiError('x', 409, null, 'rekognoszierung.nicht_gespeichert')]) {
        api.ablehnen = e;
        expect(await sp.erfassen(api, rid, gid(1), entwurf(sp, 1)), isFalse);
      }
      expect(sp.wartend(rid), hasLength(1));
    });

    test('direkt abgelehnt bleibt der Entwurf; nachgesendet abgelehnt meldet es die Seite', () async {
      final sp = neu(), api = _Server()..ablehnen = ApiError('Geht nicht', 400), x = entwurf(sp, 1);
      await expectLater(sp.erfassen(api, rid, gid(1), x), throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Geht nicht')));
      expect([sp.entwurf(rid, gid(1)), sp.abgelehnt, sp.wartend(rid)], [same(x), isFalse, isEmpty]);
      api.netz = false;
      await sp.erfassen(api, rid, gid(1), x);
      api.netz = true;
      expect((await sp.nachsenden(api, sofort: true)).abgelehnt, hasLength(1));
      expect(sp.abgelehnt, isTrue);
    });

    test('voller Speicher: Die App sagt es und sendet, solange sie offen ist', () async {
      final sp = neu(), api = _Server()..netz = false;
      ablage.voll = fotos.voll = true;
      expect(await sp.erfassen(api, rid, gid(1), entwurf(sp, 1, bilder: 1)), isFalse);
      expect(sp.ungesichert, isTrue);
      api.netz = true;
      await sp.nachsenden(api, sofort: true);
      expect((api.kontrollen.single['fotos'] as List), hasLength(1));
      expect(sp.ungesichert, isFalse);
    });

    test('von selbst höchstens alle 30 Sekunden', () async {
      final sp = neu(), api = _Server()..netz = false;
      await sp.erfassen(api, rid, gid(1), entwurf(sp, 1));
      api.netz = true;
      await sp.nachsenden(api);
      expect(api.kontrollen, isEmpty);
      jetzt = jetzt.add(const Duration(seconds: 30));
      await sp.nachsenden(api);
      expect(api.kontrollen, hasLength(1));
    });
  });

  group('Letzter Stand', () {
    test('bleibt 14 Tage; ein gelöschter Rundgang verschwindet', () async {
      final api = _Server();
      await neu().detailHolen(api, rid);
      var sp = neu();
      await sp.laden();
      expect(sp.detail(rid)?['eingeteilt'], isTrue);
      jetzt = jetzt.add(const Duration(days: 15));
      sp = neu();
      await sp.laden();
      expect(sp.detail(rid), isNull);
      await sp.detailHolen(api, rid);
      final weg = _Fehler(404);
      await expectLater(sp.detailHolen(weg, rid), throwsA(isA<ApiError>()));
      expect(sp.detail(rid), isNull);
    });

    test('ein älterer Server kennt keine Rundgänge', () async {
      final sp = neu();
      await sp.listeHolen(_Fehler(404));
      expect(sp.rundgaenge, isEmpty);
      await expectLater(sp.listeHolen(_Fehler(500)), throwsA(isA<ApiError>()));
    });

    test('Abmelden nimmt beides mit, ohne eigenes Zutun bleiben wartende Fotos', () {
      expect(kontoOrdner('w', 'k'), containsAll([rundgangFotoOrdner('w', 'k'), rundgangBilderOrdner('w', 'k')]));
      expect(kontoOrdner('w', 'k', fotos: false), isNot(contains(rundgangFotoOrdner('w', 'k'))));
    });
  });

  group('Seite', () {
    Future<(IncStore, Rundgangspeicher)> seite(WidgetTester t, _Server api, {Rundgangspeicher? speicher, IncStore? store}) async {
      await hoch(t);
      final s = store ?? IncStore(TestKonto(api)), sp = speicher ?? neu();
      await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
                      builder: (_) => RundgangSeite(s: s, id: rid, speicher: sp, fotoHolen: (_) async => (bild: bild, vorschau: bild, aufnahme: jetzt)))),
                  child: const Text('auf')))));
      await t.tap(find.text('auf'));
      await t.pumpAndSettle();
      return (s, sp);
    }

    Future<void> tippen(WidgetTester t, Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    bool speicherbar(WidgetTester t) => t.widget<FilledButton>(find.byKey(const Key('speichern'))).onPressed != null;

    testWidgets('Stellen in der Reihenfolge des Servers, Sicherheit und Hochwasser vor dem Start', (t) async {
      await seite(t, _Server(detail(stellen: [stelle(3), stelle(1, hoch: true), stelle(2)])));
      final y = [for (final n in [3, 1, 2]) t.getTopLeft(find.byKey(ValueKey('stelle-${gid(n)}'))).dy];
      expect(y, [...y]..sort());
      expect(find.text('Nur vom Ufer aus beurteilen und nie allein.'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('start-hochwasser')), matching: find.text('Stelle 1')), findsOneWidget);
      expect(find.text('Kontrolle beginnen'), findsOneWidget);
      await tippen(t, find.byKey(ValueKey('stelle-${gid(1)}')));
      expect(find.byKey(const Key('stelle-hochwasser')), findsOneWidget);
      expect(find.byKey(const Key('sicherheit')), findsOneWidget);
    });

    testWidgets('von Stelle zu Stelle: Bemerkung ist bei «Verändert» und «Nicht erreichbar» Pflicht', (t) async {
      final api = _Server();
      await seite(t, api);
      await tippen(t, find.byKey(const Key('beginnen')));
      expect(find.text('Stelle 3'), findsOneWidget);
      expect(speicherbar(t), isFalse);
      for (final e in ['Veraendert', 'NichtErreichbar']) {
        await tippen(t, find.byKey(ValueKey('ergebnis-$e')));
        expect(speicherbar(t), isFalse);
      }
      await t.enterText(find.byKey(const Key('bemerkung')), 'x' * 600);
      await t.pumpAndSettle();
      expect(speicherbar(t), isTrue);
      await tippen(t, find.byKey(const Key('speichern')));
      expect((api.kontrollen.single['bemerkung'] as String).length, 500);
      expect(find.text('Stelle 1'), findsOneWidget); // die nächste in der Reihenfolge des Servers
      expect(t.widget<TextField>(find.byKey(const Key('bemerkung'))).controller!.text, isEmpty);
      for (var i = 0; i < 2; i++) {
        await tippen(t, find.byKey(const ValueKey('ergebnis-Unveraendert')));
        await tippen(t, find.byKey(const Key('speichern')));
      }
      expect(api.kontrollen.map((b) => b['stelleId']), [gid(3), gid(1), gid(2)]);
      expect(find.byKey(const Key('alle-fertig')), findsOneWidget);
    });

    testWidgets('höchstens drei Fotos', (t) async {
      final api = _Server();
      await seite(t, api);
      await tippen(t, find.byKey(const Key('beginnen')));
      await tippen(t, find.byKey(const ValueKey('ergebnis-Unveraendert')));
      for (var i = 0; i < 3; i++) {
        await tippen(t, find.text('Foto aufnehmen'));
      }
      expect(t.widget<ButtonStyleButton>(find.ancestor(of: find.text('Foto aufnehmen'), matching: find.bySubtype<ButtonStyleButton>())).onPressed, isNull);
      await tippen(t, find.byTooltip('Foto entfernen').first);
      await tippen(t, find.byKey(const Key('speichern')));
      expect(api.kontrollen.single['fotos'], hasLength(2));
    });

    testWidgets('nicht Eingeteilte sehen den Rundgang, kontrollieren aber nicht', (t) async {
      await seite(t, _Server(detail(eingeteilt: false)));
      expect(find.byKey(const Key('beginnen')), findsNothing);
      await tippen(t, find.byKey(ValueKey('stelle-${gid(1)}')));
      expect(find.byKey(const Key('speichern')), findsNothing);
      expect(find.text('Kontrollieren können nur die Eingeteilten.'), findsOneWidget);
    });

    testWidgets('ohne Netz vom letzten Stand aus kontrollieren, danach geht das Ergebnis hinaus', (t) async {
      final api = _Server(), sp = neu();
      await sp.detailHolen(api, rid);
      api.netz = false;
      await seite(t, api, speicher: neu());
      expect(find.byKey(const Key('ohne-netz')), findsOneWidget); // ein Hochwasser seither wäre nicht zu sehen
      await tippen(t, find.byKey(const Key('beginnen')));
      await tippen(t, find.byKey(const ValueKey('ergebnis-NichtMehrDa')));
      await tippen(t, find.byKey(const Key('speichern')));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Ergebnisse, die auf das Netz warten: 1'), findsOneWidget);
      expect(find.text('wartet auf das Netz'), findsOneWidget);
      expect(find.text('Kontrolle fortsetzen'), findsOneWidget);
      api.netz = true;
      await seite(t, api, speicher: neu());
      expect(api.kontrollen.single['ergebnis'], 'NichtMehrDa');
      expect(find.text('wartet auf das Netz'), findsNothing);
      expect(find.text('Nicht mehr da'), findsOneWidget);
    });

    testWidgets('Angaben: Entfernung rechnet nur das Gerät; letzte Kontrolle lässt sich wiederholen', (t) async {
      final k = kontrolle({'id': gid(9), 'stelleId': gid(1), 'zeit': '2027-03-01T08:00:00Z', 'ergebnis': 'Unveraendert', 'bemerkung': 'Alles gut'});
      final api = _Server(detail(stellen: [stelle(1, kontrolle: k, seit: '2027-02-10'), stelle(2)]));
      final s = IncStore(TestKonto(api))..manualPos = const LatLng(47.0, 7.5);
      await seite(t, api, store: s);
      await tippen(t, find.byKey(ValueKey('stelle-${gid(1)}')));
      expect(t.widget<Text>(find.byKey(const Key('angaben'))).data, 'Wehr · linkes Ufer · Entfernung 110 m · Abfluss jetzt 12 m³/s');
      expect(find.text('Seit dem Hochwasser vom 10.02.2027 nicht kontrolliert.'), findsOneWidget);
      expect(find.text('Alles gut'), findsOneWidget);
      await tippen(t, find.text('Nochmals kontrollieren'));
      await tippen(t, find.byKey(const ValueKey('ergebnis-Unveraendert')));
      await tippen(t, find.byKey(const Key('speichern')));
      expect(jsonEncode(api.kontrollen), isNot(contains('breite')));
    });

    testWidgets('ein Alarm schliesst die Seite, der Entwurf bleibt', (t) async {
      final api = _Server();
      final (s, sp) = await seite(t, api);
      await tippen(t, find.byKey(const Key('beginnen')));
      await t.enterText(find.byKey(const Key('bemerkung')), 'Halb fertig');
      s.alarm = AlarmItem('Alarm', '', 'e:1', 'high', null, null);
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      s.notifyListeners();
      await t.pumpAndSettle();
      expect(find.byType(RundgangSeite), findsNothing);
      s.alarm = null;
      await seite(t, api, speicher: sp, store: s);
      await tippen(t, find.byKey(const Key('beginnen')));
      expect(find.text('Halb fertig'), findsOneWidget);
    });
  });

  testWidgets('Karte und Liste: Karte nur mit offenem Rundgang', (t) async {
    await hoch(t);
    final api = _Server(), s = IncStore(TestKonto(api));
    await t.pumpWidget(MaterialApp(home: Scaffold(body: RundgaengeKarte(s: s, speicher: neu()))));
    await t.pumpAndSettle();
    expect(find.text('Meine Rundgänge (1)'), findsOneWidget);
    expect(find.text('01.03.2027, 09:00 · 0 von 3 kontrolliert'), findsOneWidget);
    await t.tap(find.text('Alle Rundgänge'));
    await t.pumpAndSettle();
    expect(find.text('Aare Nord'), findsOneWidget);
    api.d['rundgang'] = rundgang(stand: 'Erledigt', erledigt: 3);
    await t.pumpWidget(MaterialApp(key: UniqueKey(), home: Scaffold(body: RundgaengeKarte(s: s, speicher: neu()))));
    await t.pumpAndSettle();
    expect(find.textContaining('Meine Rundgänge'), findsNothing);
  });

  test('Blatt einer Stelle: Hinweis nur mit offenem Hochwasser', () {
    expect(stellenHochwasser({'hochwasserOhneKontrolle': '2027-02-10'}), 'Seit dem Hochwasser vom 10.02.2027 nicht kontrolliert.');
    expect(stellenHochwasser({'hochwasserOhneKontrolle': null}), '');
  });

  test('Kalender: Die Adresse eines Rundgangs führt in die App, andere nicht', () {
    String? aus(String a) => rundgangAusAdresse(Uri.parse('https://example.invalid/$a'));
    expect(aus('o/sw/rundgang/$rid'), rid);
    expect(aus('unterordner/o/sw/rundgang/$rid?x=1'), rid);
    for (final a in ['o/sw/kalender', 'o/sw/rekognoszierung', 'o/sw/rundgang', 'o/sw/rundgang/neu', 'o/sw/rundgang/$rid/x']) {
      expect(aus(a), isNull, reason: a);
    }
  });

  test('Brücke: Adressen, Inhalt und Fehler in Worten', () async {
    final anfragen = <String>[];
    final client = MockClient((r) async {
      anfragen.add('${r.method} ${r.url} ${r.body}');
      if (r.method == 'POST') return http.Response(jsonEncode({'title': 'x', 'code': 'rekognoszierung.nicht_gefunden'}), 404);
      return http.Response(r.url.path.endsWith('rundgaenge') ? '[]' : '{}', 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'rundgang-test')).text;
      final api = Api('https://example.invalid/', token);
      await api.call('rundgaenge');
      await api.call('rundgang', query: {'id': rid});
      final b = {'id': gid(7), 'stelleId': gid(1), 'ergebnis': 'Unveraendert', 'bemerkung': null, 'zeit': '2027-03-01T09:00:00.000Z', 'fotos': <Object>[]};
      await expectLater(api.call('rundgang/kontrolle', body: {'rundgang': rid, ...b}),
          throwsA(isA<ApiError>().having((e) => e.message, 'Text', 'Diesen Rundgang gibt es nicht mehr, oder du bist nicht mehr eingeteilt.')));
      const t = 'https://example.invalid/api/t/dev';
      expect(anfragen, ['GET $t/ich/rundgaenge ', 'GET $t/lage/rundgaenge/$rid ', 'POST $t/lage/rundgaenge/$rid/kontrollen ${jsonEncode(b)}']);
    }, () => client);
  });
}

class _Fehler extends _Server {
  _Fehler(this.status);
  final int status;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async => throw ApiError('weg', status);
}
