// Übergabe der Einsatzleitung (SWRescue/SwiftwaterRescue#217): Brücke, Regeln, Meldung, Demo, Fenster, Hinweis und Verlassen
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/inc/abfang_calc.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/msgs.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/see.dart' show Suchfeld;
import 'package:swiftwater_rescue/inc/swept.dart';
import 'package:swiftwater_rescue/inc/uebergabe.dart';
import 'package:swiftwater_rescue/inc/uebergabe_regeln.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show fuehrungAlt, uebergabeAlt, uebergabestandAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/push.dart';

const t0 = 1790000000;

/// Karte, die sich das geöffnete Fenster merkt
class _Karte implements MapCtl {
  String? offen = 'fue';
  @override
  void openPanel(String? p) => offen = p;
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// Einsatz-App mit festem Stand; Aktionen beantwortet das Demo
class _Store extends IncStore {
  _Store() : super(demoAccount());
  @override
  Future<void> poll() async {}
  void neu(J stand) {
    st = stand;
    ping();
  }
}

J person(int id, String name) => {'user_id': id, 'name': name, 'mode': 'direct', 'left_at': null, 'role_id': null};

J fue({int? id = 2, int? dep, bool may = true, J? offer, J? shift, int ver = 3}) => {
      'id': id, 'name': id == null ? null : 'Person $id', 'since': t0 - 600, 'dep': dep, 'dep_name': dep == null ? null : 'Person $dep', 'ext': null, 'ver': ver, 'may': may ? 1 : 0, 'offer': offer, 'shift': shift, //
    };
J angebot(int von, int an, {int at = t0}) => {'id': 9, 'from': von, 'from_name': 'Person $von', 'to': an, 'to_name': 'Person $an', 'at': at};

J stand(J? f, {bool leitung = true, List<J>? kraefte, num now = t0}) => {
      'now': now,
      'incident': {'id': 7, 'message': 'Test', 'kind_name': 'Einsatz', 'kind_color': '#ff4d2e'},
      'me': {'mode': 'direct', 'left_at': null},
      'can_manage': leitung,
      'features': {'msg': 1},
      'fue': f,
      'participants': kraefte ?? [person(1, 'Alex Demo'), person(2, 'Person 2')],
    };

void main() {
  const anna = '0193f2a0-2222-7abc-8def-0123456789ab', beat = '0193f2a0-3333-7abc-8def-0123456789ab', ueb = '0193f2a0-4444-7abc-8def-0123456789ab';

  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);

