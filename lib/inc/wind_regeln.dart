// Regeln zum Wind auf der Karte (Gegenstück zu wind-ebene.ts der Web-App, gleich halten): Farbe nach Böen, Ausdünnen der Stationen und
// Pfeile der Prognose. Geschwindigkeiten in m/s, Richtungen in Grad, aus denen der Wind kommt. Ohne Oberfläche.
import 'dart:math' as math;

import 'util.dart';

/// So weit liegen Stationen mindestens auseinander, sonst bleibt nur die mit dem stärksten Wind (Bildpunkte)
const windAbstand = 46.0;

/// Kleinster Abstand der Pfeile; der grösste ist das Doppelte
const _pfeilabstand = 56.0;

int kmh(num ms) => (ms * 3.6).round();

/// Farbe der Böen (Stufen des Servers, aufsteigend)
String windfarbe(List<J> stufen, num ms) => js(stufen.where((s) => ms >= (jn(s['ab']) ?? 0) - .01).lastOrNull?['farbe'] ?? '#d9ecf5');

/// Station [was] mit ihrer Stelle in Bildpunkten
typedef Windpunkt<T> = ({double x, double y, double boeen, T was});

/// Von nahen Punkten bleibt jener mit dem stärksten Wind: Eine Spitze darf beim Ausdünnen nie verschwinden.
List<Windpunkt<T>> ausgeduennt<T>(Iterable<Windpunkt<T>> punkte, [double abstand = windAbstand]) {
  final bleibt = <Windpunkt<T>>[];
  for (final p in punkte.toList()..sort((a, b) => b.boeen.compareTo(a.boeen))) {
    if (bleibt.every((q) => math.sqrt(math.pow(p.x - q.x, 2) + math.pow(p.y - q.y, 2)) >= abstand)) bleibt.add(p);
  }
  return bleibt;
}

/// Schritt im Raster, damit Pfeile 56 bis 112 Bildpunkte auseinanderliegen; unter 1 liegen welche zwischen den Zellen
double pfeilschritt(double zellbreite) => math.pow(2, (math.log(_pfeilabstand / zellbreite) / math.ln2 - 1e-9).ceil()).toDouble();

/// Prognose einer Stunde im Raster, zeilenweise von Nordwesten
class Windfeld {
  Windfeld(this.spalten, this.zeilen, this.boeen, this.richtungen, this.grenzen, this.bildgrenzen);

  /// null, wenn die Antwort unvollständig ist
  static Windfeld? aus(J j) {
    List<double?> zahlen(String k) => [for (final v in j[k] as List? ?? const []) jd(v)];
    final s = ji(j['spalten']) ?? 0, z = ji(j['zeilen']) ?? 0, b = zahlen('boeen'), r = zahlen('richtungen');
    if (s < 1 || z < 1 || b.length != s * z || r.length != s * z) return null;
    return Windfeld(s, z, b, r, jm(j['grenzen']), jm(j['bildgrenzen']));
  }

  final int spalten, zeilen;
  final List<double?> boeen, richtungen;

  /// Ausdehnung des Rasters bzw. der Farbfläche
  final J grenzen, bildgrenzen;

  /// Böen und Richtung an einer Stelle (Zellmitten sind ganze Zahlen); ohne Werte ringsum null
  ({double boeen, double richtung})? an(double s, double z) {
    final s0 = s.floor(), z0 = z.floor();
    var b = 0.0, ost = 0.0, nord = 0.0;
    for (final (ds, dz) in const [(0, 0), (1, 0), (0, 1), (1, 1)]) {
      final g = (ds == 1 ? s - s0 : 1 - (s - s0)) * (dz == 1 ? z - z0 : 1 - (z - z0));
      if (g < 1e-9) continue;
      final x = s0 + ds, y = z0 + dz;
      if (x < 0 || x >= spalten || y < 0 || y >= zeilen) return null;
      final bo = boeen[y * spalten + x], ri = richtungen[y * spalten + x];
      if (bo == null || ri == null) return null;
      final w = ri * math.pi / 180;
      b += g * bo;
      ost += g * bo * math.sin(w);
      nord += g * bo * math.cos(w);
    }
    if (math.sqrt(ost * ost + nord * nord) < .1) return null;
    return (boeen: b, richtung: (math.atan2(ost, nord) * 180 / math.pi + 360) % 360);
  }
}
