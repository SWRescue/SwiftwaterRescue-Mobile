// Rückzugsalarm: Regeln, Brücke, Push und Meldungsknöpfe, Warteschlange, Vollbild, Fenster der Einsatzleitung, Anfahrt und Demo
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/demo_szenario.dart';
import 'package:swiftwater_rescue/inc/rueckzug.dart';
import 'package:swiftwater_rescue/inc/rueckzug_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart' show rueckzugAlt;
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/note_aktion.dart';
import 'package:swiftwater_rescue/push.dart';
import 'package:swiftwater_rescue/rueckzug_merker.dart';

import 'karte_attrappe.dart';

const t0 = 1790000000;
const einsatz = '0193f2a0-1111-7abc-8def-0123456789ab', alarm = '0193f2a0-5555-7abc-8def-0123456789ab', anna = '0193f2a0-2222-7abc-8def-0123456789ab';

class Lager extends IncStore {
  Lager([J? stand]) : super(demoAccount()) {
    st = stand;
  }
  @override
  Future<void> poll() async {}
}

J ich({String st = 'keine', bool wasser = false, bool weg = false, bool ok = false}) => {'st': st, 'dl': 1, 'water': wasser ? 1 : 0, 'way': weg ? 1 : 0, 'ok': ok ? 1 : 0};

J person(int id, String name, {String art = 'kraft', String st = 'keine', bool wasser = false, bool weg = false, bool ok = false}) => {
      'id': id, 'art': art, 'name': name, 'st': st, 'dl_at': art == 'kraft' ? t0 : null, 'water': wasser ? 1 : 0, 'way': weg ? 1 : 0, 'ok': ok ? 1 : 0, 'at': null, 'by': null, //
      'lat': null, 'lon': null, 'loc_at': null, 'task': null, 'left': 0,
    };

J alarmStand(J? me, {String art = 'wasser', List<J> leute = const [], int tasks = 0}) => {
      'id': 5, 'art': art, 'grund': 'pegel', 'text': 'Sofort', 'signal': '3 Pfiffe', 'at': t0 - 90, 'by': 'Anna Muster', 'me': me, //
      'safe': leute.where((p) => p['way'] != 1 && p['ok'] == 1).length, 'all': leute.where((p) => p['way'] != 1).length, 'people': leute, 'tasks': tasks, 'joint': 0, 'may': 1,
    };

J stand(J? rz, {bool leitung = false}) => {
      'now': t0,
      'incident': {'id': 7, 'message': 'Test', 'kind_name': 'Einsatz', 'kind_color': '#ff4d2e'},
      'me': {'mode': 'direct', 'left_at': null},
      'can_manage': leitung,
      'features': {'sos': 1},
      'sos': <J>[],
      'sos_cfg': {'hold': 2, 'countdown': 5},
      'participants': <J>[],
      'rz': rz,
    };

