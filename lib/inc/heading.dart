// Richtungskegel am eigenen Standort (Issue #317, im Web selfCone in einsatz/haupt.js): zeigt wie bei Google Maps, wohin das Gerät zeigt.
// Kompass über das Plugin sw_sys (Kanal ch.swiftwaterrescue/heading), ohne Kompass die Bewegungsrichtung des GPS (ab 1 m/s, höchstens 10 s alt).
// Läuft nur, solange die Karte sichtbar ist, der blaue Punkt angezeigt wird und die Kategorie «cone» in «Ansicht» eingeblendet ist.
// Der Kegel ist ein eigener Marker, der mit der Karte dreht; Änderungen gehen über einen ValueNotifier, damit nicht die ganze Karte neu zeichnet.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:sw_sys/sw_sys.dart';

final headingN = ValueNotifier<double?>(null);
StreamSubscription<dynamic>? _sub;
bool _noCompass = false;

/// Beim Peilen («Richtung zeigen») läuft der Kompass auch ohne eingeblendeten Kegel
bool headingNoetig = false;

/// Kompass ein- oder ausschalten (nach dem Zeichnen aufrufen, nicht während build)
void headingWatch(bool on) {
  on = on || headingNoetig;
  if (on == (_sub != null) || (on && _noCompass)) return;
  if (!on) {
    _sub?.cancel();
    _sub = null;
    headingN.value = null;
    return;
  }
  _sub = swHeading.receiveBroadcastStream().listen((v) {
    if (v is num) headingN.value = v.toDouble();
  }, onError: (_) {
    _noCompass = true; // kein Sensor: nur noch die Bewegungsrichtung
    _sub?.cancel();
    _sub = null;
    headingN.value = null;
  });
}

/// Bewegungsrichtung aus dem GPS, wenn kein Kompass da ist
double? gpsHeading(Position? p) {
  if (p == null || p.speed < 1 || p.heading < 0 || p.heading.isNaN) return null;
  if (DateTime.now().difference(p.timestamp).inSeconds > 10) return null;
  return p.heading;
}

/// Kegel als Marker; rotate: false, er dreht also mit der Karte und braucht nur die Richtung ab Nord
Marker coneMarker(LatLng at, Position? dev) => Marker(
    point: at,
    width: 96,
    height: 96,
    child: IgnorePointer(
        child: ValueListenableBuilder<double?>(
            valueListenable: headingN,
            builder: (_, h, _) {
              final d = h ?? gpsHeading(dev);
              if (d == null) return const SizedBox.shrink();
              return Transform.rotate(angle: d * math.pi / 180, child: const CustomPaint(size: Size(96, 96), painter: _ConePainter()));
            })));

class _ConePainter extends CustomPainter {
  const _ConePainter();
  @override
  void paint(Canvas c, Size s) {
    final m = Offset(s.width / 2, s.height / 2), r = s.width / 2 - 2, a = 28 * math.pi / 180;
    final path = Path()
      ..moveTo(m.dx, m.dy)
      ..arcTo(Rect.fromCircle(center: m, radius: r), -math.pi / 2 - a, 2 * a, false)
      ..close();
    c.drawPath(
        path,
        Paint()
          ..shader = RadialGradient(colors: const [Color(0xCC1A73E8), Color(0x001A73E8)]).createShader(Rect.fromCircle(center: m, radius: r)));
  }

  @override
  bool shouldRepaint(covariant CustomPainter o) => false;
}
