// Fahrzeugdisplay: Seiten und Aktionen für CarPlay aus dem Stand, Rangfolge beim Vorlesen, Unterhaltungen für Android Auto und Knöpfe im Alarm
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/auto/auto_modell.dart';
import 'package:swiftwater_rescue/auto/auto_seiten.dart';
import 'package:swiftwater_rescue/auto/auto_stand.dart';
import 'package:swiftwater_rescue/auto/carplay.dart' show autoNaviUrls;
import 'package:swiftwater_rescue/auto/hinweise.dart';
import 'package:swiftwater_rescue/auto/live.dart';
import 'package:swiftwater_rescue/auto/sprachbefehl.dart';
import 'package:swiftwater_rescue/auto/unterhaltung.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/note_aktion.dart';
import 'package:swiftwater_rescue/notify.dart';
import 'package:swiftwater_rescue/push.dart';
import 'package:swiftwater_rescue/sprache.dart';

import 'anfahrt_ansicht_test.dart' show stand;

class _Lager extends IncStore {
  _Lager() : super(demoAccount());
  final rufe = <(String, J?)>[];
  String? fehler;
  bool netz = true;

  @override
  Future<void> poll({bool force = false}) async {}
}

/// Hält jeden Text an, bis der Test ihn beendet
class _Vorleser extends Vorleser {
  final gelesen = <String>[];
  final _offen = <Completer<bool>>[];
  int _stand = 0;
  @override
  int get stand => _stand;
  @override
  Future<bool> bereit() async => true;
  @override
  Future<bool> lies(String text) {
    gelesen.add(text);
    _offen.add(Completer());
    return _offen.last.future;
  }

  void fertig([bool ok = true]) => _offen.where((c) => !c.isCompleted).firstOrNull?.complete(ok);
  @override
  Future<void> stopp() async {
    _stand++;
    fertig(false);
  }
}

class _Speicher implements AusgangSpeicher {
  final m = <String, String>{};
  @override
  Future<String?> lesen(String k) async => m[k];
  @override
  Future<void> schreiben(String k, String? v) async => v == null ? m.remove(k) : m[k] = v;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Lager s;
  late AutoAnzeige z;
  late List<String> navi;
  late _Vorleser v;

