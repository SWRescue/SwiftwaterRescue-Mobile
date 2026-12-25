// Reservationen: Fahrzeuge und Material reservieren, eigene ansehen und stornieren, Absprache und Belegungsplan
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/mein_material.dart';
import 'package:swiftwater_rescue/inc/reservationen.dart';
import 'package:swiftwater_rescue/inc/store.dart';

import 'schichten_test.dart' show TestApi, TestKonto, hoch, iso, plan, s1;

const bus = '0193f2a0-6666-7abc-8def-0123456789ab', boot = '0193f2a0-7777-7abc-8def-0123456789ab', auto = '0193f2a0-8888-7abc-8def-0123456789ab';
const helm = '0193f2a0-9999-7abc-8def-0123456789ab', fremd = '0193f2a0-aaaa-7abc-8def-0123456789ab';
DateTime jetzt() => DateTime(2026, 12, 25, 10);

Map<String, dynamic> fahrzeug(String id, String name, String stand, {List<dynamic> hinweise = const [], List<String> verbund = const []}) =>
    {'id': id, 'name': name, 'kuerzel': null, 'farbe': '#000000', 'artId': id, 'art': 'Art', 'stand': stand, 'hinweise': hinweise, 'maxTage': null, 'ausbildung': null, 'ausbildungFehlt': false, 'verbund': verbund};

Map<String, dynamic> katalog({bool selbst = true}) => {
      'selbstbedienung': selbst,
      'privatErlaubt': false,
      'fuerAndere': false,
      'fahrzeuge': [
        fahrzeug(bus, 'Bus 1', 'frei', verbund: [boot]),
        fahrzeug(boot, 'Boot 1', 'freigabe'),
        fahrzeug(auto, 'Auto 1', 'belegt', hinweise: [{'art': 'reserviert', 'text': null, 'von': iso(8), 'bis': iso(12), 'reservationId': fremd}]),
      ],
    };
Map<String, dynamic> material({bool selbst = true}) => {
      'selbstbedienung': selbst,
      'privatErlaubt': false,
      'artikel': [
        {'id': helm, 'name': 'Helm', 'groessen': <String>[], 'ausleihe': 'frei', 'maxTage': null, 'faehigkeitFehlt': false, 'verfuegbar': 2, 'frei': 3, 'jeGroesse': <String, dynamic>{}},
      ],
    };
const planungen = {
  'data': [
    {'id': plan, 'titel': 'Absuche', 'kategorie': 'Sekundaer', 'von': '2026-12-26T07:00:00Z', 'bis': '2026-12-27T17:00:00Z', 'darfReservieren': true,
      'schichten': [{'id': s1, 'name': 'Früh', 'von': '2026-12-26T07:00:00Z', 'bis': '2026-12-26T11:00:00Z'}]},
  ],
};

