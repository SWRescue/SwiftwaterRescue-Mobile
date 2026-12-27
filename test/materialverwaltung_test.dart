// Materialverwaltung in der App (SWRescue/SwiftwaterRescue#297): Seiten mit Attrappen für NFC und Server
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart' show demoAccount;
import 'package:swiftwater_rescue/inc/material_basis.dart';
import 'package:swiftwater_rescue/inc/material_inventur.dart';
import 'package:swiftwater_rescue/inc/material_ort.dart';
import 'package:swiftwater_rescue/inc/material_tags.dart';
import 'package:swiftwater_rescue/inc/materialverwaltung.dart';
import 'package:swiftwater_rescue/inc/mein_material.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/nfc.dart';

import 'gemeinsam/nfc_attrappe.dart';

typedef J = Map<String, dynamic>;

class _Api extends Api {
  _Api(this.antwort) : super('https://example.invalid/');
  final Object? Function(String route, J? body) antwort;
  final aufrufe = <(String, J?)>[];
  J? letzter(String r) => aufrufe.where((a) => a.$1 == r).lastOrNull?.$2;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe.add((route, body));
    final a = antwort(route, body);
    if (a is ApiError) throw a;
    return a as J? ?? (throw ApiError('nicht erwartet: $route', 500));
  }
}

const _w1 = 'g1', _w2 = 'g2', _weg = 'g3';
final J _kurz = {
  'gegenstaende': [
    {'id': _w1, 'kennung': 'K1', 'nummer': 'W-1', 'artikel': 'Weste', 'groesse': 'M', 'lagerortId': 'o1', 'sperren': [], 'ausleiheId': null, 'nfcTagAm': null, 'pruefArt': 'Sichtprüfung', 'letztePruefung': null, 'naechstePruefung': '2027-05-01'},
    {'id': _w2, 'kennung': 'K2', 'nummer': 'W-2', 'artikel': 'Weste', 'groesse': null, 'lagerortId': 'o1', 'sperren': [], 'ausleiheId': null, 'nfcTagAm': '2026-12-01T10:00:00Z'},
    {'id': _weg, 'kennung': 'K3', 'nummer': 'W-3', 'artikel': 'Weste', 'groesse': null, 'lagerortId': 'o1', 'sperren': ['pruefung'], 'ausleiheId': null, 'nfcTagAm': null},
  ],
  'lagerorte': [
    {'id': 'o1', 'name': 'Depot › Regal 1', 'art': 'fach', 'kennung': 'F1', 'nfcTagAm': null},
    {'id': 'o2', 'name': 'Boot', 'art': 'fahrzeug', 'kennung': 'F2', 'nfcTagAm': null},
  ],
};
const _basis = 'https://example.invalid/o/wehr/material';
TestTag _tag(String pfad, {String basis = _basis}) => TestTag(inhalt: tagNachricht('$basis/$pfad'));

