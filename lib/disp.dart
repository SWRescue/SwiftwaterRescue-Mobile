// Nachtmodus und Handschuhbedienung (Issue #310), wie im Web (i18n.js THEME, common.css :root[data-theme=night], index.html :root[data-glove]).
// Persönliche Einstellung je Gerät (SharedPreferences), nicht je Einsatztyp:
// - disp_night: '' = aus, 'on' = immer rot-schwarz, 'sun' = nach Sonnenuntergang am Einsatzort (PLS, sonst eigener Standort, sonst Mitte der Schweiz)
// - disp_glove: grössere Kartenknöpfe, Listenzeilen und Schalter (VisualDensity, normale statt kleine FloatingActionButtons)
// - disp_wake: Bildschirm wach halten, solange ein Einsatz angezeigt wird (Plugin sw_sys «keepOn»: FLAG_KEEP_SCREEN_ON bzw. isIdleTimerDisabled)
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_sys/sw_sys.dart';

class Disp extends ChangeNotifier {
  Disp._();
  static final Disp i = Disp._();

  String night = '';
  bool glove = false, wake = false;
  double _lat = 46.8, _lon = 8.2;
  bool _nightNow = false, _inc = false, _kept = false;
  Timer? _t;

  /// Dichte für Knöpfe, die sonst kompakt sind: Im Handschuhmodus gilt die grosse Dichte des Themes auch dort.
  VisualDensity get kompakt => glove ? gross : VisualDensity.compact;
  static const gross = VisualDensity(horizontal: 3, vertical: 3);

  /// Mindestgrösse einer Tippfläche im Handschuhmodus (56–64 px)
  static const handschuhMin = 56.0;

  /// Nachtmodus gerade aktiv (rot-schwarz, Karte abgedunkelt)
  bool get nightNow => _nightNow;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      night = p.getString('disp_night') ?? '';
      glove = p.getBool('disp_glove') ?? false;
      wake = p.getBool('disp_wake') ?? false;
      final pos = p.getString('disp_sunpos');
      final m = pos == null ? null : RegExp(r'^(-?[\d.]+),(-?[\d.]+)$').firstMatch(pos);
      if (m != null) {
        _lat = double.parse(m.group(1)!);
        _lon = double.parse(m.group(2)!);
      }
    } catch (_) {}
    _t ??= Timer.periodic(const Duration(minutes: 1), (_) => _eval());
    _eval(force: true);
  }

  Future<void> set({String? night, bool? glove, bool? wake}) async {
    final p = await SharedPreferences.getInstance();
    if (night != null) {
      this.night = night;
      await p.setString('disp_night', night);
    }
    if (glove != null) {
      this.glove = glove;
      await p.setBool('disp_glove', glove);
    }
    if (wake != null) {
      this.wake = wake;
      await p.setBool('disp_wake', wake);
    }
    _eval(force: true);
  }

  /// Von der Karte bei jedem Aufbau: ob ein Einsatz angezeigt wird und wo (PLS bzw. eigener Standort). Ruft das Plugin nur bei Änderungen auf.
  void sync({required bool inc, double? lat, double? lon}) {
    _inc = inc;
    if (lat != null && lon != null && lat.isFinite && lon.isFinite) {
      final la = (lat * 10).round() / 10, lo = (lon * 10).round() / 10; // auf 0.1° gerundet, nicht bei jeder Bewegung speichern
      if (la != _lat || lo != _lon) {
        _lat = la;
        _lon = lo;
        SharedPreferences.getInstance().then((p) => p.setString('disp_sunpos', '$la,$lo'));
        _eval();
      }
    }
    _keep();
  }

  void _eval({bool force = false}) {
    final n = night == 'on' || (night == 'sun' && !sunUp(_lat, _lon, DateTime.now()));
    if (n != _nightNow || force) {
      _nightNow = n;
      // nach dem Aufbau melden: sync() wird aus build() der Karte aufgerufen
      WidgetsBinding.instance.addPostFrameCallback((_) => notifyListeners());
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    _keep();
  }

  void _keep() {
    final k = wake && _inc;
    if (k == _kept) return;
    _kept = k;
    swSys.invokeMethod('keepOn', {'on': k}).catchError((_) => null);
  }

  /// Graustufen nach Rot (wie ::before/::after in common.css): Luminanz in den Rotkanal, kaum Grün, kein Blau.
  static const ColorFilter red = ColorFilter.matrix(<double>[
    .2126 * .8, .7152 * .8, .0722 * .8, 0, 0, //
    .2126 * .06, .7152 * .06, .0722 * .06, 0, 0,
    0, 0, 0, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  /// Kacheln der Karte im Nachtmodus zusätzlich abdunkeln (Web: .leaflet-tile-pane{filter:brightness(.55)})
  static const ColorFilter dim = ColorFilter.matrix(<double>[
    .55, 0, 0, 0, 0, //
    0, .55, 0, 0, 0,
    0, 0, .55, 0, 0,
    0, 0, 0, 1, 0,
  ]);
}

/// Sonne über dem Horizont? Vereinfachte Formel der NOAA (wie sunUp in i18n.js), Refraktion −0.833°.
bool sunUp(double lat, double lon, DateTime t) {
  const r = math.pi / 180;
  final n = t.toUtc().millisecondsSinceEpoch / 864e5 - 10957.5;
  final l = 280.46 + .9856474 * n, g = (357.528 + .9856003 * n) * r;
  final lam = (l + 1.915 * math.sin(g) + .02 * math.sin(2 * g)) * r, eps = (23.439 - 4e-7 * n) * r;
  final ra = math.atan2(math.cos(eps) * math.sin(lam), math.cos(lam)), dec = math.asin(math.sin(eps) * math.sin(lam));
  final ha = (280.46061837 + 360.98564736629 * n + lon) * r - ra;
  return math.asin(math.sin(lat * r) * math.sin(dec) + math.cos(lat * r) * math.cos(dec) * math.cos(ha)) / r > -.833;
}