IncStore store(TestApi api, {Object? module}) => IncStore(TestKonto(api))..me = {'module': module};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<TestApi> formular(WidgetTester t, {Map<String, Object>? mehr, Object? module, Map<String, dynamic>? k, Map<String, dynamic>? a}) async {
    await hoch(t);
    final api = TestApi({
      'res/plans': planungen, 'trips/mine': {'personen': <dynamic>[]}, 'res/vehicles': k ?? katalog(), 'material/catalog': a ?? material(),
      'res/reserve': {'data': <dynamic>[]}, 'material/reserve': {'status': 'bestaetigt'}, 'res/ask': {'ok': true}, ...?mehr,
    });
    await t.pumpWidget(MaterialApp(home: ReservierenSeite(s: store(api, module: module), uhr: jetzt)));
    await t.pumpAndSettle();
    return api;
  }

  bool aktiv(WidgetTester t) => t.widget<FilledButton>(find.byKey(const Key('senden'))).onPressed != null;

  testWidgets('Freier Zweck: Fahrzeug und Material, Belegtes ist nicht wählbar', (t) async {
    final api = await formular(t);
    expect(find.text('mit Freigabe'), findsOneWidget);
    expect(find.text('belegt'), findsOneWidget);
    expect(t.widget<CheckboxListTile>(find.byKey(const ValueKey('fahrzeug-$auto'))).onChanged, isNull);
    expect(find.text('kommt mit: Boot 1'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('fahrzeug-$bus')));
    await t.tap(find.byKey(const ValueKey('mehr-$helm')));
    await t.pump();
    expect(aktiv(t), isFalse, reason: 'Zweck fehlt');
    await t.enterText(find.byKey(const Key('zweck')), 'Kurs');
    await t.pump();
    await t.tap(find.byKey(const Key('senden')));
    await t.pumpAndSettle();
    final f = api.aufrufe.singleWhere((x) => x.$1 == 'res/reserve').$2!;
    expect(f['fahrzeugIds'], [bus]);
    expect(f['von'], DateTime(2026, 12, 26, 8).toUtc().toIso8601String());
    expect([f['zweck'], f['planungId'], f['schichtId'], f['fahrerId'], f['verbund']], ['Kurs', null, null, null, true]);
    final m = api.aufrufe.singleWhere((x) => x.$1 == 'material/reserve').$2!;
    expect((m['positionen'] as List).single['anzahl'], 1);
    expect(m['planungId'], isNull);
  });

  testWidgets('Für eine Schicht: ihr Zeitraum gilt, der Zweck ist freiwillig, mit Freigabe heisst es «Beantragen»', (t) async {
    final api = await formular(t, k: katalog(selbst: false), a: material(selbst: false));
    await t.tap(find.byKey(const Key('wofuer')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Sekundäreinsatz: Absuche').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('schicht')));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Früh').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('fahrzeug-$boot')));
    await t.pump();
    expect(find.text('Beantragen'), findsOneWidget);
    expect(find.byKey(const Key('fahrer')), findsOneWidget);
    await t.tap(find.byKey(const Key('senden')));
    await t.pumpAndSettle();
    final f = api.aufrufe.singleWhere((x) => x.$1 == 'res/reserve').$2!;
    expect([f['planungId'], f['schichtId'], f['zweck'], f['von'], f['bis']], [plan, s1, 'Absuche', '2026-12-26T07:00:00.000Z', '2026-12-26T11:00:00.000Z']);
  });

  testWidgets('Freie Zwecke ausgeschaltet: Die App erklärt es', (t) async {
    await formular(t, k: katalog(selbst: false), a: material(selbst: false));
    expect(find.textContaining('Fahrzeuge für freie Zwecke zu reservieren ist in deiner Organisation ausgeschaltet.'), findsOneWidget);
    expect(find.textContaining('Material für freie Zwecke zu reservieren ist in deiner Organisation ausgeschaltet.'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(aktiv(t), isFalse);
  });

  testWidgets('Schlägt das Material fehl, sind die Fahrzeuge nicht nochmals zu senden', (t) async {
    final api = await formular(t, mehr: {'material/reserve': ApiError('Zu wenig frei', 409)});
    await t.tap(find.byKey(const ValueKey('fahrzeug-$bus')));
    await t.tap(find.byKey(const ValueKey('mehr-$helm')));
    await t.enterText(find.byKey(const Key('zweck')), 'Kurs');
    await t.pump();
    await t.tap(find.byKey(const Key('senden')));
    await t.pumpAndSettle();
    expect(find.text('Zu wenig frei'), findsOneWidget);
    await t.tap(find.byKey(const Key('senden')));
    await t.pumpAndSettle();
    expect(api.aufrufe.where((x) => x.$1 == 'res/reserve'), hasLength(1));
    expect(api.aufrufe.where((x) => x.$1 == 'material/reserve'), hasLength(2));
  });

  testWidgets('Um Absprache bitten, danach kein Knopf mehr', (t) async {
    final api = await formular(t);
    await t.tap(find.text('Um Absprache bitten'));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Brauche es am Morgen');
    await t.tap(find.text('Senden'));
    await t.pumpAndSettle();
    expect(api.aufrufe.last, isA<(String, Map<String, dynamic>?)>().having((x) => x.$1, 'Route', 'res/ask').having((x) => x.$2, 'Inhalt', {'id': fremd, 'text': 'Brauche es am Morgen'}));
    expect(find.text('Um Absprache gebeten'), findsOneWidget);
  });

  testWidgets('Eigene Reservationen: stornieren nach Rückfrage, je nach Modul', (t) async {
    await hoch(t);
    Map<String, dynamic> r(String id, String status) => {'id': id, 'fahrzeug': 'Bus $status', 'status': status, 'von': iso(8), 'bis': iso(12), 'zweck': 'Kurs', 'fahrer': null, 'antwort': null, 'unterschreitung': false, 'darfStornieren': status != 'abgelehnt'};
    final api = TestApi({'res/list': {'data': [r(bus, 'bestaetigt'), r(auto, 'abgelehnt')]}, 'material/mine': {'reservationen': <dynamic>[]}, 'res/cancel': {'ok': true}});
    await t.pumpWidget(MaterialApp(home: ReservationenSeite(s: store(api))));
    await t.pumpAndSettle();
    expect(find.text('Belegungsplan'), findsOneWidget);
    expect(find.text('Stornieren'), findsOneWidget);
    await t.tap(find.text('Stornieren'));
    await t.pumpAndSettle();
    await t.tap(find.text('Stornieren').last);
    await t.pumpAndSettle();
    expect(api.aufrufe.singleWhere((x) => x.$1 == 'res/cancel').$2, {'id': bus});

    final nurMaterial = TestApi({'material/mine': {'reservationen': <dynamic>[]}});
    await t.pumpWidget(MaterialApp(home: ReservationenSeite(key: UniqueKey(), s: store(nurMaterial, module: ['material']))));
    await t.pumpAndSettle();
    expect(find.text('Belegungsplan'), findsNothing);
    expect(nurMaterial.aufrufe.map((x) => x.$1), ['material/mine']);
  });

  testWidgets('Belegungsplan: ein Tag, blättern und nur meine', (t) async {
    await hoch(t);
    Map<String, dynamic> b(String? id, {bool eigene = false, String art = 'frei', Object? bis}) =>
        {'id': id, 'mittel': 'fahrzeug', 'zweckart': art, 'status': id == null ? null : 'bestaetigt', 'von': iso(8, 25), 'bis': bis, 'was': 'Bus 1', 'fuer': null, 'zweck': null, 'unterschreitung': false, 'eigene': eigene, 'darfStornieren': eigene};
    final api = TestApi({
      'res/calendar': {
        'zeilen': [
          {'mittel': 'fahrzeug', 'id': bus, 'name': 'Bus 1', 'art': null, 'belegungen': [b(fremd, bis: iso(12, 25)), b(null, art: 'sperre')]},
          {'mittel': 'fahrzeug', 'id': boot, 'name': 'Boot 1', 'art': null, 'belegungen': [b(s1, eigene: true, bis: iso(12, 25))]},
          {'mittel': 'material', 'id': helm, 'name': 'Helm', 'art': null, 'belegungen': <dynamic>[]},
        ],
      },
    });
    await t.pumpWidget(MaterialApp(home: BelegungsplanSeite(s: store(api), uhr: jetzt)));
    await t.pumpAndSettle();
    expect(find.text('Fr 25.12. 2026'), findsOneWidget);
    expect(find.text('Um Absprache bitten'), findsOneWidget, reason: 'nur bei der fremden Reservation, nicht bei der Sperre');
    expect(find.text('Stornieren'), findsOneWidget);
    expect(find.text('frei'), findsOneWidget);
    await t.tap(find.text('Nur meine'));
    await t.pump();
    expect(find.text('🚐 Boot 1'), findsOneWidget);
    expect(find.text('🚐 Bus 1'), findsNothing);
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.pumpAndSettle();
    expect(find.text('Sa 26.12. 2026'), findsOneWidget);
    expect(find.text('Heute'), findsOneWidget);
  });

  testWidgets('Karten im Menü nach Modulen; ohne Angabe wird nichts ausgeblendet', (t) async {
    await t.pumpWidget(const SizedBox());
    final c = t.element(find.byType(SizedBox));
    List<bool> karten(Object? module) => [reservationenKarte(c, store(TestApi({}), module: module)) != null, matCard(c, store(TestApi({}), module: module)) != null];
    expect(karten(null), [true, true]);
    expect(karten(['fahrzeuge']), [true, false]);
    expect(karten(['material']), [true, true]);
    expect(karten(['planungen']), [false, false]);
  });
}
