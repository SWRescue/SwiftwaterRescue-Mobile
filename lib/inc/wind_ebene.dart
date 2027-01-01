// Wind auf der Karte (Gegenstück zu wind-ebene.ts der Web-App): gemessen als Zeichen an den Stationen, die Prognose als Pfeile. Die Fläche
// der Böen zeichnet wetter.dart. Pfeile zeigen, wohin der Wind weht; Texte nennen, woher er kommt.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' show LatLng;

import 'util.dart';
import 'wasser_regeln.dart' show windText;
import 'wetter_stand.dart';
import 'wind_regeln.dart';

const _rand = Color(0xFF111111), _dunkel = Color(0xFF16222E), _hell = Color(0xCCFFFFFF);

/// Zeichen einer Station: Böen in km/h, die Spitze zeigt, wohin der Wind weht. [drehung] der Karte in Grad.
class Windzeichen extends StatelessWidget {
  const Windzeichen(this.boeen, this.richtung, this.farbe, {super.key, this.drehung = 0});
  static const groesse = 44.0;
  final double boeen, drehung;
  final double? richtung;
  final Color farbe;

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: const Size.square(groesse),
      painter: _Zeichen(farbe, switch (richtung) { final r? => (r + 180 + drehung) * math.pi / 180, _ => null }),
      child: SizedBox.square(
          dimension: groesse,
          child: Center(
              child: m.Text('${kmh(boeen)}', textScaler: TextScaler.noScaling, maxLines: 1, style: TextStyle(fontSize: 12.5, height: 1, fontWeight: FontWeight.bold, color: fgOn(farbe))))));
}

class _Zeichen extends CustomPainter {
  const _Zeichen(this.farbe, this.winkel);
  final Color farbe;
  final double? winkel;

  @override
  void paint(Canvas canvas, Size size) {
    final innen = Paint()..color = farbe, rand = _linie(_rand, 1.4);
    canvas.translate(size.width / 2, size.height / 2);
    if (winkel case final w?) {
      final spitze = Path()..addPolygon(const [Offset(0, -21.2), Offset(10, -6), Offset(-10, -6)], true);
      canvas
        ..save()
        ..rotate(w)
        ..drawPath(spitze, innen)
        ..drawPath(spitze, rand)
        ..restore();
    }
    canvas
      ..drawCircle(Offset.zero, 12, innen)
      ..drawCircle(Offset.zero, 12, rand);
  }

  @override
  bool shouldRepaint(_Zeichen alt) => alt.farbe != farbe || alt.winkel != winkel;
}

Paint _linie(Color farbe, double breite) => Paint()
  ..style = PaintingStyle.stroke
  ..color = farbe
  ..strokeWidth = breite
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

/// Stationen; [tippen] null: Die Karte braucht den Tipp selbst, z. B. beim Messen
class Windstationen extends StatelessWidget {
  const Windstationen(this.bild, this.stufen, {super.key, this.tippen});
  final Windbild bild;
  final List<J> stufen;
  final void Function(J station, String? zeit)? tippen;

  @override
  Widget build(BuildContext context) {
    final karte = MapCamera.of(context), punkte = <Windpunkt<(J, LatLng)>>[];
    for (final s in bild.stationen) {
      final lat = jd(s['breite']), lon = jd(s['laenge']), boeen = jd(s['boeen']);
      if (lat == null || lon == null || boeen == null) continue;
      final ort = LatLng(lat, lon), p = karte.projectAtZoom(ort);
      punkte.add((x: p.dx, y: p.dy, boeen: boeen, was: (s, ort)));
    }
    return IgnorePointer(
        ignoring: tippen == null,
        child: MarkerLayer(rotate: true, markers: [
          // Der stärkste Wind liegt zuoberst
          for (final (:boeen, was: (s, ort), x: _, y: _) in ausgeduennt(punkte).reversed)
            Marker(
                key: ValueKey('wind-${s['id']}'),
                point: ort,
                width: Windzeichen.groesse,
                height: Windzeichen.groesse,
                child: Semantics(
                    label: '${js(s['name'])}, ${windText(boeen)}',
                    button: true,
                    excludeSemantics: true,
                    onTap: tippen == null ? null : () => tippen!(s, bild.zeit),
                    child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: tippen == null ? null : () => tippen!(s, bild.zeit),
                        child: Windzeichen(boeen, jd(s['richtung']), hexColor(windfarbe(stufen, boeen)), drehung: karte.rotation)))),
        ]));
  }
}

