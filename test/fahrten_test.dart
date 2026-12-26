// Fahrten und Schäden: Zählerrechnung, Kennung, Puffer ohne Netz, Seite «Fahrten» und Schadenformular
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/fahrten.dart';
import 'package:swiftwater_rescue/inc/fahrten.dart';
import 'package:swiftwater_rescue/inc/schaden.dart';
import 'package:swiftwater_rescue/neu/ausbildungsmangel.dart';

class _Speicher implements AusgangSpeicher {
  final werte = <String, String>{};
  @override
  Future<String?> lesen(String k) async => werte[k];
  @override
  Future<void> schreiben(String k, String? v) async => v == null ? werte.remove(k) : werte[k] = v;
}

class _Fotos implements FotoAblage {
  final werte = <String, String>{};
  @override
  Future<void> schreiben(String name, String base64) async => werte[name] = base64;
  @override
  Future<String?> lesen(String name) async => werte[name];
  @override
  Future<void> loeschen(String name) async => werte.remove(name);
}

typedef _Antwort = Map<String, dynamic> Function(Map<String, dynamic>? body);

class _Api extends Api {
  _Api(this.antworten) : super('https://example.invalid/');
  final Map<String, _Antwort> antworten;
  final aufrufe = <(String, Map<String, dynamic>?)>[];
  bool netz = true;
  List<Map<String, dynamic>?> zu(String route) => [for (final a in aufrufe) if (a.$1 == route) a.$2];
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (!netz) throw ApiError('Keine Verbindung zum Server');
    aufrufe.add((route, body));
    final a = antworten[route];
    if (a == null) throw ApiError('nicht erwartet: $route', 500);
    return a(body);
  }
}

const bus = '0193f2a0-1111-7abc-8def-0123456789ab', ich = '0193f2a0-2222-7abc-8def-0123456789ab', andere = '0193f2a0-3333-7abc-8def-0123456789ab';
const fahrt = '0193f2a0-4444-7abc-8def-0123456789ab', schaden = '0193f2a0-5555-7abc-8def-0123456789ab';

Map<String, dynamic> _bus({bool fehlt = false}) => {
      'id': bus,
      'name': 'Bus',
      'farbe': '#1d7fd1',
      'faehrt': true,
      'unterwegs': false,
      'ausbildungFehlt': fehlt,
      'treibstoff': 'diesel',
      'bereitschaft': {'stufe': 'einsatzbereit', 'gruende': []},
      'zaehler': [
        {'schluessel': 'km', 'name': null, 'einheit': null, 'pflicht': true},
      ],
      'staende': [
        {'zaehler': 'km', 'stand': 48276, 'zeit': '2026-12-01T10:00:00Z'},
      ],
    };

Map<String, dynamic> _meine({List offen = const [], List letzte = const [], bool fehlt = false}) => {
      'offen': offen,
      'letzte': letzte,
      'fahrzeuge': [_bus(fehlt: fehlt)],
      'personen': [
        {'id': ich, 'name': 'Anna Muster'},
        {'id': andere, 'name': 'Beat Beispiel'},
      ],
      'ich': ich,
      'nachfrageOrdnung': true,
      'ausserhalbErlaubt': false,
      'ausserhalbZugestimmt': false,
    };

Map<String, dynamic> _vorschlag() => {
      'id': fahrt,
      'fahrzeugId': bus,
      'status': 'vorschlag',
      'beginn': '2026-12-20T09:00:00Z',
      'ende': '2026-12-20T09:40:00Z',
      'fahrerIds': [],
      'zweck': 'uebung',
      'streckeM': 36200,
      'fahrzeitS': 2000,
      'staende': [],
      'mitgefuehrt': ['Anhänger'],
    };

