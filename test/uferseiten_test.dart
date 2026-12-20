// Uferseiten der abgesuchten Strecken (SWRescue/SwiftwaterRescue#117): Abdeckung je Ufer, Markierungen je Seite, erledigte Aufträge
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/inc/swept.dart';

void main() {
  // Abschnitt von West nach Ost (Fliessrichtung Ost): Norden liegt links, Süden rechts
  SwSeg seg([String k = '1:0']) => SwSeg(k, 1, 0, const [LatLng(47, 8), LatLng(47, 8.0006)], 45);
  const m = 111320.0;
  List<num?> pt(double nord, num at, [int uid = 7]) => [47 + nord / m, 8.0003, at, uid];
  String st(SwSeg s) => s.sideKey;

  test('Seite eines Punkts und versetzte Linie', () {
    final s = seg();
    expect(sweptSide(s.pts, const LatLng(47.0002, 8.0003)).left, isTrue);
    expect(sweptSide(s.pts, const LatLng(46.9998, 8.0003)).left, isFalse);
    expect(sweptSide(s.pts, const LatLng(47.0002, 8.0003)).d, closeTo(22.3, .5));
    expect(sweptShift(s.pts, 10).first.latitude, greaterThan(47)); // links = Norden
    expect(sweptShift(s.pts, -10).first.latitude, lessThan(47));
  });

  test('Standort zählt für sein Ufer, nahe der Achse für beide', () {
    expect(st(sweptCalc([seg()], [pt(22, 100)], {}, 30).single), '100');
    expect(st(sweptCalc([seg()], [pt(-22, 100)], {}, 30).single), '010');
    final beide = sweptCalc([seg()], [pt(5, 100)], {}, 30).single;
    expect(st(beide), '110');
    expect(beide.at, 100);
    final zwei = sweptCalc([seg()], [pt(22, 100, 1), pt(-22, 200, 2)], {}, 30).single;
    expect([zwei.at, zwei.uid, zwei.man], [100, 1, false]); // das ältere Ufer bestimmt den Abschnitt
    expect(st(sweptCalc([seg()], [pt(500, 100)], {}, 30).single), '000');
  });

  test('Markierungen: alle Seiten, eine Seite, Zurücksetzen', () {
    final alle = sweptCalc([seg()], const [], {
      '1:0': [100, 1, 3],
    }, 30).single;
    expect([st(alle), alle.man, alle.uid], ['111', true, 3]);
    final rechts = sweptCalc([seg()], [pt(22, 50)], {
      '1:0:r': [100, 1, 3],
    }, 30).single;
    expect(st(rechts), '110');
    expect([rechts.sides['r']!.man, rechts.sides['l']!.man, rechts.man], [true, false, false]);
    expect(st(sweptCalc([seg()], const [], {
      '1:0:w': [100, 1, 3],
    }, 30).single), '001');
    // links zurückgesetzt: die ältere Meldung zählt nicht mehr, eine neuere wieder
    final rst = {
      '1:0': [100, 1, 3],
      '1:0:l': [200, 0, 3],
    };
    final zurueck = sweptCalc([seg()], [pt(22, 150)], rst, 30).single;
    expect([st(zurueck), zurueck.at, zurueck.rst], ['011', null, 200]);
    expect(st(sweptCalc([seg()], [pt(22, 250)], rst, 30).single), '111');
  });

  test('Erledigter Auftrag zählt für seine Seiten, nur nahe seiner Linie', () {
    final nah = SwTask(const [LatLng(47, 7.999), LatLng(47, 8.002)], swSidesOf('links'), 300, 9);
    final a = sweptCalc([seg()], const [], {}, 30, tasks: [nah]).single;
    expect([st(a), a.sides['l']!.at, a.sides['l']!.uid, a.sides['l']!.man], ['100', 300, 9, true]);
    final fern = SwTask(const [LatLng(47.001, 7.999), LatLng(47.001, 8.002)], swSidesOf('alles'), 300, 9);
    expect(st(sweptCalc([seg()], const [], {}, 30, tasks: [fern]).single), '000');
    expect([swSidesOf('beide'), swSidesOf(null), swSidesOf('wasser'), swSidesOf('alles')], [
      ['l', 'r'],
      ['l', 'r'],
      ['w'],
      ['l', 'r', 'w'],
    ]);
  });

  test('Anteil: je Ufer die Hälfte, das Wasser zählt nicht', () {
    final segs = sweptCalc([seg('1:0'), seg('1:1')], const [], {
      '1:0:l': [100, 1, 3],
      '1:0:w': [100, 1, 3],
    }, 30);
    final sum = sweptSum(segs, sweptRuns(segs))!;
    expect(sum.pct, 25);
    expect(sum.gap!.len, 45); // ohne Nachbarn je Abschnitt eine Strecke
  });
}
