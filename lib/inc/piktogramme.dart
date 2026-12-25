// Piktogramme der Kartensymbole als SVG, gleich gezeichnet wie in der Web-App: Messstation als Wassertropfen in der Farbe der
// Gefahrenstufe, Unwetterwarnung als Warndreieck, Fahrzeug und die wählbaren Piktogramme fester Standorte. Nur feste Texte und
// berechnete Farben, kein Benutzertext.
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Farben der Gefahrenstufen 1 bis 5 für Messstationen; ohne Angabe gilt Stufe 1.
const gefahrenfarben = [Color(0xFF2E7D32), Color(0xFFFAFA7A), Color(0xFFFAC77A), Color(0xFFF67A89), Color(0xFFBA7A7A)];

/// Nummer der Gefahrenstufe 1 bis 5; ohne Angabe 1.
int stufeVon(int? g) => (g ?? 1).clamp(1, 5);

/// Farbe einer Gefahrenstufe.
Color stufenFarbe(int? g) => gefahrenfarben[stufeVon(g) - 1];

/// Ab dieser Stufe ist der Tropfen grösser.
const stufeGross = 4;

double tropfenFaktor(int? g) => stufeVon(g) >= stufeGross ? 1.2 : 1;

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Schriftfarbe mit dem besseren Kontrast auf einer Farbe: dunkel auf hellen Tönen, sonst weiss.
Color kontrastSchrift(Color c) => c.computeLuminance() > 0.179 ? const Color(0xFF1A1A1A) : Colors.white;

const _linie = 'fill="none" stroke-linecap="round" stroke-linejoin="round"';
const _welle = 'q1.9 -2.6 3.75 0 t3.75 0 t3.75 0 t3.75 0';

/// Messstation als Wassertropfen, Spitze unten: Stufe 1 grün mit Wellen, ab Stufe 2 in der Farbe der Stufe mit ihrer Ziffer.
String stationSvg(int? g, {Color rand = Colors.white}) {
  final n = stufeVon(g), farbe = stufenFarbe(n), schrift = _hex(kontrastSchrift(farbe));
  final innen = n == 1
      ? '<path d="M-7.5 -6.5 $_welle M-7.5 -1 $_welle" $_linie stroke="$schrift" stroke-width="1.8"/>'
      : '<text x="0" y="1" text-anchor="middle" font-size="14" font-weight="800" fill="$schrift">$n</text>';
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-15 -19 30 40">'
      '<path d="M0 20 C-11 7 -13 1 -13 -4 A13 13 0 1 1 13 -4 C13 1 11 7 0 20 Z" fill="${_hex(farbe)}" stroke="${_hex(rand)}" stroke-width="2" stroke-linejoin="round"/>'
      '$innen</svg>';
}

/// Unwetterwarnung als Warndreieck in der Farbe der Warnstufe.
String unwetterSvg(Color farbe) {
  final schrift = _hex(kontrastSchrift(farbe));
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-16 -16 32 30">'
      '<path d="M0 -13 L14 11 H-14 Z" fill="${_hex(farbe)}" stroke="#ffffff" stroke-width="2.2" stroke-linejoin="round"/>'
      '<path d="M0 -5 V3" $_linie stroke="$schrift" stroke-width="2.8"/><circle cx="0" cy="7.3" r="1.7" fill="$schrift"/></svg>';
}

/// Fahrzeug-Piktogramm (Ersatz für ein fehlendes Kürzel).
String fahrzeugSvg(Color farbe) {
  final f = _hex(farbe);
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 13">'
      '<path d="M1 9.5 V2.5 a1.5 1.5 0 0 1 1.5 -1.5 H12 l5 3.5 h1 a1 1 0 0 1 1 1 V9.5 Z" fill="$f"/>'
      '<path d="M11.2 2.5 H12 l3 2.2 h-3.8 Z M3 2.5 h3 v2.2 h-3 Z M7.2 2.5 h3 v2.2 h-3 Z" fill="#ffffff"/>'
      '<circle cx="5" cy="10" r="2" fill="#ffffff" stroke="$f" stroke-width="1.5"/><circle cx="15" cy="10" r="2" fill="#ffffff" stroke="$f" stroke-width="1.5"/></svg>';
}

/// Einsatzort: weisses Haus auf violettem Quadrat (SWRescue/SwiftwaterRescue#246).
String einsatzortSvg(Color farbe) => '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-15 -15 30 30">'
    '<rect x="-14" y="-14" width="28" height="28" rx="5" fill="${_hex(farbe)}" stroke="#ffffff" stroke-width="2"/>'
    '<path d="M-10 1 L0 -9 L10 1 M-7 0 V9 H7 V0" $_linie stroke="#ffffff" stroke-width="2.6"/><path d="M-2 9 V3 H2 V9" fill="#ffffff"/></svg>';

/// Wählbare Piktogramme fester Standorte; die Schlüssel legt der Server fest. `{c}` steht für die Zeichenfarbe.
const _standortbild = <String, String>{
  'einstieg': '<path d="M0 -8.5 V1 M-3.5 -2.5 L0 1.5 L3.5 -2.5" $_linie stroke="{c}" stroke-width="2.2"/><path d="M-7.5 6.5 $_welle" $_linie stroke="{c}" stroke-width="1.8"/>',
  'ausstieg': '<path d="M0 2 V-8 M-3.5 -4.5 L0 -8.5 L3.5 -4.5" $_linie stroke="{c}" stroke-width="2.2"/><path d="M-7.5 6.5 $_welle" $_linie stroke="{c}" stroke-width="1.8"/>',
  'sammelplatz':
      '<circle cx="0" cy="0" r="2" fill="{c}"/><path d="M-8 -8 L-4 -4 M-4 -7.5 V-4 H-7.5 M8 -8 L4 -4 M4 -7.5 V-4 H7.5 M-8 8 L-4 4 M-4 7.5 V4 H-7.5 M8 8 L4 4 M4 7.5 V4 H7.5" $_linie stroke="{c}" stroke-width="1.8"/>',
  'kommando': '<path d="M-5 8 V-8" $_linie stroke="{c}" stroke-width="2.2"/><path d="M-5 -8 H7 L4 -4 L7 0 H-5 Z" fill="{c}"/>',
  'boot': '<path d="M-9 1 Q0 9 9 1 Z" fill="{c}"/><path d="M-4 -7 L3 2" $_linie stroke="{c}" stroke-width="2"/>',
  'sanitaet': '<path d="M-2.5 -8 h5 v5.5 h5.5 v5 h-5.5 v5.5 h-5 v-5.5 h-5.5 v-5 h5.5 Z" fill="{c}"/>',
  'landeplatz': '<path d="M-5 -7 V7 M5 -7 V7 M-5 0 H5" $_linie stroke="{c}" stroke-width="2.6"/>',
  'gefahr': '<path d="M0 -8 V2" $_linie stroke="{c}" stroke-width="3"/><circle cx="0" cy="7" r="1.9" fill="{c}"/>',
};

/// Bekannte Schlüssel der Standort-Piktogramme.
List<String> get standortsymbole => _standortbild.keys.toList();

/// SVG eines Standort-Piktogramms in der Zeichenfarbe; unbekannt = null (dann gilt das Kürzel).
String? standortSvg(String? symbol, Color zeichen) {
  final bild = _standortbild[symbol];
  return bild == null ? null : '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-11 -11 22 22">${bild.replaceAll('{c}', _hex(zeichen))}</svg>';
}

/// Bild aus einem der SVG-Texte oben.
Widget svgBild(String svg, {required double width, required double height}) => SvgPicture.string(svg, width: width, height: height);
