// Regeln zur Kontrolle von Gebäuden bei Hochwasser (SWRescue/SwiftwaterRescue#248), ohne Oberfläche; Gegenstück zu kontrolle.ts der
// Web-App: Ergebnis je Wohnung, Stand je Haus, welches Haus als nächstes dran ist.
import 'package:latlong2/latlong.dart';

import 'stellen_regeln.dart';
import 'util.dart';

const gebietsFarbe = '#7b1fa2';

typedef Kontrollergebnis = ({String art, String zeichen, String farbe, String name, String taste});

/// Vom ungünstigsten zum besten, wie auf dem Server
const kontrollergebnisse = <Kontrollergebnis>[
  (art: 'personen', zeichen: '!', farbe: '#c62828', name: 'Personen angetroffen', taste: 'Personen angetroffen …'),
  (art: 'niemand', zeichen: '↻', farbe: '#b45309', name: 'niemand öffnet', taste: 'Niemand öffnet'),
  (art: 'kein_zugang', zeichen: '✕', farbe: '#4a5860', name: 'kein Zugang', taste: 'Kein Zugang'),
  (art: 'bleibt', zeichen: 'B', farbe: '#1d6fc4', name: 'will bleiben', taste: 'Will bleiben …'),
  (art: 'leer', zeichen: '✓', farbe: '#1f7a4a', name: 'leer', taste: 'Leer'),
];
const Kontrollergebnis kontrolleOffen = (art: 'offen', zeichen: '?', farbe: '#5b6b75', name: 'noch nicht kontrolliert', taste: '');
Kontrollergebnis ergebnisVon(Object? stand) => kontrollergebnisse.where((e) => e.art == stand).firstOrNull ?? kontrolleOffen;

int _rang(Object? art) => kontrollergebnisse.indexWhere((e) => e.art == art);

/// Nochmals hin: Niemand hat geöffnet, oder es gab keinen Zugang.
bool nochmalsHin(J h) => h['stand'] == 'niemand' || h['stand'] == 'kein_zugang';
bool nochmalsFaellig(J h, num jetzt) => (zeitS(h['nochmalsUm']) ?? double.infinity) <= jetzt;

String _norm(Object? t) => js(t).trim().toLowerCase();

/// Ergebnis eintragen wie der Server: je Wohnung zählt das neuste, für das Haus das ungünstigste. Schon Eingetragenes ändert nichts.
J mitErgebnis(J h, J a, String zeit) {
  final alle = jl(h['ergebnisse']), vorher = alle.where((e) => _norm(e['zusatz']) == _norm(a['zusatz'])).firstOrNull;
  if (vorher != null && (vorher['id'] == a['id'] || (zeitS(vorher['zeit']) ?? 0) > (zeitS(zeit) ?? 0))) return h;
  final neu = [
    for (final e in alle) if (!identical(e, vorher)) e,
    {
      for (final k in ['id', 'ergebnis', 'zusatz', 'anzahl', 'nochmalsUm', 'bemerkung']) k: a[k],
      'zeit': zeit, 'von': null, 'stelleId': vorher?['stelleId'], //
    },
  ];
  String? grenze(String k, {bool letzte = false}) {
    final l = [for (final e in neu) if (e[k] is String) e[k] as String]..sort((x, y) => (zeitS(x) ?? 0).compareTo(zeitS(y) ?? 0));
    return l.isEmpty ? null : (letzte ? l.last : l.first);
  }

  return {
    ...h,
    'ergebnisse': neu,
    'stand': neu.map((e) => e['ergebnis']).reduce((x, y) => _rang(x) <= _rang(y) ? x : y),
    'kontrolliert': grenze('zeit', letzte: true),
    'nochmalsUm': grenze('nochmalsUm'),
  };
}

/// Von Hand ergänztes Haus, solange es der Server noch nicht liefert
J neuesHaus(Object? gebiet, J a) => {
      'id': a['id'], 'gebietId': gebiet, 'adresse': a['adresse'], 'breite': a['breite'], 'laenge': a['laenge'], 'vonHand': true,
      'stand': null, 'kontrolliert': null, 'nochmalsUm': null, 'ergebnisse': <J>[], //
    };

/// Adressen mit der Hausnummer als Zahl: «Demoweg 2» vor «Demoweg 10»
int adressfolge(J a, J b) {
  String s(J h) => _norm(h['adresse']).replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(8, '0'));
  return s(a).compareTo(s(b));
}

/// Haus, das jetzt dran ist: das nächste noch nicht kontrollierte, danach das nächste fällige «Nochmals hin»
J? naechstesHaus(List<J> haeuser, LatLng? von, num jetzt, [Object? ohne]) {
  J? erstes(Iterable<J> l) {
    final m = [
      for (final h in l)
        if (h['id'] != ohne) (h, von == null || punktVon(h) == null ? double.infinity : geoDist(von, punktVon(h)!)),
    ]..sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : adressfolge(a.$1, b.$1));
    return m.firstOrNull?.$1;
  }

  return erstes(haeuser.where((h) => h['stand'] == null)) ?? erstes(haeuser.where((h) => nochmalsHin(h) && (h['nochmalsUm'] == null || nochmalsFaellig(h, jetzt))));
}

/// Häuser je Ergebnis in der Reihenfolge des Balkens, die noch offenen zuletzt
List<(Kontrollergebnis, int)> kontrollZahlen(List<J> haeuser) =>
    [for (final e in [...kontrollergebnisse.reversed, kontrolleOffen]) (e, haeuser.where((h) => ergebnisVon(h['stand']).art == e.art).length)];

/// «Haus 9 von 10»: das wievielte kontrollierte Haus es ist oder wird
int hausNummer(List<J> haeuser, J? h) {
  final fertig = haeuser.where((x) => x['stand'] != null).toList()..sort((a, b) => (zeitS(a['kontrolliert']) ?? 0).compareTo(zeitS(b['kontrolliert']) ?? 0));
  final i = fertig.indexWhere((x) => x['id'] == h?['id']);
  return i < 0 ? fertig.length + 1 : i + 1;
}

/// Zeichen und Farbe eines Hauses auf der Karte; bei angetroffenen Personen deren Anzahl, grün, sobald alle ihre Stellen erledigt sind
({String zeichen, String farbe}) hausMarke(J h, List<J> stellen) {
  final e = ergebnisVon(h['stand']);
  if (e.art != 'personen') return (zeichen: e.zeichen, farbe: e.farbe);
  final mit = jl(h['ergebnisse']).where((x) => x['ergebnis'] == 'personen');
  final zeichen = mit.every((x) => x['anzahl'] != null) ? '${mit.fold<int>(0, (n, x) => n + ji(x['anzahl'])!)}' : e.zeichen;
  final erledigt = mit.every((x) => stellen.any((s) => s['id'] == x['stelleId'] && !stelleLaeuft(s)));
  return (zeichen: zeichen, farbe: erledigt ? gutFarbe : e.farbe);
}
