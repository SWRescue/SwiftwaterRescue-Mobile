// Handschuhmodus: grosse Tippflächen auch dort, wo sonst kompakte Dichte gilt
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/disp.dart';
import 'package:swiftwater_rescue/main.dart' show handschuhTheme;

void main() {
  test('Theme setzt im Handschuhmodus 56 px Mindestgrösse, sonst unverändert', () {
    final t = ThemeData(useMaterial3: true);
    expect(identical(handschuhTheme(t, false), t), isTrue);
    final h = handschuhTheme(t, true);
    for (final s in [h.filledButtonTheme.style, h.outlinedButtonTheme.style, h.textButtonTheme.style, h.iconButtonTheme.style]) {
      expect(s!.minimumSize!.resolve({}), const Size(56, 56));
    }
    expect(h.listTileTheme.minTileHeight, 56);
    expect(h.materialTapTargetSize, MaterialTapTargetSize.padded);
  });

  test('kompakte Dichte gilt nur ohne Handschuhe', () {
    Disp.i.glove = false;
    expect(Disp.i.kompakt, VisualDensity.compact);
    Disp.i.glove = true;
    expect(Disp.i.kompakt, Disp.gross);
    Disp.i.glove = false;
  });
}