void main() {
  late TestNfc nfc;
  setUp(() {
    nfc = TestNfc();
    Nfc.i = nfc;
    NfcRunde.nachlauf = Duration.zero;
  });

  MatZugang zugang(Api a, [Set<String> r = const {'mat'}]) => MatZugang(a, organisation: 'wehr', rechte: r);

  Future<void> zeigen(WidgetTester t, Widget seite) async {
    NfcRunde.neuBeginnen(); // hier, nicht in setUp: Die Kette muss in der Zeit dieses Tests laufen
    t.view.physicalSize = const Size(900, 2600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => seite)), child: const Text('los')))));
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
  }

  Future<void> tippen(WidgetTester t, TestTag tag) async {
    await nfc.antippen(tag);
    await t.pumpAndSettle();
  }

  testWidgets('Ausgeben: Tags nacheinander, Gesperrtes abgelehnt, Doppelte zählen nicht, Reserve nachfragen', (t) async {
    final api = _Api((r, b) => switch (r) {
          'material/short' => _kurz,
          'material/people' => {
              'personen': [
                {'id': 'p1', 'name': 'Anna'},
                {'id': 'p2', 'name': 'Beat'},
              ],
            },
          'material/issue' => b!['unterschreiten'] == true ? <String, dynamic>{} : ApiError('Reserve unterschritten', 409, null, 'mat.unterschreitung'),
          _ => null,
        });
    await zeigen(t, MatAusgabeSeite(z: zugang(api)));
    await tippen(t, _tag('q/K1'));
    await tippen(t, _tag('q/K1')); // Handy liegt noch auf dem Tag
    await tippen(t, _tag('q/K3'));
    await tippen(t, _tag('ort/F1'));
    await tippen(t, _tag('q/K2', basis: 'https://example.invalid/o/andere/material'));
    expect(find.text('Dieser Tag gehört zu einer anderen Organisation.'), findsOneWidget);
    await tippen(t, _tag('q/K2'));
    expect(find.text('Ausgewählt (2)'), findsOneWidget);
    expect(find.text('nicht aufgenommen: Prüfung fällig'), findsOneWidget);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Ausgeben (2)')).onPressed, isNull); // noch keine Person

    await t.tap(find.text('Person'));
    await t.pumpAndSettle();
    await tippen(t, _tag('q/K2')); // im Dialog zählt kein Tag
    await t.tap(find.text('Anna'));
    await t.tap(find.text('Beat'));
    await t.tap(find.text('Übernehmen'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ausgeben (2)'));
    await t.pumpAndSettle();
    await t.tap(find.text('Trotzdem ausgeben'));
    await t.pumpAndSettle();
    final b = api.letzter('material/issue')!;
    expect(b['unterschreiten'], isTrue);
    expect([for (final p in b['positionen'] as List) (p['gegenstandId'], p['kontoId'])], [(_w1, 'p1'), (_w2, 'p2')]);
    expect(find.text('los'), findsOneWidget);
    expect(nfc.liest, isFalse);
  });

  testWidgets('Zurücknehmen: Mangel braucht eine Beschreibung, danach gleich das nächste', (t) async {
    final api = _Api((r, _) => switch (r) {
          'material/short' => _kurz,
          'material/loans' => {
              'ausleihen': [
                {'id': 'a1', 'artikel': 'Weste', 'gegenstandId': _w1, 'nummer': 'W-1', 'menge': 1, 'bei': 'Anna', 'bis': null, 'lagerort': 'Depot'},
              ],
            },
          'material/takeback' => <String, dynamic>{},
          _ => null,
        });
    await zeigen(t, MatRuecknahmeSeite(z: zugang(api)));
    await tippen(t, _tag('q/K1'));
    await t.tap(find.widgetWithText(ChoiceChip, matRueckgabe['mangel']!));
    await t.pumpAndSettle();
    FilledButton knopf() => t.widget(find.widgetWithText(FilledButton, 'Material zurücknehmen'));
    expect(knopf().onPressed, isNull);
    await t.enterText(find.byType(TextField), 'Riss');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Material zurücknehmen'));
    await t.pumpAndSettle();
    expect(api.letzter('material/takeback'), {'id': 'a1', 'zustand': 'mangel', 'text': 'Riss', 'belastet': false});
    expect(find.text('Eben zurückgenommen'), findsOneWidget);
    expect(nfc.liest, isTrue);
  });

  testWidgets('Prüfen mit Inventar-Nr. ohne NFC', (t) async {
    nfc.jetzt = NfcStand.fehlt;
    final api = _Api((r, _) => switch (r) { 'material/short' => _kurz, 'material/check' => <String, dynamic>{}, _ => null });
    await zeigen(t, MatPruefSeite(z: zugang(api, {'mat_chk'})));
    expect(find.text('QR-Code scannen oder Inventar-Nr. eingeben.'), findsOneWidget);
    await t.tap(find.byIcon(Icons.keyboard));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'w-1');
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await t.pumpAndSettle();
    await t.tap(find.text('nicht bestanden'));
    await t.tap(find.text('Prüfung eintragen'));
    await t.pumpAndSettle();
    final b = api.letzter('material/check')!;
    expect([b['id'], b['ergebnis'], b['art']], [_w1, 'nicht', 'Sichtprüfung']);
    expect(b['datum'], matches(RegExp(r'^\d{4}-\d\d-\d\d$')));
    expect(find.text('Eben geprüft'), findsOneWidget);
  });

  testWidgets('Inventur: Lagerort und Stück antippen, Menge zählen, abschliessen', (t) async {
    J inv(int? w1, int? pfl) => {
          'id': 'i1',
          'lagerortId': 'o1',
          'lagerort': 'Depot › Regal 1',
          'positionen': [
            {'artikelId': 'x', 'artikel': 'Weste', 'gegenstandId': _w1, 'nummer': 'W-1', 'erwartet': 1, 'gezaehlt': w1, 'ausgeliehen': false},
            {'artikelId': 'x', 'artikel': 'Weste', 'gegenstandId': _w2, 'nummer': 'W-2', 'erwartet': 1, 'gezaehlt': null, 'ausgeliehen': false},
            {'artikelId': 'y', 'artikel': 'Pflaster', 'gegenstandId': null, 'nummer': null, 'erwartet': 10, 'gezaehlt': pfl, 'ausgeliehen': false},
          ],
        };
    int? w1, pfl;
    final api = _Api((r, b) {
      if (r == 'material/stocktake/count') b!['gegenstandId'] != null ? w1 = 1 : pfl = b['gezaehlt'] as int;
      return switch (r) { 'material/short' => _kurz, 'material/stocktake' || 'material/stocktake/count' || 'material/stocktake/finish' => inv(w1, pfl), _ => null };
    });
    await zeigen(t, MatInventurSeite(z: zugang(api)));
    await tippen(t, _tag('q/K1'));
    expect(api.letzter('material/stocktake/count'), isNull); // zuerst der Lagerort
    await tippen(t, _tag('ort/F1'));
    await tippen(t, _tag('q/K1'));
    expect(find.text('Einzelstücke: 1 von 2 gefunden'), findsOneWidget);
    await t.tap(find.text('Zählen'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '8');
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await t.pumpAndSettle();
    expect(find.text('erwartet 10 · 2 fehlen'), findsOneWidget);
    await t.tap(find.text('Inventur abschliessen'));
    await t.pumpAndSettle();
    expect(find.text('1 Stücke wurden nicht gefunden.'), findsOneWidget);
    await t.tap(find.text('Abschliessen'));
    await t.pumpAndSettle();
    expect(api.letzter('material/stocktake/finish'), {'id': 'i1', 'fehlendeVerloren': false});
  });

  group('Lagerfach', () {
    final J ort = {
      'id': 'o1',
      'name': 'Regal 1',
      'art': 'fach',
      'pfad': 'Depot › Regal 1',
      'kennung': 'F1',
      'nfcTagAm': null,
      'mengen': [
        {'artikelId': 'y', 'artikel': 'Pflaster', 'art': 'verbrauch', 'menge': 5},
      ],
      'stuecke': [
        {'kennung': 'K1', 'artikel': 'Weste', 'nummer': 'W-1', 'groesse': 'M', 'sperren': [], 'ausgeliehen': false},
      ],
      'faecher': [],
      'soll': [
        {'artikelId': 'y', 'artikel': 'Pflaster', 'anzahl': 10, 'ist': 5},
      ],
    };

    testWidgets('Ohne Recht nur ansehen', (t) async {
      final api = _Api((r, _) => r == 'material/place' ? ort : null);
      await zeigen(t, matSeite(zugang(api, {}), '$_basis/ort/F1'));
      expect(find.byType(MatOrtSeite), findsOneWidget);
      expect(find.text('Soll 10'), findsOneWidget);
      expect(find.byTooltip('Entnehmen'), findsNothing);
      expect(find.text('Fach zählen'), findsNothing);
    });

    testWidgets('Entnehmen bucht erst nach der Bestätigung und nie mehr, als da ist', (t) async {
      final api = _Api((r, _) => switch (r) { 'material/place' => ort, 'material/short' => _kurz, 'material/book' => <String, dynamic>{}, _ => null });
      await zeigen(t, MatOrtSeite(z: zugang(api, {'mat_out'}), kennung: 'F1'));
      expect(api.letzter('material/book'), isNull);
      await t.tap(find.byTooltip('Entnehmen'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '6');
      await t.pumpAndSettle();
      expect(find.text('So viel liegt hier nicht.'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, '2');
      await t.pumpAndSettle();
      expect(find.text('Danach hier: 3'), findsOneWidget);
      await t.tap(find.text('Buchen'));
      await t.pumpAndSettle();
      expect(api.letzter('material/book'), {'artikelId': 'y', 'lagerortId': 'o1', 'anzahl': 2, 'art': 'verbrauch', 'nach': null, 'text': ''});
    });
  });

  group('Tags beschreiben', () {
    testWidgets('Serverfehler: erneut melden, danach weiter mit dem nächsten', (t) async {
      var geht = false;
      final api = _Api((r, _) => switch (r) { 'material/short' => _kurz, 'material/nfc' => geht ? <String, dynamic>{} : ApiError('Kein Netz', 0), _ => null });
      await zeigen(t, MatTagsSeite(z: zugang(api)));
      expect(find.text('1 von 3 Stücken mit NFC-Tag'), findsOneWidget);
      await t.tap(find.text('Beschreiben').first);
      await t.pumpAndSettle();
      final leer = TestTag();
      await tippen(t, leer);
      expect(tagAdresse(leer.inhalt), '$_basis/q/K1');
      expect(find.text('Dem Server nicht gemeldet'), findsOneWidget);
      expect(find.text('Weiter mit Weste W-3'), findsNothing);
      geht = true;
      await t.tap(find.text('Erneut melden'));
      await t.pumpAndSettle();
      expect(api.letzter('material/nfc'), {'id': _w1, 'ort': false, 'ersetzt': null});
      await t.tap(find.text('Weiter mit Weste W-3'));
      await t.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Weste W-3'), findsOneWidget);
    });

    testWidgets('Tag eines anderen Stücks: Frage nennt es, Ablehnen schreibt nichts', (t) async {
      final api = _Api((r, _) => switch (r) { 'material/nfc' => <String, dynamic>{}, _ => null });
      final l = MatListe(_kurz);
      await zeigen(t, MatTagSchreiben(z: zugang(api), ziel: MatTagZiel.stueck(l.stuecke.first), liste: l));
      final tag = _tag('q/K2');
      await tippen(t, tag);
      expect(find.textContaining('Dieser Tag gehört zu Weste W-2.'), findsOneWidget);
      await t.tap(find.text('Abbrechen'));
      await t.pumpAndSettle();
      expect(tag.geschrieben, 0);
      await tippen(t, tag);
      await t.tap(find.text('Überschreiben'));
      await t.pumpAndSettle();
      await tippen(t, tag);
      expect(api.letzter('material/nfc'), {'id': _w1, 'ort': false, 'ersetzt': 'K2'});
    });

    testWidgets('Sperren: Vorgabe aus, eingeschaltet erst nach der Kontrolle fertig', (t) async {
      final api = _Api((r, _) => r == 'material/nfc' ? <String, dynamic>{} : null);
      final l = MatListe(_kurz);
      await zeigen(t, MatTagSchreiben(z: zugang(api), ziel: MatTagZiel.ort(l.orte.first), liste: l));
      expect(t.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      final tag = TestTag();
      await tippen(t, tag);
      expect(find.text('Fertig'), findsNothing);
      await tippen(t, tag);
      expect(find.text('Tag ist gesperrt'), findsOneWidget);
      expect(find.text('Fertig'), findsOneWidget);
      expect(api.letzter('material/nfc'), {'id': 'o1', 'ort': true, 'ersetzt': null});
    });
  });

  testWidgets('Ein Alarm schliesst alle Materialseiten samt Dialog und beendet das Lesen', (t) async {
    final api = _Api((r, _) => switch (r) { 'material/short' => _kurz, 'material/people' => {'personen': <J>[]}, _ => null });
    final s = IncStore(demoAccount());
    await zeigen(t, MatAlarmschutz(s: s, child: MatTagsSeite(z: zugang(api))));
    t.state<NavigatorState>(find.byType(Navigator)).push(MaterialPageRoute<void>(builder: (_) => MatAusgabeSeite(z: zugang(api))));
    await t.pumpAndSettle();
    await tippen(t, _tag('q/K1')); // ungespeicherte Liste: Der Alarm fragt nicht nach
    await t.tap(find.byIcon(Icons.keyboard));
    await t.pumpAndSettle();
    expect(nfc.liest, isTrue);
    s.alarm = AlarmItem('Alarm', '', 'i:1', 'crit');
    s.notifyListeners();
    await t.pumpAndSettle();
    expect(find.text('los'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(nfc.liest, isFalse);
  });

  testWidgets('Karte «Materialverwaltung»: Knöpfe je Recht', (t) async {
    Future<void> karte(Set<String> r, {bool mitNfc = true}) =>
        t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => matVerwaltungKarte(c, zugang(_Api((_, _) => null), r), () async {}, nfc: mitNfc) ?? const Text('nichts')))));
    await karte({});
    expect(find.text('nichts'), findsOneWidget);
    await karte({'mat_chk'});
    expect(find.text('Prüfen'), findsOneWidget);
    expect(find.text('Ausgeben'), findsNothing);
    await karte({'mat_out'}, mitNfc: false);
    expect(find.text('Ausgeben'), findsOneWidget);
    expect(find.text('Inventur'), findsOneWidget);
    expect(find.text('NFC-Tags beschreiben'), findsNothing);
  });
}
