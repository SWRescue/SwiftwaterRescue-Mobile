// Module der Lizenz: «Mein Material» und Fahrten nur, wenn die Organisation sie hat
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/fahrtwache.dart';
import 'package:swiftwater_rescue/inc/fahrten.dart';
import 'package:swiftwater_rescue/inc/mein_material.dart';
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
  });
}
