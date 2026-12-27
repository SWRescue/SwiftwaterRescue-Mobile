// Hochwasser (SWRescue/SwiftwaterRescue#248): Regeln, Brücke, Ausgang und Fenster
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/inc/einsatzort_regeln.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/hochwasser.dart';
import 'package:swiftwater_rescue/inc/hochwasser_regeln.dart';
import 'package:swiftwater_rescue/inc/kontrolle.dart';
import 'package:swiftwater_rescue/inc/kontrolle_regeln.dart';
import 'package:swiftwater_rescue/inc/sperren.dart';
import 'package:swiftwater_rescue/inc/stellen.dart';
import 'package:swiftwater_rescue/inc/stellen_regeln.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/tasks.dart';
import 'package:swiftwater_rescue/inc/util.dart';

import 'hochwasser_attrappen.dart';

J bew(String nach, int anzahl, {String von = 'offen', String? verbleib, bool tiere = false}) => {'von': von, 'nach': nach, 'anzahl': anzahl, 'verbleib': verbleib, 'sammelstelleId': null, 'tiere': tiere};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  group('Regeln Einsatzstellen', () {
    test('Personen und Tiere ergeben zusammen «gemischt», eine Art bleibt immer gewählt', () {
      expect(artGetippt('personen', 'tiere'), 'gemischt');
      expect(artGetippt('gemischt', 'tiere'), 'personen');
      expect(artGetippt('gemischt', 'personen'), 'tiere');
      expect(artGetippt('personen', 'personen'), 'personen');
      expect(artGetippt('gemischt', 'kontrolle'), 'kontrolle');
      expect(artGetippt('kontrolle', 'tiere'), 'tiere');
      expect(artZusammen('kontrolle', 'tiere'), 'kontrolle');
    });

    test('Nahe Stellen: laufende im Umkreis oder an derselben Adresse, nächste zuerst', () {
      final l = [stelle(1, lat: 47.0004), stelle(2, lat: 47.0001), stelle(3, stand: 'erledigt'), stelle(4, lat: 48)];
      expect([for (final n in naheStellen(l, const Ort(p: LatLng(47, 8)), 50)) n.stelle['kuerzel']], ['E2', 'E1']);
      expect([for (final n in naheStellen(l, const Ort(adr: ' demoweg 4 '), 50)) n.stelle['kuerzel']], ['E4']);
      expect(naheStellen(l, const Ort(p: LatLng(47, 8)), 0), isEmpty);
    });

    test('Marken: Zahl der offenen Personen, gebündelt führt die dringendste', () {
      expect(stellenMarke(stelle(4, sicher: 1)), 'E4 · 2');
      expect(stellenMarke(stelle(4, personen: null)), 'E4 · ?');
      expect(stellenMarke(stelle(4, stand: 'erledigt')), 'E4 ✓');
      final l = [stelle(1), stelle(2, d: 'sofort'), stelle(3, stand: 'erledigt'), stelle(5, lat: 47.1)];
      final b = stellenBuendel(l, (p) => math.Point(p.longitude * 1000, p.latitude * 1000));
      expect([for (final g in b) buendelMarke(g)], ['E2 +2', 'E5 · 3']);
    });

    test('Eigene Stelle: übernommener Auftrag zuerst, in seiner Reihenfolge, Erledigtes fällt weg', () {
      final l = [stelle(1), stelle(2, stand: 'erledigt'), stelle(3)];
      J a(String st, List<int> n) => {'mine': 1, 'st': st, 'sites': [for (final x in n) gid(x)]};
      expect(meineStelle(l, [a('open', [1]), a('taken', [2, 3])])?['kuerzel'], 'E3');
      expect(meineStelle(l, [a('open', [2])]), isNull);
    });

    test('Wartende Zählungen: Bilanz geht auf, nichts zählt doppelt', () {
      final s = mitWartenden(stelle(1, sicher: 1), [bew('sicher', 2, verbleib: 'spital'), bew('offen', 1, von: 'sicher', verbleib: 'spital')]);
      expect(offenePersonen(s), 1);
      expect(jm(s['personenstand'])['sicher'], 2);
      expect(jl(jm(s['personenstand'])['verbleib']).single['anzahl'], 2);
      // Mehr Personen als gemeldet: Die gemeldete Zahl wächst mit
      expect(ji(mitWartenden(stelle(1), [bew('sicher', 5, verbleib: 'spital')])['personen']), 5);
      // Unbekannt bleibt unbekannt, Tiere zählen getrennt
      final u = mitWartenden(stelle(1, personen: null, tiere: 2), [bew('sicher', 1, verbleib: 'spital'), bew('sicher', 2, verbleib: 'spital', tiere: true)]);
      expect(offenePersonen(u), isNull);
      expect(offeneTiere(u), 0);
    });

    test('Verbleib: Sammelstellen der Karte vor den festen Arten', () {
      final z = verbleibZiele([{'id': gid(9), 'sym': 'sz-sstunv', 'name': 'Turnhalle'}, {'id': gid(8), 'sym': 'andere'}]);
      expect([for (final x in z) '${x.art}:${x.name}'], ['sammelstelle:Turnhalle', 'spital:', 'angehoerige:', 'selbst:']);
      expect(verbleibZiele(const []).first.art, 'sammelstelle');
    });

    test('Kennung: gültige GUID v4, jedes Mal eine andere', () {
      expect(neueKennung(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
      expect(neueKennung(), isNot(neueKennung()));
    });
  });

  group('Ausgang', () {
    test('Meldungen aus dem Feld warten im Funkloch und tragen die Zeit der Erfassung, Leitungsaktionen nicht', () {
      final t = DateTime.utc(2026, 5, 1, 10);
      for (final r in hwAusgang) {
        expect(ausgangArt(r, const {}), ('hw', null), reason: r);
        expect(ausgangBody(r, const {}, t, 0)['erfasst_um'], isNotNull, reason: r);
      }
      for (final r in ['incident/hw/aendern', 'incident/hw/stand']) {
        expect(ausgangArt(r, const {}), isNull, reason: r);
      }
    });

    test('Ohne Netz: Meldung ist vorgemerkt, erscheint als wartend und zählt mit', () async {
      final s = hwStore(hwStand(stellen: [stelle(1)]));
      await s.ausgang.laden();
      s.netz.fehler = ApiError('weg', 0);
      expect(await s.hwAct('incident/hw/stelle', {'anfrage': {'id': neueKennung(), 'adresse': 'Demoweg 5', 'dringlichkeit': 'sofort'}}), isTrue);
      expect(await s.hwAct('incident/hw/personen', {'stelle': gid(1), 'anfrage': bew('sicher', 2, verbleib: 'spital')}), isTrue);
      expect(await s.hwAct('incident/hw/stand', {'stelle': gid(1), 'aktion': 'oeffnen'}), isFalse);
      expect(s.stellenWartend.single['adresse'], 'Demoweg 5');
      expect(offenePersonen(s.stellen.single), 1);
      expect(s.ausgang.anzahl, 2);
    });

    test('Eine wartende Meldung übersteht das Speichern', () {
      final e = AusgangEintrag('hw', 'incident/hw/stelle', {'anfrage': {'id': gid(1)}}, 1);
      expect(AusgangEintrag.ausJson(jsonDecode(jsonEncode(e.toJson())) as J).body, e.body);
    });
  });

  group('Fenster Einsatzstellen', () {
    testWidgets('Liste, Filter und eine Stelle mit ihren Tasten', (t) async {
      final s = hwStore(hwStand(stellen: [stelle(1, d: 'sofort', mehr: {'hervorhebenAb': iso(t0 - 60)}), stelle(2, stand: 'erledigt')]));
      final k = await zeige(t, (k) => StellenPanel(s: s, map: k));
      expect(find.textContaining('E1 · Demoweg 1'), findsOneWidget);
      expect(find.textContaining('Seit 10 min ohne Auftrag'), findsOneWidget);
      expect(find.textContaining('E2 · Demoweg 2'), findsNothing);
      await tippe(t, find.byKey(const Key('stellen-erledigt')));
      expect(find.textContaining('E2 · Demoweg 2'), findsOneWidget);
      await tippe(t, find.byKey(const Key('stellen-laufend')));
      await tippe(t, find.byKey(Key('stelle-${gid(1)}')));
      expect(find.text('0 von 3 in Sicherheit'), findsOneWidget);
      await tippe(t, find.byKey(const Key('stelle-zeigen')));
      expect(k.gezeigt.single, const LatLng(47, 8));
      await tippe(t, find.byKey(const Key('stelle-zurueckstellen')));
      expect(s.netz.gesendet.last.$1, 'incident/hw/stand');
      expect(s.netz.gesendet.last.$2?['aktion'], 'zurueckstellen');
    });

    testWidgets('Zählen erst mit Verbleib; dieser bleibt für die nächste Stelle gewählt', (t) async {
      final s = hwStore(hwStand(stellen: [stelle(1)]))..hwWahl.stelle = gid(1);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      expect(find.text('Zuerst wählen, wohin die Personen kommen.'), findsOneWidget);
      await tippe(t, find.byKey(const Key('personen-sicher')));
      expect(s.netz.gesendet, isEmpty);
      await tippe(t, find.text('Spital'));
      await tippe(t, find.byKey(const Key('personen-sicher')));
      final a = jm(s.netz.gesendet.single.$2!['anfrage']);
      expect([a['nach'], a['anzahl'], a['verbleib'], a['von']], ['sicher', 3, 'spital', 'offen']);
      expect(a['id'], hasLength(36));
      expect(s.hwWahl.verbleib?.art, 'spital');
    });

    testWidgets('Erledigen mit offenen Personen verlangt einen Entscheid', (t) async {
      final s = hwStore(hwStand(leitung: false, stellen: [stelle(1, meine: true)]))..hwWahl.stelle = gid(1);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      await tippe(t, find.byKey(const Key('stelle-erledigen')));
      expect(s.netz.gesendet, isEmpty);
      await tippe(t, find.byKey(const Key('stelle-vermisst')));
      expect([for (final x in s.netz.gesendet) x.$1], ['incident/hw/personen', 'incident/hw/erledigen']);
      expect(jm(s.netz.gesendet.first.$2!['anfrage'])['nach'], 'vermisst');
    });

    testWidgets('Fremde Stelle ohne Leitung: nur ansehen; gemeldet hat sie jemand anders', (t) async {
      final s = hwStore(hwStand(leitung: false, stellen: [stelle(1)]))..hwWahl.stelle = gid(1);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      for (final k in ['stelle-erledigen', 'stelle-aendern', 'stelle-zurueckstellen', 'personen-sicher', 'stelle-verstaerkung']) {
        expect(find.byKey(Key(k)), findsNothing, reason: k);
      }
    });

    testWidgets('Personenbilanz zeigt gemeldet, offen, in Sicherheit und Unbekanntes', (t) async {
      final s = hwStore(hwStand(stellen: [stelle(1), stelle(2, bleibt: 1)]))..hwWahl.reiter = 'personen';
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      expect(t.widget<Widget>(find.byKey(const Key('bilanz-gemeldet'))), isNotNull);
      expect(find.descendant(of: find.byKey(const Key('bilanz-gemeldet')), matching: find.text('8')), findsOneWidget);
      expect(find.textContaining('unbekannter Anzahl Personen: 1'), findsOneWidget);
      expect(find.text('1 Person will bleiben'), findsOneWidget);
    });

    testWidgets('Erfassen: doppelte Meldung wird gefragt und geht an die bestehende Stelle', (t) async {
      final s = hwStore(hwStand(leitung: false, stellen: [stelle(1)]));
      late HwKarte k;
      k = await zeige(t, (m) => Builder(builder: (c) => TextButton(onPressed: () => stelleErfassen(c, s, m, null, const LatLng(47.0001, 8)), child: const Icon(Icons.add))));
      await tippe(t, find.byIcon(Icons.add));
      expect(find.byKey(const Key('stelle-doppelt')), findsOneWidget);
      expect(find.byKey(const Key('stelle-speichern')), findsNothing);
      await tippe(t, find.byKey(Key('stelle-dieselbe-${gid(1)}')));
      expect(jm(s.netz.gesendet.single.$2!['anfrage'])['zuStelleId'], gid(1));
      expect(k.offen, 'stellen');
    });

    testWidgets('Erfassen: eigene Stelle, Anzahl Tiere wählt «Tiere» dazu', (t) async {
      final s = hwStore(hwStand(stellen: [stelle(1)]));
      await zeige(t, (m) => Builder(builder: (c) => TextButton(onPressed: () => stelleErfassen(c, s, m, null, const LatLng(47.0001, 8)), child: const Icon(Icons.add))));
      await tippe(t, find.byIcon(Icons.add));
      await t.enterText(find.byKey(const Key('stelle-tiere')), '2');
      await tippe(t, find.byKey(const Key('stelle-sofort')));
      await tippe(t, find.byKey(const Key('stelle-eigene')));
      await tippe(t, find.byKey(const Key('stelle-speichern')));
      final a = jm(s.netz.gesendet.single.$2!['anfrage']);
      expect([a['art'], a['dringlichkeit'], a['tiere'], a['personen'], a['zuStelleId'], a['breite']], ['gemischt', 'sofort', 2, null, null, 47.0001]);
    });
  });

  group('Kontrolle von Gebäuden', () {
    test('Ergebnis: je Wohnung zählt das neuste, für das Haus das ungünstigste', () {
      J a(int n, String e, [String? z]) => {'id': gid(n), 'ergebnis': e, 'zusatz': z};
      var h = mitErgebnis(haus(1), a(11, 'leer', '1. OG'), iso(t0));
      h = mitErgebnis(h, {...a(12, 'niemand', '2. OG'), 'nochmalsUm': iso(t0 + 1800)}, iso(t0 + 10));
      expect([h['stand'], h['nochmalsUm'], h['kontrolliert']], ['niemand', iso(t0 + 1800), iso(t0 + 10)]);
      expect(identical(mitErgebnis(h, a(12, 'leer', '2. OG'), iso(t0 + 99)), h), isTrue, reason: 'schon eingetragen');
      expect(identical(mitErgebnis(h, a(13, 'leer', ' 2. og '), iso(t0)), h), isTrue, reason: 'älter');
      h = mitErgebnis(h, a(14, 'leer', '2. OG'), iso(t0 + 20));
      expect([h['stand'], h['nochmalsUm'], jl(h['ergebnisse']).length], ['leer', null, 2]);
    });

    test('Nächstes Haus: nach Distanz, dann Hausnummer als Zahl, zuletzt fällige «Nochmals hin»', () {
      final l = [haus(10, lat: 47), haus(2, lat: 47), haus(3, lat: 47.01), haus(4, stand: 'niemand', nochmals: t0 - 1), haus(5, stand: 'niemand', nochmals: t0 + 60)];
      expect(naechstesHaus(l, null, t0)?['id'], gid(102));
      expect(naechstesHaus(l, const LatLng(47.01, 8), t0)?['id'], gid(103));
      expect(naechstesHaus(l.skip(3).toList(), null, t0)?['id'], gid(104));
      expect(naechstesHaus(l.skip(3).toList(), null, t0, gid(104)), isNull);
    });

    test('Marke: Anzahl der Personen, grün erst mit erledigter Einsatzstelle', () {
      final h = {...haus(1, stand: 'personen'), 'ergebnisse': [{'ergebnis': 'personen', 'anzahl': 2, 'stelleId': gid(1)}]};
      expect(hausMarke(h, [stelle(1)]), (zeichen: '2', farbe: '#c62828'));
      expect(hausMarke(h, [stelle(1, stand: 'erledigt')]).farbe, gutFarbe);
      expect(hausMarke(haus(1), const []).zeichen, '?');
    });

    HwStore mit(List<J> haeuser, {bool leitung = false}) => hwStore(hwStand(leitung: leitung, lage: {'kontrollgebiete': [gebiet]}, hw: {'haeuser': haeuser}))..hwWahl.reiter = 'kontrolle';

    testWidgets('Ein Tipp je Haus: Ergebnis geht hinaus, das nächste Haus steht bereit', (t) async {
      final s = mit([haus(1), haus(2)]);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      expect(find.text('0 von 2'), findsOneWidget);
      await tippe(t, find.byKey(const Key('kontrolle-starten')));
      expect(find.text('Demoweg 1'), findsOneWidget);
      await tippe(t, find.byKey(const Key('haus-leer')));
      expect(find.text('Demoweg 2'), findsOneWidget);
      expect(find.textContaining('Haus 2 von 2'), findsOneWidget);
      await tippe(t, find.byKey(const Key('haus-personen')));
      await tippe(t, find.byTooltip('Eine Person mehr'));
      await tippe(t, find.byKey(const Key('haus-sofort')));
      await tippe(t, find.byKey(const Key('haus-melden')));
      expect(find.byKey(const Key('kontrolle-fertig')), findsOneWidget);
      final a = [for (final x in s.netz.gesendet) jm(x.$2!['anfrage'])];
      expect([for (final x in a) x['ergebnis']], ['leer', 'personen']);
      expect([a.last['anzahl'], a.last['dringlichkeit'], a.first['bedarf']], [1, 'sofort', null]);
    });

    testWidgets('Mit Wohnung bleibt das Haus stehen; ohne Netz zählt das Ergebnis mit', (t) async {
      final s = mit([haus(1), haus(2)])..hwWahl.haus = gid(101);
      await t.runAsync(() => s.ausgang.laden());
      s.netz.fehler = ApiError('weg', 0);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      await tippe(t, find.text('Wohnung, Bemerkung, Termin'));
      await t.enterText(find.byKey(const Key('haus-zusatz')), '2. OG');
      await tippe(t, find.byKey(const Key('nochmals-30')));
      await tippe(t, find.byKey(const Key('haus-niemand')));
      expect(s.hwWahl.haus, gid(101));
      expect(find.textContaining('2. OG · niemand öffnet'), findsOneWidget);
      expect(s.kontrolleWartend, 1);
      expect(s.haeuser.first['nochmalsUm'], isNotNull);
    });

    testWidgets('Abgelehnt: zurück zum Haus, nichts bleibt eingetragen', (t) async {
      final s = mit([haus(1), haus(2)])..hwWahl.haus = gid(101);
      s.netz.fehler = ApiError('nein', 403);
      await zeige(t, (k) => StellenPanel(s: s, map: k));
      await tippe(t, find.byKey(const Key('haus-leer')));
      expect(s.hwWahl.haus, gid(101));
      expect(s.haeuser.every((h) => h['stand'] == null), isTrue);
    });

    testWidgets('Gebiet zeichnen: nur Einsatzleitung', (t) async {
      final s = mit([haus(1)], leitung: true);
      final k = await zeige(t, (k) => StellenPanel(s: s, map: k));
      k.flaeche = const [LatLng(47, 8), LatLng(47, 8.1), LatLng(47.1, 8.1)];
      await tippe(t, find.byKey(const Key('gebiet-neu')));
      expect(s.netz.gesendet.single.$1, 'incident/hw/gebiet');
      expect(jm(s.netz.gesendet.single.$2!['anfrage'])['flaeche'], [[47.0, 8.0], [47.0, 8.1], [47.1, 8.1]]);
      final u = mit([haus(1)]);
      await zeige(t, (k) => StellenPanel(s: u, map: k));
      expect(find.byKey(const Key('gebiet-neu')), findsNothing);
    });

    test('Ein anderer Einsatz beginnt mit leerer Auswahl', () {
      final s = mit([haus(1)]);
      kontrolleOeffnen(s, HwKarte(() => throw StateError('')), gid(50), gid(101));
      expect(s.hwWahl.haus, gid(101));
      s.neu({...s.st!, 'incident': {'id': 8}});
      expect(s.hwWahl.haus, isNull);
    });
  });

  group('Überflutete Fläche', () {
    test('Tiefste Fläche am Punkt, bei gleicher Tiefe die mit Strömung', () {
      final x = stand(1, t0, [flaeche(0, 1), flaeche(1, .5), flaeche(1, .5, stroemung: true)]);
      expect(tiefste(x, const LatLng(47.1, 8.1))?['stroemung'], isTrue);
      expect(tiefste(x, const LatLng(47.7, 8.7))?['rang'], 0);
      expect(tiefste(x, const LatLng(48.5, 8)), isNull);
      expect(tiefste(null, const LatLng(47, 8)), isNull);
    });

    test('Annahme gilt bis zu ihrer Zeit; Entwicklung ohne Unterbruch', () {
      final l = [stand(1, t0 - 300, const [], ha: 5), stand(2, t0 - 200, const [], ha: 3), stand(3, t0 - 100, const [], ha: 6), stand(4, t0 + 60, const [], erwartet: true)];
      expect(erwarteterStand(l, t0)?['id'], gid(404));
      expect(erwarteterStand(l, t0 + 60), isNull);
      expect(entwicklung(l, gid(403)), (waechst: true, seit: t0 - 200));
      expect(entwicklung(l, gid(402)), (waechst: false, seit: t0 - 300));
      expect(entwicklung(l, gid(401)), isNull);
    });

    test('Haus neu im Wasser: nur wenn das Wasser nach der Kontrolle kam', () {
      final nah = stand(1, t0 - 600, [flaeche(0, .01, lat: 46)]), gross = stand(2, t0, [flaeche(0, 1)]);
      final h = haus(1, stand: 'leer', lat: 47.1, lon: 8.1);
      expect(neuImWasser(h, [nah, gross]), isTrue);
      expect(neuImWasser(h, [nah]), isFalse);
      expect(neuImWasser({...h, 'stand': 'personen'}, [nah, gross]), isFalse);
      expect(neuImWasser({...h, 'kontrolliert': iso(t0 + 1)}, [nah, gross]), isFalse);
      expect(neuImWasser(haus(1), [nah, gross]), isFalse);
    });

    testWidgets('Neuer Stand übernimmt die geltenden Flächen und geht als Ganzes hinaus', (t) async {
      final s = flutStore([stand(1, t0 - 60, [flaeche(1, 1)])]);
      final k = await zeige(t, (k) => HochwasserPanel(s: s, map: k));
      expect(find.text('aktuell'), findsOneWidget);
      await tippe(t, find.byKey(const Key('flaeche-neu')));
      k.flaeche = const [LatLng(47, 8), LatLng(47, 8.1), LatLng(47.1, 8.1)];
      await tippe(t, find.byKey(const Key('tiefe-knöcheltief')));
      await tippe(t, find.byKey(const Key('flaeche-stroemung')));
      await tippe(t, find.byKey(const Key('flaeche-zeichnen')));
      s.ping();
      await t.pump();
      await tippe(t, find.byKey(const Key('flaeche-speichern')));
      final a = jm(s.netz.gesendet.single.$2!['anfrage']);
      expect([a['erwartet'], a['zeit'], for (final f in jl(a['flaechen'])) '${f['tiefe']} ${f['stroemung']}'], [false, null, 'knietief false', 'knöcheltief true']);
      expect(s.hwWahl.entwurf, isNull);
    });

    testWidgets('Team sieht die Fläche, zeichnet aber nicht', (t) async {
      final s = flutStore([stand(1, t0, [flaeche(1, 1)])], leitung: false);
      await zeige(t, (k) => HochwasserPanel(s: s, map: k));
      expect(find.byKey(const Key('flaeche-stand')), findsOneWidget);
      expect(find.byKey(const Key('flaeche-neu')), findsNothing);
      expect(find.byKey(const Key('flaeche-entfernen')), findsNothing);
    });
  });

  group('Sperren', () {
    final quer = sperre(1, [[47.01, 7.99], [47.01, 8.01]]);
    test('Auf dem Weg: Luftlinie mit Umweg, ohne Standort nur nahe am Ziel', () {
      expect(aufDemWeg([quer], const LatLng(47, 8), const LatLng(47.02, 8)), hasLength(1));
      expect(aufDemWeg([quer], const LatLng(47.012, 8.05), const LatLng(47.02, 8.05)), isEmpty);
      expect(aufDemWeg([quer], null, const LatLng(47.012, 8)), hasLength(1));
      expect(aufDemWeg([quer], null, const LatLng(47.02, 8)), isEmpty);
      expect(linienAbstand(const [LatLng(47, 8), LatLng(47, 8.01)], const LatLng(47.001, 8.005)), closeTo(111, 2));
    });

    test('Treffpunkte ausserhalb: ohne Sperre auf dem Weg, nächste zuerst, nie das Ziel selbst', () {
      final p = [(name: 'Ziel', p: const LatLng(47.02, 8)), (name: 'Davor', p: const LatLng(47.005, 8)), (name: 'Start', p: const LatLng(47.001, 8)), (name: 'Dahinter', p: const LatLng(47.03, 8))];
      expect([for (final t in treffpunkteAusserhalb(p, [quer], const LatLng(47, 8), const LatLng(47.02, 8))) t.name], ['Davor', 'Start']);
      expect([for (final t in treffpunkteAusserhalb(p, [quer], null, const LatLng(47.02, 8))) t.name], ['Dahinter', 'Davor', 'Start']);
    });

    testWidgets('Navigieren: Sperre auf dem Weg fragt nach, sonst nicht', (t) async {
      final s = flutStore(const [], sperren: [quer]);
      Naviziel? ziel;
      var fertig = false;
      await zeige(t, (k) => Builder(builder: (c) => TextButton(onPressed: () async {
            ziel = await sperrenFrage(c, s, (p: const LatLng(47.012, 8), name: 'Ziel'));
            fertig = true;
          }, child: const Icon(Icons.add))));
      await tippe(t, find.byIcon(Icons.add));
      expect(find.textContaining('überflutet · gesperrt für alle'), findsOneWidget);
      await tippe(t, find.text('Abbrechen'));
      expect([fertig, ziel], [true, null]);
      await tippe(t, find.byIcon(Icons.add));
      await tippe(t, find.byKey(const Key('navi-trotzdem')));
      expect(ziel?.name, 'Ziel');
      s.neu(hwStand(hw: {'karte': {'sperren': <J>[], 'gefahren': <J>[]}}));
      await tippe(t, find.byIcon(Icons.add));
      expect(find.byKey(const Key('navi-trotzdem')), findsNothing);
    });

    test('Abgebrochene Rückfrage öffnet keine Navigations-App', () async {
      final s = flutStore(const []);
      var gefragt = 0;
      s.naviFrage = (_) async {
        gefragt++;
        return null;
      };
      await navGo(s, 47, 8, 'Ziel');
      expect(gefragt, 1);
      expect(s.netz.gesendet, isEmpty);
    });

    testWidgets('Melden: Strecke; aufheben nur Einsatzleitung', (t) async {
      final s = flutStore(const [], leitung: false, sperren: [quer])..hwWahl.hw = 'sperren';
      final k = await zeige(t, (k) => HochwasserPanel(s: s, map: k));
      expect(find.text('Aufheben'), findsNothing);
      await tippe(t, find.byKey(const Key('sperre-neu')));
      await tippe(t, find.byKey(const Key('grund-geschiebe')));
      await tippe(t, find.byKey(const Key('fuer-zu_fuss')));
      k.flaeche = const [LatLng(47, 8), LatLng(47.1, 8)];
      await tippe(t, find.byKey(const Key('sperre-strecke')));
      final a = jm(s.netz.gesendet.single.$2!['anfrage']);
      expect([a['grund'], a['fuer'], a['punkte']], ['geschiebe', 'zu_fuss', [[47.0, 8.0], [47.1, 8.0]]]);
      expect(s.hwWahl.sperre, isNull);
      expect(k.offen, 'hw');
    });
  });

  test('Auftrag zu Einsatzstellen: Ziel ist die nächste offene Stelle', () {
    final s = hwStore(hwStand(stellen: [stelle(1, stand: 'erledigt'), stelle(2, lat: 47.2)]));
    final a = {'place': 'stellen', 'sites': [gid(1), gid(2)]};
    expect(taskPts(s, a), [const LatLng(47.2, 8)]);
    expect(taskPlaceTxt(s, a), 'E1 Demoweg 1 → E2 Demoweg 2');
  });
}
