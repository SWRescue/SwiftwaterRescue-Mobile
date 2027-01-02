// Sicherungsdienst: Stand in der Form der App, Bezeichnungen und Regeln ohne Oberfläche, gleich wie in der Web-App und im Server.
import 'dart:math';

import 'package:flutter/material.dart' show Color;

import 'funkplan_regeln.dart' show istKanalwechsel;
import 'util.dart';
import 'wasser_regeln.dart' show istRaeum, leuchteText, windText;

/// Farbe und Zeichen je Stand eines Postens: Der Stand ist auch ohne Farbe erkennbar, «unbekannt» sieht nie aus wie besetzt.
const dStandFarbe = {
  'keine_antwort': Color(0xFFC62828),
  'unbesetzt': Color(0xFFC62828),
  'unterbesetzt': Color(0xFFA85F00),
  'ausserhalb': Color(0xFFA85F00),
  'unbekannt': Color(0xFF757575),
  'besetzt': Color(0xFF2E7D32),
  'geraeumt': Color(0xFF5E35B1),
  'reserve': Color(0xFF1565C0),
  'aus': Color(0xFF757575),
};
const dStandZeichen = {'keine_antwort': '!', 'unbesetzt': '✕', 'unterbesetzt': '◐', 'ausserhalb': '↗', 'unbekannt': '?', 'besetzt': '✓', 'geraeumt': '⇤', 'reserve': 'R', 'aus': '–'};
const dStandName = {
  'keine_antwort': 'keine Antwort',
  'unbesetzt': 'unbesetzt',
  'unterbesetzt': 'unterbesetzt',
  'ausserhalb': 'ausserhalb der Zone',
  'unbekannt': 'unbekannt',
  'besetzt': 'besetzt',
  'geraeumt': 'geräumt',
  'reserve': 'Reserve',
  'aus': 'nicht vorgesehen',
};

const dBetriebFarbe = {'offen': Color(0xFF2E7D32), 'eingeschraenkt': Color(0xFFA85F00), 'gesperrt': Color(0xFFC62828)};
const dBetriebName = {'offen': 'Betrieb offen', 'eingeschraenkt': 'Betrieb eingeschränkt', 'gesperrt': 'Betrieb gesperrt'};
const dBetriebSetzen = {'offen': 'Betrieb öffnen', 'eingeschraenkt': 'Betrieb einschränken', 'gesperrt': 'Betrieb sperren'};
const dWertName = {
  'abfluss': 'Abfluss',
  'pegel': 'Pegel',
  'anstieg': 'Anstieg des Pegels',
  'gefahrenstufe': 'Gefahrenstufe',
  'wassertemperatur': 'Wassertemperatur unter',
  'unwetter': 'Unwetterwarnung ab Stufe',
  'boeen': 'Böen',
  'mittelwind': 'Mittelwind',
  'wellen': 'Wellen',
  'sturmwarnleuchte': 'Sturmwarnleuchte',
};

/// Offene Postenkontrolle: Schlüssel des Alarms (je Frage einer) und der Meldung des Geräts (je Dienst eine, damit App, Überwachung und
/// Push dieselbe ersetzen)
const pkArt = 'kontrolle';
String pkTag(int dienst) => 'pk:$dienst';
String pkSchluessel(int dienst, num seit) => 'pk:$dienst:${seit.toInt()}';
bool istPk(String tag) => tag.startsWith('pk:');
String noteSchluessel(String key) => istPk(key) || istRaeum(key) ? key.split(':').take(2).join(':') : (istKanalwechsel(key) ? key.split(':').take(3).join(':') : key);

/// Offene Frage «Alles in Ordnung?» an die eigene Person: Schlüssel des Alarms und Text
(String, String)? pkOffen(Object? dienst) {
  if (dienst is! Map || dienst['me'] is! Map) return null;
  final me = dienst['me'] as Map, seit = jn(me['ko']), id = ji(dienst['inc']);
  return seit == null || id == null ? null : (pkSchluessel(id, seit), 'Alles in Ordnung? ${js(me['name'])}'.trim());
}

