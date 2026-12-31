// Dokumente: offline gespeicherte Datei, wenn der Server sie gerade nicht liefert
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/docs.dart' show dateiOderAblage, jedenFuerSich;

void main() {
  Future<List<int>> fehler(int status) async => throw ApiError('Diese Datei ist zurzeit nicht verfügbar.', status);

  test('online geht vor, die Ablage wird nicht gelesen', () async {
    var gelesen = false;
    final b = await dateiOderAblage(() async => [1], () async {
      gelesen = true;
      return [2];
    });
    expect(b, [1]);
    expect(gelesen, isFalse);
  });

  test('ohne Verbindung und bei einer Störung kommt die gespeicherte Datei', () async {
    for (final s in [0, 500, 502, 503]) {
      expect(await dateiOderAblage(() => fehler(s), () async => [2]), [2], reason: '$s');
    }
  });

  test('fehlende Rechte und Gelöschtes bleiben Fehler, auch mit gespeicherter Datei', () async {
    for (final s in [401, 403, 404]) {
      await expectLater(dateiOderAblage(() => fehler(s), () async => [2]), throwsA(isA<ApiError>().having((e) => e.status, 'status', s)), reason: '$s');
    }
  });

  test('ohne gespeicherte Datei bleibt die Meldung des Servers', () async {
    await expectLater(
      dateiOderAblage(() => fehler(503), () async => null),
      throwsA(isA<ApiError>().having((e) => e.message, 'message', 'Diese Datei ist zurzeit nicht verfügbar.')),
    );
  });

  test('ein fehlerhafter Eintrag hält die übrigen nicht auf', () async {
    for (final status in [403, 404, 500, 503]) {
      final gespeichert = <int>[];
      await jedenFuerSich([1, 2, 3], (id) async {
        if (id == 1) throw ApiError('x', status);
        gespeichert.add(id);
      });
      expect(gespeichert, [2, 3], reason: '$status');
    }
  });

  test('ohne Verbindung, ohne Anmeldung und bei Überlast endet der Durchgang', () async {
    for (final status in [0, 401, 429]) {
      final versucht = <int>[];
      await expectLater(
        jedenFuerSich([1, 2, 3], (id) async {
          versucht.add(id);
          throw ApiError('x', status);
        }),
        throwsA(isA<ApiError>()),
        reason: '$status',
      );
      expect(versucht, [1], reason: '$status');
    }
  });
}