void main() {
  test('Zählerstände rechnen sich gegenseitig', () {
    final z = Zaehlereingabe(48276, null);
    z.setzen(ZaehlerFeld.dazu, 36);
    expect(z.ende, 48312);
    z.setzen(ZaehlerFeld.ende, 48300);
    expect(z.dazu, 24);
    z.setzen(ZaehlerFeld.beginn, 48290); // das Ende ist abgelesen und bleibt
    expect([z.dazu, z.ende], [10, 48300]);
    z.setzen(ZaehlerFeld.dazu, -5);
    expect([z.ende, z.korrektur], [48285, true]);
    final h = Zaehlereingabe(12.1, null)..setzen(ZaehlerFeld.dazu, 0.2);
    expect(h.ende, 12.3);
    final ohne = Zaehlereingabe(null, 100)..setzen(ZaehlerFeld.dazu, 40);
    expect(ohne.beginn, 60);
  });

  test('Eingaben, Anzeige und Kennung', () {
    expect(zahlEingabe("48'276,5"), 48276.5);
    expect(zahlEingabe('−12'), -12);
    expect(zahlEingabe('abc'), isNull);
    expect(standText(48276, 'km'), '48’276');
    expect(standText(-1234.5, 'h'), '-1’234.5');
    expect(standText(null, 'km'), '–');
    expect(zahlFeld(36), '36');
    expect(fahrzeugKennung(' https://example.ch/o/sw/fahrten/q/Ab%20C?x=1 '), 'Ab C');
    expect(fahrzeugKennung('AbC'), 'AbC');
    expect(schaetzungText(_vorschlag(), _bus()), '36 km');
    expect(dazuVorschlag('km', _vorschlag()), 36);
  });

  test('Jede Rückfrage gilt für sich', () {
    expect(mitBestaetigung({}, {'fahrt.stand_sprung'}), {'trotzdemSpeichern': true, 'ohneAusbildung': false});
    expect(mitBestaetigung({}, {codeAusbildung}), {'trotzdemSpeichern': false, 'ohneAusbildung': true});
  });

  group('Puffer', () {
    late _Speicher sp;
    late _Fotos fotos;
    Fahrtenpuffer neu() => Fahrtenpuffer('k', speicher: sp, fotos: fotos);
    PufferEintrag eintrag() => PufferEintrag('fahrt', {'fahrzeugId': bus, 'beginn': '2026-12-20T09:00:00.000Z', 'ende': '2026-12-20T09:40:00.000Z'}, DateTime.now().millisecondsSinceEpoch);
    setUp(() => (sp = _Speicher(), fotos = _Fotos()));

    test('ohne Netz vormerken, übersteht einen Neustart, geht später hinaus', () async {
      final api = _Api({'trips/mine': (_) => _meine(), 'trips/save': (_) => {'id': fahrt}})..netz = false;
      expect(await neu().absenden(api, eintrag()), isFalse);
      final p = neu();
      await p.laden();
      expect(p.eintraege, hasLength(1));
      expect(await p.nachsenden(api, sofort: true), 0);
      api.netz = true;
      expect(await p.nachsenden(api, sofort: true), 1);
      expect(api.zu('trips/save').single!['fahrt']['fahrzeugId'], bus);
      expect([p.eintraege, sp.werte], [isEmpty, isEmpty]);
    });

    test('schon angekommene Fahrt entsteht nicht doppelt', () async {
      final api = _Api({
        'trips/save': (_) => throw ApiError('nicht nochmals', 400),
        'trips/mine': (_) => _meine(letzte: [
              {..._vorschlag(), 'status': 'bestaetigt', 'beginn': '2026-12-20T09:00:00+00:00', 'ende': '2026-12-20T09:40:00+00:00'},
            ]),
      })
        ..netz = false;
      final p = neu();
      await p.absenden(api, eintrag());
      api.netz = true;
      expect(await p.nachsenden(api, sofort: true), 1);
      expect(api.zu('trips/save'), isEmpty);
    });

    test('Rückfrage beim Nachsenden wartet auf die Person', () async {
      final api = _Api({
        'trips/mine': (_) => _meine(),
        'trips/save': (b) => b!['fahrt']['trotzdemSpeichern'] == true ? {'id': fahrt} : throw ApiError('Sprung', 409, null, 'fahrt.stand_sprung'),
      })
        ..netz = false;
      final p = neu();
      await p.absenden(api, eintrag());
      api.netz = true;
      expect(await p.nachsenden(api, sofort: true), 0);
      expect(p.eintraege.single.code, 'fahrt.stand_sprung');
      expect(await p.nachsenden(api, sofort: true), 0); // fragt nicht von selbst nochmals
      expect(api.zu('trips/save'), hasLength(1));
      await p.bestaetigen(p.eintraege.single);
      expect(await p.nachsenden(api, sofort: true), 1);
    });

    test('abgemeldet: der Eintrag bleibt', () async {
      final api = _Api({'trips/mine': (_) => throw ApiError('Bitte neu anmelden', 401)})..netz = false;
      final p = neu();
      await p.absenden(api, eintrag());
      api.netz = true;
      await p.nachsenden(api, sofort: true);
      expect(p.eintraege.single.fehler, isNull);
    });

    test('Schaden mit Fotos: Abbruch nach dem ersten Foto meldet nichts doppelt', () async {
      var n = 0;
      final api = _Api({
        'damage/report': (_) => {'id': schaden},
        'damage/photo': (_) => ++n == 2 ? throw ApiError('weg') : {'ok': true},
      });
      final p = neu();
      final e = PufferEintrag('schaden', {'fahrzeugId': bus, 'text': 'Delle'}, DateTime.now().millisecondsSinceEpoch);
      expect(await p.absenden(api, e, fotos: ['AAA', 'BBB']), isFalse);
      final q = neu();
      expect(await q.nachsenden(api, sofort: true), 1);
      expect(api.zu('damage/report'), hasLength(1));
      expect([for (final b in api.zu('damage/photo')) b!['daten']], ['AAA', 'BBB', 'BBB']);
      expect(fotos.werte, isEmpty);
    });

    test('ohne Netz gestartete Fahrt: Abgleich mit dem Server', () async {
      final p = neu();
      final f = await p.lokalStarten(_bus(), ich);
      await p.abgleichen(_meine());
      expect(p.lokale, hasLength(1));
      await p.abgleichen(_meine(offen: [
        {'id': fahrt, 'fahrzeugId': bus, 'status': 'laufend', 'beginn': f['beginn'], 'fahrerIds': [ich]},
      ]));
      expect(p.lokale, isEmpty);
    });
  });

  group('Seite', () {
    late _Speicher sp;
    setUp(() {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      sp = _Speicher();
    });
    Future<Fahrtenpuffer> zeigen(WidgetTester t, _Api api) async {
      t.view.physicalSize = const Size(900, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final p = Fahrtenpuffer('k', speicher: sp, fotos: _Fotos());
      final k = Account(id: 'k', base: 'https://example.invalid/', token: '', username: 'x');
      await t.pumpWidget(MaterialApp(home: FahrtenSeite(konto: k, api: api, puffer: p)));
      await t.pumpAndSettle();
      return p;
    }

    testWidgets('Vorschlag bestätigen: Zähler vorgeschlagen, Rückfragen einzeln', (t) async {
      final api = _Api({
        'trips/mine': (_) => _meine(offen: [_vorschlag()]),
        'trips/save': (b) {
          final f = b!['fahrt'] as Map;
          if (f['trotzdemSpeichern'] != true) throw ApiError('x', 409, null, 'fahrt.stand_sprung');
          if (f['ohneAusbildung'] != true) throw ApiError('x', 409, null, codeAusbildung);
          return {'id': fahrt};
        },
      });
      await zeigen(t, api);
      expect(find.text('Bist du gefahren?'), findsOneWidget);
      expect(find.text('Bus mit Anhänger'), findsOneWidget);
      await t.tap(find.text('Ja, ich bin gefahren'));
      await t.pumpAndSettle();
      String feld(String k) => t.widget<TextField>(find.byKey(Key(k))).controller!.text;
      expect([feld('km-beginn'), feld('km-dazu'), feld('km-ende')], ['48276', '36', '48312']);
      await t.enterText(find.byKey(const Key('km-ende')), '48320');
      await t.pumpAndSettle();
      expect(feld('km-dazu'), '44');
      await t.tap(find.text('Fahrt speichern'));
      await t.pumpAndSettle();
      expect(find.text(fahrtRueckfragen['fahrt.stand_sprung']!), findsOneWidget);
      await t.tap(find.text('Trotzdem speichern'));
      await t.pumpAndSettle();
      expect(find.text(fahrtRueckfragen[codeAusbildung]!), findsOneWidget);
      await t.tap(find.text('Trotzdem speichern'));
      await t.pumpAndSettle();
      final s = api.zu('trips/save').last!;
      expect(s['id'], fahrt);
      expect(s['fahrt']['fahrerIds'], [ich]);
      expect(s['fahrt']['staende'], [
        {'zaehler': 'km', 'beginn': 48276.0, 'ende': 48320.0},
      ]);
      expect(find.text('Fahrt gespeichert.'), findsOneWidget);
    });

    testWidgets('jemand anders: Person suchen und nachfragen', (t) async {
      final api = _Api({'trips/mine': (_) => _meine(offen: [_vorschlag()]), 'trips/answer': (_) => {'ok': true}});
      await zeigen(t, api);
      await t.tap(find.text('Jemand anders'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'beisp');
      await t.pumpAndSettle();
      await t.tap(find.text('Beat Beispiel'));
      await t.pumpAndSettle();
      await t.tap(find.text('Nachfragen'));
      await t.pumpAndSettle();
      expect(api.zu('trips/answer').single, {'id': fahrt, 'art': 'andere', 'personIds': [andere]});
    });

    testWidgets('Starten ohne Ausbildung und Rang: eine Frage nennt beides', (t) async {
      final mangel = Ausbildungsmangel.ausJson({'ausbildungen': [{'name': 'Fahrkurs Bus', 'gueltigBis': null}], 'rang': 'Offizier'});
      final api = _Api({
        'trips/mine': (_) => _meine(),
        'trips/start': (b) => b!['ohneAusbildung'] == true && b['rangBestaetigt'] == true ? {'id': fahrt} : throw ApiError('x', 409, null, codeAusbildung, mangel),
      });
      await zeigen(t, api);
      Future<void> los(String antwort) async {
        await t.tap(find.text('Fahrt starten').first);
        await t.pumpAndSettle();
        await t.tap(find.text('Losfahren'));
        await t.pumpAndSettle();
        expect(find.text(mangel!.frage), findsOneWidget);
        await t.tap(find.text(antwort));
        await t.pumpAndSettle();
      }

      await los('Abbrechen');
      expect(api.zu('trips/start'), hasLength(1));
      await los('Trotzdem losfahren');
      expect(api.zu('trips/start'), hasLength(3));
      expect(find.text('Fahrt gestartet. Gute Fahrt!'), findsOneWidget);
    });

    testWidgets('ohne Netz: starten, abschliessen, wartet auf dem Gerät', (t) async {
      final api = _Api({'trips/mine': (_) => _meine(), 'trips/start': (_) => {'id': fahrt}});
      final p = await zeigen(t, api);
      api.netz = false;
      await t.tap(find.text('Fahrt starten'));
      await t.pumpAndSettle();
      await t.tap(find.text('Losfahren'));
      await t.pumpAndSettle();
      expect(find.text('Du bist unterwegs'), findsOneWidget);
      await t.tap(find.text('Fahrt abschliessen'));
      await t.pumpAndSettle();
      await t.tap(find.text('Fahrt speichern')); // Endstand fehlt
      await t.pumpAndSettle();
      expect(p.eintraege, isEmpty);
      await t.enterText(find.byKey(const Key('km-dazu')), '12');
      await t.pump(const Duration(minutes: 1));
      await t.tap(find.text('Fahrt speichern'));
      await t.pumpAndSettle();
      expect(p.lokale, isEmpty);
      expect(p.eintraege.single.fahrtId, isNull);
      expect(p.eintraege.single.body['staende'].single['ende'], 48288);
      expect(find.text('⏳ Fahrt: Bus'), findsOneWidget);
    });

    testWidgets('Schaden: Text nötig, «eingeschränkt» ist einsatzrelevant', (t) async {
      final api = _Api({'damage/report': (_) => {'id': schaden}});
      t.view.physicalSize = const Size(900, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: SchadenSeite(api: api, puffer: Fahrtenpuffer('k', speicher: sp, fotos: _Fotos()), fahrzeuge: [_bus()], fahrtId: fahrt)));
      final melden = find.widgetWithText(FilledButton, 'Schaden melden');
      await t.tap(melden);
      await t.pumpAndSettle();
      expect(find.text('Beschreibe kurz, was passiert ist.'), findsOneWidget);
      await t.enterText(find.widgetWithText(TextField, 'Was ist passiert?'), 'Blinker defekt');
      await t.tap(find.text('Eingeschränkt'));
      await t.pumpAndSettle();
      await t.tap(melden);
      await t.pumpAndSettle();
      final b = api.zu('damage/report').single!;
      expect([b['text'], b['fahrbar'], b['einsatzrelevant'], b['fahrtId'], b['fahrzeugId']], ['Blinker defekt', 'eingeschraenkt', true, fahrt, bus]);
    });
  });

  test('nur JPEG', () {
    expect(istJpeg([0xFF, 0xD8, 0xFF, 0xE0]), isTrue);
    expect(istJpeg([0x89, 0x50, 0x4E, 0x47]), isFalse);
  });
}