  group('Brücke', () {
    test('Führung mit Angebot, Stellvertretung, Gesamtleitung und Vorschlag', () {
      final r = fuehrungAlt({
        'kontoId': anna, 'name': 'Anna Muster', 'seit': '2026-12-25T10:00:00Z', 'stellvertretungId': beat, 'stellvertretungName': 'Beat Beispiel', //
        'gesamtleitung': {'organisation': 'Kantonspolizei', 'name': null}, 'fassung': '4', 'darfUebernehmen': true,
        'angebot': {'id': ueb, 'vonId': anna, 'vonName': 'Anna Muster', 'anId': beat, 'anName': 'Beat Beispiel', 'angeboten': '2026-12-25T11:00:00Z'},
        'vorschlag': {'kontoId': beat, 'name': 'Beat Beispiel', 'schicht': 'Nacht'},
      })!;
      expect([r['id'], r['dep'], r['ver'], r['may']], [Ids.zahl(anna), Ids.zahl(beat), 4, 1]);
      expect(r['ext'], {'org': 'Kantonspolizei', 'name': null});
      expect(jm(r['offer'])['at'] - r['since'], 3600);
      expect(jm(r['shift'])['shift'], 'Nacht');
    });

    test('Älterer Server ohne Führung; niemand führt', () {
      expect(fuehrungAlt(null), isNull);
      final r = fuehrungAlt({'kontoId': null, 'fassung': 2, 'darfUebernehmen': false})!;
      expect([r['id'], r['ver'], r['may'], r['offer'], r['ext'], r['shift']], [null, 2, 0, null, null, null]);
    });

    test('Zusammenfassung und Kandidaten', () {
      final s = uebergabestandAlt({
        'stand': '2026-12-25T11:00:00Z',
        'punkte': [
          {'teil': 'risiken', 'art': 'unwetter', 'werte': {'typ': 'regen_hochwasser', 'stufe': '3'}, 'warnung': true},
        ],
        'kandidaten': [
          {'kontoId': beat, 'name': 'Beat Beispiel', 'vorOrt': false, 'faehrt': true, 'stellvertretung': true},
        ],
      });
      expect(uePunktText(jl(s['points']).single, 'ms'), 'Unwetter: Regen und Hochwasser, Stufe 3');
      expect(jl(s['people']).single, {'id': Ids.zahl(beat), 'name': 'Beat Beispiel', 'site': 0, 'drives': 1, 'dep': 1});
      final u = uebergabeAlt({'id': ueb, 'vonId': anna, 'vonName': 'A', 'vonTelefon': '+41790000000', 'anId': beat, 'anName': 'B', 'angeboten': '2026-12-25T11:00:00Z', 'hinweis': 'Funk Kanal 2', 'punkte': []});
      expect([u['id'], u['phone'], u['note'], u['points']], [Ids.zahl(ueb), '+41790000000', 'Funk Kanal 2', isEmpty]);
    });

    test('Felder stehen im Vertrag', () {
      final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
      Iterable<Object?> f(String n) => ((s[n] as Map)['properties'] as Map).keys;
      expect(f('EinsatzLageDto'), contains('fuehrung'));
      expect(f('FuehrungDto'), containsAll(['kontoId', 'name', 'seit', 'stellvertretungId', 'stellvertretungName', 'gesamtleitung', 'fassung', 'darfUebernehmen', 'angebot', 'vorschlag']));
      expect(f('UebergabeangebotDto'), containsAll(['id', 'vonId', 'vonName', 'anId', 'anName', 'angeboten']));
      expect(f('UebergabeDto'), containsAll(['id', 'vonId', 'vonName', 'vonTelefon', 'anId', 'anName', 'angeboten', 'hinweis', 'punkte']));
      expect(f('UebergabestandDto'), containsAll(['stand', 'punkte', 'kandidaten']));
      expect(f('UebergabekandidatDto'), containsAll(['kontoId', 'name', 'vorOrt', 'faehrt', 'stellvertretung']));
      expect(f('UebergabepunktDto'), containsAll(['teil', 'art', 'werte', 'warnung']));
      expect(f('UebergabevorschlagDto'), containsAll(['kontoId', 'name', 'schicht']));
      expect(f('GesamtleitungDto'), containsAll(['organisation', 'name']));
      expect(f('UebergabeAnbietenAnfrage'), unorderedEquals(['anKontoId', 'hinweis', 'fassung', 'geraet', 'rangBestaetigt', 'ausbildungBestaetigt']));
      // sucheGering (schwächste Abschnitte der Suchqualität) ist freiwillig, die App sendet es noch nicht
      expect(f('UebergabeGeraetDto'), unorderedEquals(['suchgebietMeter', 'absucheLinks', 'absucheRechts', 'abfangUnbesetzt', 'abfangZuSpaet', 'sucheGering', 'suchfelderAbgesucht', 'suchfelderGesamt']));
      expect(f('UebergabeAntwortAnfrage'), unorderedEquals(['aktion', 'grund']));
      expect(f('FuehrungUebernehmenAnfrage'), unorderedEquals(['fassung', 'notfall', 'rangBestaetigt', 'ausbildungBestaetigt']));
      expect(f('StellvertretungAnfrage'), unorderedEquals(['kontoId', 'rangBestaetigt', 'ausbildungBestaetigt']));
      expect(f('GesamtleitungAnfrage'), unorderedEquals(['organisation', 'name']));
    });
  });

