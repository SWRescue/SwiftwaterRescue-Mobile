// Nachsorge (Issue #127): Feld beim Beenden, nachträglich kennzeichnen, Seite «Unterstützung», Brücke zur neuen API
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/i18n.dart' show I18n;
import 'package:swiftwater_rescue/inc/nachsorge.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch;

const e1 = '0193f2a0-1111-7abc-8def-0123456789ab', s1 = '0193f2a0-2222-7abc-8def-0123456789ab';

Map<String, dynamic> stand({bool kennzeichenbar = true, bool moeglich = true, bool gekennzeichnet = false, bool kontakte = true, List<Object> schichten = const [], Object? leitung}) =>
    {'kennzeichenbar': kennzeichenbar, 'moeglich': moeglich, 'gekennzeichnet': gekennzeichnet, 'kontakteVorhanden': kontakte, 'bis': null, 'schichten': schichten, 'leitung': leitung};

Map<String, dynamic> einsatz(Map<String, dynamic> n) => {
      'einsatzId': e1, 'typname': 'Einsatz', 'typfarbe': '#ff0000', 'meldung': 'Person im Wasser', 'alarmzeit': DateTime(2026, 12, 20, 8).toUtc().toIso8601String(), 'beendet': null, 'nachsorge': n,
    };

Map<String, dynamic> leitung({String? anfrage, List<Object> kennzeichnungen = const []}) => {'anfrage': anfrage, 'kennzeichnungen': kennzeichnungen};

Map<String, dynamic> kennzeichnung() => {
      'schichtId': null, 'schicht': null, 'tag': '2026-12-21',
      'hinweise': [
        {'nummer': 1, 'termin': DateTime(2026, 12, 22, 9).toUtc().toIso8601String(), 'gesendet': true},
        {'nummer': '2', 'termin': DateTime(2026, 12, 28, 9, 5).toUtc().toIso8601String(), 'gesendet': false},
      ],
      'persoenlichInformieren': ['Anna Muster'], 'nichtZugestellt': ['Partner A'],
    };

const kontakte = {
  'aktiv': true, 'einleitung': null,
  'kontakte': [
    {'id': s1, 'name': 'Peer-Team', 'telefon': '143', 'eMail': 'peer@example.invalid', 'link': 'https://example.invalid/', 'beschreibung': 'Für alle', 'erreichbarkeit': 'Tag und Nacht'},
    {'id': e1, 'name': 'Care', 'telefon': 'auf Anfrage', 'eMail': null, 'link': 'javascript:alert(1)', 'beschreibung': null, 'erreichbarkeit': null},
  ],
};

