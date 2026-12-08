// Bewegungssensor für die Totmann-Funktion (Issue #242). Der Server erkennt Stillstand an den Standorten (api/dman.php); bewegt sich das Gerät
// spürbar (Beschleunigung ohne Schwerkraft über _limit), meldet incident/location zusätzlich mv=1, und die Überwachung beginnt neu, auch wenn
// sich der Standort kaum ändert (z. B. Posten am Ufer, der arbeitet). Der Sensor läuft nur, solange das Konto überwacht wird (want) – in der
// Einsatz-App (IncStore.dmMotion) bzw. unter Android im Vordergrunddienst (track.dart, accState dm_mv). Läuft in jedem Isolat für sich.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

class Motion {
  static const _limit = 1.5; // m/s² ohne Schwerkraft: Gehen und Hantieren ja, Zittern in der Hand nein
  static StreamSubscription<UserAccelerometerEvent>? _sub;
  static bool _moved = false;

  /// Sensor ein- oder ausschalten
  static void want(bool on) {
    if (on == (_sub != null)) return;
    if (!on) {
      _sub?.cancel();
      _sub = null;
      _moved = false;
      return;
    }
    try {
      _sub = userAccelerometerEventStream(samplingPeriod: SensorInterval.normalInterval).listen((e) {
        if (math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z) > _limit) _moved = true;
      }, onError: (Object x) {
        debugPrint('Bewegungssensor $x');
        _sub?.cancel();
        _sub = null;
      }, cancelOnError: true);
    } catch (x) {
      debugPrint('Bewegungssensor $x'); // Gerät ohne Sensor
      _sub = null;
    }
  }

  /// seit dem letzten Aufruf bewegt? (setzt zurück)
  static bool take() {
    final m = _moved;
    _moved = false;
    return m;
  }
}
