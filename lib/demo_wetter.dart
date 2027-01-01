// Erfundenes Wetter für das Demo (Gegenstück zu demo-wetter.ts der Web-App): Regenzellen ziehen von West nach Ost über das Szenario.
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

/// Lage zum Start, Grösse (Anteile des Ausschnitts) und stärkster Regen in mm/h; die ersten beiden blitzen
const _zellen = [(x: .1, y: .35, r: .09, s: 48.0), (x: .62, y: .68, r: .07, s: 32.0), (x: .36, y: .2, r: .14, s: 6.0), (x: .85, y: .45, r: .17, s: 4.0)];

const _min = 60000;

/// In dieser Zeit zieht eine Zelle einmal über den Ausschnitt
const _umlauf = 240 * _min;

String _iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
int _ab(int ms, int minuten) => ms - ms % (minuten * _min);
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
    'grenzen': {'sued': o.latitude - _hoch, 'nord': o.latitude + _hoch, 'west': o.longitude - _breit, 'ost': o.longitude + _breit},
    'stufen': [for (final (ab, farbe) in _stufen) {'ab': ab, 'farbe': '#${farbe.toRadixString(16).padLeft(6, '0')}'}],
    'blitze': _blitze(o, blitze),
    'laedt': false,
  };
}

/// Nächste Stunde in Schritten von zehn Minuten ab dem neusten Radarbild
List<int> _schritte(DateTime jetzt) => [for (var m = 10; m <= 60; m += 10) _radar(jetzt) + m * _min];

J demoWetterverlauf(DateTime jetzt) {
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
Uint8List demoRegenbild(DateTime zeit) {
  final t = zeit.millisecondsSinceEpoch, roh = BytesBuilder();
  for (var y = 0; y < _zeilen; y++) {
    roh.addByte(0); // Zeile ohne Filter
    for (var x = 0; x < _spalten; x++) {
      final rate = _regen(x / _spalten, y / _zeilen, t);
      roh.addByte(_stufen.lastIndexWhere((s) => rate >= s.$1) + 1);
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
  teil('PLTE', [0, 0, 0, for (final (_, f) in _stufen) ...[f >> 16 & 255, f >> 8 & 255, f & 255]]);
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