class _Haengt extends TestApi {
  _Haengt() : super({});
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) => Completer<Map<String, dynamic>>().future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  IncStore store(TestApi api) => IncStore(TestKonto(api));

  group('Beenden', () {
    late Map<String, dynamic>? antwort;
    late bool fertig;
    Future<void> fragen(WidgetTester t, TestApi api) async {
      antwort = null;
      fertig = false;
      final s = store(api);
      await t.pumpWidget(MaterialApp(
          home: Builder(
              builder: (c) => TextButton(
                  onPressed: () async {
                    antwort = await beendenFrage(c, s, 7);
                    fertig = true;
                  },
                  child: const Text('los')))));
      await t.tap(find.text('los'));
      await t.pump();
    }

    testWidgets('Feld ist anfangs leer und geht im gleichen Aufruf mit', (t) async {
      final api = TestApi({'nachsorge/stand': stand()});
      for (final an in [false, true]) {
        await fragen(t, api);
        await t.pumpAndSettle();
        expect(t.widget<CheckboxListTile>(find.byKey(const Key('belastend'))).value, isFalse);
        if (an) await t.tap(find.byKey(const Key('belastend')));
        await t.pumpAndSettle();
        await t.tap(find.text('Einsatz beenden'));
        await t.pumpAndSettle();
        expect(antwort, {'inc': 7, 'belastend': an});
      }
      expect(api.aufrufe.first.$2, {'inc': 7});
    });

    testWidgets('Nicht kennzeichenbar oder Fehler: ohne Feld beenden; Abbrechen sendet nichts', (t) async {
      for (final a in <Object>[stand(kennzeichenbar: false), ApiError('x', 404)]) {
        await fragen(t, TestApi({'nachsorge/stand': a}));
        await t.pumpAndSettle();
        expect(find.byKey(const Key('belastend')), findsNothing);
        await t.tap(find.text('Einsatz beenden'));
        await t.pumpAndSettle();
        expect(antwort, {'inc': 7});
      }
      await fragen(t, TestApi({'nachsorge/stand': stand(kontakte: false)}));
      await t.pumpAndSettle();
      expect(find.textContaining('Ohne Kontakt gehen keine Hinweise hinaus.'), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect((fertig, antwort), (true, null));
    });

    testWidgets('Ein langsamer Server hält das Beenden nicht auf', (t) async {
      await fragen(t, _Haengt());
      expect(find.text('Einsatz beenden'), findsNothing);
      await t.pump(nachsorgeWarten);
      await t.pumpAndSettle();
      expect(find.text('Einsatz beenden'), findsOneWidget);
      expect(find.byKey(const Key('belastend')), findsNothing);
    });
  });

  group('Eigene Einsätze', () {
    Future<void> seite(WidgetTester t, TestApi api) async {
      await hoch(t);
      await t.pumpWidget(MaterialApp(home: NachsorgeSeite(s: store(api), openPrefs: () {})));
      await t.pumpAndSettle();
    }

    testWidgets('Einsatz und einzelne Schicht kennzeichnen', (t) async {
      final schicht = {'id': s1, 'name': 'Früh', 'von': '', 'bis': '', 'gekennzeichnet': false};
      final api = TestApi({
        'nachsorge/einsaetze': {'data': [einsatz(stand(schichten: [schicht]))]},
        'nachsorge/kennzeichnen': stand(schichten: [{...schicht, 'gekennzeichnet': true}]),
      });
      await seite(t, api);
      expect(find.text('Einsatz · Person im Wasser'), findsOneWidget);
      expect(find.text('20.12.2026'), findsOneWidget);
      await t.tap(find.text('Nur Schicht kennzeichnen: «Früh»'));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$2, {'id': e1, 'schichtId': s1});
      expect(find.text('Früh: Hinweise sind geplant'), findsOneWidget);
      api.antworten['nachsorge/kennzeichnen'] = stand(moeglich: false, gekennzeichnet: true);
      await t.tap(find.text('Als belastend kennzeichnen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$2, {'id': e1, 'schichtId': null});
      expect(find.text('Gekennzeichnet. Die Hinweise sind geplant.'), findsOneWidget);
      expect(find.text('War dieser Einsatz belastend?'), findsNothing);
    });

    testWidgets('Leitung: Termine, persönlich informieren, zurücknehmen erst nach Rückfrage', (t) async {
      final api = TestApi({
        'nachsorge/einsaetze': {'data': [einsatz(stand(moeglich: false, gekennzeichnet: true, leitung: leitung(kennzeichnungen: [kennzeichnung()])))]},
        'nachsorge/zuruecknehmen': stand(leitung: leitung()),
      });
      await seite(t, api);
      for (final x in ['1. Hinweis gesendet', '2. Hinweis 28.12.2026, ab 09:05', 'Gekennzeichnet am 21.12.2026. Wer gekennzeichnet hat, speichert die App nicht.', 'Anna Muster', 'Partner A']) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
      final knopf = find.byKey(const ValueKey('zurueck-$e1'));
      await t.tap(knopf);
      await t.pumpAndSettle();
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(api.aufrufe, hasLength(1));
      await t.tap(knopf);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Kennzeichnung zurücknehmen'));
      await t.pumpAndSettle();
      expect(api.aufrufe.last.$2, {'id': e1, 'schichtId': null});
      expect(find.text('Die Kennzeichnung ist zurückgenommen.'), findsOneWidget);
      expect(find.text('War dieser Einsatz belastend?'), findsOneWidget);
    });

    testWidgets('Anfrage einer Partnerorganisation ablehnen', (t) async {
      final api = TestApi({
        'nachsorge/einsaetze': {'data': [einsatz(stand(leitung: leitung(anfrage: 'Partner A')))]},
        'nachsorge/zuruecknehmen': stand(leitung: leitung()),
      });
      await seite(t, api);
      expect(find.text('Als belastend kennzeichnen'), findsNothing); // die Anfrage hat ihre eigenen Knöpfe
      expect(find.text('Auch kennzeichnen'), findsOneWidget);
      await t.tap(find.text('Nein'));
      await t.pumpAndSettle();
      expect(find.text('Der Einsatz bleibt bei euch ohne Kennzeichnung.'), findsOneWidget);
      expect(find.text('Auch kennzeichnen'), findsNothing);
    });

    testWidgets('Inzwischen ausgeschaltet: verständliche Meldung, danach leere Liste', (t) async {
      final api = TestApi({
        'nachsorge/einsaetze': {'data': [einsatz(stand())]},
        'nachsorge/kennzeichnen': ApiError('Deine Organisation verwendet die Nachsorge nicht.', 409, null, 'nachsorge.ausgeschaltet'),
      });
      await seite(t, api);
      api.antworten['nachsorge/einsaetze'] = {'data': <Object>[]};
      await t.tap(find.text('Als belastend kennzeichnen'));
      await t.pumpAndSettle();
      expect(find.text('Deine Organisation verwendet die Nachsorge nicht.'), findsOneWidget);
      expect(find.text('Keine Einsätze der letzten 30 Tage, die sich kennzeichnen lassen.'), findsOneWidget);
    });
  });

  group('Unterstützung', () {
    testWidgets('Karte im Menü nur, wenn die Organisation die Nachsorge verwendet', (t) async {
      for (final (a, da) in <(Object, bool)>[(kontakte, true), ({'aktiv': false, 'einleitung': null, 'kontakte': <Object>[]}, false), (ApiError('x', 404), false)]) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(MaterialApp(home: Scaffold(body: UnterstuetzungKarte(s: store(TestApi({'unterstuetzung': a})), openPrefs: () {}))));
        await t.pumpAndSettle();
        expect(find.text('Kontakte ansehen'), da ? findsOneWidget : findsNothing);
      }
    });

    testWidgets('Kontakte mit Telefon, E-Mail und Website; Unbrauchbares ist kein Knopf', (t) async {
      await hoch(t);
      var profil = 0;
      await t.pumpWidget(MaterialApp(home: UnterstuetzungSeite(s: store(TestApi({'unterstuetzung': kontakte})), openPrefs: () => profil++)));
      await t.pumpAndSettle();
      expect(find.textContaining('Die App hält nicht fest, ob du diese Seite öffnest oder anrufst.'), findsOneWidget);
      for (final x in ['Peer-Team', '📞 143', '✉ peer@example.invalid', 'Website ↗', 'Für alle', 'Tag und Nacht', 'Care', 'auf Anfrage']) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
      await t.tap(find.text('Pause nötig? Verfügbarkeit und Abwesenheit'));
      expect(profil, 1);
    });

    testWidgets('Ausgeschaltet und ohne Netz', (t) async {
      final api = TestApi({'unterstuetzung': ApiError('Keine Verbindung zum Server')});
      await t.pumpWidget(MaterialApp(home: UnterstuetzungSeite(s: store(api), openPrefs: () {})));
      await t.pumpAndSettle();
      expect(find.text('Keine Verbindung zum Server'), findsOneWidget);
      api.antworten['unterstuetzung'] = {'aktiv': false, 'einleitung': null, 'kontakte': <Object>[]};
      await t.tap(find.text('Erneut versuchen'));
      await t.pumpAndSettle();
      expect(find.text('Deine Organisation verwendet die Nachsorge nicht.'), findsOneWidget);
      expect(find.text('Keine Verbindung zum Server'), findsNothing);
    });
  });

  test('Brücke: Pfade, Inhalt und Fehlertext', () async {
    final anfragen = <(String, String, Object?)>[];
    var fehler = false;
    final client = MockClient((r) async {
      anfragen.add((r.method, '${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}', r.body.isEmpty ? null : jsonDecode(r.body)));
      if (fehler) return http.Response(jsonEncode({'title': 'Die Organisation verwendet die Nachsorge nicht.', 'code': 'nachsorge.ausgeschaltet'}), 409);
      if (r.url.path.endsWith('/beenden')) return http.Response('', 204);
      return http.Response(jsonEncode(r.url.path.endsWith('/ich/nachsorge/einsaetze') ? <Object>[] : stand()), 200);
    });
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'nachsorge-test')).text;
      final api = Api('https://example.invalid/', token);
      final inc = Ids.zahl(e1);
      await api.call('nachsorge/stand', body: {'inc': inc});
      await api.call('incident/end', body: {'inc': inc, 'belastend': true});
      await api.call('incident/end', body: {'inc': inc});
      expect((await api.call('nachsorge/einsaetze'))['data'], isEmpty);
      await api.call('nachsorge/kennzeichnen', body: {'id': e1, 'schichtId': null});
      await api.call('nachsorge/zuruecknehmen', body: {'id': e1, 'schichtId': s1});
      await api.call('unterstuetzung', query: {'sprache': 'fr'});
      const p = '/api/t/dev';
      expect(anfragen, [
        ('GET', '$p/einsaetze/$e1/nachsorge', null),
        ('POST', '$p/einsaetze/$e1/beenden', {'belastend': true}),
        ('POST', '$p/einsaetze/$e1/beenden', <String, dynamic>{}),
        ('GET', '$p/ich/nachsorge/einsaetze', null),
        ('POST', '$p/einsaetze/$e1/nachsorge', <String, dynamic>{}),
        ('DELETE', '$p/einsaetze/$e1/nachsorge?schichtId=$s1', null),
        ('GET', '$p/unterstuetzung?sprache=fr', null),
      ].map((x) => isA<(String, String, Object?)>().having((y) => (y.$1, y.$2), 'Pfad', (x.$1, x.$2)).having((y) => y.$3, 'Inhalt', x.$3)).toList());
      fehler = true;
      await expectLater(api.call('nachsorge/kennzeichnen', body: {'id': e1}), throwsA(isA<ApiError>().having((f) => f.message, 'Text', 'Deine Organisation verwendet die Nachsorge nicht.')));
    }, () => client);
  });

  test('Vorlagen sind übersetzt', () {
    final alt = I18n.lang;
    addTearDown(() => I18n.setDict({}, alt));
    I18n.setDict(jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map<String, dynamic>, 'en');
    expect(I18n.tr('2. Hinweis 28.12.2026, ab 09:05'), 'Reminder 2: 28.12.2026, from 09:05');
    expect(I18n.tr('1. Hinweis gesendet'), 'Reminder 1 sent');
    expect(I18n.tr('Gekennzeichnet am 21.12.2026. Wer gekennzeichnet hat, speichert die App nicht.'), startsWith('Flagged on 21.12.2026.'));
    expect(I18n.tr('Unterstützung'), 'Support');
  });
}
