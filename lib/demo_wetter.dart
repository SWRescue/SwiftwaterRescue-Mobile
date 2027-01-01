// Erfundenes Wetter für das Demo (Gegenstück zu demo-wetter.ts der Web-App): Regenzellen ziehen von West nach Ost über das Szenario, vor
// ihnen frischt der Wind auf.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:latlong2/latlong.dart' show LatLng;

import 'inc/util.dart' show J;

const _spalten = 180, _zeilen = 130;

/// Ausschnitt um das Szenario in Grad
const _breit = 0.9, _hoch = 0.45;

/// Farbstufen wie auf dem Server
const _stufen = [(0.2, 0xa6d8f5), (1, 0x4ba3e3), (2, 0x1f63c4), (5, 0x2f9e44), (10, 0xf2d21b), (20, 0xf08c00), (40, 0xd6202a), (80, 0x9c27b0)];

/// Untergrenze der Böen in km/h und Farbe wie auf dem Server
const _windstufen = [(0.0, 0xd9ecf5), (20.0, 0xffe98a), (40.0, 0xfdae3f), (60.0, 0xea5a1c), (80.0, 0xb3002d), (100.0, 0x55084f)];

/// Erfundene Stationen: Name, Lage im Ausschnitt und Höhe
const _stationen = [
  ('Demo Mitte', .48, .47, 436),
  ('Demo Hafen', .56, .58, 431),
  ('Demo Nord', .44, .24, 520),
  ('Demo Süd', .53, .8, 465),
  ('Demo West', .26, .5, 610),
  ('Demo Ost', .76, .42, 480),
  ('Demo Gipfel', .68, .72, 1920),
  ('Demo Pass', .3, .78, 1410),
  ('Demo Moos', .63, .3, 445),
  ('Demo Rain', .37, .62, 590),
];
const _windspalten = 45, _windzeilen = 33;

/// Lage zum Start, Grösse (Anteile des Ausschnitts) und stärkster Regen in mm/h; die ersten beiden blitzen
const _zellen = [(x: .1, y: .35, r: .09, s: 48.0), (x: .62, y: .68, r: .07, s: 32.0), (x: .36, y: .2, r: .14, s: 6.0), (x: .85, y: .45, r: .17, s: 4.0)];

const _min = 60000;

/// In dieser Zeit zieht eine Zelle einmal über den Ausschnitt
const _umlauf = 240 * _min;

String _iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
int _ab(int ms, int minuten) => ms - ms % (minuten * _min);
int _windNeuste(DateTime jetzt) => _ab(jetzt.millisecondsSinceEpoch - 4 * _min, 10);
int _radar(DateTime jetzt) => _ab(jetzt.millisecondsSinceEpoch - 2 * _min, 5);

/// Anteil quer über den Ausschnitt, mit Rand, damit Zellen nicht auftauchen
double _zelleX(double x, int t) => (x + t % _umlauf / _umlauf) % 1 * 1.6 - .3;

/// Regenrate in mm/h an einer Stelle des Ausschnitts (0 bis 1 von Nordwesten)
double _regen(double x, double y, int t) {
  final wellen = 1 + .25 * math.sin(x * 41 + y * 23) * math.cos(y * 37 - x * 11);
  var summe = 0.0;
  for (final z in _zellen) {
    final dx = x - _zelleX(z.x, t), dy = (y - z.y) * .7;
    summe += z.s * math.exp(-(dx * dx + dy * dy) / (2 * math.pow(z.r / 2, 2))) * wellen;
  }
  return summe;
}

List<J> _blitze(LatLng o, int t) => [
      for (final z in _zellen.take(2))
        for (final alter in const [0, 10, 20])
          () {
            const h = .03, b = .045;
            final lat = o.latitude + _hoch - z.y * 2 * _hoch, lon = o.longitude - _breit + _zelleX(z.x, t - alter * _min) * 2 * _breit;
            return <String, dynamic>{
              'alter': alter,
              'breite': lat,
              'laenge': lon,
              'ringe': [
                [
                  [lat + h, lon - b],
                  [lat + h, lon + b],
                  [lat - h, lon + b],
                  [lat - h, lon - b],
                ],
              ],
            };
          }(),
    ];