void main() {
  setUpAll(() => szenarien = [
        for (final f in Directory('assets/demo').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) Szenario(jsonDecode(f.readAsStringSync()) as J),
      ]);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Regeln', () {
    test('Am Ufer genügt der Empfang, im Wasser und bei «Gebiet räumen» braucht es «sicher»', () {
      expect(rzMitAntwort(ich(), 'wasser', rzGesehen)['ok'], 1);
      expect(rzMitAntwort(ich(), 'gebiet', rzGesehen)['ok'], 0);
      expect(rzMitAntwort(ich(wasser: true), 'wasser', rzGesehen)['ok'], 0);
      final w = rzMitAntwort(ich(), 'wasser', rzImWasser);
      expect((w['st'], w['water'], w['ok']), ('gesehen', 1, 0));
      expect(rzMitAntwort(ich(wasser: true), 'gebiet', rzSicher)['ok'], 1);
    });

    test('Auf der Anfahrt genügt der Empfang, ein Notruf ist nie erledigt', () {
      expect(rzMitAntwort(ich(weg: true), 'gebiet', rzGesehen)['ok'], 1);
      final s = rzMitAntwort(ich(st: 'sos'), 'wasser', rzGesehen);
      expect((s['st'], s['ok']), ('sos', 0));
    });

    test('«Zugestellt» ist keine Antwort, «sicher» bleibt', () {
      expect(rzMitAntwort(ich(), 'wasser', rzZugestellt)['st'], 'keine');
      expect(rzMitAntwort(ich(st: 'sicher', ok: true), 'wasser', rzImWasser)['ok'], 1);
    });

    test('Gruppen, Fehlende und Texte', () {
      final l = [person(1, 'A'), person(2, 'B', st: 'gesehen', weg: true, ok: true), person(3, 'C', st: 'sicher', ok: true), person(4, 'D', art: 'extern')];
      final g = rzGruppen(l);
      expect([g.fehlend.length, g.anfahrt.length, g.sicher.length], [2, 1, 1]);
      expect(rzFehlen(alarmStand(null, leute: l)), 2);
      expect(rzFehlen({'all': 1, 'safe': 3}), 0);
      expect(rzStandText(l[0]), 'keine Antwort');
      expect(rzStandText({...l[0], 'dl_at': null}), 'kein Empfang gemeldet');
      expect(rzStandText(l[3]), 'per Funk bestätigen');
      expect(rzPersonText(l[3]), 'Externe Einsatzkraft');
      expect(rzDauer(125), '2:05');
    });
  });

  test('Brücke: Stand des Servers, Zahlen auch als Text', () {
    expect(rueckzugAlt(null), isNull);
    final r = rueckzugAlt({
      'id': alarm, 'art': 'gebiet', 'grund': 'schwall', 'text': null, 'signal': null, 'ausgeloest': '2026-12-24T10:00:00Z', 'von': 'Anna', //
      'ich': {'stand': 'gesehen', 'zugestellt': true, 'imWasser': true, 'anfahrt': false, 'fertig': false},
      'sicher': '1', 'alle': 3, 'auftraege': 2, 'mitPartnern': true, 'darfAufheben': false,
      'personen': [
        {'id': anna, 'art': 'kraft', 'name': 'Anna', 'stand': 'sicher', 'zugestellt': '2026-12-24T10:00:01Z', 'imWasser': false, 'anfahrt': false, 'fertig': true, 'breite': 47.1, 'laenge': 8.3},
      ],
    })!;
    expect((r['id'], r['safe'], r['all'], r['joint'], r['may']), (Ids.zahl(alarm), 1, 3, 1, 0));
    expect((r['me'] as Map)['water'], 1);
    expect((r['people'] as List).single['id'], Ids.zahl(anna));
  });

  group('Meldung', () {
    Map<String, dynamic> d(String schluessel, String stufe) =>
        {'art': 'rueckzug', 'mandant': 'x', 'einsatzId': einsatz, 'bezug': alarm, 'schluessel': schluessel, 'stufe': stufe, 'titel': 'Alle aus dem Wasser', 'text': 'Pegel steigt schnell.'};

    test('Push: Alarm mit Bezug und eigenem Schlüssel, Aufhebung ohne Knöpfe', () {
      final id = Ids.zahl(alarm)!;
      expect(pushBezug(d('rueckzug_wasser', 'Kritisch'))!.art, rzArt);
      expect(pushDaten(d('rueckzug_wasser', 'Kritisch'))['tag'], rzTag(id));
      expect(pushBezug(d('rueckzug_aufgehoben', 'Hoch')), isNull);
      final e = pushDaten(d('rueckzug_aufgehoben', 'Hoch'));
      expect((e['tag'], e['rz'], e['rzid']), (rzEndeTag(id), '0', '$id'));
    });

    test('Knöpfe sind nie gesperrt und senden die Antwort mit ihrem Zeitpunkt', () {
      const b = NoteBezug(einsatz, rzArt, alarm);
      expect(noteKnoepfe(b, const []), [rzSicher, rzGesehen]);
      expect([for (final k in noteKategorien(push: false)) k.identifier], contains('push_sicher_gesehen'));
      final e = noteEintrag(rzSicher, b, DateTime.utc(2026, 12, 24, 10))!;
      expect((e.route, e.body['id'], e.body['inc'], e.body['answer'], e.body['erfasst_um']), ('incident/rz/answer', alarm, einsatz, 'sicher', '2026-12-24T10:00:00.000Z'));
      expect(noteEintrag(rzSicher, const NoteBezug(einsatz, 'auftrag', alarm), DateTime.utc(2026)), isNull);
    });
  });

  group('Warteschlange', () {
    test('Notruf zuerst, dann der Rückzug, dann das Übrige', () {
      final l = [for (final a in ['nachricht', 'rueckzug', 'sos']) AusgangEintrag(a, 'r', const {}, 1)]..sort((a, b) => a.rang - b.rang);
      expect([for (final e in l) e.art], ['sos', 'rueckzug', 'nachricht']);
    });

    test('Antworten warten, «zugestellt» nicht', () {
      expect(ausgangArt('incident/rz/answer', {'id': 5, 'answer': rzSicher}), (rzArt, 'rueckzug:5'));
      expect(ausgangArt('incident/rz/answer', {'id': 5, 'answer': rzZugestellt}), isNull);
      expect(ausgangArt('incident/rz/start', {}), isNull);
      expect(ausgangBody('incident/rz/answer', {'id': 5}, DateTime.utc(2026, 12, 24, 10), 0)['erfasst_um'], '2026-12-24T10:00:00.000Z');
    });
  });

  group('Oberfläche', () {
    Future<Lager> zeigen(WidgetTester t, J? rz, Widget Function(BuildContext, Lager) bau, {bool leitung = false, double breite = 360, double hoehe = 720, double schrift = 1}) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(breite, hoehe);
      addTearDown(t.view.reset);
      final s = Lager()..st = stand(rz, leitung: leitung);
      await t.pumpWidget(MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(size: Size(breite, hoehe), textScaler: TextScaler.linear(schrift)),
              child: Scaffold(body: ListenableBuilder(listenable: s, builder: (c, _) => bau(c, s))))));
      return s;
    }

    Widget voll(BuildContext _, Lager s) => RueckzugVollbild(s: s);

    for (final (name, me, art, da, weg) in [
      ('am Ufer', ich(), 'wasser', ['rz-gesehen', 'rz-im_wasser', 'rz-sos'], ['rz-sicher']),
      ('im Wasser', ich(wasser: true), 'wasser', ['rz-sicher', 'rz-gesehen', 'rz-sos'], ['rz-im_wasser']),
      ('Gebiet räumen', ich(), 'gebiet', ['rz-sicher', 'rz-gesehen', 'rz-sos'], ['rz-im_wasser']),
      ('Anfahrt', ich(weg: true), 'wasser', ['rz-gesehen'], ['rz-sicher', 'rz-im_wasser', 'rz-sos']),
    ]) {
      testWidgets('Vollbild $name: passende Knöpfe, auch schmal mit grosser Schrift', (t) async {
        final s = await zeigen(t, alarmStand(me, art: art), voll, breite: 320, schrift: 1.4);
        expect(s.rzVollbild, isTrue);
        for (final k in da) {
          expect(find.byKey(Key(k)), findsOneWidget, reason: k);
        }
        for (final k in weg) {
          expect(find.byKey(Key(k)), findsNothing, reason: k);
        }
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('Querformat: alle Antworten samt «Ich brauche Hilfe» sind ohne Rollen im Bild', (t) async {
      await zeigen(t, alarmStand(ich(wasser: true)), voll, breite: 844, hoehe: 390);
      for (final k in ['rz-sicher', 'rz-gesehen', 'rz-sos']) {
        final r = t.getRect(find.byKey(Key(k)));
        expect(r.top >= 0 && r.bottom <= 390, isTrue, reason: '$k $r');
        expect(find.byKey(Key(k)).hitTestable(), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('SOS erst beim zweiten Tippen', (t) async {
      await zeigen(t, alarmStand(ich()), voll);
      await t.ensureVisible(find.byKey(const Key('rz-sos')));
      await t.tap(find.byKey(const Key('rz-sos')));
      await t.pump();
      expect(find.text('Nochmals tippen: SOS senden'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
      expect(find.text('Ich brauche Hilfe (SOS)'), findsOneWidget);
    });

    test('Vollbild nur, solange die Antwort fehlt', () {
      final s = Lager();
      for (final (me, offen) in [(ich(), true), (ich(st: 'gesehen'), false), (ich(st: 'sicher', ok: true), false), (null, false)]) {
        s.st = stand(alarmStand(me));
        expect(s.rzVollbild, offen);
      }
      s.st = stand(null);
      expect((s.rzVollbild, s.rzDa), (false, true));
      s.st = stand(null)..remove('rz'); // älterer Server
      expect((s.rzDa, s.rzLeitung), (false, false));
    });

    test('Antwort schweigt sofort, auch aus dem gemerkten Stand ohne Abfrage', () async {
      Demo.restart('bsp', vorlauf: 150);
      await demoAccount().api.call('incident/join', body: {'mode': 'direct'});
      final s = Lager(stand(alarmStand(ich(wasser: true))));
      final f = s.rzAntwort(rzGesehen);
      expect((s.rzVollbild, s.rzIch!['ok']), (false, 0));
      expect(await f, isTrue);
      expect(s.rzVollbild, isFalse);
      expect(await s.rzAntwort(rzSicher), isTrue);
      expect(s.rzIch!['ok'], 1);
    });

    test('Anfahrt: der Alarm ist die oberste Gefahr', () {
      final s = Lager()..st = stand(alarmStand(ich(weg: true)));
      expect(s.gefahren.first.key, rzTag(5));
      expect(s.gefahren.first.text, contains(rzAnfahrtHinweis));
    });

    testWidgets('Auslösen erst nach 2 s Halten', (t) async {
      var n = 0;
      await zeigen(t, null, (_, _) => Center(child: HalteKnopf(text: 'Alle aus dem Wasser', onAusloesen: () => n++)));
      final kurz = await t.startGesture(t.getCenter(find.byType(HalteKnopf)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 1500));
      await kurz.up();
      await t.pump(const Duration(seconds: 2));
      expect(n, 0);
      final lang = await t.startGesture(t.getCenter(find.byType(HalteKnopf)));
      await t.pump();
      await t.pump(const Duration(milliseconds: 2100));
      await t.pump();
      expect(n, 1);
      await lang.up();
    });

    testWidgets('Fenster der Einsatzleitung: Fehlende zuerst, Aufheben mit Frage zu den Aufträgen', (t) async {
      final leute = [person(2, 'Beat', wasser: true), person(3, 'Carla', st: 'sicher', ok: true), person(4, 'Dora', weg: true)];
      await zeigen(t, alarmStand(null, leute: leute, tasks: 2), (_, s) => RueckzugPanel(s: s, map: KarteAttrappe()), leitung: true);
      expect(find.text('1 von 2 sicher'), findsOneWidget);
      expect(find.text('1 fehlt'), findsOneWidget);
      expect(find.text('Sicher (per Funk)'), findsWidgets);
      await t.scrollUntilVisible(find.byKey(const Key('rz-aufheben')), 200, scrollable: find.byType(Scrollable).first);
      await t.tap(find.byKey(const Key('rz-aufheben')));
      await t.pumpAndSettle();
      expect(find.text('1 Person fehlt noch.'), findsOneWidget);
      expect(find.text('Laufende Aufträge (2) weiterführen'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Warnung bietet den Rückzug an, nur der Einsatzleitung und ohne auszulösen', (t) async {
      final s = Lager()..st = stand(null, leitung: true);
      expect(rzAusWarnung(s, KarteAttrappe(), 'gewitter'), isNotNull);
      s.st = stand(null);
      expect(rzAusWarnung(s, KarteAttrappe(), 'gewitter'), isNull);
      s.st = stand(alarmStand(null), leitung: true);
      expect(rzAusWarnung(s, KarteAttrappe(), 'gewitter'), isNull);
    });
  });

  test('Demo: auslösen, Antworten der Einsatzkräfte, ausweiten, per Funk bestätigen, aufheben', () async {
    final alt = (Demo.rzGesehenNach, Demo.rzSicherNach, Demo.rzAbstand);
    addTearDown(() {
      Demo.rzGesehenNach = alt.$1;
      Demo.rzSicherNach = alt.$2;
      Demo.rzAbstand = alt.$3;
    });
    Demo.rzGesehenNach = Demo.rzSicherNach = 100000;
    Demo.restart('bsp', vorlauf: 150);
    final api = demoAccount().api;
    Future<J> hol() async => Map<String, dynamic>.from((await api.call('incident/state'))['rz'] as Map);
    await api.call('incident/join', body: {'mode': 'direct'});
    await api.call('incident/rz/start', body: {'art': 'gebiet', 'grund': 'pegel', 'text': null});
    var r = await hol();
    expect((r['me'] as Map)['st'], 'gesehen'); // wer auslöst, muss nicht antworten
    expect(rzFehlen(r), greaterThan(0));
    final p = (r['people'] as List).cast<J>().firstWhere((p) => p['ok'] != 1 && p['id'] != (demoAccount().uid));
    await api.call('incident/rz/confirm', body: {'id': r['id'], 'person': p['id']});
    r = await hol();
    expect((r['people'] as List).cast<J>().firstWhere((x) => x['id'] == p['id'])['st'], 'sicher');
    Demo.rzGesehenNach = Demo.rzSicherNach = Demo.rzAbstand = 0;
    await api.call('incident/rz/answer', body: {'id': r['id'], 'answer': 'sicher'});
    r = await hol();
    expect((r['people'] as List).cast<J>().where((x) => x['art'] == 'kraft').every((x) => x['ok'] == 1), isTrue);
    await api.call('incident/rz/lift', body: {'id': r['id'], 'tasks': 0});
    expect((await api.call('incident/state'))['rz'], isNull);
    await expectLater(api.call('incident/rz/again', body: {'id': r['id']}), throwsA(isA<ApiError>()));
  });
}
