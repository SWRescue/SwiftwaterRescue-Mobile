// Ansicht «Anfahrt»: Regeln am Steuer, Land, Fahrterkennung, Marken, Zustellung, Brücke, Warteschlange und Knöpfe in Meldungen
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/inc/anfahrt_leitung.dart';
import 'package:swiftwater_rescue/inc/anfahrt_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart' show ausgangArt, ausgangBody;
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/note_aktion.dart';
import 'package:swiftwater_rescue/push.dart' show pushAktion, pushBezug;
import 'package:swiftwater_rescue/sprache.dart';

void main() {
  const auftrag = '0193f2a0-1111-7abc-8def-0123456789ab', einsatz = '0193f2a0-2222-7abc-8def-0123456789ab', anna = '0193f2a0-3333-7abc-8def-0123456789ab';

  group('Regeln am Steuer', () {
    test('Es gilt die strengere Regel, Unbekanntes als «nur im Stand»', () {
      expect(anfStrenger('halterung', 'halterung'), 'halterung');
      expect(anfStrenger('halterung', 'stand'), 'stand');
      expect(anfStrenger('vorlesen', 'stand'), 'vorlesen');
      expect(anfStrenger('neu', 'halterung'), 'stand');
    });

    test('Sperre nach Stufe, Regel und Fahrt', () {
      AnfSperre s(String regel, bool faehrt, {bool selbst = true, bool navi = false}) => anfSperre(selbst: selbst, regel: regel, nurNavigation: navi, faehrt: faehrt);
      expect(s('halterung', true), AnfSperre.keine);
      expect(s('stand', true), AnfSperre.stand);
      expect(s('stand', false), AnfSperre.keine);
      expect(s('vorlesen', false), AnfSperre.vorlesen);
      expect(s('stand', true, navi: true), AnfSperre.navigation);
      expect(s('stand', false, navi: true), AnfSperre.keine);
      expect(s('vorlesen', true, selbst: false, navi: true), AnfSperre.keine);
    });

    test('Fahrt: ab Schritttempo, Stand erst nach einigen Sekunden, ohne Standort fahrend', () {
      final t = DateTime(2026, 12, 24, 10), w = Fahrtwaechter();
      const p = LatLng(47, 8);
      expect(w.faehrt(t), isTrue);
      w.ort(p, 0, t);
      expect(w.faehrt(t), isTrue);
      w.ort(p, 0, t.add(const Duration(seconds: 9)));
      expect(w.faehrt(t.add(const Duration(seconds: 9))), isFalse);
      w.ort(p, 8, t.add(const Duration(seconds: 12)));
      expect(w.faehrt(t.add(const Duration(seconds: 12))), isTrue);
      w.ort(p, 0, t.add(const Duration(seconds: 15)));
      w.ort(p, 0, t.add(const Duration(seconds: 25)));
      expect(w.faehrt(t.add(const Duration(seconds: 26))), isFalse);
      expect(w.faehrt(t.add(const Duration(seconds: 60))), isTrue, reason: 'alter Standort');
    });

    test('Fahrt ohne gemeldetes Tempo: aus der Distanz', () {
      final t = DateTime(2026, 12, 24, 10), w = Fahrtwaechter();
      for (var i = 0; i < 5; i++) {
        w.ort(const LatLng(47, 8), -1, t.add(Duration(seconds: 3 * i)));
      }
      expect(w.faehrt(t.add(const Duration(seconds: 13))), isFalse);
      w.ort(const LatLng(47.001, 8), -1, t.add(const Duration(seconds: 15)));
      expect(w.faehrt(t.add(const Duration(seconds: 15))), isTrue);
    });

    test('Land aus den mitgelieferten Grenzen', () {
      final l = Laender.ausJson(File('assets/laender.json').readAsStringSync());
      const orte = {
        'CH': [LatLng(47.05, 8.31), LatLng(46.2, 6.14), LatLng(47.56, 7.59), LatLng(47.42, 9.6), LatLng(47.14, 9.52)],
        'AT': [LatLng(47.5, 9.74), LatLng(48.2, 16.37)],
        'DE': [LatLng(47.62, 7.67), LatLng(52.5, 13.4)],
        'IT': [LatLng(45.81, 9.08), LatLng(41.9, 12.5)],
        'FR': [LatLng(46.19, 6.24), LatLng(48.86, 2.35), LatLng(47.75, 7.33)],
      };
      for (final e in orte.entries) {
        for (final p in e.value) {
          expect(l.an(p), e.key, reason: '$p');
        }
      }
      expect(l.an(const LatLng(50.08, 14.43)), isNull);
    });
  });

  test('Blöcke: «Gefahr» immer zuoberst, Unbekanntes und Doppeltes fällt weg', () {
    expect(anfOrdnung(['ziel', 'neu', 'gefahr', 'auftrag', 'ziel']), ['gefahr', 'ziel', 'auftrag']);
    expect(anfOrdnung(null), anfBloecke);
  });

  test('Reserve zur Frist', () {
    expect(anfReserve(1000, 1000 + 7 * 60), 7);
    expect(anfReserve(1000, 1000 - 90), -2);
    expect(anfReserve(null, 1000), isNull);
  });

  test('Einsatzleitung: Marken und Summe', () {
    final l = [
      for (final m in ['mitfahrt', 'selbst', 'ohne', 'still'])
        <String, dynamic>{
          'anf': {'m': m, 'at': 1000},
        },
      <String, dynamic>{},
    ];
    expect(anfSumme(l), (2, 4));
    expect(anfSumme([{}]), isNull);
    expect(anfMarke(l.first)!.text, 'kann reagieren');
    expect(anfMarke(l[3])!.still, isTrue);
    expect(anfMarke(l[3])!.text, startsWith('keine Verbindung seit '));
    expect(anfMarke(l.last), isNull);
  });

  test('Vorschläge für den Treffpunkt: bis 3 km, nächste zuerst', () {
    final v = treffVorschlaege([(name: 'Weit', p: const LatLng(47.1, 8)), (name: 'Nah', p: const LatLng(47.001, 8)), (name: 'Mittel', p: const LatLng(47.01, 8))], [const LatLng(47, 8)]);
    expect(v.map((x) => x.name), ['Nah', 'Mittel']);
    expect(treffVorschlaege([(name: 'Nah', p: const LatLng(47, 8))], const []), isEmpty);
  });

  group('Brücke', () {
    test('Vorgaben und Zustellung in der Form der App', () {
      final a = anfahrtAlt({
        'vorgaben': {'land': 'CH', 'automatisch': false, 'bedienung': 'stand', 'hinweis': null, 'spracheingabe': 'aus', 'bloecke': ['ziel'], 'knoepfe': ['erledigt'], 'verspaetung': [5, '15'], 'zugestellt': true, 'gesehen': false},
        'laender': [
          {
            'land': 'FR',
            'bedienung': 'stand',
            'nurNavigation': true,
            'verweise': [
              {'titel': 'Code de la route', 'url': 'https://www.legifrance.gouv.fr'},
            ],
          },
        ],
      });
      expect([a['auto'], a['regel'], a['hinweis'], a['sprache'], a['minuten'], a['d'], a['s']], [0, 'stand', '', 'aus', [5, 15], 1, 0]);
      expect((a['laender'] as List).single['nurnav'], 1);

      final z = zustellungAlt([
        {'kontoId': anna, 'name': 'Anna Muster', 'stand': 'gesehen', 'zugestellt': '2026-12-24T10:00:00Z', 'gesehen': '2026-12-24T10:01:00Z', 'antwort': null, 'beantwortet': null},
      ]);
      expect(z.single['id'], Ids.zahl(anna));
      expect(nichtGesehen(z), isEmpty);
      expect(zustellTxt(z.single), startsWith('Gesehen '));
      expect(zustellTxt({'st': 'unbekannt'}), 'Zustellung unbekannt');
      expect(zustellTxt({'st': null}), isNull);
    });

    test('Treffpunkt geht nur mit, wenn er geändert wurde', () {
      final b = {'title': 'X', 'place': 'ohne'};
      expect(auftragAnfrage(b).containsKey('treffpunkt'), isFalse);
      expect(auftragAnfrage(b).containsKey('ohneTreffpunkt'), isFalse);
      expect(auftragAnfrage({...b, 'meet': null})['ohneTreffpunkt'], isTrue);
      expect(auftragAnfrage({...b, 'meet': {'lat': 47, 'lon': 8, 'name': ' Parkplatz '}})['treffpunkt'], {'breite': 47, 'laenge': 8, 'name': 'Parkplatz'});
      expect(treffpunktAlt({'breite': '47.1', 'laenge': 8, 'name': null}), {'lat': 47.1, 'lon': 8, 'name': ''});
      expect(treffpunktAlt(null), isNull);
    });
  });

  test('Funkloch: Antworten und Nachrichten warten mit ihrem Zeitpunkt, Erteilen und Abbrechen nicht', () {
    expect(ausgangArt('incident/task/status', {'id': 4, 'action': 'uebernehmen'}), ('auftrag', 'auftrag:4'));
    expect(ausgangArt('incident/task/status', {'id': 4, 'action': 'abbrechen'}), isNull);
    expect(ausgangArt('incident/task/save', {}), isNull);
    expect(ausgangArt('incident/message', {'text': 'x'}), ('nachricht', null));
    expect(ausgangArt('incident/status', {'delay_min': 5}), ('status', 'status::spaet'));
    expect(ausgangBody('incident/task/status', {'id': 4}, DateTime.utc(2026, 12, 24, 10), 0)['erfasst_um'], '2026-12-24T10:00:00.000Z');
  });

  group('Knöpfe in Meldungen', () {
    test('Inhalt der Meldung hin und zurück, auch mit Trennzeichen im Schlüssel', () {
      final n = noteAus(notePayload('k1', 'a:4:x', const NoteBezug(einsatz, 'nachricht', auftrag, text: 'Kommt | alle')));
      expect([n.acc, n.tag, n.bezug!.einsatz, n.bezug!.art, n.bezug!.id, n.bezug!.text], ['k1', 'a:4:x', einsatz, 'nachricht', auftrag, 'Kommt / alle']);
      final o = noteAus(notePayload('k1', 'i:7', null));
      expect((o.acc, o.tag, o.bezug), ('k1', 'i:7', null));
      expect(noteAus('k1').tag, isNull);
    });

    test('Welche Knöpfe es gibt', () {
      const alle = ['uebernehmen', 'kann_nicht', 'erledigt', 'verstanden'];
      expect(noteKnoepfe(const NoteBezug(einsatz, 'auftrag', auftrag), alle), ['uebernehmen', 'kann_nicht']);
      expect(noteKnoepfe(const NoteBezug(einsatz, 'auftrag', auftrag), ['uebernehmen']), ['uebernehmen']);
      expect(noteKnoepfe(const NoteBezug(einsatz, 'auftrag', auftrag, offen: false), alle), isEmpty);
      expect(noteKnoepfe(const NoteBezug(einsatz, 'nachricht', auftrag), alle), ['verstanden']);
      expect(noteKnoepfe(const NoteBezug(einsatz, 'nachricht', auftrag), const []), isEmpty);
      expect(NoteVorgabe.aus(const NoteVorgabe(knoepfe: ['verstanden'], zugestellt: true).text).zugestellt, isTrue);
      expect(NoteVorgabe.aus(null).knoepfe, isEmpty);
    });

    test('iOS: Kategorien der Push-Nachrichten wie vom Server genannt, am Steuer gesperrt', () {
      final alle = [for (final k in noteKategorien()) k.identifier];
      expect(alle, containsAll(['uebernehmen_kann_nicht', 'push_uebernehmen_kann_nicht', 'push_uebernehmen', 'push_verstanden']));
      expect([for (final k in noteKategorien(push: false)) k.identifier].where((k) => k.startsWith(pushVorsatz)), ['push_annehmen_spaeter_absagen', 'push_alles_ok', 'push_sicher_gesehen', 'push_ok', 'push_info']); // Antworten auf Alarm, Rückzug und Rückfragen zur Sicherheit sind nie gesperrt
      expect(noteKategorien().every((k) => k.options.contains(DarwinNotificationCategoryOption.allowInCarPlay)), isTrue);
      expect(NoteVorgabe.gesperrt(null), isFalse); // noch nichts gemerkt
      expect(NoteVorgabe.gesperrt(const NoteVorgabe(knoepfe: ['uebernehmen']).text), isFalse);
      expect(NoteVorgabe.gesperrt(const NoteVorgabe().text), isTrue);
    });

    test('Push: Bezug nur zu Aufträgen und Nachrichten, übernehmen nur bei neuen', () {
      Map<String, dynamic> d(String art, String titel) => {'art': art, 'mandant': 'x', 'einsatzId': einsatz, 'bezug': auftrag, 'titel': titel, 'text': 'T'};
      expect(pushBezug(d('auftrag', 'Neuer Auftrag A4'))!.offen, isTrue);
      expect(pushBezug(d('auftrag', 'Nouvelle mission A4'))!.offen, isTrue);
      expect(pushBezug(d('auftrag', 'Auftrag A4 abgebrochen'))!.offen, isFalse);
      // der Schlüssel des Servers geht vor, unabhängig von der Sprache
      expect(pushBezug({...d('auftrag', 'Tarea nueva'), 'schluessel': 'auftrag_neu'})!.offen, isTrue);
      expect(pushBezug({...d('auftrag', '?'), 'schluessel': 'auftrag_erinnerung'})!.offen, isTrue);
      expect(pushBezug({...d('auftrag', 'Neuer Auftrag A4'), 'schluessel': 'auftrag_erledigt'})!.offen, isFalse);
      expect(pushBezug(d('nachricht', 'Nachricht'))!.text, 'T');
      expect(pushBezug(d('alarm', 'EINSATZ')), isNull);
      expect(pushBezug({...d('nachricht', ''), 'bezug': ''}), isNull);
    });

    test('iOS: Knopf einer Push-Nachricht ohne passendes Konto endet mit einem Hinweis statt still', () async {
      final m = await pushAktion('uebernehmen', {'art': 'auftrag', 'mandant': 'x', 'einsatzId': einsatz, 'bezug': auftrag, 'schluessel': 'auftrag_neu'});
      expect(m!.titel, 'Antwort nicht bestätigt');
      expect(await pushAktion('uebernehmen', const {}), isNotNull);
    });

    test('Aufruf zum Knopf nennt Einsatz und Auftrag mit der Kennung des Servers', () {
      final e = noteEintrag('uebernehmen', const NoteBezug(einsatz, 'auftrag', auftrag), DateTime.utc(2026, 12, 24, 10))!;
      expect((e.route, e.body['id'], e.body['inc'], e.body['action']), ('incident/task/status', auftrag, einsatz, 'uebernehmen'));
      expect(AusgangEintrag.ausJson(e.toJson()).body, e.body);
      final v = noteEintrag('verstanden', const NoteBezug(einsatz, 'nachricht', auftrag, text: 'Treffpunkt Parkplatz'), DateTime.utc(2026))!;
      expect((v.body['text'], v.body['lead']), ('Verstanden: «Treffpunkt Parkplatz»', 1));
      expect(noteEintrag('neu', const NoteBezug(einsatz, 'auftrag', auftrag), DateTime.utc(2026)), isNull);
    });
  });

  group('Sprache', () {
    test('nur Stimmen auf dem Gerät', () {
      const l = [
        {'name': 'netz', 'locale': 'de-CH', 'network_required': '1'},
        {'name': 'fehlt', 'locale': 'de-CH', 'network_required': '0', 'features': 'notInstalled'},
        {'name': 'da', 'locale': 'de-DE', 'network_required': '0', 'features': ''},
        {'name': 'Amélie', 'locale': 'fr-CA'},
      ];
      expect(stimmeWaehlen(l, 'de')!['name'], 'da');
      expect(stimmeWaehlen(l, 'fr')!['name'], 'Amélie');
      expect(stimmeWaehlen(l, 'it'), isNull);
    });

    test('Variante: auf dem Gerät zuerst die grosse, sonst die Schweiz', () {
      expect(varianteWaehlen(['de_CH', 'de_DE'], 'de', geraet: true), 'de_DE');
      expect(varianteWaehlen(['de_CH', 'de_DE'], 'de'), 'de_CH');
      expect(varianteWaehlen(['en_US'], 'de'), isNull);
    });
  });
}
