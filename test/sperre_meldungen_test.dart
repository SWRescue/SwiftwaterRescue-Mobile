import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/notify.dart';

void main() {
  setUpAll(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  test('Sichtbarkeit auf dem Sperrbildschirm nach der Einstellung der Organisation', () {
    const pub = NotificationVisibility.public, priv = NotificationVisibility.private;
    expect(sperreSichtbarkeit('alarme', alarm: true), pub);
    expect(sperreSichtbarkeit('alarme', alarm: false), priv);
    expect(sperreSichtbarkeit('alle', alarm: false), pub);
    expect(sperreSichtbarkeit('keine', alarm: true), priv);
    expect(sperreSichtbarkeit('unbekannt', alarm: false), priv); // wie der Standard
  });

  test('Einstellung je Konto gemerkt; ohne Angabe (älterer Server) der Standard', () async {
    expect(await sperreVon('a'), sperreStandard);
    await sperreMerken('a', {'lock_screen': 'keine'});
    await sperreMerken('b', {'lock_screen': 'alle'});
    expect(await sperreVon('a'), 'keine');
    expect(await sperreVon('b'), 'alle');
    // ohne Feld oder mit unbekanntem Wert: bleibt
    await sperreMerken('a', {'lock_screen': null});
    await sperreMerken('a', {'lock_screen': 'immer'});
    await sperreMerken('a', null);
    expect(await sperreVon('a'), 'keine');
  });
}