  group('Regeln', () {
    test('Hinweis: Angebot, fehlende Antwort erst nach drei Minuten, niemand führt, Schichtwechsel', () {
      expect(fueHinweis(null, 1, t0), isNull);
      expect(fueHinweis(fue(offer: angebot(2, 1)), 1, t0), (art: 'angebot', name: 'Person 2', schicht: ''));
      expect(fueHinweis(fue(id: 1, offer: angebot(1, 2)), 1, t0 + 179), isNull);
      expect(fueHinweis(fue(id: 1, offer: angebot(1, 2)), 1, t0 + 180)?.art, 'wartet');
      expect(fueHinweis(fue(offer: angebot(2, 3)), 1, t0 + 900), isNull); // betrifft andere
      expect(fueHinweis(fue(id: null), 1, t0)?.art, 'niemand');
      expect(fueHinweis(fue(id: null, may: false), 1, t0), isNull);
      final v = {'id': 2, 'name': 'Beat', 'shift': 'Nacht'};
      expect(fueHinweis(fue(id: 1, shift: v), 1, t0), (art: 'schicht', name: 'Beat', schicht: 'Nacht'));
      expect(fueHinweis(fue(id: 1, shift: v, offer: angebot(1, 2)), 1, t0), isNull);
      expect(fueHinweis(fue(), 1, t0), isNull);
    });

    test('Gerätewerte: Länge, Absuche je Ufer, Abfangplan zählt nur Aufträge', () {
      SwSeg seg(double len, {bool l = false, bool r = false}) {
        final s = SwSeg('1:0', 1, 0, const [], len);
        if (l) s.sides['l']!.at = t0;
        if (r) s.sides['r']!.at = t0;
        return s;
      }

      AbfZeile zeile(String ampel, {bool auftrag = true}) => AbfZeile(const AbfWeg(AbfStelle(1, 'Brücke', LatLng(46, 7)), 100, 0, 0), ampel: ampel, task: auftrag ? {'id': 1} : null);
      final g = ueGeraet([seg(300, l: true, r: true), seg(100, l: true)], [zeile('zuspaet'), zeile('reicht'), zeile('zuspaet', auftrag: false)]);
      expect(g, {'m': 400, 'l': 100, 'r': 75, 'free': 1, 'late': 1});
      expect(ueGeraetPunkte(g).map((p) => uePunktText(p, 'ms')),
          ['Suchgebiet 0.4 km', 'Abgesucht: linkes Ufer 100 %, rechtes Ufer 75 %', 'Abfangplan: 1 Stellen ohne Auftrag', 'Abfangplan: 1 Stellen zu spät besetzt']);
      expect(ueGeraetPunkte(ueGeraet(const [], null)), isEmpty);
      const p = LatLng(47.35, 8.54);
      final am = ueGeraet(const [], null, [Suchfeld('a', p, const [])..at = t0, Suchfeld('b', p, const []), Suchfeld('c', p, const [])]);
      expect(ueGeraetPunkte(am).map((p) => uePunktText(p, 'ms')), ['Suchfelder am See: 1 von 3 abgesucht']);
    });

    test('Punkte als Text: Einheit, Uhrzeit, Personenstand und unbekannte Art', () {
      final fl = uePunkt('lage', 'fliess', {'ms': '2'});
      expect([uePunktText(fl, 'ms'), uePunktText(fl, 'kmh')], ['Fliessgeschwindigkeit 2 m/s', 'Fliessgeschwindigkeit 7.2 km/h']);
      final jetzt = DateTime.now(), iso = jetzt.toUtc().toIso8601String(), hm = fmtHM(jetzt.millisecondsSinceEpoch / 1000);
      final a = uePunkt('offenes', 'auftrag_uebernommen_bis', {'kuerzel': 'A3', 'titel': 'Brücke', 'bis': iso, 'personen': 'Anna|uebernommen;Beat|neu'});
      expect(uePunktText(a, 'ms'), 'A3: Brücke, übernommen, bereit bis $hm');
      expect(uePersonen(a), 'Anna: übernommen · Beat: unbekannt');
      expect(ueZeit('2026-12-24T10:00:00Z', DateTime(2026, 12, 25)), startsWith('24.12.'));
      expect(uePunktText(uePunkt('lage', 'vermisst_unbekannt', {'nummer': '2'}), 'ms'), 'Vermisst: #2');
      expect(uePunktText(uePunkt('risiken', 'neue_art', {'x': '1'}), 'ms'), 'Weitere Angabe: bitte in der Web-App ansehen.');
    });

    test('Jede Art des Servers hat einen Text', () {
      for (final art in [
        'vermisst', 'vermisst_unbekannt', 'standort_bekannt', 'standort_bekannt_unbekannt', 'gerettet', 'sichtung', 'fliess', 'suchgebiet', 'absuche', 'suchfelder', 'auftrag_offen', 'auftrag_offen_bis', //
        'auftrag_uebernommen', 'auftrag_uebernommen_bis', 'auftraege_weitere', 'abfang_unbesetzt', 'abfang_zu_spaet', 'nachricht', 'nachrichten_weitere', 'vor_ort', 'unterwegs', 'unvollstaendig',
        'notruf', 'notruf_quittiert', 'totmann_stillstand', 'totmann_verloren', 'wasserzeit', 'wasserzeit_lang', 'abfluss', 'pegel', 'pegelwarnung', 'unwetter', 'unwetter_bis',
        'fahrzeuge_bereit', 'fahrzeug_eingeschraenkt', 'fahrzeug_nicht_einsatzbereit', 'material_fehlt', 'material_ausgeliehen', 'schicht', 'rapport', 'notiz', 'notiz_bis', 'notizen_weitere',
      ]) {
        expect(uePunktText(uePunkt('lage', art, {}), 'ms'), isNot(startsWith('Weitere Angabe')), reason: art);
      }
    });
  });

