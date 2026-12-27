// Regeln zu Einsatzstellen und Personenbilanz bei Hochwasser (SWRescue/SwiftwaterRescue#248), ohne Oberfläche; Gegenstück zu
// stellen.ts, personen.ts und stellenkarte.ts der Web-App, damit beide gleich zählen und gleich reihen.
//
// Die Angaben bleiben in der Form des Servers (EinsatzstelleDto usw.): Kennungen sind GUIDs, Zeiten ISO 8601.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import '../neu/ids.dart';
import 'einsatzort_regeln.dart';
import 'util.dart';

const stellenArten = {'personen': 'Personen', 'kontrolle': 'Kontrolle', 'tiere': 'Tiere', 'anderes': 'Anderes'};
const dringlichkeiten = {'sofort': 'sofort', 'dringend': 'dringend', 'normal': 'normal'};
const stellenBedarf = {'tragen': 'tragen', 'kinder': 'Kinder', 'sanitaet': 'Sanität', 'medizingeraet': 'Medizingerät'};
const stellenStand = {'offen': 'offen', 'zugeteilt': 'zugeteilt', 'vor_ort': 'vor Ort', 'erledigt': 'erledigt', 'zurueckgestellt': 'zurückgestellt'};
const verbleibArten = {'sammelstelle': 'Sammelstelle', 'spital': 'Spital', 'angehoerige': 'Angehörige', 'selbst': 'Selbst organisiert'};

/// Weisse Schrift hat auf jeder dieser Farben genug Kontrast; daneben steht immer auch der Text.
const _farben = {'sofort': '#c62828', 'dringend': '#b45309', 'normal': '#1d6fc4'};
const gutFarbe = '#1f7a4a', ruhtFarbe = '#5b6b75';
String dringlichkeitFarbe(String d) => _farben[d] ?? ruhtFarbe;

/// Zeit des Servers in Sekunden, null = keine
num? zeitS(Object? iso) {
  final d = iso is String ? DateTime.tryParse(iso) : null;
  return d == null ? null : d.millisecondsSinceEpoch / 1000;
}

/// Uhrzeit, an einem anderen Tag mit Datum
String zeitText(num? s, num jetzt) {
  if (s == null) return '';
  final a = tsDate(s), b = tsDate(jetzt);
  return a.year == b.year && a.month == b.month && a.day == b.day ? fmtHM(s) : fmtDT(s);
}

/// Kennung eines Kontos oder Auftrags in der Form der App; das Demo verwendet schon Zahlen
int? kennung(Object? v) => v is num ? v.toInt() : Ids.zahl(v as String?);

/// Umgekehrt für den Server
Object? serverId(Object? v) => v == null ? null : Ids.guid(v) ?? v;

LatLng? punktVon(J? x) => llOf(x, 'breite', 'laenge');

