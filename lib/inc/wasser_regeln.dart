// Sicherungsdienst am Wasser: Funktionen, Wind und Messungen, laufende Zählung und Räumung «Teilnehmende ans Ufer». Regeln ohne
// Oberfläche, gleich wie in der Web-App. Gespeichert und gesendet wird immer in SI (m/s, m), umgerechnet nur für Anzeige und Eingabe.
import 'dart:math' as math;

import 'package:flutter/material.dart' show Color;

import '../i18n.dart' show tr;
import 'dienst_regeln.dart';
import 'util.dart';

// ---------- Funktionen ----------

/// Schaltbare Funktionen eines Dienstes. Notruf, Ernstfall und die Suche im Ernstfall gehören nicht dazu, sie sind immer an.
const dFunktionen = {
  'zonen': 'Posten auf dem Wasser und Zonen',
  'strecke': 'Strecke, Ziel und Fahrrinne',
  'pegel': 'Pegel und Abfluss',
  'wetter': 'Wind und Wetter',
  'messung': 'Messungen von Hand',
  'zaehlung': 'Laufende Zählung',
  'raeumung': 'Räumung «Teilnehmende ans Ufer»',
  'ausstieg': 'Ausstiegsstellen',
  'betrieb': 'Betriebszustand',
};

/// Funktionen, die es an diesem Gewässer gibt
List<String> dFunktionenFuer(J? d) => [for (final f in dFunktionen.keys) if (f != 'pegel' || d?['gew'] != 'see') f];

/// Ob eine Funktion gilt; Ausgeschaltetes erscheint nirgends
bool dAn(J? d, String f) => d != null && (d['fkt'] is! List ? const ['pegel', 'wetter', 'betrieb'] : d['fkt'] as List).contains(f) && dFunktionenFuer(d).contains(f);

bool dSee(J? d) => d?['gew'] == 'see';

/// Beim Fest am Wasser gibt es keine Strecke und nichts zu zählen; im Vordergrund stehen die Hilfeleistungen
bool dFest(J? d) => js(d?['vorgabe']).startsWith('fest');

// ---------- Wind und Messungen ----------

const windEinheiten = {'kmh': 'km/h', 'kn': 'kn', 'ms': 'm/s'};

/// Ein Knoten sind 1852 Meter in der Stunde
double _windFaktor(String? e) => switch (e) { 'kn' => 3600 / 1852, 'ms' => 1, _ => 3.6 };
String windKuerzel(String? e) => windEinheiten[e] ?? 'km/h';