  test('Meldung: jede zählt, auch bei offener App', () {
    final d = pushDaten({'art': 'fuehrung', 'mandant': 'dev', 'stufe': 'Hoch', 'titel': 'Leitung übernehmen?', 'text': 'Anna Muster übergibt dir die Einsatzleitung.', 'einsatzId': anna});
    expect([d['t'], d['stay'], d['hinweis'], d['rep']], ['Leitung übernehmen?', '1', '1', '1']);
    expect(pushSchluessel(d, 'n1'), 'fuehrung:n1');
  });

  test('Wörterbücher: jeder Text der Übergabe ist in allen Sprachen da', () {
    addTearDown(() => I18n.setDict({}, 'de'));
    // feste Texte aus den Quelltexten, dazu Muster mit Werten
    final fest = <String>{
      for (final f in ['lib/inc/uebergabe.dart', 'lib/inc/uebergabe_regeln.dart'])
        for (final m in RegExp(r"(?:Text|Mut|tr|smallBtn|_gross|title: const Text|labelText: tr)\('([^'$]{4,})'").allMatches(File(f).readAsStringSync())) m.group(1)!,
      for (final t in ueTeile) ...[t.$2, t.$3],
      'Führt', 'Führt den Einsatz', 'Stellvertretung der Einsatzleitung', 'Du führst jetzt den Einsatz.', 'Keine Stellvertretung', 'Niemand führt', 'Übergabe angeboten.', 'Leitung abgelehnt.', //
      'Übergabe zurückgezogen. Du leitest weiter.', 'Niemand führt den Einsatz. Du kannst die Leitung übernehmen.', 'Niemand führt den Einsatz. Wer übernimmt, führt sofort.', 'Einsatzleitung ansehen',
      'Als Stellvertretung kannst du ohne Bestätigung übernehmen. Alle erfahren es.', 'Leitung und Stellvertretung sind nicht erreichbar.',
      'Die Leitung ist nicht erreichbar.', 'Ablehnen', 'Leitung ablehnen', 'fährt gerade', 'offen', 'übernommen', 'gesehen', 'zugestellt', 'noch nicht zugestellt', 'unbekannt',
      'Die Einsatzleitung hat sich inzwischen geändert.', 'Das kann nur, wer den Einsatz führt.', 'Diese Person nimmt nicht teil oder hat keine Leitungsrechte.', 'Diese Übergabe ist nicht mehr offen.',
      'Am Steuer lässt sich die Einsatzleitung nicht übernehmen. Halte an oder gib das Steuer ab.', 'Es ist bereits eine Übergabe offen. Ziehe sie zuerst zurück.', 'Du führst diesen Einsatz bereits.',
      'Der Einsatz wird geführt. Bestätige, dass Leitung und Stellvertretung nicht erreichbar sind.', 'Wer führt, kann nicht zugleich Stellvertretung sein.', 'Die Organisation der Gesamtleitung fehlt.',
    };
    const muster = [
      'Qx übergibt dir die Einsatzleitung.', 'Qx hat die Übergabe noch nicht bestätigt. Du leitest weiter.', 'Schicht «Qz» löst ab. Leitung an Qx übergeben?', 'Qx hat seit 14:05 noch nicht geantwortet.', //
      'Du leitest weiter, bis Qx bestätigt.', 'Du führst den Einsatz seit 14:05.', 'Qx fährt gerade und kann erst nach der Fahrt übernehmen.', 'Zusammenfassung automatisch, 14:05', 'Stand 14:05',
      'Du leitest weiter, bis Qx bestätigt. Ohne Antwort nach 3 Minuten meldet sich die App bei dir.', 'bereit bis 14:05', 'Letzte Sichtung 14:05', 'Abgesucht: linkes Ufer 40 %, rechtes Ufer 20 %',
      '3 weitere Aufträge', 'Abfangplan: 2 Stellen ohne Auftrag', 'Abfangplan: 2 Stellen zu spät besetzt', '3 weitere unbeantwortete Nachrichten', '4 unterwegs, 2 können reagieren',
      'Notruf Qx, 14:05, nicht quittiert', 'Notruf Qx, 14:05, quittiert von Qz', 'Totmann: Qx bewegt sich nicht seit 14:05', 'Totmann: Verbindung zu Qx verloren seit 14:05', 'Qx im Wasser seit 14:05',
      'Qx zu lange im Wasser, seit 14:05', 'Pegelwarnung Qx, 14:05', '3 Fahrzeuge einsatzbereit', '2 Material fehlt', '2 Material ausgeliehen', 'Nächste Schicht Qx, 14:05: 3 eingeteilt',
    ];
    // gleich geschrieben in einer der Sprachen
    const gleich = {'Name', 'Organisation'};
    for (final l in ['en', 'fr', 'it']) {
      I18n.setDict(jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>, l);
      final fehlt = [for (final t in [...fest, ...muster]) if (!gleich.contains(t) && tr(t) == t) t];
      expect(fehlt, isEmpty, reason: l);
      for (final t in muster) {
        for (final w in ['Qx', 'Qz', '14:05']) {
          if (t.contains(w)) expect(tr(t), contains(w), reason: '$l: $t');
        }
        expect(tr(t), isNot(contains('{')), reason: '$l: $t');
      }
    }
  });

