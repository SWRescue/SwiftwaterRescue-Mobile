// Reihenfolge im Alarm-Vollbild: Dringenderes erscheint sofort, das Verdrängte danach wieder.
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/inc/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IncStore s;
  final gezeigt = <String>[]; // Meldungen des Geräts, «-» = geschlossen

  setUp(() {
    gezeigt.clear();
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    for (final k in ['dexterous.com/flutter/local_notifications', 'ch.swiftwaterrescue/sys']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(k), (c) async {
        if (c.method == 'show') gezeigt.add('${((c.arguments as Map)['platformSpecifics'] as Map)['tag']}');
        if (c.method == 'cancel') gezeigt.add('-${(c.arguments as Map)['tag']}');
        return c.method == 'initialize' ? true : null;
      });
    }
    s = IncStore(Account(id: 'a1', base: 'https://example.invalid/o/sw/', username: 'anna', token: 'token', name: 'Anna Muster', uid: 1));
  });

  List<String> reihe() => [?s.alarm?.key, ...s.alarmQ.map((q) => q.key)];

  void einsatz(int id) => s.notify('EINSATZ', 'Kanu gekentert', 'i:$id', 'crit');
  void notruf() => s.notify('SOS', 'Beat Beispiel braucht Hilfe (Notruf)', 'x:1', 'crit');

  test('Ein Notruf erscheint sofort über einem offenen Alarm, dieser danach wieder', () async {
    einsatz(7);
    notruf();
    expect(reihe(), ['x:1', 'i:7']);
    await pumpEventQueue();
    expect(gezeigt, ['i:7', 'x:1']); // der Notruf meldet sich sofort mit Ton
    await s.ackAlarm();
    await pumpEventQueue();
    expect(reihe(), ['i:7']);
    expect(gezeigt, ['i:7', 'x:1', '-x:1', 'i:7']); // der Alarm klingelt wieder
  });

  test('Räumung und Totmann-Rückfrage gehen einem Alarm vor, die Räumung auch dem Notruf', () {
    einsatz(7);
    s.notify('Alles in Ordnung?', 'Bitte antworten', 'd:3', 'high');
    expect(reihe(), ['d:3', 'i:7']);
    notruf();
    s.notify('Räumung', '', 'raeumung:5:1', 'crit');
    expect(reihe(), ['raeumung:5:1', 'x:1', 'd:3', 'i:7']);
  });

  test('Ein Alarm geht Nachrichten und Testalarm vor; weniger Dringendes verdrängt nichts', () {
    s.notify('Testalarm', '', 't:1', 'crit');
    einsatz(7);
    s.notify('Nachricht', '', 'm:9', 'high');
    s.notify('Pegel', '', 'h:2', 'high');
    expect(reihe(), ['i:7', 't:1', 'm:9', 'h:2']);
  });

  test('Gleich Dringendes wartet in der Reihenfolge des Eintreffens, auch nach einem Notruf', () {
    einsatz(7);
    einsatz(8);
    notruf();
    expect(reihe(), ['x:1', 'i:7', 'i:8']);
  });

  test('Dieselbe Meldung kommt nicht doppelt, auch wenn sie verdrängt wartet', () {
    einsatz(7);
    notruf();
    einsatz(7);
    notruf();
    expect(reihe(), ['x:1', 'i:7']);
  });

  test('Ein verdrängter Alarm lässt sich beantworten, der Notruf bleibt vorne', () async {
    einsatz(7);
    final a = s.alarm!;
    notruf();
    await s.alarmQuittieren(a);
    expect(reihe(), ['x:1']);
  });
}
