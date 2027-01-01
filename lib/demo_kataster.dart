// Gefahrenkataster im Demo (SWRescue/SwiftwaterRescue#402), gleich abgeleitet wie im Demo der Web-App: Gefahrenstellen des Konzepts als
// Gefahr, Einwasserstellen als Zugang, beurteilt nach dem Abfluss der ersten Station. Vorschläge bleiben auf dem Gerät.
part of 'demo.dart';

/// Abfluss in einer runden Stufe
num _stufeRund(double q) => q >= 20 ? (q / 5).round() * 5 : (q * 10).round() / 10;

_J? _demoStelle(List<_J> hydro, String gruppe, String art) {
  final h = hydro.where((x) => x['flow'] is num).firstOrNull;
  if (h == null) return null;
  final q = (h['flow'] as num).toDouble();
  final stufen = gruppe == 'Gefahr' ? [(.3, 'Gefaehrlich'), (.8, 'Lebensgefaehrlich')] : [(0.0, 'Benutzbar'), (1.3, 'Schwierig'), (2.0, 'NichtBenutzbar')];
  return {
    'gruppe': gruppe, 'art': art, 'abschnitt': h['water'], 'ufer': null, 'beurteilung': null, 'stationId': h['id'], 'messgroesse': 'Abfluss', //
    'stufen': [for (final (f, b) in stufen) {'ab': _stufeRund(q * f), 'beurteilung': b}],
    'kontrolliert': DateTime.now().subtract(const Duration(days: 40)).toIso8601String().substring(0, 10),
    'messwert': {'wert': q, 'zeit': null, 'geschaetzt': false}, // Zeit erst beim Abruf, damit der Wert aktuell bleibt
    'fotos': const <_J>[],
  };
}

/// Standorte des Szenarios mit Angaben des Katasters und den Gefahrenstellen seines Konzepts
List<_J> _szKataster(Szenario z, List<_J> orte, List<_J> hydro) {
  final gefahren = <_J>[];
  for (final x in ((z.d['konzept'] as Map?)?['elemente'] as List? ?? const []).cast<_J>()) {
    final name = '${x['name'] ?? ''}', punkte = (x['punkte'] as List?)?.cast<List>();
    if (!name.startsWith('Gefahrenstelle ') || punkte == null || punkte.isEmpty) continue;
    final stelle = _demoStelle(hydro, 'Gefahr', RegExp('wehr|schwelle', caseSensitive: false).hasMatch(name) ? 'wehr' : 'andere');
    if (stelle == null) continue;
    double mitte(int n) => punkte.fold<double>(0, (s, p) => s + (p[n] as num)) / punkte.length;
    gefahren.add({
      'id': orte.length + gefahren.length + 1, 'plan_id': null, 'cat_id': 1, 'name': name.substring('Gefahrenstelle '.length), 'descr': '', 'abbr': null, 'pic': 'gefahr', //
      'color': '#8a4b08', 'lat': mitte(0), 'lon': mitte(1), 'pts': null, 'line': 0, 'active': 1, 'sort': null, 'stelle': stelle,
    });
  }
  return [
    for (final o in orte)
      if (o['pic'] == 'einstieg') {...o, 'stelle': ?_demoStelle(hydro, 'Zugang', 'einstieg')} else o,
    ...gefahren,
  ];
}

extension DemoKataster on Demo {
  /// Standorte mit aktuellem Messwert an den erfundenen Stellen; Angaben einer echten Organisation bleiben, wie sie sind
  List<_J> _orteOut() {
    final zeit = DateTime.now().subtract(const Duration(minutes: 4)).toUtc().toIso8601String();
    return [
      for (final o in _ps)
        if (o['stelle'] case final Map x when x['messwert'] is Map && x['messwert']['zeit'] == null)
          {...o, 'stelle': {...x.cast<String, dynamic>(), 'messwert': {...(x['messwert'] as Map).cast<String, dynamic>(), 'zeit': zeit}}}
        else
          o,
    ];
  }

  /// Eigene Fotos mit Standort merken, wenn der Einsatz endet
  void _katasterFotosMerken(_Inc i) => _katFotos.addAll([
    for (final p in i.photos)
      if (p['uid'] == _meId && p['lat'] != null && p['lon'] != null)
        {
          'einsatzId': '${i.id}', 'fotoId': '${p['id']}', 'aufnahme': DateTime.fromMillisecondsSinceEpoch((p['at'] as int) * 1000, isUtc: true).toIso8601String(), //
          'lat': p['lat'], 'lon': p['lon'], 'meldung': i.message, 'bemerkung': p['note'],
        },
  ]);

  _J _vorschlagen(_J b) {
    final v = {
      'id': neueKennung(), 'name': _s(b['name']).trim(), 'gruppe': b['gruppe'], 'art': b['art'], 'breite': b['breite'], 'laenge': b['laenge'], //
      'vorgeschlagen': DateTime.now().toUtc().toIso8601String(), 'zustand': 'Vorgeschlagen', 'grund': null,
    };
    _vorschlaege.insert(0, v);
    return v;
  }
}
