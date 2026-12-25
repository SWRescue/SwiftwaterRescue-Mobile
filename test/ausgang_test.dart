// Funkloch: Ausgang der Einsatz-App und Standortpuffer
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/inc/store.dart' show ausgangArt, ausgangBody;
import 'package:swiftwater_rescue/inc/util.dart' show standortAlter;
import 'package:swiftwater_rescue/standort_puffer.dart';

class _Speicher implements AusgangSpeicher {
  final werte = <String, String>{};
  @override
  Future<String?> lesen(String k) async => werte[k];
  @override
  Future<void> schreiben(String k, String? v) async => v == null ? werte.remove(k) : werte[k] = v;
}

void main() {
  final t0 = DateTime.utc(2026, 12, 18, 10);

  test('vorübergehend sind nur Netz, Zeit, Überlast und Störung', () {
    for (final s in [0, 408, 429, 500, 502, 503]) {
      expect(voruebergehend(ApiError('x', s)), isTrue, reason: '$s');
    }
    for (final s in [400, 401, 403, 404, 409, 501]) {
      expect(voruebergehend(ApiError('x', s)), isFalse, reason: '$s');
    }
    expect(voruebergehend(StateError('x')), isFalse);
  });

  group('Ausgang', () {
    late _Speicher sp;
    late DateTime jetzt;
    Ausgang neu() => Ausgang('k1', speicher: sp, uhr: () => jetzt);
    AusgangEintrag e(String art, int min, [String? k]) => AusgangEintrag(art, 'r/$art', {'n': min}, t0.add(Duration(minutes: min)).millisecondsSinceEpoch, k);

    setUp(() {
      sp = _Speicher();
      jetzt = t0.add(const Duration(hours: 1));
    });

    test('Notruf geht vor, neuerer Status ersetzt den älteren, Stand übersteht einen Neustart', () async {
      final a = neu();
      await a.vormerken(e('status', 1, 'status:'));
      await a.vormerken(e('join', 2, 'join'));
      await a.vormerken(e('status', 3, 'status:'));
      await a.vormerken(e('sos', 4, 'sos'));
      expect(a.eintraege.map((x) => '${x.art}${x.body['n']}'), ['sos4', 'join2', 'status3']);
      expect(a.notrufWartet, isTrue);

      final b = neu();
      await b.laden();
      expect(b.eintraege.map((x) => x.art), ['sos', 'join', 'status']);
    });

    test('ohne Netz bleibt alles, eine Ablehnung wird gemeldet und gestrichen', () async {
      final a = neu();
      await a.vormerken(e('sos', 1, 'sos'));
      await a.vormerken(e('status', 2, 'status:'));
      await a.vormerken(e('ack', 3, 'ack:7'));

      var r = await a.abarbeiten((_) => throw ApiError('Keine Verbindung zum Server'));
      expect([r.gesendet, r.abgelehnt], [isEmpty, isEmpty]);
      expect(a.anzahl, 3);

      final gesendet = <String>[];
      r = await a.abarbeiten((x) async {
        if (x.art == 'status') throw ApiError('Kein aktiver Einsatz', 404);
        gesendet.add(x.art);
      });
      expect(gesendet, ['sos', 'ack']);
      expect(r.abgelehnt.single.$2, 'Kein aktiver Einsatz');
      expect(a.anzahl, 0);
      expect(sp.werte, isEmpty);
    });

    test('Störung des Servers bricht den Durchgang ab, Reihenfolge bleibt', () async {
      final a = neu();
      await a.vormerken(e('sos', 1, 'sos'));
      await a.vormerken(e('join', 2, 'join'));
      final r = await a.abarbeiten((x) async {
        if (x.art == 'join') throw ApiError('Fehler 503', 503);
      });
      expect(r.gesendet.single.art, 'sos');
      expect(a.eintraege.single.art, 'join');
    });

    test('Einträge älter als 24 h verfallen', () async {
      final a = neu();
      await a.vormerken(e('status', 0, 'status:'));
      jetzt = t0.add(const Duration(hours: 25));
      final r = await a.abarbeiten((_) async => fail('nicht senden'));
      expect(r.gesendet, isEmpty);
      expect(a.anzahl, 0);
    });

    test('streichen nimmt den vorgemerkten Notruf zurück', () async {
      final a = neu();
      await a.vormerken(e('sos', 1, 'sos'));
      await a.vormerken(e('status', 2, 'status:'));
      await a.streichen((x) => x.notruf);
      expect(a.notrufWartet, isFalse);
      expect(a.anzahl, 1);
    });
  });

  test('welche Aktionen warten dürfen und mit welchem Schlüssel', () {
    expect(ausgangArt('incident/sos', {'on': 1}), ('sos', 'sos'));
    expect(ausgangArt('incident/join', {'mode': 'a'}), ('join', 'join'));
    expect(ausgangArt('incident/status', {'code': 'x'}), ('status', 'status:'));
    expect(ausgangArt('incident/status', {'code': 'x', 'user_id': 5}), ('status', 'status:5'));
    expect(ausgangArt('incident/sos/ack', {'id': 9}), ('ack', 'ack:9'));
    expect(ausgangArt('incident/task/save', {'title': 'x'}), isNull);
  });

  test('vorgemerkter Status trägt die Erfassungszeit in Serverzeit', () {
    final b = ausgangBody('incident/status', {'code': 'x'}, t0, 2.5);
    expect(b, {'code': 'x', 'erfasst_um': '2026-12-18T10:00:02.500Z'});
    expect(ausgangBody('incident/sos', {'on': 1}, t0, 0), {'on': 1});
  });

  group('Standortpuffer', () {
    late _Speicher sp;
    late DateTime jetzt;
    StandortPuffer neu() => StandortPuffer('k1', speicher: sp, uhr: () => jetzt);

    setUp(() {
      sp = _Speicher();
      jetzt = t0;
    });

    test('merkt höchstens alle 10 s einen Punkt und höchstens 500', () async {
      final p = neu();
      await p.merken(47, 7.5, 5);
      jetzt = t0.add(const Duration(seconds: 5));
      await p.merken(47.1, 7.5, 5);
      expect(await p.anzahl(), 1);
      for (var i = 1; i <= 600; i++) {
        jetzt = t0.add(Duration(seconds: 10 * i));
        await p.merken(47, 7.5, null);
      }
      expect(await p.anzahl(), pufferMax);
    });

    test('Punkte älter als 24 h fallen beim Merken weg', () async {
      final p = neu();
      await p.merken(47, 7.5, 5);
      jetzt = t0.add(const Duration(hours: 25));
      await p.merken(47, 7.6, 5);
      expect(await p.anzahl(), 1);
    });

    test('nachliefern: gesendet leert, ohne Netz bleibt, Ablehnung verwirft', () async {
      final p = neu();
      await p.merken(47, 7.5, 5);
      jetzt = t0.add(const Duration(seconds: 20));
      await p.merken(47.001, 7.5, 6);

      expect(await p.nachliefern((r, b) async => throw ApiError('Keine Verbindung zum Server')), 0);
      expect(await p.anzahl(), 2);

      Map<String, dynamic>? gesendet;
      String? route;
      expect(
        await p.nachliefern((r, b) async {
          route = r;
          gesendet = b;
          return {'ok': true};
        }),
        2,
      );
      expect(route, 'incident/location/batch');
      expect((gesendet!['points'] as List).first, {'t': t0.millisecondsSinceEpoch, 'lat': 47, 'lon': 7.5, 'acc': 5});
      expect(await p.anzahl(), 0);

      await p.merken(47, 7.5, 5);
      await p.nachliefern((r, b) async => throw ApiError('Keine Berechtigung', 403));
      expect(await p.anzahl(), 0);
    });

    test('während des Sendens gemerkte Punkte bleiben', () async {
      final p = neu();
      await p.merken(47, 7.5, 5);
      await p.nachliefern((r, b) async {
        jetzt = t0.add(const Duration(seconds: 30));
        await p.merken(47.002, 7.5, 5);
        return {'ok': true};
      });
      expect(await p.anzahl(), 1);
    });
  });

  test('Alter veralteter Standorte am Marker', () {
    expect(standortAlter(1000, null), isNull);
    expect(standortAlter(1000, 1000 - 119), isNull);
    expect(standortAlter(1000, 1000 - 120), '2 min');
    expect(standortAlter(10000, 10000 - 3599), '59 min');
    expect(standortAlter(20000, 20000 - 7200), '2 h');
  });
}
