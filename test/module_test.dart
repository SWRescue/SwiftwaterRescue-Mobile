// Module der Lizenz: «Mein Material» und Fahrten nur, wenn die Organisation sie hat
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/fahrtwache.dart';
import 'package:swiftwater_rescue/inc/fahrten.dart';
import 'package:swiftwater_rescue/inc/massnahmen.dart';
import 'package:swiftwater_rescue/inc/material_basis.dart';
import 'package:swiftwater_rescue/inc/mein_material.dart';
import 'package:swiftwater_rescue/inc/mitteilungen.dart';
import 'package:swiftwater_rescue/inc/notfallkontakte.dart';
import 'package:swiftwater_rescue/inc/reservationen.dart';
import 'package:swiftwater_rescue/inc/schichten.dart';
import 'package:swiftwater_rescue/inc/sicherheitsmeldung.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/monitor.dart' show prefs;

class _Api extends Api {
  _Api(this.antwort) : super('https://example.invalid/o/sw/');
  Object antwort;
  int aufrufe = 0;
  @override
  bool get neu => true;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    aufrufe++;
    final a = antwort;
    return a is Map<String, dynamic> ? a : throw a;
  }
}

class _Konto extends Account {
  _Konto(this._api) : super(id: 'k', base: 'https://example.invalid/o/sw/', username: 'u', token: 't');
  final Api _api;
  @override
  Api get api => _api;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  testWidgets('Karten im Menü nur mit dem Modul, ohne Angabe des Servers immer', (t) async {
    await t.pumpWidget(const SizedBox());
    final c = t.element(find.byType(SizedBox)), s = IncStore(_Konto(_Api(const <String, dynamic>{})));
    List<bool> karten(Object? module) {
      s.me = {'module': module};
      return [matCard(c, s) != null, fahrtenKarte(c, s) != null];
    }

    expect(karten(null), [true, true]);
    expect(karten(['material', 'fahrzeugakte']), [true, true]);
    expect(karten(['material', 'fahrzeuge']), [true, false]);
    expect(karten([]), [false, false]);
  });

  testWidgets('einzelne Funktionen: Karten fehlen, wenn die Organisation sie ausschaltet; ohne Angabe des Servers sind sie da', (t) async {
    await t.pumpWidget(const SizedBox());
    final c = t.element(find.byType(SizedBox)), s = IncStore(_Konto(_Api(const <String, dynamic>{})));
    final karten = <String, bool Function()>{
      'org.mitteilungen': () => mitteilungenKarte(c, s) != null,
      'org.sicherheitsmeldungen': () => meldungKarte(c, s) != null && meldungMoeglich(s),
      'planungen.schichtplan': () => schichtenKarte(c, s) != null,
      'fahrzeugakte.fahrtenbuch': () => fahrtenKarte(c, s) != null,
      'material.ausleihe': () => MatZugang.von(s).ausgeben,
      'material.pruefung': () => MatZugang.von(s).pruefen,
      'material.reservation': () => MatZugang.von(s).reservation,
    };
    void stand(List<String>? funktionen) => s.me = {
          'module': ['material', 'fahrzeuge', 'fahrzeugakte', 'planungen'],
          'perms': ['mat'],
          'funktionen': ?funktionen,
        };
    stand(null);
    for (final k in karten.entries) {
      expect(k.value(), isTrue, reason: k.key);
    }
    for (final k in karten.entries) {
      stand([k.key]);
      for (final x in karten.entries) {
        expect(x.value(), x.key == k.key, reason: 'nur ${k.key} an, geprüft ${x.key}');
      }
    }
  });

  testWidgets('Reservationen: eine der beiden Arten genügt', (t) async {
    await t.pumpWidget(const SizedBox());
    final c = t.element(find.byType(SizedBox)), s = IncStore(_Konto(_Api(const <String, dynamic>{})));
    bool da(List<String> module, List<String> funktionen) {
      s.me = {'module': module, 'funktionen': funktionen};
      return reservationenKarte(c, s) != null;
    }

    expect(da(['fahrzeuge', 'material'], ['fahrzeuge.reservation']), isTrue);
    expect(da(['fahrzeuge', 'material'], ['material.reservation']), isTrue);
    expect(da(['fahrzeuge', 'material'], []), isFalse);
    expect(da(['fahrzeuge'], ['material.reservation']), isFalse);
  });

  testWidgets('ausgeschaltete Mitteilungen und Massnahmen fragt das Menü gar nicht ab', (t) async {
    final api = _Api(const <String, dynamic>{}), s = IncStore(_Konto(api))..me = {'funktionen': <String>[]};
    await t.pumpWidget(MaterialApp(home: Column(children: [MitteilungenHinweis(s: s), MassnahmenKarte(s: s), NotfallHinweis(s: s)])));
    await t.pump();
    expect(api.aufrufe, 0);
  });

  test('ohne das Modul endet die Erkennung von Fahrten, bei anderen Fehlern gilt der letzte Stand', () async {
    const an = {'ausserhalbErlaubt': true, 'ausserhalbZugestimmt': true};
    final api = _Api(ApiError('Keine Verbindung')), konto = _Konto(api);
    Future<void> veraltet() async {
      await Fahrtwache.standMerken('k', an);
      final alt = (await prefs.getString(fahrtwacheSchluessel('k')))!;
      await prefs.setString(fahrtwacheSchluessel('k'), alt.replaceFirst(RegExp(r'"at":\d+'), '"at":0'));
    }

    await veraltet();
    expect(await Fahrtwache.an(konto), isTrue);
    api.antwort = ApiError('Modul fehlt', 403, null, 'lizenz.modul_fehlt');
    expect(await Fahrtwache.an(konto), isFalse);
    expect(await Fahrtwache.an(konto), isFalse);
    expect(api.aufrufe, 2, reason: 'erst nach 30 min wieder fragen');

    await veraltet();
    api.antwort = ApiError('Ausgeschaltet', 403, null, 'funktion.ausgeschaltet');
    expect(await Fahrtwache.an(konto), isFalse, reason: 'für die ganze Organisation ausgeschaltet');
  });
}