double _rund1(double v) => (v * 10).round() / 10;
String _kurz(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

/// «38 km/h», gerundet; in m/s mit einer Stelle
String windText(num? ms, [String? einheit]) {
  if (ms == null) return '–';
  final w = ms * _windFaktor(einheit);
  return '${einheit == 'ms' ? _kurz(_rund1(w)) : w.round()} ${windKuerzel(einheit)}';
}

/// Gespeicherter Wert, wie ihn Feld und Verlauf zeigen
double? alsEingabe(String art, num? wert, [String? einheit]) => wert == null
    ? null
    : switch (art) {
        'boeen' || 'mittelwind' => _rund1(wert * _windFaktor(einheit)),
        'wellen' => (wert * 100).roundToDouble(),
        _ => wert.toDouble(),
      };

/// Eingabe in SI; leer oder keine Zahl ergibt null, Komma und Punkt gelten beide
double? ausEingabe(String art, String text, [String? einheit]) {
  final w = double.tryParse(text.trim().replaceAll(',', '.'));
  if (w == null) return null;
  return switch (art) { 'boeen' || 'mittelwind' => w / _windFaktor(einheit), 'wellen' => w / 100, _ => w };
}

/// Acht Himmelsrichtungen ab Norden, je mit 45 Grad Abstand
const windrosen = ['N', 'NO', 'O', 'SO', 'S', 'SW', 'W', 'NW'];
/// Das Wörterbuch kennt «Wind: O», weil es einzelne Buchstaben allein nicht übersetzt.
String windrose(num grad) => tr('Wind: ${windrosen[(grad % 360 / 45).round() % 8]}').split(':').last.trim();

/// Wahl für die Wellenhöhe; gespeichert wird die Untergrenze, damit «20–40 cm» ab 20 cm meldet
const wellenStufen = [(0.0, 'glatt'), (.2, '20–40 cm'), (.4, 'über 40 cm')];

const leuchteName = ['aus', 'Starkwind', 'Sturm'];

/// Was man sieht, damit niemand die Stufe raten muss
const leuchteBlitz = ['aus', 'blinkt langsam (rund 40/min): Starkwind', 'blinkt schnell (rund 90/min): Sturm'];
String leuchteText(num? l) => l == null ? tr('nicht gemeldet') : tr(leuchteName[l.toInt().clamp(0, 2)]);

const zurStrecke = {'quer': 'quer zur Strecke', 'mit': 'mit der Strecke', 'gegen': 'gegen die Strecke'};

/// Stufe eines Grenzwerts: 0 in Ordnung, 1 Achtung, 2 Kritisch
int dStufe(J? d, String art) => ji(jl(jm(d?['gw'] ?? const {})['werte']).where((w) => w['art'] == art).firstOrNull?['st']) ?? 0;

/// Alle Werte einer Messung in einer Zeile
String messungText(J w, String? einheit) => [
      if (w['mittelwind'] != null) 'Ø ${windText(jn(w['mittelwind']), einheit)}',
      if (w['boeen'] != null) '${tr('Böen')} ${windText(jn(w['boeen']), einheit)}',
      if (w['richtung'] != null) windrose(jn(w['richtung'])!),
      if (w['wassertemperatur'] != null) dWert('wassertemperatur', jn(w['wassertemperatur'])),
      if (w['wellen'] != null) '${tr('Wellen')} ${dWert('wellen', jn(w['wellen']))}',
      if (w['sicht'] != null) '${tr('Sicht')} ${_kurz(jd(w['sicht'])!)} m',
      if (w['leuchte'] != null) '${tr('Sturmwarnleuchte')} ${leuchteText(jn(w['leuchte']))}',
    ].join(' · ');

// ---------- Verlauf des Winds ----------

typedef Windpunkt = ({num zeit, double wert, bool boeen, bool hand});
typedef Windbild = ({List<Windpunkt> punkte, num von, num bis, double hoch, double schritt, List<({double wert, bool kritisch})> grenzen});

/// Lücke in der Linie der Station: Danach war der letzte Wert nicht mehr aktuell
const windLuecke = 30 * 60;

/// Verlauf von Mittelwind und Böen seit [beginn] auf einer Achse in der gewählten Einheit; null ohne Werte
Windbild? windbild(J d, num beginn, num jetzt) {
  final e = js(jm(d['wind'] ?? const {})['einheit']), punkte = <Windpunkt>[];
  for (final m in jl(d['mess'])) {
    final w = jm(m['w']), at = jn(m['at']);
    if (at == null) continue;
    for (final art in const ['mittelwind', 'boeen']) {
      final v = alsEingabe(art, jn(w[art]), e);
      if (v != null) punkte.add((zeit: at, wert: v, boeen: art == 'boeen', hand: m['q'] == 'hand'));
    }
  }
  if (punkte.isEmpty) return null;
  punkte.sort((a, b) => a.zeit.compareTo(b.zeit));
  final g = jl(jm(d['gw'] ?? const {})['werte']).where((w) => w['art'] == 'boeen').firstOrNull;
  final grenzen = [
    for (final (k, kritisch) in const [('e', false), ('s', true)])
      if (alsEingabe('boeen', jn(g?[k]), e) case final w?) (wert: w, kritisch: kritisch),
  ];
  final max = [for (final p in punkte) p.wert, for (final x in grenzen) x.wert].reduce(math.max);
  final schritt = const [1.0, 2.0, 5.0, 10.0, 20.0, 50.0].firstWhere((s) => max / s <= 5, orElse: () => 100);
  final von = math.min(beginn, punkte.first.zeit);
  return (punkte: punkte, von: von, bis: math.max(jetzt, von + 3600), hoch: math.max(schritt, (max * 1.05 / schritt).ceil() * schritt), schritt: schritt, grenzen: grenzen);
}

// ---------- Zählung ----------

/// Arten der Zählung: Schlüssel des Servers mit dem Feld im Stand und dem Text
const zaehlArten = {
  'gestartet': ('start', 'Gestartet'),
  'im_ziel': ('ziel', 'Im Ziel'),
  'abgemeldet': ('ab', 'Abgemeldet'),
  'aufgenommen': ('auf', 'Ins Boot genommen'),
  'abgegeben': ('weg', 'Am Ufer abgegeben'),
};

/// Freie Plätze eines Boots nach dem, was es an Bord hat; null ohne Angabe
int? freiePlaetze(J? boot, int aufgenommen, int abgegeben) {
  final p = ji(boot?['plaetze']);
  return p == null ? null : p - aufgenommen + abgegeben;
}

// ---------- Posten auf dem Wasser und Räumung ----------

const zonenLage = {'innen': 'in der Zone', 'aussen': 'ausserhalb der Zone', 'unbekannt': 'Standort unbekannt'};
const bootArt = {'boot': 'Boot', 'begleitung': 'Begleitung'};
const raeumAuftrag = {'start': 'Niemand mehr ins Wasser', 'zone': 'Zone räumen', 'aufnehmen': 'Aufnehmen, was flussabwärts kommt'};

J? dRaeumung(J? d) => d?['raeum'] is Map ? jm(d!['raeum']) : null;

/// Der eigene Auftrag während der Räumung
J? meineRaeumung(J? d) {
  final m = jm(d?['me'] ?? const {})['posten'];
  return m == null ? null : jl(dRaeumung(d)?['posten']).where((p) => p['id'] == m).firstOrNull;
}

/// Zonen, die noch nicht leer gemeldet sind
int nichtLeer(J? d) => jl(dRaeumung(d)?['posten']).where((p) => p['leer'] == null).length;

/// Eigene Farbe der Räumung, immer mit schwarzer Schrift
const raeumGelb = Color(0xFFF9C80E);

/// Schlüssel der Meldung des Geräts, je Dienst einer: Die Räumung ist nie der Rückzugsalarm, darum eine eigene Art. Der Schlüssel des
/// Alarms in der App trägt dazu die Kennung der Räumung, sonst gälte eine zweite am selben Tag als schon gesehen.
const raeumArt = 'raeumung', raeumEndeArt = 'raeumung_ende';
String raeumTag(Object dienst) => '$raeumArt:$dienst';
String raeumEndeTag(Object dienst) => '$raeumEndeArt:$dienst';
bool istRaeum(String tag) => tag.startsWith('$raeumArt:') || tag.startsWith('$raeumEndeArt:');

const raeumTitel = 'Teilnehmende ans Ufer', raeumEndeTitel = 'Räumung beendet', raeumEndeText = '«Teilnehmende ans Ufer» ist beendet.';

/// Laufende Räumung für die eigene Person: Dienst und Kennung; null, wenn keine läuft oder man nicht im Dienst ist
(int, String)? raeumungFuer(J? d) {
  final r = dRaeumung(d), inc = ji(d?['inc']);
  return r == null || inc == null || d!['me'] is! Map ? null : (inc, js(r['id']));
}

/// Text der Meldung nach dem eigenen Auftrag, wortgleich mit dem Push des Servers
String raeumText(J d) {
  final p = meineRaeumung(d), grund = js(dRaeumung(d)?['grund']);
  return switch (js(p?['auf'])) {
    'start' => tr('Niemand mehr ins Wasser. Grund: $grund'),
    'zone' when js(p!['aus']).isNotEmpty && p['aus_m'] != null => tr('Deine Zone räumen, Ausstieg bei ${js(p['aus'])} (${ji(p['aus_m'])} m). Grund: $grund'),
    'zone' => tr('Deine Zone räumen. Grund: $grund'),
    'aufnehmen' => tr('Aufnehmen, was noch kommt. Grund: $grund'),
    _ => tr('Räumung läuft. Grund: $grund'),
  };
}