/// Pfeile der Prognose: dunkel über der Fläche, sonst in der Farbe der Böen
class Windpfeile extends StatelessWidget {
  const Windpfeile(this.feld, this.stufen, {super.key, required this.farbig});
  final Windfeld feld;
  final List<J> stufen;
  final bool farbig;

  @override
  Widget build(BuildContext context) => MobileLayerTransformer(child: CustomPaint(size: Size.infinite, painter: _Pfeile(feld, stufen, farbig, MapCamera.of(context))));
}

/// Stellen der Pfeile im sichtbaren Ausschnitt [sicht], beides in Bildpunkten der Weltkarte beim Zoom der Karte; sie hängen am Raster, damit
/// sie beim Verschieben stehen bleiben.
Iterable<(Offset, ({double boeen, double richtung}))> pfeilstellen(Windfeld f, Offset nw, Offset so, Rect sicht) sync* {
  final breite = (so.dx - nw.dx) / f.spalten, hoehe = (so.dy - nw.dy) / f.zeilen;
  if (!(breite > 0 && hoehe > 0)) return;
  final schritt = pfeilschritt(breite);
  double ab(double sichtbar, double rand, double zelle) => math.max(0, ((sichtbar - rand) / zelle - .5) / schritt).ceil() * schritt;
  for (var z = ab(sicht.top, nw.dy, hoehe); z < f.zeilen && nw.dy + (z + .5) * hoehe <= sicht.bottom; z += schritt) {
    for (var s = ab(sicht.left, nw.dx, breite); s < f.spalten && nw.dx + (s + .5) * breite <= sicht.right; s += schritt) {
      if (f.an(s, z) case final w?) yield (Offset(nw.dx + (s + .5) * breite, nw.dy + (z + .5) * hoehe), w);
    }
  }
}

class _Pfeile extends CustomPainter {
  const _Pfeile(this.feld, this.stufen, this.farbig, this.karte);
  final Windfeld feld;
  final List<J> stufen;
  final bool farbig;
  final MapCamera karte;

  static final _form = Path()
    ..moveTo(0, 11)
    ..lineTo(0, -9)
    ..moveTo(-6.5, -2.5)
    ..lineTo(0, -9.5)
    ..lineTo(6.5, -2.5);

  @override
  void paint(Canvas canvas, Size size) {
    double? g(String k) => jd(feld.grenzen[k]);
    final nord = g('nord'), west = g('west'), sued = g('sued'), ost = g('ost');
    if (nord == null || west == null || sued == null || ost == null) return;
    final unten = _linie(farbig ? _rand : _hell, farbig ? 6 : 5), oben = _linie(_dunkel, farbig ? 3.4 : 2.4), ecke = karte.pixelOrigin;
    for (final (p, w) in pfeilstellen(feld, karte.projectAtZoom(LatLng(nord, west)), karte.projectAtZoom(LatLng(sued, ost)), (ecke & size).inflate(14))) {
      if (farbig) oben.color = hexColor(windfarbe(stufen, w.boeen));
      canvas
        ..save()
        ..translate(p.dx - ecke.dx, p.dy - ecke.dy)
        ..rotate((w.richtung + 180) * math.pi / 180)
        ..drawPath(_form, unten)
        ..drawPath(_form, oben)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_Pfeile alt) => alt.feld != feld || alt.farbig != farbig || alt.karte != karte;
}