  J mitDisplay({String regel = 'halterung', String bedienung = 'wie_handy', bool namen = true}) {
    final t = stand(regel: regel);
    (t['anf'] as J)['fahrzeugdisplay'] = {'bedienung': bedienung, 'auftraege': true, 'rueckzug': true, 'freieAntworten': false, 'namen': namen};
    return t;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    await AutoEinstellungen.laden();
    v = _Vorleser();
    Vorleser.i = v;
    s = _Lager()
      ..me = {'id': 1, 'name': 'Alex Demo', 'module': ['uhr_auto']}
      ..modes = [
        {'code': 'direct', 'name': 'Direkt', 'active': 1, 'sec': 0},
        {'code': 'lead', 'name': 'Einsatzleitung', 'active': 1, 'sec': 0, 'lead': 1},
      ]
      ..st = mitDisplay()
      ..auto = true;
    navi = [];
    z = AutoAnzeige(navi: (u) async {
      navi.add(u);
      return true;
    })
      ..setStore(s);
  });

  tearDown(() async {
    await Vorleser.i.stopp(); // die Warteschlange gilt für die ganze App
    await pumpEventQueue();
  });

  List<String> zeilen(AutoSeite x) => [for (final z in x.zeilen) z.id];
  List<String> knoepfe(AutoSeite x) => [for (final k in x.knoepfe) k.id];

  group('Seiten', () {
    test('Ohne Modul oder ausgeschaltet gibt es keine Bedienung', () async {
      s.me!['module'] = <String>[];
      expect(z.seite().id, 'aus');
      s.me!.remove('module'); // älterer Server
      expect(z.seite().id, 'aus');
      s.me!['module'] = ['uhr_auto'];
      await AutoEinstellungen.setzen(AutoEinstellungen.kNutzen, false);
      expect(z.seite().id, 'aus');
    });

    test('Anfahrt: Auftrag, Ziel mit Navigation und die übrigen Blöcke', () async {
      final x = z.seite();
      expect(x.id, 'start');
      expect(zeilen(x), containsAllInOrder(['a:4', 'navi', 'verspaetet', 'lage', 'nachrichten', 'kraefte']));
      await x.zeilen.firstWhere((z) => z.id == 'navi').tun!();
      expect(navi.single, contains('47.020000,8.300000'));
    });

    test('Sperre auf dem Weg: erst nach der Rückfrage navigieren', () async {
      s.st!['hw'] = {
        'karte': {
          'sperren': [
            {'id': 1, 'punkte': [[47.02, 8.3]], 'grund': 'ueberflutet', 'fuer': 'alle', 'bemerkung': 'Unterführung'},
          ],
        },
      };
      final weg = z.seite().zeilen.firstWhere((z) => z.id == 'navi').tun!;
      final nein = weg();
      await pumpEventQueue();
      expect(z.seite().id, 'frage');
      expect(z.seite().stand, allOf(contains('Unterführung'), contains('Trotzdem navigieren')));
      z.trennen();
      await nein;
      expect(navi, isEmpty);
      final ja = weg();
      await pumpEventQueue();
      await z.seite().knoepfe.first.tun();
      await ja;
      expect(navi, hasLength(1));
    });

    test('Auftrag: höchstens drei Knöpfe, Bemerkung sichtbar', () async {
      await z.seite().zeilen.firstWhere((z) => z.id == 'a:4').tun!();
      final x = z.seite();
      expect(x.id, 'auftrag:4');
      expect(knoepfe(x), ['uebernehmen', 'kann_nicht', 'zurueck']);
      expect(x.infos.map((i) => i.$2), contains('Wurfsack und Neopren anziehen, Funkkanal 3'));
    });

    test('Die strengere Regel gilt: gesperrt bleibt nur die Navigation bedienbar', () {
      s.st = mitDisplay(bedienung: 'vorlesen');
      final x = z.seite();
      expect(x.zeilen.where((z) => z.tun != null).map((z) => z.id), ['navi']);
      expect(zeilen(x).first, 'sperre');
      s.st = mitDisplay(regel: 'stand', bedienung: 'halterung'); // das Handy ist strenger
      expect(s.autoRegel, 'stand');
      expect(z.seite().zeilen.where((z) => z.tun != null).map((z) => z.id), ['navi']);
    });

    test('Im Stand ist bei «nur im Stand» alles bedienbar', () {
      s.st = mitDisplay(bedienung: 'stand');
      final t = DateTime.now();
      s.fahrt.ort(const LatLng(47, 8), 0, t.subtract(const Duration(seconds: 12)));
      s.fahrt.ort(const LatLng(47, 8), 0, t);
      expect(z.seite().zeilen.where((z) => z.tun != null).length, greaterThan(3));
    });

    test('Nachrichten stehen nie als Text auf dem Display', () {
      s.msgs.add({'id': 9, 'from_user': 2, 'from_name': 'Anna Muster', 'text': 'Geheimer Treffpunkt', 'to': [1], 'created': 1000});
      for (final a in ['start', 'nachrichten', 'nachricht:9']) {
        z.gehe(a);
        expect(z.seite().stand, isNot(contains('Geheimer')), reason: a);
      }
      s.alarmQ.clear();
      s.alarm = AlarmItem('Nachricht von Anna Muster', 'Geheimer Treffpunkt', 'm:9', 'high', null, null);
      expect(z.seite().stand, isNot(contains('Geheimer')));
    });

    test('Ohne Namen: nur die Funktion', () {
      s.st = mitDisplay(namen: false);
      s.msgs.add({'id': 9, 'from_user': 2, 'from_name': 'Anna Muster', 'text': 'x', 'to': [1], 'created': 1000});
      z.gehe('nachrichten');
      expect(z.seite().stand, isNot(contains('Muster')));
      z.gehe('kraefte');
      expect(z.seite().stand, isNot(contains('Beispiel')));
      s.auto = false;
      expect(s.autoName('Anna Muster', 2), 'Anna Muster'); // am Handy unverändert
    });

    test('Eine Gefahr liegt über allem und ist nie gesperrt', () {
      s.st = mitDisplay(bedienung: 'vorlesen');
      s.alarm = AlarmItem('Einsatz', 'Kanu gekentert', 'i:7', 'crit', null, null);
      s.alarmQ.add(AlarmItem('Alles in Ordnung?', 'Bitte antworten', 'd:3', 'high', null, null));
      final x = z.seite();
      expect(x.id, 'gefahr:d:3');
      expect(knoepfe(x), ['ok']);
    });

    test('Angekommen: nur noch Auftrag und Nachrichten', () {
      ((s.st!['status'] as J)['p'] as J)['1'] = {'st': 'v'};
      final x = z.seite();
      expect(x.id, 'start');
      expect(zeilen(x), isNot(contains('lage')));
      expect(zeilen(x), contains('nachrichten'));
    });

    test('Alarm: annehmen mit der vorgeschlagenen Option zuerst, später, nicht', () async {
      s.st = mitDisplay()
        ..['me'] = null
        ..['suggest'] = 'lead'
        ..['later_steps'] = [15, 30]
        ..['reply'] = {'can': 1};
      s.alarm = AlarmItem('Einsatz', 'Kanu gekentert', 'i:7', 'crit', null, null);
      expect(knoepfe(z.seite()), ['annehmen', 'spaeter', 'nicht']);
      await z.seite().knoepfe.first.tun();
      expect(zeilen(z.seite()), ['o:lead', 'o:direct', 'zurueck']);
      z.gehe('spaeter');
      expect(zeilen(z.seite()), ['s:15', 's:30', 'zurueck']);
    });

    test('Rückfrage: Trennen gilt als Nein', () async {
      final f = z.frage('Trotzdem?');
      expect(z.seite().id, 'frage');
      z.trennen();
      expect(await f, isFalse);
      expect(z.seite().id, 'start');
    });

    test('Höchstens drei Knöpfe auf jeder Seite', () {
      for (final a in ['start', 'auftrag:4', 'lage', 'kraefte', 'vorbereiten', 'gesagt', 'nachrichten', 'einsaetze']) {
        z.gehe(a);
        expect(z.seite().knoepfe.length, lessThanOrEqualTo(3), reason: a);
      }
    });
  });

  test('Navigation aus CarPlay: Schema der App, dann Apple Karten', () {
    expect(autoNaviUrls('https://maps.apple.com/?daddr=47.020000,8.300000&q=x'), ['maps://?daddr=47.020000,8.300000&dirflg=d']);
    expect(autoNaviUrls('https://waze.com/ul?ll=47.0,8.3&navigate=yes').first, 'waze://?ll=47.0,8.3&navigate=yes');
    expect(autoNaviUrls('https://www.google.com/maps/dir/?api=1&destination=47.0,8.3').first, 'comgooglemaps://?daddr=47.0,8.3&directionsmode=driving');
  });

  test('Live-Aktivität: eigener Status, Ziel und Eintreffen, ohne Personen', () {
    final x = LiveAnzeige.inhalt(s)!;
    expect((x['code'], x['status'], x['ziel'], x['zusagen']), ('u', 'Unterwegs', 'Parkplatz Kieswerk', 3));
    expect((x['eintreffen'] as num) % 60, 0);
    expect(x.keys, {'code', 'status', 'ziel', 'eintreffen', 'zusagen'}); // Vertrag mit Server und Erweiterung
    (s.st!['me'] as J)['left_at'] = 1;
    ((s.st!['participants'] as List).first as J)['left_at'] = 1;
    expect(LiveAnzeige.inhalt(s), isNull);
  });

  group('Vorlesen nach Rang', () {
    test('Gefahr unterbricht, der unterbrochene Text kommt danach nochmals', () async {
      unawaited(vorlesenNachRang('Auftrag'));
      unawaited(vorlesenNachRang('Nachricht'));
      await pumpEventQueue();
      expect(v.gelesen, ['Auftrag']);
      unawaited(vorlesenNachRang('Rückzug', vorRueckzug));
      await pumpEventQueue();
      expect(v.gelesen, ['Auftrag', 'Rückzug']);
      v.fertig();
      await pumpEventQueue();
      v.fertig();
      await pumpEventQueue();
      expect(v.gelesen, ['Auftrag', 'Rückzug', 'Auftrag', 'Nachricht']);
      v.fertig();
      await pumpEventQueue();
    });

    test('Ein Hinweis verdrängt nie einen wichtigeren', () async {
      unawaited(vorlesenNachRang('Rückzug', vorRueckzug));
      unawaited(vorlesenNachRang('Pegel', vorUnwetter));
      unawaited(vorlesenNachRang('Notruf', vorNotruf));
      await pumpEventQueue();
      expect(v.gelesen, ['Rückzug']);
      v.fertig();
      await pumpEventQueue();
      expect(v.gelesen, ['Rückzug', 'Notruf']);
      v.fertig();
      await pumpEventQueue();
      expect(v.gelesen.last, 'Pegel');
      v.fertig();
      await pumpEventQueue();
    });

    test('Von Hand gestoppt: auch Wartendes ist weg', () async {
      final a = vorlesenNachRang('Eins'), b = vorlesenNachRang('Zwei');
      await pumpEventQueue();
      await Vorleser.i.stopp();
      expect(await a, isFalse);
      expect(await b, isFalse);
      expect(v.gelesen, ['Eins']);
    });
  });

  group('Meldungen', () {
    const e = '0198c0de-0000-7000-8000-000000000001', a = '0198c0de-0000-7000-8000-000000000002';

    test('Alarm und Totmann-Rückfrage: Knöpfe nur, wenn der Server sie nennt', () {
      final b = pushBezug({'art': 'alarm', 'einsatzId': e, 'knoepfe': 'annehmen,spaeter,absagen'})!;
      expect((b.art, b.id), (alArt, e));
      expect(noteKnoepfe(b, const []), [aktAnnehmen, aktSpaeter, aktAbsagen]);
      expect(noteKategorie(noteKnoepfe(b, const [])), 'annehmen_spaeter_absagen');
      expect(pushBezug({'art': 'alarm', 'einsatzId': e}), isNull); // Ernstfall oder älterer Server
      final t = pushBezug({'art': 'totmann', 'einsatzId': e, 'knoepfe': 'alles_ok'})!;
      expect(noteKategorie(noteKnoepfe(t, const [])), 'alles_ok');
      expect(pushBezug({'art': 'totmann', 'einsatzId': e}), isNull);
    });

    test('Antwort auf den Alarm: die letzte ersetzt die frühere, Totmann trägt den Zeitpunkt', () {
      final t = DateTime.utc(2026, 7, 1, 12);
      const b = NoteBezug(e, alArt, e);
      final ja = noteEintrag(aktAnnehmen, b, t)!, nein = noteEintrag(aktAbsagen, b, t)!, spaet = noteEintrag(aktSpaeter, b, t)!;
      expect([ja.route, nein.route, spaet.route], ['incident/annehmen', 'incident/decline', 'incident/later']);
      expect({ja.schluessel, nein.schluessel, spaet.schluessel}, hasLength(1));
      expect(ja.body, {'inc': e});
      final ok = noteEintrag(aktAllesOk, const NoteBezug(e, tmArt, e), t)!;
      expect((ok.route, ok.body['inc'], ok.body['erfasst_um']), ('incident/dman/ok', e, t.toIso8601String()));
      expect(noteEintrag(aktAnnehmen, const NoteBezug(e, 'auftrag', a), t), isNull);
    });

    test('Im Funkloch wartet auch die Totmann-Antwort und «Ich bin da»', () {
      expect(ausgangArt('incident/dman/ok', {}), (tmArt, tmArt));
      expect(ausgangArt('shift/arrived', {'da': true, 'schichtId': 's1'}), ('eintreffen', 'eintreffen:s1'));
      expect(ausgangArt('shift/arrived', {'da': false, 'schichtId': 's1'}), isNull);
      expect(ausgangBody('shift/arrived', {'da': true}, DateTime.now(), 0), contains('erfasst_um'));
    });

    test('Android Auto nur mit dem Modul und nach den Einstellungen', () async {
      const n = NoteBezug(e, 'nachricht', a), t = NoteBezug(e, 'auftrag', a), al = NoteBezug(e, alArt, e);
      expect(await unterhaltungFuer(n, const NoteVorgabe()), isFalse);
      const v = NoteVorgabe(auto: AutoVorgaben(auftraege: false));
      expect(await unterhaltungFuer(n, v), isTrue);
      expect(await unterhaltungFuer(t, v), isFalse);
      expect(await unterhaltungFuer(al, v), isFalse);
      expect(NoteVorgabe.aus(v.text).auto!.auftraege, isFalse);
      await AutoEinstellungen.setzen(AutoEinstellungen.kNutzen, false);
      expect(await unterhaltungFuer(n, v), isFalse);
    });

    test('Absender: ohne Namen nur die Funktion', () {
      const b = NoteBezug(e, 'auftrag', a, von: 'Anna Muster');
      expect(absenderName(b, const NoteVorgabe(auto: AutoVorgaben())), 'Anna Muster');
      expect(absenderName(b, const NoteVorgabe(auto: AutoVorgaben(namen: false))), 'Einsatzleitung');
    });

    test('Unterhaltung: höchstens zehn Zeilen, Stand der Aufträge', () async {
      Unterhaltung.speicher = _Speicher();
      final u = Unterhaltung('k', e);
      u.dazu(UZeile('Neuer Auftrag A2', 1, von: 'EL', art: 'auftrag', id: a, kuerzel: kuerzelAus('Neuer Auftrag A2'), stand: 'offen'));
      expect(u.auftraege().single.kuerzel, 'A2');
      expect(u.auftraege().single.offen, isTrue);
      expect(u.auftraege({a: 'mein'}).single.offen, isFalse); // in der App übernommen
      expect(u.auftraege({a: 'weg'}), isEmpty);
      u.standSetzen(a, 'mein');
      u.dazu(UZeile('Hallo', 2, von: 'EL', art: 'nachricht', id: 'n1'));
      u.dazu(UZeile('Hallo', 3, von: 'EL', art: 'nachricht', id: 'n1'));
      expect(u.zeilen.where((z) => z.id == 'n1'), hasLength(1));
      await u.sichern();
      expect((await Unterhaltung.laden('k', e)).auftraege().single.offen, isFalse);
      for (var i = 0; i < 12; i++) {
        u.dazu(UZeile('$i', i));
      }
      expect(u.zeilen, hasLength(10));
    });

    test('Verstandener Befehl wird zum passenden Aufruf', () {
      final t = DateTime.utc(2026, 7, 1, 12);
      const b = NoteBezug(e, 'auftrag', a);
      expect(befehlEintrag((befehl: Befehl.erledigt, auftrag: a, minuten: null), b, null, t).body, containsPair('sweep', 0)); // gilt nie als abgesucht
      expect(befehlEintrag((befehl: Befehl.verspaetet, auftrag: null, minuten: 10), b, null, t).body['delay_min'], 10);
      expect(befehlEintrag((befehl: Befehl.verstanden, auftrag: null, minuten: null), b, UZeile('Treff um 3', 1, von: 'EL', art: 'nachricht', id: 'n'), t).body['text'], contains('Treff um 3'));
    });
  });

  test('Handy und Auto teilen sich den Stand eines Kontos', () async {
    Account k() => Account(id: 'k1', base: 'https://example.ch/', username: 'x', token: 't');
    final a = IncStore.leihen(k()), b = IncStore.leihen(k());
    expect(identical(a, b), isTrue);
    await pumpEventQueue();
    a.freigeben();
    expect(a.closed, isFalse);
    b.freigeben();
    expect(a.closed, isTrue);
    final c = IncStore.leihen(k());
    expect(identical(a, c), isFalse);
    await pumpEventQueue();
    c.freigeben();
  });
}
