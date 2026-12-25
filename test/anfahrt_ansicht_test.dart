// Ansicht «Anfahrt» als Widget: Stufen, Sperre am Steuer, Gefahr, kompakte Form, von selbst öffnen und Vorlesen
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/anfahrt.dart';
import 'package:swiftwater_rescue/inc/anfahrt_leitung.dart';
import 'package:swiftwater_rescue/inc/anfahrt_regeln.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/sprache.dart';

class _Karte implements MapCtl {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Vorleser extends Vorleser {
  final gelesen = <String>[];
  @override
  Future<bool> bereit() async => true;
  @override
  Future<bool> lies(String text) async {
    gelesen.add(text);
    return true;
  }

  @override
  Future<void> stopp() async {}
}

class _Mikro extends SprachEingabe {
  @override
  Future<String?> hoeren(String modus, {ValueChanged<String>? teil}) async => 'Stehe im Stau';
  @override
  Future<void> abbrechen() async {}

  @override
  Future<bool> moeglich(String modus) async => modus != 'aus';
}

J stand({String regel = 'halterung', String land = 'CH', List<J> warn = const []}) {
  final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return {
    'now': t,
    'incident': {'id': 7, 'message': 'Kanu gekentert, zwei Personen im Wasser', 'lat': 47.05, 'lon': 8.31, 'pls_at': t - 1500, 'kind_name': 'Fliessgewässerrettung', 'kind_color': '#ff4d2e'},
    'me': {'mode': 'direct', 'left_at': null, 'joined_at': t - 600},
    'can_message': true,
    'features': {'nav': 1, 'msg': 1, 'task': 1, 'status': 1, 'hydro': 1, 'sos': 1, 'voice': 0, 'meteo': 1, 'res': 1},
    'sos_cfg': {'hold': 2, 'countdown': 5},
    'participants': [
      {'user_id': 1, 'name': 'Alex Demo', 'mode': 'direct', 'left_at': null},
      {'user_id': 2, 'name': 'Anna Muster', 'mode': 'lead', 'left_at': null},
      {'user_id': 3, 'name': 'Beat Beispiel', 'mode': 'direct', 'left_at': null},
    ],
    'status': {
      'list': [
        {'code': 'u', 'name': 'Unterwegs', 'sys': 'travel', 'color': '#1d7fd1'},
        {'code': 'v', 'name': 'Vor Ort', 'sys': 'site', 'color': '#35c27a', 'avail': 1},
      ],
      'p': {
        '1': {'st': 'u', 'eta': t + 14 * 60, 'tgt': {'k': 'task', 'name': 'Parkplatz Kieswerk', 'lat': 47.02, 'lon': 8.3}},
        '2': {'st': 'v'},
        '3': {'st': 'u', 'eta': t + 6 * 60},
      },
    },
    'tasks': [
      {
        'id': 4,
        'nr': 4,
        'code': 'A4',
        'title': 'Linkes Ufer ab Brücke absuchen',
        'note': 'Wurfsack und Neopren anziehen, Funkkanal 3',
        'color': '#ff9f1c',
        'place': 'ohne',
        'st': 'open',
        'mine': 1,
        'ready': t + 21 * 60,
        'meet': {'lat': 47.02, 'lon': 8.3, 'name': 'Parkplatz Kieswerk'},
      },
    ],
    'rescuees': [
      {'id': 1, 'name': 'Kanufahrer', 'created_at': t - 1500},
    ],
    'meteo': {'warn': warn},
    'anf': {
      'land': land,
      'auto': 1,
      'regel': regel,
      'hinweis': '',
      'sprache': 'geraet',
      'bloecke': anfBloecke,
      'knoepfe': ['kann_nicht', 'erledigt', 'verstanden', 'verspaetet'],
      'minuten': [5, 10, 20],
      'd': 1,
      's': 1,
      'laender': [
        {'land': 'CH', 'regel': 'halterung', 'nurnav': 0, 'links': <J>[]},
        {'land': 'FR', 'regel': 'stand', 'nurnav': 1, 'links': <J>[]},
      ],
    },
  };
}

void main() {
  late IncStore s;
  late _Vorleser v;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Vorleser.i = v = _Vorleser();
    SprachEingabe.i = _Mikro();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    s = IncStore(demoAccount())
      ..me = {'id': 1, 'anfahrt': 'vorgabe', 'nav_apps': ['google']}
      ..modes = [
        {'code': 'direct', 'name': 'Direkt', 'share_location': 1, 'counts': 1, 'lead_rights': 0},
        {'code': 'lead', 'name': 'Einsatzleitung', 'share_location': 1, 'counts': 1, 'lead_rights': 1},
      ]
      ..st = stand()
      ..msgs.add({'id': 9, 'from_user': 2, 'from_name': 'Anna Muster', 'text': 'Zufahrt über die Kiesstrasse, Tor ist offen.', 'created': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60});
  });

  void steht() {
    final t = DateTime.now();
    for (final (a, b) in [(12, 0), (1, 0)]) {
      s.fahrt.ort(const LatLng(47, 8), b.toDouble(), t.subtract(Duration(seconds: a)));
    }
  }

  void faehrt() => s.fahrt.ort(const LatLng(47, 8), 15, DateTime.now());

  Future<void> zeige(WidgetTester t, {Size g = const Size(400, 860)}) async {
    t.view.physicalSize = g * 2;
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    s.anfOffen = true;
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: appBlue, fontFamily: 'Roboto'),
        home: Scaffold(body: AnfahrtAnsicht(s: s, map: _Karte()))));
    await t.pump(const Duration(milliseconds: 50));
  }

  bool an(WidgetTester t, String text) => t.widget<ButtonStyleButton>(find.ancestor(of: find.text(text), matching: find.bySubtype<ButtonStyleButton>()).first).onPressed != null;
  /// abbauen und die verzögerte Meldung «gesehen» ablaufen lassen
  Future<void> weg(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('Ohne Antwort: Frage nach der Stufe, Auftrag und Ziel, Rest eingeklappt', (t) async {
    await zeige(t);
    expect(find.text('Fährst du selbst?'), findsOneWidget);
    expect(find.text('Linkes Ufer ab Brücke absuchen'), findsOneWidget);
    expect(find.text('Übernehmen und navigieren'), findsOneWidget);
    expect(an(t, 'Auftrag übernehmen'), isTrue);
    await t.tap(find.text('🚗 Ich fahre').first);
    await t.pump();
    expect(s.anfStufe, 'selbst');
    expect(find.text('Fährst du selbst?'), findsNothing);
    expect(find.textContaining('Zufahrt über'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('🎤 Antwort sprechen'), findsOneWidget);
    await weg(t);
  });

  testWidgets('Mitfahrende sehen alles und schreiben mit der Tastatur', (t) async {
    s.anfStufe = 'mitfahrt';
    faehrt();
    await zeige(t, g: const Size(400, 2400));
    for (final x in ['Lage in Kürze', 'Nachrichten und Funk', 'Kräfte', 'Kanufahrer', 'Karte öffnen', 'Verstanden']) {
      expect(find.text(x), findsWidgets, reason: x);
    }
    expect(find.byType(TextField), findsOneWidget);
    expect(an(t, 'Auftrag übernehmen'), isTrue);
    await weg(t);
  });

  testWidgets('«Nur im Stand»: während der Fahrt gesperrt, Navigation bleibt', (t) async {
    s
      ..st = stand(regel: 'stand')
      ..anfStufe = 'selbst';
    faehrt();
    await zeige(t);
    expect(find.textContaining('Zum Bedienen anhalten'), findsOneWidget);
    expect(an(t, 'Auftrag übernehmen'), isFalse);
    expect(an(t, 'Kann nicht'), isFalse);
    expect(an(t, '🧭 Navigieren'), isTrue);
    steht();
    s.ping();
    s.fahrt.ort(const LatLng(47, 8), 0, DateTime.now().add(const Duration(seconds: 10)));
    await t.pump(const Duration(seconds: 2));
    expect(an(t, 'Auftrag übernehmen'), isTrue);
    await weg(t);
  });

  testWidgets('Land mit Anzeige nur zur Navigation: nur Gefahr und Navigation, Quittieren bleibt möglich', (t) async {
    s
      ..st = stand(land: 'FR', warn: [
        {'id': 'w1', 'lvl': 3, 'type': 'x', 'area': 'Region', 't': {'de': {'ev': 'Gewitter'}}},
      ])
      ..anfStufe = 'selbst';
    faehrt();
    await zeige(t);
    expect(find.text('Linkes Ufer ab Brücke absuchen'), findsNothing);
    expect(find.text('⚠ Gewitter Stufe 3'), findsOneWidget);
    expect(find.text('🧭 Navigieren'), findsOneWidget);
    await t.tap(find.text('Verstanden'));
    await t.pump();
    expect(s.gefahrenOffen, isEmpty);
    await weg(t);
  });

  testWidgets('Kompakte Form im geteilten Bildschirm und schmal im Querformat: ohne Überlauf', (t) async {
    s.anfStufe = 'selbst';
    await zeige(t, g: const Size(400, 430));
    expect(find.text('Übernehmen und navigieren'), findsOneWidget);
    await weg(t);
    await zeige(t, g: const Size(330, 380));
    expect(t.takeException(), isNull);
    await weg(t);
  });

  testWidgets('Sprechen: vorgelesen, 5 Sekunden Zeit zum Abbrechen, Senden erst danach', (t) async {
    s.anfStufe = 'selbst';
    await zeige(t);
    await t.tap(find.text('🎤 Antwort sprechen'));
    await t.pump();
    await t.pump();
    expect(v.gelesen, ['Stehe im Stau']);
    expect(find.text('«Stehe im Stau»'), findsOneWidget);
    expect(find.text('Wird gesendet in 5 s'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Wird gesendet in 4 s'), findsOneWidget);
    await t.tap(find.text('Abbrechen'));
    await t.pump();
    expect(find.text('🎤 Antwort sprechen'), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    expect(s.vorgemerkt, isFalse);
    await weg(t);
  });

  testWidgets('Einsatzleitung: Summe, Stand je Person, erneut senden nur an jene ohne «Gesehen»', (t) async {
    List<int>? an;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ZustellListe(
                s: s,
                rcv: const [
                  {'id': 2, 'name': 'Anna Muster', 'st': 'gesehen', 'd': 100, 's': 200, 'a': 'uebernommen', 'aa': 300},
                  {'id': 3, 'name': 'Beat Beispiel', 'st': 'offen', 'd': null, 's': null, 'a': null, 'aa': null},
                ],
                erneut: (l) async => an = l))));
    expect(find.text('Gesehen: 1 von 2'), findsOneWidget);
    await t.tap(find.text('Gesehen: 1 von 2'));
    await t.pump();
    expect(find.textContaining('Anna Muster: Übernommen'), findsOneWidget);
    expect(find.text('Beat Beispiel: Nicht zugestellt'), findsOneWidget);
    await t.tap(find.text('Erneut senden'));
    expect(an, [3]);
  });

  testWidgets('Neues wird nur der fahrenden Person vorgelesen und gilt erst dann als gesehen', (t) async {
    s.anfOffen = true;
    s.anfVorlesen('Neuer Auftrag A4', bezug: ('auftrag', 4));
    await t.pump();
    expect(v.gelesen, ['Neuer Auftrag A4']);
    s.anfStufe = 'mitfahrt';
    s.anfVorlesen('Neues');
    s
      ..anfStufe = 'selbst'
      ..anfTon = false;
    s.anfVorlesen('Neues');
    s
      ..anfTon = true
      ..anfOffen = false;
    s.anfVorlesen('Neues');
    expect(v.gelesen.length, 1);
    await t.pump(const Duration(seconds: 2));
  });

  test('Text zum Vorlesen: Titel, Ort und Frist, die Bemerkung nur auf Wunsch', () {
    final a = s.tasks.single;
    expect(s.anfAuftragText(a, neu: true), startsWith('Neuer Auftrag A4. Linkes Ufer ab Brücke absuchen. Parkplatz Kieswerk. Bereit bis '));
    expect(s.anfAuftragText(a, neu: true), isNot(contains('Wurfsack')));
    expect(s.anfAuftragText(a), contains('Wurfsack'));
  });

  test('Regel im Ausland: die strengere, im Land der Organisation deren Wahl', () {
    expect(s.anfRegel, 'halterung');
    s.anfLand = 'FR';
    expect(s.anfRegel, 'stand');
    expect(s.anfNurNavi, isTrue);
    s.anfLand = 'CH';
    expect(s.anfRegel, 'halterung');
  });

  test('Vor Ort gibt es die Ansicht nicht mehr', () {
    expect(s.anfDa, isTrue);
    ((s.st!['status'] as Map)['p'] as Map)['1'] = {'st': 'v'};
    expect(s.anfDa, isFalse);
  });
}