/// «3 Kiesbank», bei der Reserve nur der Name
String dPosten(J p) => (ji(p['nr']) ?? 0) == 0 ? js(p['name']) : '${ji(p['nr'])} ${js(p['name'])}';

/// Posten, die Aufmerksamkeit brauchen
int dOffen(J? d) => jl(d?['posten']).where((p) => const {'keine_antwort', 'unbesetzt', 'unterbesetzt', 'ausserhalb', 'unbekannt'}.contains(p['st'])).length;

/// Der neuste laufende Ernstfall
J? dErnstfall(J? d) => jl(d?['ef']).where((e) => jb(e['run'])).firstOrNull;

Set<int> dPersonen(J? ernstfall) => {for (final x in (ernstfall?['people'] as List? ?? const [])) ?ji(x)};

/// Posten, die leer würden, wenn diese Personen zum Ernstfall gehen. Die App zeigt es, entscheiden muss die Leitung.
List<J> dLeerDurch(J d, Set<int> gehen) => [
      for (final p in jl(d['posten']))
        if ((ji(p['nr']) ?? 0) > 0 &&
            jl(p['people']).any((x) => jb(x['da']) && gehen.contains(ji(x['id']))) &&
            !jl(p['people']).any((x) => jb(x['da']) && !gehen.contains(ji(x['id']))) &&
            !jl(p['frei']).any((f) => jb(f['da'])))
          p,
    ];

/// Alle im Dienst mit ihrem Posten, jede Person einmal
List<({int id, String name, String posten})> dKraefte(J d) {
  final alle = <int, ({int id, String name, String posten})>{};
  for (final p in jl(d['posten'])) {
    for (final x in jl(p['people'])) {
      final id = ji(x['id']);
      if (id != null && (!alle.containsKey(id) || jb(x['da']))) alle[id] = (id: id, name: js(x['name']), posten: dPosten(p));
    }
  }
  for (final x in jl(d['people'])) {
    final id = ji(x['id']);
    if (id != null) alle[id] = (id: id, name: js(x['name']), posten: '');
  }
  return alle.values.toList()..sort((a, b) => a.name.compareTo(b.name));
}

/// Nächste Zeilen des Zeitplans ab jetzt
List<J> dNaechste(J d, num jetzt, int anzahl) => jl(d['plan']).where((z) => (jn(z['at']) ?? 0) >= jetzt).take(anzahl).toList();

/// Messwert mit Einheit; [einheit] gilt für den Wind
String dWert(String art, num? w, [String? einheit]) => w == null
    ? '–'
    : switch (art) {
        'abfluss' => '${w.toStringAsFixed(w < 10 ? 2 : 1)} m³/s',
        'pegel' => '${w.toStringAsFixed(2)} m ü. M.',
        'anstieg' => '${w > 0 ? '+' : ''}${w.toStringAsFixed(0)} cm',
        'boeen' || 'mittelwind' => windText(w, einheit),
        'wellen' => '${(w * 100).round()} cm',
        'sturmwarnleuchte' => leuchteText(w),
        'wassertemperatur' => '${w.toStringAsFixed(1)} °C',
        _ => w.toStringAsFixed(0),
      };

/// Kennung vom Gerät (GUID v7), damit eine Wiederholung aus der Warteschlange nichts verdoppelt
String geraeteId([DateTime? t]) {
  final r = Random.secure(), z = (t ?? DateTime.now()).millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
  String h(int n) => [for (var i = 0; i < n; i++) r.nextInt(16).toRadixString(16)].join();
  return '${z.substring(0, 8)}-${z.substring(8)}-7${h(3)}-${'89ab'[r.nextInt(4)]}${h(3)}-${h(12)}';
}