  group('Oberfläche', () {
    late _Store s;
    late _Karte karte;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      Demo.fueAngebotNach = Demo.fueAntwortNach = 100000;
      karte = _Karte();
      s = _Store()
        ..me = {'id': 1}
        ..modes = [
          {'code': 'direct', 'name': 'Direkt', 'counts': 1, 'share_location': 1, 'lead_rights': 0},
        ];
    });

    Future<void> zeige(WidgetTester t, Widget Function(BuildContext) w) async {
      t.view.physicalSize = const Size(900, 4000);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(listenable: s, builder: (c, _) => w(c)))));
      await t.pump();
    }

    bool an(WidgetTester t, String key) => t.widget<ButtonStyleButton>(find.byKey(Key(key))).enabled;

    testWidgets('Älterer Server: weder Karte noch Fenster noch Hinweis', (t) async {
      s.st = stand(null);
      expect([fueVon(s), fueFenster(s), fueKarte(s, karte), fueBanner(s, karte, null)], [null, false, null, null]);
    });

    testWidgets('Wer führt, sehen alle; das Fenster öffnet nur mit Leitungsrechten', (t) async {
      s.st = stand(fue(dep: 3, may: false), leitung: false);
      await zeige(t, (_) => fueKarte(s, karte)!);
      expect([find.text('Person 2').evaluate().length, find.text('Person 3').evaluate().length, find.byType(OutlinedButton).evaluate().length], [1, 1, 0]);
      s.neu(stand(fue(id: null)));
      await t.pump();
      expect(find.text('Niemand führt'), findsOneWidget);
      await t.tap(find.text('Einsatzleitung ansehen'));
      expect(karte.offen, 'fue');
    });

    testWidgets('Notfall erst mit Häkchen, Stellvertretung ohne', (t) async {
      s.st = stand(fue());
      await zeige(t, (_) => FuePanel(s: s, map: karte));
      expect(find.byKey(const Key('fue-uebernehmen')), findsNothing);
      expect(an(t, 'fue-notfall'), isFalse);
      await t.tap(find.byKey(const Key('fue-notfall-haken')));
      await t.pump();
      expect(an(t, 'fue-notfall'), isTrue);
      s.neu(stand(fue(dep: 1)));
      await t.pump();
      expect(find.byKey(const Key('fue-notfall')), findsNothing);
      expect(an(t, 'fue-uebernehmen'), isTrue);
    });

    testWidgets('Hinweis «Du führst jetzt» nur nach einem Wechsel, nicht für die erste Leitung', (t) async {
      s.st = stand(fue(id: null, ver: 0));
      await zeige(t, (_) => fueBanner(s, karte, null) ?? const SizedBox());
      s.neu(stand(fue(id: 1, ver: 1)));
      await t.pump();
      expect(find.byKey(const ValueKey('fue-neu')), findsNothing);
      s.neu(stand(fue(ver: 2)));
      await t.pump();
      s.neu(stand(fue(id: 1, ver: 3)));
      await t.pump();
      expect(find.text('Du führst jetzt den Einsatz.'), findsOneWidget);
      await t.tap(find.text('Schliessen'));
      await t.pump();
      expect(find.byKey(const ValueKey('fue-neu')), findsNothing);
    });

    testWidgets('Schichtwechsel: «Später» gilt für diese Schicht', (t) async {
      J f(String schicht) => fue(id: 1, shift: {'id': 2, 'name': 'Beat', 'shift': schicht});
      s.st = stand(f('Nacht'));
      await zeige(t, (_) => fueBanner(s, karte, null) ?? const SizedBox());
      expect(find.text('Schicht «Nacht» löst ab. Leitung an Beat übergeben?'), findsOneWidget);
      await t.tap(find.text('Später'));
      await t.pump();
      expect(find.byKey(const ValueKey('fue-schicht')), findsNothing);
      s.neu(stand(f('Früh')));
      await t.pump();
      expect(find.byKey(const ValueKey('fue-schicht')), findsOneWidget);
    });

    testWidgets('Verlassen: Frage nur, wenn man führt und nicht allein ist', (t) async {
      bool? r;
      s.st = stand(fue(id: 1));
      await zeige(t, (c) => TextButton(onPressed: () async => r = await fueVerlassen(c, s, karte), child: const Text('weg')));
      await t.tap(find.text('weg'));
      await t.pumpAndSettle();
      karte.offen = null;
      await t.tap(find.text('Leitung übergeben'));
      await t.pumpAndSettle();
      expect([r, karte.offen], [false, 'fue']);
      await t.tap(find.text('weg'));
      await t.pumpAndSettle();
      await t.tap(find.text('Ohne Übergabe verlassen'));
      await t.pumpAndSettle();
      expect(r, isTrue);
      for (final x in [stand(fue()), stand(fue(id: 1), kraefte: [person(1, 'Alex Demo')]), stand(null)]) {
        r = null;
        s.st = x;
        await t.tap(find.text('weg'));
        await t.pumpAndSettle();
        expect(r, isTrue); // ohne Rückfrage
      }
    });

    testWidgets('Rückfrage als Nachricht wählt die bisherige Leitung vor', (t) async {
      s
        ..st = stand(fue())
        ..msgAn = 2;
      await zeige(t, (_) => MsgsPanel(s: s, map: karte));
      expect(s.msgAn, isNull);
      expect(t.widgetList<CheckboxListTile>(find.byType(CheckboxListTile)).where((x) => x.value == true).length + t.widgetList<FilterChip>(find.byType(FilterChip)).where((x) => x.selected).length, 1);
    });

    testWidgets('Angebot durchgehen und übernehmen, mit dem Demo als Server', (t) async {
      Future<void> echt(Future<void> Function() f) => t.runAsync(() async {
            await f();
            await Future<void>.delayed(const Duration(milliseconds: 500));
          });
      Demo.fueAngebotNach = 0;
      await echt(() async {
        Demo.restart('bsp', vorlauf: 1200);
        await s.api.call('incident/join', body: {'mode': 'direct'});
        s.st = await s.api.call('incident/state');
      });
      final a = jm(fueVon(s)!['offer']);
      expect(a['to'], 1);
      await echt(() => zeige(t, (_) => FuePanel(s: s, map: karte)));
      await t.pump();
      expect(find.text('${a['from_name']} übergibt dir die Einsatzleitung.'), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(4));
      expect(find.byKey(const Key('fue-rueckfrage')), findsOneWidget);
      await t.tap(find.byKey(const Key('fue-ablehnen')));
      await t.pump();
      expect(find.text('Leitung ablehnen'), findsOneWidget); // erst der zweite Tipp lehnt ab
      await echt(() => t.tap(find.byKey(const Key('fue-bestaetigen'))));
      await t.pump();
      expect(karte.offen, isNull);
      await echt(() async => s.neu(await s.api.call('incident/state')));
      expect(fueIch(s), isTrue);
      await t.pump();
      expect(find.byKey(const Key('fue-anbieten')), findsOneWidget);
      await echt(() => t.tap(find.byKey(const Key('fue-anbieten'))));
      await echt(() async => s.neu(await s.api.call('incident/state')));
      await t.pump();
      expect(find.byKey(const Key('fue-zurueckziehen')), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
    });
  });

  group('Demo', () {
    final api = demoAccount().api;
    Future<J> c(String r, [J? b]) => api.call(r, body: b);
    Future<J> f() async => jm((await c('incident/state'))['fue']);
    Future<int?> fehler(String r, J b) async {
      try {
        await c(r, b);
        return null;
      } on ApiError catch (e) {
        return e.status;
      }
    }

    Future<int> start() async {
      Demo.fueAngebotNach = Demo.fueAntwortNach = 100000;
      Demo.restart('bsp', vorlauf: 1200);
      await c('incident/join', {'mode': 'direct'});
      return ji((await f())['id'])!;
    }

    test('Notfall, Stellvertretung, Anbieten, Zurückziehen und Antwort der simulierten Person', () async {
      final el = await start();
      expect(el, isNot(1)); // die simulierte Leitung führt von Anfang an
      var x = await f();
      expect([x['may'], x['offer']], [1, null]);
      expect(await fehler('incident/lead/take', {'ver': x['ver']}), 409); // besetzt
      expect(await fehler('incident/lead/take', {'ver': -1, 'emergency': 1}), 409); // veraltete Fassung
      expect(await fehler('incident/lead/state', {}), 403);
      await c('incident/lead/take', {'ver': x['ver'], 'emergency': 1});
      expect((await f())['id'], 1);
      await c('incident/lead/deputy', {'user_id': el});
      expect((await f())['dep'], el);
      final s = await c('incident/lead/state');
      expect(jl(s['people']).map((p) => p['id']), contains(el));
      expect(jl(s['points']).map((p) => p['part']), contains('kraefte'));
      expect(await fehler('incident/lead/offer', {'to': 1, 'ver': (await f())['ver']}), 400);
      await c('incident/lead/offer', {'to': el, 'note': ' Kanal 2 ', 'ver': (await f())['ver'], 'dev': {'m': 1200}});
      x = await f();
      expect([x['id'], jm(x['offer'])['to']], [1, el]); // ich leite weiter
      final u = await c('incident/lead/get', {'id': jm(x['offer'])['id']});
      expect([u['note'], jl(u['points']).any((p) => p['kind'] == 'suchgebiet')], ['Kanal 2', true]);
      expect(await fehler('incident/lead/offer', {'to': el, 'ver': x['ver']}), 409);
      await c('incident/lead/answer', {'id': u['id'], 'action': 'withdraw'});
      expect([(await f())['id'], (await f())['offer']], [1, null]);
      expect(await fehler('incident/lead/answer', {'id': u['id'], 'action': 'withdraw'}), 409);
      Demo.fueAntwortNach = 0;
      await c('incident/lead/offer', {'to': el, 'ver': (await f())['ver']});
      expect((await f())['id'], el);
    });

    test('Wer führt und geht, lässt den Einsatz ohne Leitung; Gesamtleitung ist nur ein Vermerk', () async {
      final el = await start();
      await c('incident/lead/ext', {'org': 'Kantonspolizei', 'name': null});
      expect(((await f())['ext'] as Map)['org'], 'Kantonspolizei');
      expect(await fehler('incident/lead/ext', {'org': null, 'name': 'X'}), 400);
      await c('incident/kick', {'user_id': el});
      final x = await f();
      expect([x['id'], x['may']], [null, 1]);
      await c('incident/lead/take', {'ver': x['ver']}); // ohne Häkchen
      expect((await f())['id'], 1);
      await c('incident/leave');
      expect((await f())['id'], isNull);
      final log = jl((await c('incident/state'))['log'] ?? const []);
      expect(log.isEmpty || log.any((e) => js(e['text']).startsWith('Niemand führt')), isTrue);
    });
  });
}
