// Akkustand des Geräts: geht mit jeder Standortmeldung an den Server (Anzeige für die Einsatzleitung) und steuert die adaptive Ortung
// und Abfrage (ortung.dart). Höchstens einmal pro Minute abgefragt; läuft in jedem Isolat für sich.
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

typedef Akkustand = ({int prozent, bool laedt});

class Akku {
  static final _battery = Battery();
  static Akkustand? _stand;
  static int _zeit = 0;

  /// Aktueller Stand oder null, wenn das Gerät ihn nicht liefert.
  static Future<Akkustand?> stand() async {
    final jetzt = DateTime.now().millisecondsSinceEpoch;
    if (jetzt - _zeit < 60000) return _stand;
    _zeit = jetzt;
    try {
      final p = await _battery.batteryLevel;
      final s = await _battery.batteryState;
      _stand = p >= 0 && p <= 100 ? (prozent: p, laedt: s == BatteryState.charging || s == BatteryState.full) : null;
    } catch (e) {
      debugPrint('Akku $e');
      _stand = null;
    }
    return _stand;
  }

  /// Felder für incident/location: akku (Prozent) und laedt (1/0); leer, wenn unbekannt.
  static Future<Map<String, Object>> felder() async {
    final s = await stand();
    return s == null ? const {} : {'akku': s.prozent, 'laedt': s.laedt ? 1 : 0};
  }
}