J demoWetterlage(LatLng o, DateTime jetzt) {
  final blitze = _ab(jetzt.millisecondsSinceEpoch - 6 * _min, 5);
  return {
    'regenAn': true,
    'blitzeAn': true,
    'prognoseAn': true,
    'regenZeit': _iso(_radar(jetzt)),
    'blitzeZeit': _iso(blitze),
    'grenzen': _grenzen(o),
    'stufen': [for (final (ab, farbe) in _stufen) {'ab': ab, 'farbe': _hex(farbe)}],
    'blitze': _blitze(o, blitze),
    'laedt': false,
    'windAn': true,
    'windZeit': _iso(_windNeuste(jetzt)),
    'windstufen': [for (final (ab, farbe) in _windstufen) {'ab': ab / 3.6, 'farbe': _hex(farbe)}],
  };
}

String _hex(int farbe) => '#${farbe.toRadixString(16).padLeft(6, '0')}';
J _grenzen(LatLng o) => {'sued': o.latitude - _hoch, 'nord': o.latitude + _hoch, 'west': o.longitude - _breit, 'ost': o.longitude + _breit};

/// Nächste Stunde in Schritten von zehn Minuten ab dem neusten Radarbild
List<int> _schritte(DateTime jetzt) => [for (var m = 10; m <= 60; m += 10) _radar(jetzt) + m * _min];

J demoWetterverlauf(DateTime jetzt, {bool mitWind = false}) {
  final neuste = _radar(jetzt), stand = _ab(jetzt.millisecondsSinceEpoch, 60), berechnet = _schritte(jetzt);
  return {
    'gemessen': [
      for (var t = neuste - 360 * _min; t <= neuste; t += 5 * _min)
        if (neuste - t <= 120 * _min || t % (15 * _min) == 0) _iso(t),
    ],
    'berechnet': [for (final t in berechnet) _iso(t)],
    'prognose': [
      for (var h = 1; h <= 6; h++)
        if (stand + h * 60 * _min > berechnet.last) _iso(stand + h * 60 * _min),
    ],
    'prognoseStand': _iso(stand),
    'laedt': false,
    'windprognose': [if (mitWind) for (var h = 1; h <= 6; h++) _iso(stand + h * 60 * _min)],
    'windprognoseStand': mitWind ? _iso(stand) : null,
  };
}

/// Böen in m/s und Richtung an einer Stelle des Ausschnitts
({double boeen, int richtung}) _wind(double x, double y, int t, [num hoehe = 450]) {
  var boeen = 5 + 2.5 * math.sin(x * 5 + t / (70 * _min)) * math.cos(y * 4) + hoehe / 250;
  for (final z in _zellen.take(2)) {
    final dx = x - _zelleX(z.x, t) - .05, dy = y - z.y;
    boeen += 12 * math.exp(-(dx * dx + dy * dy) / .02);
  }
  return (boeen: (boeen * 10).round() / 10, richtung: (265 + 35 * math.sin(y * 4 + x * 3 + t / (200 * _min))).round());
}

J _station(LatLng o, int i, int t) {
  final (name, x, y, hoehe) = _stationen[i];
  final w = _wind(x, y, t, hoehe);
  return {
    'id': 'D$i',
    'name': name,
    'breite': o.latitude + _hoch - y * 2 * _hoch,
    'laenge': o.longitude - _breit + x * 2 * _breit,
    'hoeheM': hoehe,
    'mittel': (w.boeen * 6).round() / 10,
    'boeen': w.boeen,
    'richtung': w.richtung,
  };
}

/// Wind der Stationen, höchstens zum neusten Stand; ohne Zeit der neuste
J demoWindlage(LatLng o, DateTime jetzt, [DateTime? zeit]) {
  final neuste = _windNeuste(jetzt), t = zeit == null ? neuste : math.min(neuste, _ab(zeit.millisecondsSinceEpoch, 10));
  return {'zeit': _iso(t), 'stationen': [for (var i = 0; i < _stationen.length; i++) _station(o, i, t)]};
}

J demoWindfeld(LatLng o, DateTime zeit, DateTime jetzt) {
  final t = zeit.millisecondsSinceEpoch - 30 * _min;
  final werte = [for (var z = 0; z < _windzeilen; z++) for (var s = 0; s < _windspalten; s++) _wind((s + .5) / _windspalten, (z + .5) / _windzeilen, t)];
  return {
    'zeit': _iso(zeit.millisecondsSinceEpoch),
    'stand': _iso(_ab(jetzt.millisecondsSinceEpoch, 60)),
    'grenzen': _grenzen(o),
    'bildgrenzen': _grenzen(o),
    'spalten': _windspalten,
    'zeilen': _windzeilen,
    'boeen': [for (final w in werte) w.boeen],
    'richtungen': [for (final w in werte) w.richtung],
  };
}

