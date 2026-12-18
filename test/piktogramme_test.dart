// Kartensymbole als SVG: Wassertropfen der Messstationen, Warndreieck, Fahrzeug und Piktogramme fester Standorte.
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/inc/hydro.dart';
import 'package:swiftwater_rescue/inc/piktogramme.dart';

void main() {
  test('Farben der Gefahrenstufen: 1 grün, 2 bis 5 in den hellen Tönen, ohne Angabe wie Stufe 1', () {
    expect(hyColor(null), const Color(0xFF2E7D32));
    expect(hyColor(1), const Color(0xFF2E7D32));
    expect(hyColor(2), const Color(0xFFFAFA7A));
    expect(hyColor(3), const Color(0xFFFAC77A));
    expect(hyColor(4), const Color(0xFFF67A89));
    expect(hyColor(5), const Color(0xFFBA7A7A));
    expect(hyColor(9), const Color(0xFFBA7A7A));
  });

  test('Schrift: dunkel auf hellen Stufenfarben, weiss auf Grün', () {
    expect(kontrastSchrift(stufenFarbe(1)), Colors.white);
    for (final g in [2, 3, 4, 5]) {
      expect(kontrastSchrift(stufenFarbe(g)), const Color(0xFF1A1A1A), reason: 'Stufe $g');
    }
  });

  test('Tropfen: Stufe 1 mit Wellen, ab Stufe 2 mit der Ziffer, ab Stufe 4 grösser', () {
    expect(stationSvg(1), isNot(contains('<text')));
    expect(stationSvg(null), contains('#2e7d32'));
    for (final g in [2, 3, 4, 5]) {
      expect(stationSvg(g), contains('>$g</text>'));
    }
    expect(stationSvg(3), contains('#fac77a'));
    expect(stationSvg(2, rand: const Color(0xFFFFD166)), contains('stroke="#ffd166"'));
    expect([for (final g in [1, 2, 3, 4, 5]) tropfenFaktor(g)], [1, 1, 1, 1.2, 1.2]);
  });

  test('Piktogramme fester Standorte: Katalog des Servers, unbekannt bleibt beim Kürzel', () {
    expect(standortsymbole, ['einstieg', 'ausstieg', 'sammelplatz', 'kommando', 'boot', 'sanitaet', 'landeplatz', 'gefahr']);
    expect(standortSvg('einstieg', Colors.white), contains('#ffffff'));
    expect(standortSvg(null, Colors.white), isNull);
    expect(standortSvg('gibt-es-nicht', Colors.white), isNull);
  });

  testWidgets('alle Piktogramme lassen sich zeichnen', (t) async {
    final svgs = [
      for (final g in [1, 2, 3, 4, 5]) stationSvg(g),
      unwetterSvg(const Color(0xFFE53935)),
      fahrzeugSvg(const Color(0xFF333333)),
      for (final k in standortsymbole) standortSvg(k, Colors.white)!,
    ];
    await t.pumpWidget(MaterialApp(home: Wrap(children: [for (final x in svgs) svgBild(x, width: 30, height: 40)])));
    await t.pumpAndSettle();
    expect(find.byType(SvgPicture), findsNWidgets(svgs.length));
    expect(t.takeException(), isNull);
  });
}