List<LatLng> punkteVon(Object? l) => [
      for (final p in (l is List ? l : const []))
        if (p is List && p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

bool stelleLaeuft(J s) => s['stand'] != 'erledigt';

String stellenFarbe(J s) => switch (s['stand']) { 'erledigt' => gutFarbe, 'zurueckgestellt' => ruhtFarbe, _ => dringlichkeitFarbe(js(s['dringlichkeit'])) };

/// Sind dort Personen zu erwarten? «Gemischt» sind Personen und Tiere.
bool mitPersonen(String art) => const {'personen', 'kontrolle', 'gemischt'}.contains(art);

bool _mischbar(String a) => const {'personen', 'tiere', 'gemischt'}.contains(a);

/// Personen und Tiere ergeben zusammen «gemischt», sonst bleibt die bisherige Art.
String artZusammen(String bisher, String neu) => _mischbar(bisher) && _mischbar(neu) && bisher != neu ? 'gemischt' : bisher;

bool hatArt(String gewaehlt, String a) => gewaehlt == a || (gewaehlt == 'gemischt' && (a == 'personen' || a == 'tiere'));

/// «Personen» und «Tiere» lassen sich zusammen wählen, die anderen Arten einzeln; eine Art bleibt immer gewählt.
String artGetippt(String gewaehlt, String a) {
  if (gewaehlt == 'gemischt' && hatArt(gewaehlt, a)) return a == 'tiere' ? 'personen' : 'tiere';
  return _mischbar(a) ? artZusammen(_mischbar(gewaehlt) ? gewaehlt : a, a) : a;
}

/// Wo die Stelle ist, kurz: Adresse, Objekt oder sonst die Koordinaten; anonymisiert «–»
String stellenName(J s, String sys) {
  final p = punktVon(s);
  return [js(s['adresse']), js(s['objekt']), if (p != null) eingabeKoordinaten(p, sys)].firstWhere((x) => x.isNotEmpty, orElse: () => '–');
}

/// «Sofort» ohne Auftrag seit der eingestellten Zeit: hervorheben. Die Dringlichkeit selbst ändert sich nie.
bool stelleDringt(J s, num jetzt) => (zeitS(s['hervorhebenAb']) ?? double.infinity) <= jetzt;

/// Offene Stellen beim Punkt oder an derselben Adresse, nächste zuerst: vielleicht eine doppelte Meldung
List<({J stelle, double meter})> naheStellen(List<J> liste, Ort ort, num meter) {
  if (meter <= 0) return const [];
  final text = ort.adr.trim().toLowerCase();
  final l = <({J stelle, double meter})>[];
  for (final s in liste.where(stelleLaeuft)) {
    final p = punktVon(s), d = p == null || ort.p == null ? null : geoDist(p, ort.p!);
    if ((text.isNotEmpty && js(s['adresse']).trim().toLowerCase() == text) || (d != null && d <= meter)) l.add((stelle: s, meter: d ?? 0));
  }
  return (l..sort((a, b) => a.meter.compareTo(b.meter))).take(3).toList();
}

/// Eigene Stelle, die gerade dran ist: vom übernommenen Auftrag vor einem offenen, in der Reihenfolge des Auftrags
J? meineStelle(List<J> liste, List<J> auftraege) {
  final l = auftraege.where((a) => jb(a['mine']) && (a['st'] == 'open' || a['st'] == 'taken')).toList()..sort((a, b) => (a['st'] == 'taken' ? 0 : 1) - (b['st'] == 'taken' ? 0 : 1));
  for (final a in l) {
    for (final id in (a['sites'] as List? ?? const [])) {
      final s = liste.where((x) => x['id'] == id).firstOrNull;
      if (s != null && stelleLaeuft(s) && s['stand'] != 'zurueckgestellt') return s;
    }
  }
  return null;
}

/// Marken, die sich beim aktuellen Zoom überdecken, zu Gruppen zusammenfassen; die erste führt.
List<List<T>> buendeln<T>(Iterable<T> liste, math.Point<double> Function(T) pixel, double abstand) {
  final gruppen = <(math.Point<double>, List<T>)>[];
  for (final e in liste) {
    final p = pixel(e), g = gruppen.where((q) => (q.$1.x - p.x).abs() < abstand && (q.$1.y - p.y).abs() < abstand / 2).firstOrNull;
    g == null ? gruppen.add((p, [e])) : g.$2.add(e);
  }
  return [for (final g in gruppen) g.$2];
}

/// Mindestabstand der Marken von Einsatzstellen in Pixeln, bevor sie zusammengefasst werden
const stellenAbstand = 62.0;

int _rang(J s) => switch (s['stand']) { 'erledigt' => 9, 'zurueckgestellt' => 8, _ => switch (dringlichkeiten.keys.toList().indexOf(js(s['dringlichkeit']))) { -1 => 3, final i => i } };

/// Gebündelte Stellen je Marke; die dringendste steht vorne und bestimmt den Ort der Marke.
List<List<J>> stellenBuendel(List<J> liste, math.Point<double> Function(LatLng) pixel) {
  final l = liste.where((s) => punktVon(s) != null).toList()
    ..sort((a, b) => _rang(a) != _rang(b) ? _rang(a) - _rang(b) : (ji(a['nummer']) ?? 0) - (ji(b['nummer']) ?? 0));
  return buendeln(l, (s) => pixel(punktVon(s)!), stellenAbstand);
}

/// «E4 · 3» mit den noch offenen Personen, «E4 · ?» ohne, «E4 ✓» wenn erledigt: Die Farbe zählt nie allein.
String stellenMarke(J s) => s['stand'] == 'erledigt' ? '${js(s['kuerzel'])} ✓' : '${js(s['kuerzel'])} · ${offenePersonen(s) ?? '?'}';

/// Marke einer Gruppe: «E4 +2»
String buendelMarke(List<J> g) => g.length == 1 ? stellenMarke(g.first) : '${js(g.first['kuerzel'])} +${g.length - 1}';

// ---------- Personen ----------

/// Personen, die noch zu zählen sind; null = unbekannt
int? offenePersonen(J s) => s['personenstand'] is Map ? ji(jm(s['personenstand'])['offen']) : ji(s['personen']);

/// Tiere, die noch nicht in Sicherheit sind
int offeneTiere(J s) => math.max(0, (ji(s['tiere']) ?? 0) - (ji(jm(s['personenstand'])['tiereSicher']) ?? 0));

/// Termin zum Nachfragen ist erreicht
bool nachfragenFaellig(J s, num jetzt) => (zeitS(jm(s['personenstand'])['nachfrageUm']) ?? double.infinity) <= jetzt;

/// Vorhandene Symbole, die eine Sammelstelle bezeichnen; Treffpunkte zählen dazu.
const _sammelSymbole = {'sz-sstunv', 'sz-betreu', 'sz-patsst', 'sw-ps', 'sw-tp'};

/// Wohin die Personen kommen: Sammelstellen der Karte, danach die festen Arten
typedef Verbleib = ({String art, Object? id, String name});
List<Verbleib> verbleibZiele(List<J> markierungen) {
  final orte = [
    for (final m in markierungen)
      if (_sammelSymbole.contains(m['sym']) && !jb(m['removed'])) (art: 'sammelstelle', id: serverId(m['id']), name: js(m['name'])),
  ];
  return [...orte, for (final a in verbleibArten.keys) if (a != 'sammelstelle' || orte.isEmpty) (art: a, id: null, name: '')];
}

bool gleicherVerbleib(Verbleib? a, J b) => a != null && a.art == b['art'] && a.id == b['sammelstelleId'];

/// Zählungen, die noch auf das Netz warten, gleich mitrechnen: Sonst zählt das Team doppelt oder sucht jemanden als vermisst, der schon
/// draussen ist. Der Server rechnet danach mit denselben Bewegungen.
J mitWartenden(J s, List<J> bewegungen) {
  if (s['personenstand'] is! Map || bewegungen.isEmpty) return s;
  final alt = jm(s['personenstand']);
  final n = {'offen': 0, for (final k in ['sicher', 'bleibt', 'vermisst']) k: ji(alt[k]) ?? 0};
  final verbleib = [for (final v in jl(alt['verbleib'])) {...v, 'anzahl': ji(v['anzahl']) ?? 0}];
  var personen = ji(s['personen']), tiere = ji(alt['tiereSicher']) ?? 0;
  for (final b in bewegungen) {
    final von = js(b['von'] ?? 'offen'), nach = js(b['nach']), anzahl = ji(b['anzahl']) ?? 0;
    final vz = (nach == 'sicher' ? 1 : 0) - (von == 'sicher' ? 1 : 0);
    if (jb(b['tiere'])) {
      tiere += vz * anzahl;
      continue;
    }
    n[von] = (n[von] ?? 0) - anzahl;
    n[nach] = (n[nach] ?? 0) + anzahl;
    if (personen != null) personen = math.max(personen, n['sicher']! + n['bleibt']! + n['vermisst']!);
    if (vz != 0 && b['verbleib'] != null) {
      final w = (art: js(b['verbleib']), id: b['sammelstelleId'], name: '');
      var v = verbleib.where((x) => gleicherVerbleib(w, x)).firstOrNull;
      if (v == null) verbleib.add(v = {'art': w.art, 'sammelstelleId': w.id, 'name': null, 'anzahl': 0});
      v['anzahl'] = (v['anzahl'] as int) + vz * anzahl;
    }
  }
  return {
    ...s,
    'personen': personen,
    'personenstand': {
      ...alt,
      for (final k in ['sicher', 'bleibt', 'vermisst']) k: n[k],
      'tiereSicher': tiere,
      'offen': personen == null ? null : personen - n['sicher']! - n['bleibt']! - n['vermisst']!,
      'verbleib': [for (final v in verbleib) if ((v['anzahl'] as int) > 0) v],
    },
  };
}
