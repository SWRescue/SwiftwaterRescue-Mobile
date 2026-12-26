// Knopf «SOS»: Halten löst den Countdown aus, kurzes Tippen nicht. Mit dem echten Knopf, weil eine zweite Geste
// darum herum (z. B. ein Tooltip, der auf langes Drücken hört) das Halten nach 0,5 s abbricht.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/sos.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';

class _Api extends Api {
  _Api() : super('https://example.invalid/o/sw/', 'token');
  int gesendet = 0;
  @override
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) {
    if (route == 'incident/sos' && body?['on'] == 1) gesendet++;
    return Completer<Map<String, dynamic>>().future; // die Antwort spielt hier keine Rolle
  }
}

class _Konto extends Account {
  _Konto(this.a) : super(id: 'a1', base: 'https://example.invalid/o/sw/', username: 'anna', token: 'token', name: 'Anna Muster', uid: 1);
  final _Api a;
  @override
  Api get api => a;
}

class _Store extends IncStore {
  _Store(this.a) : super(_Konto(a)) {
    toasts.stream.listen(hinweise.add);
  }
  final _Api a;
  final hinweise = <Toast>[];
  int get gesendet => a.gesendet;
}

J _stand({int hold = 2}) {
  final t = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return {
    'now': t,
    'incident': {'id': 7, 'message': 'Übung', 'lat': 47.05, 'lon': 8.31},
    'me': {'mode': 'direct', 'left_at': null, 'joined_at': t - 600},
    'features': {'sos': 1},
    'sos_cfg': {'hold': hold, 'countdown': 5},
    'participants': <J>[],
  };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Store> zeigen(WidgetTester t, {int hold = 2}) async {
    final s = _Store(_Api())..st = _stand(hold: hold);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: SosButton(s: s)))));
    return s;
  }

  /// Finger auflegen und in kleinen Schritten halten, wie es das Gerät sieht
  Future<TestGesture> halten(WidgetTester t, Duration dauer) async {
    final g = await t.startGesture(t.getCenter(find.byType(SosButton)));
    for (var ms = 0; ms < dauer.inMilliseconds; ms += 50) {
      await t.pump(const Duration(milliseconds: 50));
    }
    return g;
  }

  final countdown = find.byKey(const Key('sos-abbrechen'));

  for (final hold in [1, 2, 5]) {
    testWidgets('Halten ($hold s) öffnet den Countdown, der Notruf geht danach hinaus', (t) async {
      final s = await zeigen(t, hold: hold);
      final g = await halten(t, Duration(milliseconds: hold * 1000 - 200));
      expect(countdown, findsNothing, reason: 'vor Ablauf der Haltezeit');
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(countdown, findsOneWidget);
      expect(s.hinweise, isEmpty);
      await g.up();
      expect(s.gesendet, 0);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(s.gesendet, 1);
      expect(countdown, findsNothing);
    });
  }

  testWidgets('Abbrechen im Countdown: kein Notruf', (t) async {
    final s = await zeigen(t);
    await (await halten(t, const Duration(milliseconds: 2400))).up();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(countdown);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(s.gesendet, 0);
    expect(countdown, findsNothing);
  });

  for (final (name, bild) in [('quer', const Size(844, 390)), ('klein', const Size(360, 640))]) {
    testWidgets('Countdown $name: «Abbrechen» und «Sofort senden» im Bild', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = bild;
      addTearDown(t.view.reset);
      final s = await zeigen(t);
      await (await halten(t, const Duration(milliseconds: 2400))).up();
      await t.pump(const Duration(milliseconds: 300));
      expect(t.takeException(), isNull);
      expect(countdown.hitTestable(), findsOneWidget);
      final sofort = find.byKey(const Key('sos-sofort'));
      expect(t.getRect(sofort).bottom, lessThanOrEqualTo(bild.height));
      await t.tap(sofort);
      await t.pump(const Duration(milliseconds: 300));
      expect(s.gesendet, 1);
    });
  }

  testWidgets('Zu kurz gehalten: Hinweis, kein Countdown', (t) async {
    final s = await zeigen(t);
    await (await halten(t, const Duration(milliseconds: 1200))).up();
    await t.pump(const Duration(seconds: 3));
    expect(countdown, findsNothing);
    expect(s.hinweise, hasLength(1));
    expect(s.gesendet, 0);
  });

  testWidgets('Die Vorlesefunktion kennt den Knopf weiterhin', (t) async {
    final griff = t.ensureSemantics();
    await zeigen(t);
    expect(find.bySemanticsLabel('Notruf (SOS): gedrückt halten'), findsOneWidget);
    griff.dispose();
  });
}
