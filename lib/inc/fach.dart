// Fachkarten von geo.admin.ch über der Grundkarte (Gewässer, Schutzgebiete, Luftraum): Liste vom Server (overlays in me und
// incident/state), von der Organisation eingeschränkt; eingeblendet werden nur die auf diesem Gerät gewählten. Antippen fragt
// die Angaben an dieser Stelle direkt bei geo.admin.ch ab (ohne Anmeldung, mit dem aktuellen Jahr, sonst liefern Ebenen mit
// Zeitreihe wie die Gemeinden einen alten Stand).

import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import 'package:latlong2/latlong.dart';

import 'util.dart';

/// Gruppen in der Reihenfolge des Fensters «Ansicht», mit Überschrift (deutscher Text = Schlüssel der Übersetzung)
const fachGruppen = [
  ('gewaesser', 'Gewässer und Gefahrenstellen'),
  ('schutz', 'Schutzgebiete'),
  ('luft', 'Luftraum, Grenzen und Gelände'),
];

/// Bezeichnungen der Felder im Infoblatt
const fachFelder = {
  'typ': 'Typ',
  'material': 'Werkstoff',
  'hoehe': 'Höhe',
  'bemerkung': 'Bemerkung',
  'name': 'Name',
  'zweck': 'Zweck',
  'kanton': 'Kanton',
  'nummer': 'Nummer',
  'objekt': 'Objekt-Nr.',
  'schutz': 'Schutz',
  'einschraenkung': 'Einschränkung',
  'hinweis': 'Hinweis',
  'bewilligung': 'Bewilligung',
  'telefon': 'Telefon',
  'gemeinde': 'Gemeinde',
};

/// Rückfall der Abdeckung: Schweiz und Liechtenstein mit Rand
final fachSchweiz = LatLngBounds(const LatLng(45.7, 5.8), const LatLng(47.9, 10.6));

const fachAbfrage = 'https://api3.geo.admin.ch/rest/services/api/MapServer/identify';
const _geoSprachen = ['de', 'fr', 'it', 'en'];

String fachSprache(String l) => _geoSprachen.contains(l) ? l : 'de';

/// Deckkraft in Prozent, 20 bis 100
int fachDeckkraft(num? v) => v == null || !v.isFinite ? 75 : v.round().clamp(20, 100);

class FachFeld {
  const FachFeld(this.attr, this.label, this.faktor, this.einheit);
  final String attr, label, einheit;
  final double faktor;
}

class FachEbene {
  const FachEbene(this.k, this.name, this.gruppe, this.url, this.attr, this.nat, this.deck, this.abfragbar, this.legende, this.felder, this.raum);
  final String k, name, gruppe, url, attr, legende;
  final int nat;
  final double deck;
  final bool abfragbar;
  final List<FachFeld> felder;

  /// Kacheln nur hier (Abdeckung vom Server)
  final LatLngBounds raum;

  /// Aus `fachebenen` der Lageeinstellungen; nur Kacheln von geo.admin.ch (https), sonst null
  static FachEbene? of(J j) {
    final k = js(j['schluessel']), url = js(j['url']);
    if (k.isEmpty || !url.startsWith('https://wmts.geo.admin.ch/')) return null;
    final g = js(j['gruppe']);
    return FachEbene(
      k,
      js(j['name']).isEmpty ? k : js(j['name']),
      g.isEmpty ? 'luft' : g,
      url,
      js(j['quellenangabe']),
      ji(j['nativZoom']) ?? 18,
      (jd(j['deckkraft']) ?? 1).clamp(0.05, 1).toDouble(),
      jb(j['abfragbar']),
      js(j['legende']),
      [
        for (final f in jl(j['felder']))
          if (js(f['attribut']).isNotEmpty) FachFeld(js(f['attribut']), js(f['bezeichnung']), jd(f['faktor']) ?? 1, js(f['einheit'])),
      ],
      _raum(j['abdeckung']),
    );
  }

