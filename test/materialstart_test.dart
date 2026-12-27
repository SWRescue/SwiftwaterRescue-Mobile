// Material aus NFC-Tag oder Link bei laufender und geschlossener App (SWRescue/SwiftwaterRescue#297): passendes Konto, sonst nur ein Hinweis
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sw_sys/sw_sys.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/home.dart';
import 'package:swiftwater_rescue/inc/map_page.dart';
import 'package:swiftwater_rescue/main.dart';
import 'package:swiftwater_rescue/materiallink.dart';
import 'package:swiftwater_rescue/materialstart.dart';
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/nfc.dart';

import 'gemeinsam/nfc_attrappe.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final kanal = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const adresse = 'https://example.invalid/o/wehr/material/q/K1';
  final link = materialLinkAus(adresse)!;
  final tresor = <String, String>{};
  Account konto(String id, String org, {bool ab = false, String base = 'https://example.invalid/'}) => Account(
      id: id,
      base: base,
      username: 'name-$id',
      org: 'Org $id',
      token: ab ? '' : NeuToken(org, Tokens.ausJson({'zugriffstoken': 'z', 'zugriffstokenGueltigBis': '2030-01-01T00:00:00Z', 'erneuerungstoken': 'e', 'sitzungId': 's'})).text,
      loggedOut: ab);

  setUp(() {
    tresor.clear();
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    IncPage.materialReq.value = null;
    IncPage.openId = null;
    Nfc.i = TestNfc(jetzt: NfcStand.fehlt);
    kanal.setMockMethodCallHandler(const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (c) async {
      final a = c.arguments as Map?;
      if (c.method == 'write') tresor[a!['key'] as String] = a['value'] as String;
      return c.method == 'read' ? tresor[a!['key']] : null;
    });
  });
  tearDown(() => kanal.setMockMethodCallHandler(swMaterial, null));

  Future<void> los(WidgetTester t, List<Account> l) async {
    await Accounts.save(l);
    await t.pumpWidget(MaterialApp(navigatorKey: navKey, home: const Scaffold(body: Text('Start'))));
  }

  test('Abholen: wartende Adresse, nichts oder Unsinn', () async {
    Object? wartet = 'swiftwaterrescue://material?adresse=${Uri.encodeQueryComponent(adresse)}';
    kanal.setMockMethodCallHandler(swMaterial, (_) async => wartet);
    expect((await materialAbholen())?.adresse, adresse);
    wartet = null;
    expect(await materialAbholen(), isNull);
    wartet = 'https://example.invalid/';
    expect(await materialAbholen(), isNull);
  });

  testWidgets('Kein Konto: nur der Server steht da, nichts wird geöffnet', (t) async {
    await los(t, [konto('a', 'andere'), konto('b', 'wehr', base: 'https://example.org/')]);
    openMaterial(link);
    await t.pumpAndSettle();
    expect(find.text('Kein Konto für dieses Material'), findsOneWidget);
    expect(find.textContaining('example.invalid'), findsOneWidget);
    expect(find.textContaining('wehr'), findsNothing);
    expect(IncPage.materialReq.value, isNull);
  });

  testWidgets('Offene Einsatz-App des Kontos erhält das Material', (t) async {
    await los(t, [konto('a', 'wehr'), konto('b', 'andere')]);
    IncPage.openId = 'a';
    openMaterial(link);
    await t.pumpAndSettle();
    expect(IncPage.materialReq.value, ('a', link));
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('Zwei passende Konten: Wahl; Abbrechen öffnet nichts', (t) async {
    await los(t, [konto('a', 'wehr'), konto('b', 'wehr')]);
    IncPage.openId = 'b';
    openMaterial(link);
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(IncPage.materialReq.value, isNull);
    openMaterial(link);
    await t.pumpAndSettle();
    await t.tap(find.textContaining('name-b'));
    await t.pumpAndSettle();
    expect(IncPage.materialReq.value, ('b', link));
  });

  testWidgets('Abgemeldetes Konto: zuerst anmelden, Abbrechen öffnet nichts', (t) async {
    await los(t, [konto('a', '', ab: true)]);
    openMaterial(link);
    await t.pumpAndSettle();
    await t.tap(find.text('Abbrechen'));
    await t.pumpAndSettle();
    expect(find.byType(LoginPage), findsNothing);
    openMaterial(link);
    await t.pumpAndSettle();
    await t.tap(find.text('Anmelden'));
    await t.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
    expect(IncPage.materialReq.value, isNull);
  });
}