J demoWindAmOrt(LatLng o, DateTime jetzt) {
  final stand = _ab(jetzt.millisecondsSinceEpoch, 60), neuste = _windNeuste(jetzt);
  double rund(double v) => (v * 10).round() / 10;
  return {
    'station': _station(o, 0, neuste),
    'stationDistanzM': 4200,
    'zeit': _iso(neuste),
    'ort': 'Demo',
    'distanzM': 900,
    'prognoseStand': _iso(stand),
    'stunden': [
      for (var h = 1; h <= 6; h++)
        if (_wind(.5, .5, stand + h * 60 * _min - 30 * _min) case final w)
          {'bis': _iso(stand + h * 60 * _min), 'boeen': w.boeen, 'tief': rund(w.boeen * .7), 'hoch': rund(w.boeen * 1.4), 'richtung': w.richtung},
    ],
    'laedt': false,
  };
}

J demoBlitzlage(LatLng o, DateTime zeit) => {'zeit': _iso(zeit.millisecondsSinceEpoch), 'blitze': _blitze(o, zeit.millisecondsSinceEpoch)};

J demoRegenAmOrt(DateTime jetzt) {
  final stand = _ab(jetzt.millisecondsSinceEpoch, 60);
  double rund(double v) => (v * 10).round() / 10;
  double am(int t) => rund(_regen(.5, .5, t));
  return {
    'jetztMmH': am(_radar(jetzt)),
    'radarZeit': _iso(_radar(jetzt)),
    'naechste': [for (final t in _schritte(jetzt)) {'zeit': _iso(t), 'mmH': am(t)}],
    'ort': 'Demo',
    'distanzM': 900,
    'prognoseStand': _iso(stand),
    'stunden': [
      for (var h = 1; h <= 6; h++)
        if (am(stand + h * 60 * _min - 30 * _min) case final mm) {'bis': _iso(stand + h * 60 * _min), 'mm': mm, 'tief': rund(mm * .5), 'hoch': rund(mm * 1.6 + .5)},
    ],
  };
}

/// Regenbild als PNG mit Farbtabelle; Farbe 0 ist durchsichtig
Uint8List demoRegenbild(DateTime zeit) => _flaeche(_stufen, (x, y) => _regen(x, y, zeit.millisecondsSinceEpoch));

/// Böen der Prognosestunde, die zu dieser Zeit endet
Uint8List demoWindbild(DateTime zeit) => _flaeche(_windstufen, (x, y) => _wind(x, y, zeit.millisecondsSinceEpoch - 30 * _min).boeen * 3.6);

Uint8List _flaeche(List<(num, int)> stufen, double Function(double x, double y) wert) {
  final roh = BytesBuilder();
  for (var y = 0; y < _zeilen; y++) {
    roh.addByte(0); // Zeile ohne Filter
    for (var x = 0; x < _spalten; x++) {
      final w = wert(x / _spalten, y / _zeilen);
      roh.addByte(stufen.lastIndexWhere((s) => w >= s.$1) + 1);
    }
  }
  final kopf = ByteData(13)
    ..setUint32(0, _spalten)
    ..setUint32(4, _zeilen)
    ..setUint8(8, 8) // Bit je Punkt
    ..setUint8(9, 3); // Farbtabelle
  final aus = BytesBuilder()..add(const [137, 80, 78, 71, 13, 10, 26, 10]);
  void teil(String name, List<int> inhalt) {
    final d = [...name.codeUnits, ...inhalt];
    aus
      ..add(_u32(inhalt.length))
      ..add(d)
      ..add(_u32(_crc(d)));
  }

  teil('IHDR', kopf.buffer.asUint8List());
  teil('PLTE', [0, 0, 0, for (final (_, f) in stufen) ...[f >> 16 & 255, f >> 8 & 255, f & 255]]);
  teil('tRNS', const [0]);
  teil('IDAT', zlib.encode(roh.takeBytes()));
  teil('IEND', const []);
  return aus.takeBytes();
}

Uint8List _u32(int v) => (ByteData(4)..setUint32(0, v)).buffer.asUint8List();

int _crc(List<int> d) {
  var c = 0xffffffff;
  for (final b in d) {
    c ^= b;
    for (var i = 0; i < 8; i++) {
      c = c & 1 == 1 ? 0xedb88320 ^ c >> 1 : c >> 1;
    }
  }
  return c ^ 0xffffffff;
}