  static LatLngBounds _raum(dynamic a) {
    final z = a is List && a.length == 4 ? a.map(jd).toList() : const <double?>[];
    if (z.length != 4 || z.contains(null)) return fachSchweiz;
    return LatLngBounds(LatLng(z[0]!, z[1]!), LatLng(z[2]!, z[3]!));
  }

  /// Legendenbild in der Sprache; nur von geo.admin.ch
  String? legendeIn(String l) {
    final u = legende.replaceAll('{lang}', fachSprache(l));
    return u.startsWith('https://api3.geo.admin.ch/') ? u : null;
  }
}

/// Liste vom Server lesen (ungültige Einträge fallen weg, jede Kennung einmal)
List<FachEbene> fachListe(dynamic v) {
  final seen = <String>{};
  return jl(v).map(FachEbene.of).whereType<FachEbene>().where((e) => seen.add(e.k)).toList();
}

/// Adresse der Abfrage an einem Punkt für die abfragbaren unter den eingeblendeten Ebenen; null, wenn keine
Uri? fachUri(List<FachEbene> sichtbar, double lat, double lon, ({double w, double s, double e, double n}) aus, ({double x, double y}) px, String lang, int jahr) {
  final q = sichtbar.where((e) => e.abfragbar).toList();
  if (q.isEmpty) return null;
  String f(double v) => v.toStringAsFixed(6);
  return Uri.parse(fachAbfrage).replace(queryParameters: {
    'geometry': '${f(lon)},${f(lat)}',
    'geometryType': 'esriGeometryPoint',
    'sr': '4326',
    'layers': 'all:${q.map((e) => e.k).join(',')}',
    'mapExtent': [aus.w, aus.s, aus.e, aus.n].map(f).join(','),
    'imageDisplay': '${px.x.round()},${px.y.round()},96',
    'tolerance': '10',
    'returnGeometry': 'false',
    'lang': fachSprache(lang),
    'timeInstant': '$jahr',
  });
}

String _zahl(double z) => z == z.roundToDouble() ? z.toStringAsFixed(0) : '$z';

/// Wert eines Felds als Text: Sprache im Attribut, Rückfall Deutsch, Zahlen umgerechnet; leer, wenn nichts Sinnvolles
String fachWert(J attr, FachFeld f, String lang) {
  var w = attr[f.attr.replaceAll('{lang}', fachSprache(lang))];
  if ((w == null || w == '') && f.attr.contains('{lang}')) w = attr[f.attr.replaceAll('{lang}', 'de')];
  if (w == null) return '';
  if (w is num) {
    final z = (w * f.faktor * 100).round() / 100;
    if (f.einheit.isNotEmpty && z == 0) return '';
    return f.einheit.isEmpty ? _zahl(z) : '${_zahl(z)} ${f.einheit}';
  }
  final t = '$w'.trim();
  return t.length > 300 ? '${t.substring(0, 300)}…' : t;
}

/// Treffer der Antwort: nur Ebenen der Liste, ohne Doppel, höchstens fünf; je Treffer Ebene und Zeilen (Bezeichnung, Wert)
List<(FachEbene, List<(String, String)>)> fachTreffer(dynamic antwort, List<FachEbene> ebenen, String lang) {
  final res = antwort is Map ? antwort['results'] : null;
  if (res is! List) return [];
  final nach = {for (final e in ebenen) e.k: e};
  final out = <(FachEbene, List<(String, String)>)>[], seen = <String>{};
  for (final r in jl(res)) {
    final e = nach[js(r['layerBodId'])], a = r['attributes'] ?? r['properties'];
    if (e == null || a is! Map) continue;
    final z = [
      for (final f in e.felder) (f.label, fachWert(jm(a), f, lang)),
    ].where((x) => x.$2.isNotEmpty).toList();
    if (z.isEmpty || !seen.add('${e.k}${z.map((x) => '${x.$1}=${x.$2}').join('|')}')) continue;
    out.add((e, z));
    if (out.length >= 5) break;
  }
  return out;
}
