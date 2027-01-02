// Brücke der nativen App auf die neue API (ADR 0043). Die Oberfläche der App spricht weiter die Routen der
// PHP-Version (Api.call('incident/state') usw.); für Konten auf einem neuen Server beantwortet diese Klasse sie
// über die REST-Endpunkte unter /api/konto und /api/t/{mandant} und rechnet die Antworten in die alte Form um
// (Kennungen als Zahlen über Ids, Zeiten in Sekunden, Feldnamen der PHP-Version). Was die Brücke noch nicht kennt,
// meldet sie als «noch nicht verfügbar»; die Oberfläche zeigt das wie jeden anderen Fehler an.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../api.dart';
import '../fahrten.dart' show fahrzeugKennung;
import '../version.dart' show appVersion;
import 'api.dart';
import '../i18n.dart';
import 'ids.dart';
import 'rangfrage.dart';
import 'sitzung.dart';

part 'bruecke_hochwasser.dart';

typedef J = Map<String, dynamic>;

/// Kennung dieser Installation für die Erreichbarkeit (bleibt bis zur Neuinstallation gleich).
Future<String> geraeteKennung() async {
  if (_kennung != null) return _kennung!;
  final r = Random.secure(), k = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  try {
    final p = SharedPreferencesAsync(), alt = await p.getString('geraet_kennung');
    if (alt != null) return _kennung = alt;
    await p.setString('geraet_kennung', k);
  } catch (_) {
    // ohne Speicher (Tests): Kennung nur für diesen Lauf
  }
  return _kennung = k;
}

String? _kennung;

/// Zeit (ISO 8601) → Unix-Sekunden; null bleibt null.
int? sek(Object? iso) {
  if (iso is! String || iso.isEmpty) return null;
  final d = DateTime.tryParse(iso);
  return d == null ? null : d.millisecondsSinceEpoch ~/ 1000;
}

/// Unix-Sekunden → ISO 8601 (UTC).
String? iso(Object? s) {
  final n = s is num ? s : (s is String ? num.tryParse(s) : null);
  if (n == null) return null;
  return DateTime.fromMillisecondsSinceEpoch((n * 1000).round(), isUtc: true).toIso8601String();
}

double? zahl(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

/// Rückmeldung auf das Aufgebot (Issue #180) in der Form der App: no = «komme nicht», later = «komme später», open = keine Antwort.
const rueckArt = {'absage': 'no', 'spaeter': 'later', 'offen': 'open'};

/// Rückmeldungen aus der Lage (Issue #180) in der Form der App: die eigene (reply), die vorgeschlagene Einrückoption (suggest),
/// die Stufen für «komme später», die Zähler je Einrückoption (mode_counts, Code → Anzahl) und für alle Alarmierten die Zahlen,
/// für die Leitung auch die Namen (replies). [code] übersetzt die Kennung einer Einrückoption in ihren Code.
J rueckmeldungAlt(J lage, String? Function(String?) code) {
  final ich = lage['ich'] as J? ?? const {}, r = lage['rueckmeldungen'] as J?;
  int n(Object? v) => (v as num?)?.toInt() ?? 0;
  return {
    'reply': {
      'kind': rueckArt[ich['rueckmeldung']],
      'at': sek(ich['rueckgemeldet']),
      'comes_at': sek(ich['kommtUm']),
      // antworten kann, wer aufgeboten ist und nicht teilnimmt, solange der Einsatz läuft (der Server liefert dann aufgeboten)
      'can': wahr(ich['aufgeboten']) && !wahr(ich['teilnehmend']),
    },
    'suggest': code(ich['vorschlag'] as String?),
    'later_steps': [for (final m in (lage['spaeterStufen'] as List? ?? const [15, 30, 60])) n(m)]..sort(),
    'later_max': lage['spaeterFreiMax'] == null ? 240 : n(lage['spaeterFreiMax']),
    'mode_counts': {
      for (final o in (lage['einrueckoptionen'] as List? ?? []).cast<J>()) ?code(o['id'] as String?): n(o['anzahl']),
    },
    'replies': r == null
        ? null
        : {
            'alarmed': n(r['aufgeboten']),
            'come': n(r['kommen']),
            'later': n(r['spaeter']),
            'no': n(r['kommenNicht']),
            'open': n(r['offen']),
            'people': [
              for (final p in (r['personen'] as List? ?? []).cast<J>())
                {
                  'user_id': Ids.zahl(p['kontoId'] as String?),
                  'name': p['name'],
                  'kind': rueckArt[p['art']] ?? p['art'],
                  'at': sek(p['zeit']),
                  'comes_at': sek(p['kommtUm']),
                  'in_sec': wahr(p['imSekundaereinsatz']) ? 1 : 0,
                },
            ],
          },
  };
}

/// Body von incident/location für POST standort. akku/laedt (Akkustand des Geräts) nur ohne manual; der Server nimmt Werte 0–100.
/// Zustände der Aufträge in der Form der App
const auftragStatusAlt = {'Offen': 'open', 'Uebernommen': 'taken', 'Erledigt': 'done', 'Abgebrochen': 'cancelled'};

/// Aufträge der Einsatzleitung (SWRescue/SwiftwaterRescue#117) aus der Lage in die Form der App: tasks und task_vehs.
/// Ohne Liste (Funktion aus, nicht teilnehmend) fehlen beide Felder; die App zeigt dann nichts an.
J auftraegeAlt(J lage) {
  final l = lage['auftraege'];
  if (l is! List) return const {};
  J? person(Object? p) => p is Map ? {'id': Ids.zahl(p['kontoId'] as String?), 'name': p['name']} : null;
  return {
    'tasks': [
      for (final a in l.cast<J>())
        {
          'id': Ids.zahl(a['id'] as String?),
          'nr': zahl(a['nummer'])?.toInt() ?? 0,
          'code': a['kuerzel'],
          'title': a['titel'],
          'note': a['bemerkung'],
          'color': a['farbe'],
          'place': a['ort'] ?? 'ohne',
          'poi_id': Ids.zahl(a['markierungId'] as String?),
          'line': [
            for (final p in (a['linie'] as List? ?? const []))
              if (p is List && p.length > 1 && zahl(p[0]) != null && zahl(p[1]) != null) [zahl(p[0]), zahl(p[1])],
          ],
          'len': zahl(a['laengeMeter']),
          'side': a['seite'],
          'sweep': wahr(a['absucheMarkieren']) ? 1 : 0,
          'users': [for (final p in (a['personen'] as List? ?? const [])) ?person(p)],
          'roles': [for (final r in (a['rollen'] as List? ?? const [])) ?Ids.zahl('$r')],
          'vehs': [for (final f in (a['fahrzeuge'] as List? ?? const [])) ?Ids.zahl('$f')],
          'st': auftragStatusAlt[a['status']] ?? 'open',
          'by': person(a['erteiltVon']),
          'at': sek(a['erteilt']),
          'taken_by': person(a['uebernommenVon']),
          'taken_at': sek(a['uebernommen']),
          'closed_by': person(a['abgeschlossenVon']),
          'closed_at': sek(a['abgeschlossen']),
          'result': a['ergebnis'],
          'sites': [...?(a['stellen'] as List?)], // Einsatzstellen (SWRescue/SwiftwaterRescue#248), GUIDs
          'area': a['kontrollgebietId'],
          'reply': a['rueckmeldung'],
          'reminded_at': sek(a['erinnert']),
          'mine': wahr(a['meiner']) ? 1 : 0,
          'swept': wahr(a['abgesucht']) ? 1 : 0,
          'suche': a['suche'],
          'ready': sek(a['bereitBis']),
          'meet': treffpunktAlt(a['treffpunkt']),
          'rcv': zustellungAlt(a['zustellung']),
          if (a['abfang'] case final Map v) 'abf': {'sid': Ids.zahl(v['stelleId'] as String?), 'teil': v['teil'], 'basis': v['basis'], if (wahr(v['server'])) 'srv': 1, if (wahr(v['pruefen'])) 'prf': 1},
        },
    ],
    'task_vehs': [
      for (final f in (lage['auftragsfahrzeuge'] as List? ?? const []).cast<J>()) {'id': Ids.zahl(f['id'] as String?), 'name': f['name'], 'code': f['kuerzel']},
    ],
  };
}

/// Suchqualität (SWRescue/SwiftwaterRescue#215) in der Form der App (inc/suchqualitaet.dart); null, wenn die Funktion aus ist oder der Server
/// sie nicht kennt. «bewertung» fehlt, solange der Server keine freigibt; dann zeigt die App keine Stufen.
J? sucheAlt(Object? s) => s is! Map
    ? null
    : {
        'tempi': s['tempi'] ?? const [],
        'bewertung': s['bewertung'],
        'durchgaenge': [
          for (final d in (s['durchgaenge'] as List? ?? const []).whereType<Map>())
            {
              'line': [
                for (final p in (d['linie'] as List? ?? const []))
                  if (p is List && p.length > 1 && zahl(p[0]) != null && zahl(p[1]) != null) [zahl(p[0]), zahl(p[1])],
              ],
              'side': d['seite'],
              'von': sek(d['von']),
              'at': sek(d['zeit']),
              'suche': d['suche'],
            },
        ],
      };

/// Antwort «absuche» in der Form der App: pts [lat, lon, Zeit, Person, frühere Zeiten], segs [Schlüssel, Zeit, abgesucht, Person, Weiteres]
J absucheAlt(J a) {
  List<int> zeiten(Object? l) => [for (final z in (l as List? ?? const [])) ?sek(z)];
  return {
    'pts': [
      for (final p in (a['punkte'] as List? ?? const []).cast<J>()) [zahl(p['breite']), zahl(p['laenge']), sek(p['zeit']), Ids.zahl(p['kontoId'] as String?), zeiten(p['frueher'])],
    ],
    'segs': [
      for (final x in (a['abschnitte'] as List? ?? const []).cast<J>())
        [
          x['schluessel'],
          sek(x['zeit']),
          wahr(x['abgesucht']) ? 1 : 0,
          Ids.zahl(x['kontoId'] as String?),
          {
            'frueher': zeiten(x['frueher']),
            'rst': sek(x['zurueckgesetzt']),
            'angaben': [
              for (final m in (x['angaben'] as List? ?? const []).whereType<Map>()) {'at': sek(m['zeit']), 'suche': m['suche']},
            ],
          },
        ],
    ],
  };
}

/// Rückfragen zu weiteren Alarmen in der Form der App (inc/alarmfrage_regeln.dart). Die Restzeit kommt vom Server und wird auf die Uhr
/// dieses Geräts umgerechnet, eine falsche Uhr stört so nicht. done: eigenes, nachtrag oder ausgeloest; null = offen.
List<J> alarmfragenAlt(Object? l, int jetztMs) => [
      for (final f in (l is List ? l : const []).whereType<Map>())
        {
          'id': Ids.zahl(f['id'] as String),
          'subject': f['betreff'],
          'text': f['text'],
          'ort': ortAlt(f['ort']),
          'at': sek(f['alarmzeit']),
          'bis': jetztMs + ((zahl(f['restS']) ?? 0) * 1000).round(),
          'incs': [
            for (final e in (f['einsaetze'] as List? ?? const []).whereType<Map>())
              {'id': Ids.zahl(e['id'] as String), 'kind_name': e['typname'], 'message': e['meldung'], 'at': sek(e['alarmzeit']), 'adr': (e['einsatzort'] as Map?)?['adresse']},
          ],
          'done': f['entscheid'],
          'by': f['entschiedenVon'],
        },
    ];

/// Sicherungsdienst in der Form der App (inc/dienst_regeln.dart); null, wenn der Einsatz keiner ist. «g» sind die Kennungen des Servers: Sie
/// gelten auch nach einem Neustart ohne Netz, wenn [Ids] sie noch nicht wieder kennt.
J? dienstAlt(Object? d) {
  if (d is! J) return null;
  int an(Object? v) => wahr(v) ? 1 : 0;
  List<J> l(Object? v) => (v as List? ?? const []).cast<J>();
  J person(J x) => {
    'id': Ids.zahl(x['kontoId'] as String?),
    'name': x['name'],
    'da': an(x['da']),
    'unb': an(x['unbekannt']),
    'ef': an(x['imErnstfall']),
    'ka': an(x['keineAntwort']),
    'kon': sek(x['kontrolle']),
  };
  List<Object?> punkte(Object? v) => [
    for (final p in (v as List? ?? const []).whereType<List>())
      if (p.length > 1) [zahl(p[0]), zahl(p[1])],
  ];
  J staende(Object? z) => {
    for (final (neu, alt) in const [('gestartet', 'start'), ('imZiel', 'ziel'), ('abgemeldet', 'ab'), ('aufgenommen', 'auf'), ('abgegeben', 'weg')]) alt: zahl((z as J? ?? const {})[neu])?.toInt() ?? 0,
  };
  final b = d['betrieb'] as J? ?? const {}, m = d['mein'], g = d['grenzwerte'], a = d['anlass'];
  final karte = d['karte'], wind = d['wind'], zaehlung = d['zaehlung'], raeumung = d['raeumung'];
  return {
    'inc': Ids.zahl(d['einsatzId'] as String?),
    'g': d['einsatzId'],
    'titel': d['titel'],
    // Ein älterer Server kennt weder Gewässer noch Funktionen
    'gew': d['gewaesser'] ?? 'fluss',
    'vorgabe': (d['art'] as J?)?['vorgabe'],
    'fkt': [for (final x in (d['funktionen'] as List? ?? const ['pegel', 'wetter', 'betrieb'])) '$x'],
    'komin': zahl(d['kontrolleMin'])?.toInt(),
    'karte': karte is J
        ? {
            'strecke': punkte(karte['strecke']),
            'm': zahl(karte['streckeM'])?.toInt(),
            'rinnen': [
              for (final r in l(karte['fahrrinnen'])) {'id': r['id'], 'name': r['name'], 'pts': punkte(r['linie'])},
            ],
            'aus': [
              for (final x in l(karte['ausstiegsstellen'])) {'id': x['id'], 'name': x['name'], 'lat': zahl(x['breite']), 'lon': zahl(x['laenge'])},
            ],
            'gebiet': punkte(karte['wassergebiet']),
          }
        : null,
    'wind': wind is J
        ? {
            'einheit': wind['einheit'],
            'station': (wind['station'] as J?)?['name'] ?? (wind['station'] as J?)?['id'],
            'sid': (wind['station'] as J?)?['id'],
            'mittel': zahl(wind['mittel']),
            'boeen': zahl(wind['boeen']),
            'r': zahl(wind['richtung']),
            'zur': wind['zurStrecke'],
            'at': sek(wind['zeit']),
            'leuchte': zahl(wind['leuchte'])?.toInt(),
            'leuchte_at': sek(wind['leuchteZeit']),
          }
        : null,
    'mess': [
      for (final x in l(d['messungen']))
        {'id': x['id'], 'q': x['quelle'], 'posten': x['postenId'], 'at': sek(x['zeit']), 'w': {for (final e in (x['werte'] as J? ?? const {}).entries) if (e.value != null) e.key: zahl(e.value)}},
    ],
    'zahl': zaehlung is J
        ? {
            'was': zaehlung['zaehlt'],
            ...staende(zaehlung['stand']),
            'wasser': zahl(zaehlung['imWasser'])?.toInt() ?? 0,
            'bord': zahl(zaehlung['anBord'])?.toInt() ?? 0,
            'offen': an(zaehlung['offen']),
            'klar': an(zaehlung['geklaert']),
          }
        : null,
    'raeum': raeumung is J
        ? {
            'id': raeumung['id'],
            'grund': raeumung['grund'],
            'at': sek(raeumung['beginn']),
            'von': raeumung['von'],
            'rest': zahl(raeumung['rest'])?.toInt(),
            'posten': [
              for (final x in l(raeumung['posten']))
                {
                  'id': x['postenId'],
                  'name': x['name'],
                  'auf': x['auftrag'],
                  'leer': sek(x['leer']),
                  'aus': x['ausstieg'],
                  'aus_m': zahl(x['ausstiegM'])?.toInt(),
                  'oben': [for (final o in (x['obenOffen'] as List? ?? const [])) '$o'],
                },
            ],
          }
        : null,
    'dabei': an(d['imDienst']),
    'lead': an(d['leitung']),
    'fue': d['gefuehrtVon'],
    'funk': d['funk'],
    'betrieb': {'st': b['zustand'] ?? 'offen', 'grund': b['grund'], 'at': sek(b['seit']), 'vor': b['vorschlag']},
    'posten': [
      for (final p in l(d['posten']))
        {
          'id': p['id'],
          'nr': zahl(p['nummer'])?.toInt() ?? 0,
          'name': p['name'],
          'lat': zahl(p['breite']),
          'lon': zahl(p['laenge']),
          'um': zahl(p['umkreis']),
          'st': p['stand'],
          'n': zahl(p['anwesend'])?.toInt() ?? 0,
          'soll': zahl(p['noetig'])?.toInt() ?? 0,
          'people': [for (final x in l(p['personen'])) person(x)],
          'frei': [
            for (final f in l(p['freie'])) {'id': f['id'], 'name': f['name'], 'da': an(f['da'])},
          ],
          'wechsel': sek(p['naechsterWechsel']),
          'auftrag': p['auftrag'],
          'boot': p['boot'] is J
              ? {
                  'art': (p['boot'] as J)['art'],
                  'zone': punkte((p['boot'] as J)['zone']),
                  'fz': (p['boot'] as J)['fahrzeug'],
                  'plaetze': zahl((p['boot'] as J)['plaetze'])?.toInt(),
                  'lage': (p['boot'] as J)['lage'],
                  'aussen': sek((p['boot'] as J)['aussenSeit']),
                  'kon': sek((p['boot'] as J)['kontrolle']),
                }
              : null,
          'zahlen': p['zahlen'] is J ? staende(p['zahlen']) : null,
        },
    ],
    'me': m is J
        ? {
            'posten': m['postenId'],
            'name': m['name'],
            'da': an(m['da']),
            'bis': sek(m['bis']),
            'danach': m['danach'],
            'abl': m['abloesung'],
            'wartet': m['wartetAufAbloesung'],
            'auftrag': m['auftrag'],
            'ko': sek(m['kontrolleOffen']),
            'ku': sek(m['kontrolleUm']),
            'wasser': an(m['aufWasser']),
            'ef': an(m['imErnstfall']),
          }
        : null,
    'plan': [
      for (final z in l(d['zeitplan']))
        {
          'id': z['id'],
          'at': sek(z['zeit']),
          'text': z['text'],
          'zk': an(z['zaehlkontrolle']),
          'rinne': z['fahrrinneId'],
          'z': z['zaehlung'] is J
              ? {
                  'start': zahl((z['zaehlung'] as J)['gestartet'])?.toInt() ?? 0,
                  'ziel': zahl((z['zaehlung'] as J)['imZiel'])?.toInt() ?? 0,
                  'ab': zahl((z['zaehlung'] as J)['abgemeldet'])?.toInt() ?? 0,
                  'diff': zahl((z['zaehlung'] as J)['differenz'])?.toInt() ?? 0,
                  'offen': an((z['zaehlung'] as J)['offen']),
                }
              : null,
        },
    ],
    'gw': g is J
        ? {
            'station': g['station'],
            'werte': [
              for (final w in l(g['werte'])) {'art': w['art'], 'wert': zahl(w['wert']), 'at': sek(w['zeit']), 'st': zahl(w['stufe'])?.toInt() ?? 0, 'e': zahl(w['einschraenken']), 's': zahl(w['sperren'])},
            ],
          }
        : null,
    'arten': [for (final x in (d['hilfearten'] as List? ?? const [])) '$x'],
    'hilfe': [
      for (final h in l(d['hilfeleistungen']))
        {
          'id': h['id'],
          'posten': h['postenId'],
          'art': h['art'],
          'n': zahl(h['anzahl'])?.toInt() ?? 1,
          'san': zahl(h['anSanitaet'])?.toInt() ?? 0,
          'bem': h['bemerkung'],
          'at': sek(h['zeit']),
          'mine': an(h['eigene']),
        },
    ],
    'ef': [
      for (final e in l(d['ernstfaelle']))
        {
          'inc': Ids.zahl(e['einsatzId'] as String?),
          'g': e['einsatzId'],
          'text': e['meldung'],
          'at': sek(e['beginn']),
          'run': an(e['laeuft']),
          'fehl': an(e['fehlalarm']),
          'dabei': an(e['dabei']),
          'may': an(e['darfAufheben']),
          'people': [for (final x in (e['personen'] as List? ?? const [])) Ids.zahl('$x')],
        },
    ],
    'ef_may': an(d['ernstfallMoeglich']),
    'anlass': a is J ? {'veranstalter': a['veranstalter'], 'kontakt': a['kontakt'], 'telefon': a['telefon'], 'sanitaet': a['sanitaet']} : null,
    'people': [for (final x in l(d['personen'])) person(x)],
  };
}

/// Laufender Rückzugsalarm in der Form der App (inc/rueckzug_regeln.dart); null, wenn keiner läuft.
J? rueckzugAlt(Object? r) {
  if (r is! J) return null;
  final ich = r['ich'];
  int an(Object? v) => wahr(v) ? 1 : 0;
  return {
    'id': Ids.zahl(r['id'] as String?),
    'art': r['art'],
    'grund': r['grund'],
    'text': r['text'],
    'signal': r['signal'],
    'at': sek(r['ausgeloest']),
    'by': r['von'],
    'me': ich is J ? {'st': ich['stand'], 'dl': an(ich['zugestellt']), 'water': an(ich['imWasser']), 'way': an(ich['anfahrt']), 'ok': an(ich['fertig'])} : null,
    'safe': zahl(r['sicher']) ?? 0,
    'all': zahl(r['alle']) ?? 0,
    'people': [
      for (final p in (r['personen'] as List? ?? const []).cast<J>())
        {
          'id': Ids.zahl(p['id'] as String?),
          'art': p['art'],
          'name': p['name'],
          'st': p['stand'],
          'dl_at': sek(p['zugestellt']),
          'water': an(p['imWasser']),
          'way': an(p['anfahrt']),
          'ok': an(p['fertig']),
          'at': sek(p['zeit']),
          'by': p['bestaetigtVon'],
          'lat': zahl(p['breite']),
          'lon': zahl(p['laenge']),
          'loc_at': sek(p['standortZeit']),
          'task': p['auftrag'],
          'left': an(p['ausgetreten']),
        },
    ],
    'tasks': zahl(r['auftraege']) ?? 0,
    'joint': an(r['mitPartnern']),
    'may': an(r['darfAufheben']),
  };
}

/// Führung des Einsatzes (SWRescue/SwiftwaterRescue#217) in der Form der App (inc/uebergabe_regeln.dart); null bei einem älteren Server.
/// Das offene Angebot sehen nur Personen mit Leitungsrechten und die angefragte Person.
J? fuehrungAlt(Object? f) {
  if (f is! Map) return null;
  final g = f['gesamtleitung'], a = f['angebot'], v = f['vorschlag'];
  return {
    'id': Ids.zahl(f['kontoId'] as String?),
    'name': f['name'],
    'since': sek(f['seit']),
    'dep': Ids.zahl(f['stellvertretungId'] as String?),
    'dep_name': f['stellvertretungName'],
    'ext': g is Map ? {'org': g['organisation'], 'name': g['name']} : null,
    'ver': zahl(f['fassung'])?.toInt() ?? 0,
    'may': wahr(f['darfUebernehmen']) ? 1 : 0,
    'offer': a is Map
        ? {'id': Ids.zahl(a['id'] as String?), 'from': Ids.zahl(a['vonId'] as String?), 'from_name': a['vonName'], 'to': Ids.zahl(a['anId'] as String?), 'to_name': a['anName'], 'at': sek(a['angeboten'])}
        : null,
    'shift': v is Map ? {'id': Ids.zahl(v['kontoId'] as String?), 'name': v['name'], 'shift': v['schicht']} : null,
  };
}

/// Zusammenfassung einer Übergabe: je Punkt Teil, Schlüssel und Platzhalter; den Text setzt die App in ihrer Sprache
List<J> uebergabepunkteAlt(Object? l) => [
  for (final p in (l is List ? l : const []).whereType<Map>())
    {
      'part': p['teil'],
      'kind': p['art'],
      'v': {
        for (final e in (p['werte'] as Map? ?? const {}).entries) '${e.key}': e.key == 'typ' ? Bruecke._unwetterNamen['${e.value}'] ?? '${e.value}' : '${e.value}',
      },
      'warn': wahr(p['warnung']) ? 1 : 0,
    },
];

/// Übergabe mit Zusammenfassung, Hinweis und der Nummer für die Rückfrage
J uebergabeAlt(J u) => {
  'id': Ids.zahl(u['id'] as String?),
  'from': Ids.zahl(u['vonId'] as String?),
  'from_name': u['vonName'],
  'phone': u['vonTelefon'],
  'to': Ids.zahl(u['anId'] as String?),
  'to_name': u['anName'],
  'at': sek(u['angeboten']),
  'note': u['hinweis'],
  'points': uebergabepunkteAlt(u['punkte']),
};

/// Vorbereitung der Übergabe: aktuelle Zusammenfassung und wer übernehmen kann
J uebergabestandAlt(J s) => {
  'at': sek(s['stand']),
  'points': uebergabepunkteAlt(s['punkte']),
  'people': [
    for (final k in (s['kandidaten'] as List? ?? const []).cast<J>())
      {'id': Ids.zahl(k['kontoId'] as String?), 'name': k['name'], 'site': wahr(k['vorOrt']) ? 1 : 0, 'drives': wahr(k['faehrt']) ? 1 : 0, 'dep': wahr(k['stellvertretung']) ? 1 : 0},
  ],
};

/// Ablösung einer Einsatzkraft (SWRescue/SwiftwaterRescue#216) in der Form der App: lp = Leitungsposten (Spezialrolle mit Leitungsrechten
/// oder Leitung ohne Spezialrolle), rl = Spezialrolle mit Leitungsrechten. abl = Stand; er fehlt bei einem älteren Server, bei
/// ausgeschalteter Funktion und bei anderen Personen, wenn man nicht leitet.
J abloesungAlt(J kraft, Object? rollen) {
  final id = kraft['spezialrolleId'], rolle = id == null ? null : (rollen is List ? rollen : const []).whereType<Map>().where((r) => r['id'] == id).firstOrNull;
  return {
    'lp': wahr(rolle == null ? kraft['leitung'] : rolle['leitung']) ? 1 : 0,
    'rl': wahr(rolle?['leitung']) ? 1 : 0,
    if (kraft['abloesung'] case final Map a)
      'abl': {
        'st': a['stufe'],
        'since': sek(a['seit']),
        'due': sek(a['faellig']),
        'pause': sek(a['pauseSeit']),
        'wish': sek(a['gewuenscht']),
        'by': Ids.zahl(a['durchKontoId'] as String?),
        'by_name': a['durch'],
        'by_eta': sek(a['durchEta']),
        'ok': a['rechtzeitig'],
        'tasks': wahr(a['auftraegeUebergeben']) ? 1 : 0,
        'over': wahr(a['ueberHoechstdauer']) ? 1 : 0,
        'shift_to': sek(a['schichtBis']),
      },
  };
}

/// Führungsuhr und Pendenzen (SWRescue/SwiftwaterRescue#213) in der Form der App (inc/fuehrungsuhr_regeln.dart): clock = Uhr (on, next, every in
/// Minuten, rest = ruht, n = Zahl der Lagerapporte, last), items = Pendenzen des Servers, fields = Felder des Lagerapports (name null = Vorgabe).
/// null bei einem älteren Server, ausgeschalteter Funktion oder ohne Leitungsrechte.
J? fuehrungslageAlt(Object? f) {
  if (f is! Map) return null;
  final u = f['uhr'] as Map? ?? const {};
  return {
    'clock': {
      'on': wahr(u['an']) ? 1 : 0,
      'next': sek(u['naechster']),
      'every': zahl(u['alleMin'])?.toInt() ?? 20,
      'rest': wahr(u['ruht']) ? 1 : 0,
      'n': zahl(u['rapporte'])?.toInt() ?? 0,
      'last': sek(u['letzter']),
    },
    'items': [
      for (final p in (f['pendenzen'] as List? ?? const []).cast<J>())
        {
          'id': '${p['id']}',
          'kind': p['art'],
          'lvl': p['stufe'],
          'since': sek(p['seit']),
          'due': sek(p['faellig']),
          'ref': Ids.zahl(p['bezugId'] as String?),
          'people': [
            for (final x in (p['personen'] as List? ?? const []).cast<J>()) {'id': Ids.zahl(x['kontoId'] as String?), 'name': x['name'], 'st': x['stand']},
          ],
          'v': p['werte'] ?? const <String, dynamic>{},
        },
    ],
    'fields': [
      for (final x in (f['felder'] as List? ?? const []).cast<J>()) {'id': x['id'], 'name': x['name']},
    ],
  };
}

/// Auswahl des Aufgebots (AufgebotOptionenDto) für den Einsatztyp [kind] in der Form von start/options; null = keine Auswahl
J startauswahlAlt(J? o, int? kind, List<J> typen) {
  final gruppen = (o?['gruppen'] as List? ?? const []).cast<J>(), personen = (o?['personen'] as List? ?? const []).cast<J>();
  int n(Object? x) => zahl(x)?.toInt() ?? 0;
  final alle = wahr(o?['alleErlaubt']);
  final vorgabe = [for (final g in gruppen) if (wahr(g['vorausgewaehlt'])) Ids.zahl('${g['id']}')];
  // null = alle Gruppen und «Alle aufbietbaren Personen»
  final erlaubt = o == null || kind == null ? <String, dynamic>{} : {'$kind': alle ? null : [for (final g in gruppen) Ids.zahl('${g['id']}')]};
  return {
    // Vorauswahl nur mit Gruppen, die die Person aufbieten darf: Andere sähe sie nicht, und der Server lehnte den Start ab
    'kinds': [for (final t in typen) o != null && t['id'] == kind ? {...t, 'grp_def': vorgabe} : t],
    'groups': [
      for (final g in gruppen)
        {'id': Ids.zahl('${g['id']}'), 'name': g['name'], 'color': g['farbe'], 'n': n(g['mitglieder']), 'na': n(g['mitglieder']) - n(g['einsatzfaehig'])},
    ],
    'people': [
      for (final p in personen) {'id': Ids.zahl('${p['kontoId']}'), 'name': p['name'], 'absent': wahr(p['einsatzfaehig']) ? 0 : 1},
    ],
    if (personen.isNotEmpty) 'kind_absent': {'$kind': personen.where((p) => !wahr(p['einsatzfaehig'])).length},
    'start': erlaubt,
    'add': erlaubt,
    // Ohne Vorauswahl sind beim Starten wie bisher alle angekreuzt
    'start_all': alle && gruppen.isNotEmpty && vorgabe.isEmpty ? 1 : 0,
    'ext': <J>[],
    'parents': <J>[],
  };
}

/// Vorschläge zur Ablösung einer Person in der Form der App
J abloesungsvorschlaegeAlt(J v) => {
  'lead': wahr(v['leitung']) ? 1 : 0,
  'skills': v['faehigkeiten'] ?? const [],
  'people': [
    for (final p in (v['personen'] as List? ?? const []).cast<J>())
      {
        'id': Ids.zahl(p['kontoId'] as String?),
        'name': p['name'],
        'why': p['grund'],
        'from': sek(p['ab']),
        'eta': sek(p['eta']),
        'ok': p['rechtzeitig'],
        'over': wahr(p['ueberHoechstdauer']) ? 1 : 0,
        'shift_to': sek(p['schichtBis']),
      },
  ],
  'invite': [
    for (final p in (v['nachbieten'] as List? ?? const []).cast<J>())
      {'id': Ids.zahl(p['kontoId'] as String?), 'name': p['name'], 'invited': wahr(p['aufgeboten']) ? 1 : 0, 'shift_to': sek(p['schichtBis'])},
  ],
  'single': wahr(v['einzelpersonen']) ? 1 : 0, // Einsatztyp lässt Einzelpersonen zu
  'avail': [
    for (final x in (v['verfuegbar'] as List? ?? const []).cast<J>()) {'h': zahl(x['stunden'])?.toInt() ?? 0, 'n': zahl(x['anzahl'])?.toInt() ?? 0},
  ],
};

/// Treffpunkt eines Auftrags: dorthin führt die Navigation statt zum Ort des Auftrags
J? treffpunktAlt(Object? t) {
  if (t is! Map || zahl(t['breite']) == null || zahl(t['laenge']) == null) return null;
  return {'lat': zahl(t['breite']), 'lon': zahl(t['laenge']), 'name': t['name'] ?? ''};
}

/// Einsatzort in der Form der App; ohne = null. Ohne Punkt ist die Adresse Freitext.
J? ortAlt(Object? o) => o is! Map
    ? null
    : {'adr': o['adresse'] ?? '', 'lat': zahl(o['breite']), 'lon': zahl(o['laenge']), 'obj': o['objekt'] ?? '', 'zus': o['zusatz'] ?? ''};

/// Einsatzort der App als Inhalt für den Server; leere Texte fehlen
J? ortNeu(Object? o) {
  if (o is! Map) return null;
  String? t(String k) => '${o[k] ?? ''}'.trim().isEmpty ? null : '${o[k]}'.trim();
  return {'adresse': t('adr'), 'breite': zahl(o['lat']), 'laenge': zahl(o['lon']), 'objekt': t('obj'), 'zusatz': t('zus')};
}

/// Antwort der Adresssuche: p = im Text erkannte Koordinaten, list = Vorschläge (own = eigene Region, nr = mit Hausnummer, off = amtlich),
/// reg = durchsuchte Regionen, load = Regionen, die der Server noch lädt
J adresssucheAlt(J r) => {
  'p': r['punkt'] is Map ? {'lat': zahl((r['punkt'] as Map)['breite']), 'lon': zahl((r['punkt'] as Map)['laenge'])} : null,
  'list': [
    for (final v in (r['vorschlaege'] as List? ?? const []).cast<J>())
      {
        'adr': v['adresse'],
        'region': v['region'] ?? '',
        'nr': '${v['nummer'] ?? ''}'.isEmpty ? 0 : 1,
        'lat': zahl(v['breite']),
        'lon': zahl(v['laenge']),
        'off': wahr(v['offiziell']) ? 1 : 0,
        'own': wahr(v['eigene']) ? 1 : 0,
      },
  ],
  'reg': r['regionen'] ?? const [],
  'load': r['laedt'] ?? const [],
};

/// Stand je Empfänger (nur für die Einsatzleitung): st gesehen|zugestellt|offen|unbekannt, d/s = zugestellt und gesehen um,
/// a = Antwort (uebernommen|zurueck|erledigt|text) um aa
List<J> zustellungAlt(Object? l) => [
  for (final z in (l is List ? l : const []))
    if (z is Map)
      {
        'id': Ids.zahl(z['kontoId'] as String?),
        'name': z['name'],
        'st': z['stand'],
        'd': sek(z['zugestellt']),
        's': sek(z['gesehen']),
        'a': z['antwort'],
        'aa': sek(z['beantwortet']),
      },
];

/// Vorgaben der Organisation zur Ansicht «Anfahrt» und Regeln je Land (GET anfahrt) in der Form der App
J anfahrtAlt(J a) {
  final v = a['vorgaben'] is Map ? Map<String, dynamic>.from(a['vorgaben'] as Map) : const <String, dynamic>{};
  List<String> texte(Object? l) => [for (final x in (l is List ? l : const [])) '$x'];
  return {
    'land': '${v['land'] ?? 'CH'}',
    'auto': v['automatisch'] == false ? 0 : 1,
    'regel': '${v['bedienung'] ?? 'halterung'}',
    'hinweis': '${v['hinweis'] ?? ''}',
    'sprache': '${v['spracheingabe'] ?? 'geraet'}',
    'bloecke': texte(v['bloecke']),
    'knoepfe': texte(v['knoepfe']),
    'minuten': [for (final m in (v['verspaetung'] is List ? v['verspaetung'] as List : const [5, 10, 20])) ?zahl(m)?.toInt()],
    // Fahrzeugdisplay; null auf einem Server, der es nicht kennt
    'fahrzeugdisplay': v['fahrzeugdisplay'] is Map ? Map<String, dynamic>.from(v['fahrzeugdisplay'] as Map) : null,
    'd': v['zugestellt'] == false ? 0 : 1,
    's': v['gesehen'] == false ? 0 : 1,
    'laender': [
      for (final l in (a['laender'] is List ? a['laender'] as List : const []))
        if (l is Map)
          {
            'land': '${l['land']}',
            'regel': '${l['bedienung'] ?? 'stand'}',
            'nurnav': wahr(l['nurNavigation']) ? 1 : 0,
            'links': [
              for (final w in (l['verweise'] is List ? l['verweise'] as List : const []))
                if (w is Map) {'t': '${w['titel']}', 'url': '${w['url']}'},
            ],
          },
    ],
  };
}

/// Auftrag der App (incident/task/save) als Anfrage des Servers; unbekannte Kennungen fallen weg. Die Frist «Bereit bis»
/// (ready, Sekunden) geht nur mit, wenn sie geändert wurde: Ohne Angabe behält der Server sie und rechnet sie weiter nach.
J auftragAnfrage(J body) {
  final ort = switch (body['place']) { 'abschnitt' || 'markierung' || 'stellen' || 'kontrolle' => '${body['place']}', _ => 'ohne' };
  List<String> ids(Object? l) => [for (final x in (l as List? ?? const [])) ?Ids.guid(x)];
  final frist = zahl(body['ready']), abf = body['abf'], stelle = abf is Map ? Ids.guid(abf['sid']) : null;
  return {
    'titel': '${body['title'] ?? ''}'.trim(),
    'bemerkung': '${body['note'] ?? ''}'.trim().isEmpty ? null : '${body['note']}'.trim(),
    'farbe': body['color'],
    'ort': ort,
    'markierungId': ort == 'markierung' ? Ids.guid(body['poi_id']) : null,
    'linie': ort == 'abschnitt' ? body['line'] : null,
    'laengeMeter': ort == 'abschnitt' ? zahl(body['len']) : null,
    'seite': ort == 'abschnitt' ? body['side'] ?? 'beide' : null,
    'absucheMarkieren': ort == 'abschnitt' && wahr(body['sweep']),
    if (ort == 'stellen') 'stellen': ids(body['sites']),
    if (ort == 'kontrolle') 'kontrollgebietId': body['area'],
    'personen': ids(body['users']),
    'rollen': ids(body['roles']),
    'fahrzeuge': ids(body['vehs']),
    if (frist != null) 'bereitBis': DateTime.fromMillisecondsSinceEpoch((frist * 1000).round(), isUtc: true).toIso8601String(),
    if (frist == null && body.containsKey('ready')) 'ohneBereitBis': true,
    // Treffpunkt nur, wenn er geändert wurde: Ohne Angabe behält der Server ihn
    if (body['meet'] case final Map m) 'treffpunkt': {'breite': zahl(m['lat']), 'laenge': zahl(m['lon']), 'name': '${m['name'] ?? ''}'.trim().isEmpty ? null : '${m['name']}'.trim()},
    if (body.containsKey('meet') && body['meet'] == null) 'ohneTreffpunkt': true,
    if (frist != null && stelle != null) 'abfang': {'stelleId': stelle, 'teil': '${(abf as Map)['teil']}', 'basis': '${abf['basis']}'},
  };
}

/// Kennung des Materials (GUID) aus der App; anderes wirft, damit nichts Fremdes in einen Pfad gelangt.
String materialGuid(Object? v) {
  final g = v is String ? v.trim() : '';
  if (!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(g)) throw StateError('Unbekannte Kennung');
  return g;
}

/// Schicht der Nachsorge als Abfrage; ohne sie gilt der ganze Einsatz
String _schichtAbfrage(J body) => body['schichtId'] == null ? '' : '?schichtId=${materialGuid(body['schichtId'])}';

/// Fehler der Nachsorge in Worten (der Server nennt sie nur deutsch)
const nachsorgeFehler = {
  'nachsorge.ausgeschaltet': 'Deine Organisation verwendet die Nachsorge nicht.',
  'nachsorge.nicht_kennzeichenbar': 'Übungen und freie Ereignisse lassen sich nicht als belastend kennzeichnen.',
  'nachsorge.laeuft': 'Der Einsatz läuft noch. Kennzeichnen geht beim Beenden oder danach.',
  'nachsorge.frist': 'Die Frist von 30 Tagen nach dem Ende ist abgelaufen.',
  'nachsorge.kein_recht': 'Zurücknehmen kann die Kennzeichnung nur die letzte Einsatzleitung oder wer After Action Reviews erstellen darf.',
};

/// Fehler der Sicherheitsmeldungen in Worten (der Server nennt sie nur deutsch)
const meldungFehler = {
  'sicherheitsmeldung.code': 'Zu diesem Code gibt es keine Meldung. Prüfe die Schreibweise.',
  'sicherheitsmeldung.abgeschlossen': 'Die Meldung ist abgeschlossen.',
  'sicherheitsmeldung.foto': 'Ein Foto lässt sich nicht verwenden. Entferne es und versuche es nochmals.',
  'sicherheitsmeldung.nachrichten_zahl': 'Zu dieser Meldung gibt es schon sehr viele Nachrichten.',
};

/// Fehler der Massnahmen in Worten (der Server nennt sie nur deutsch)
const massnahmeFehler = {
  'massnahme.nicht_gefunden': 'Diese Massnahme ist nicht mehr dir zugeteilt.',
  'massnahme.stand': 'Jemand hat die Massnahme inzwischen geändert.',
  'massnahme.beleg': 'Ein Foto lässt sich nicht verwenden. Entferne es und versuche es nochmals.',
  'massnahme.zu_viele_belege': 'Zu dieser Massnahme gibt es schon fünf Belege.',
  'massnahme.fristvorschlag': 'Die neue Frist muss nach der bisherigen liegen.',
  'massnahme.niemand_prueft': 'Zurzeit kann niemand sonst diese Massnahme prüfen. Melde sie als erledigt.',
};

/// Fehler der Terminumfragen in Worten (der Server nennt sie nur deutsch)
const umfrageFehler = {
  'terminumfrage.nicht_gefunden': 'Diese Umfrage ist abgeschlossen, oder du bist nicht mehr gefragt.',
  'terminumfrage.geschlossen': 'Die Umfrage nimmt keine Antworten mehr an.',
  'terminumfrage.unvollstaendig': 'Die Termine haben sich geändert. Bitte zu jedem Termin antworten.',
};

/// Fehler der Rundgänge in Worten (der Server nennt sie nur deutsch)
const rundgangFehler = {
  'rekognoszierung.nicht_gefunden': 'Diesen Rundgang gibt es nicht mehr, oder du bist nicht mehr eingeteilt.',
  'rekognoszierung.bemerkung_fehlt': 'Kurz beschreiben, was anders ist oder warum die Stelle nicht erreichbar war.',
};

/// Fehler zum Funkplan in Worten (der Server nennt sie nur deutsch)
const funkFehler = {
  'funk.nur_funkgeraet': 'Dieser Kanal besteht nur am Funkgerät. In der App gibt es dort weder Durchsagen noch Live-Konferenz.',
  'funk.funkgeraet_kanal': 'Der Kanal am Funkgerät fehlt.',
  'funk.funkgeraet_laenge': 'Angaben zum Funkgerät sind zu lang: höchstens 30 Zeichen je Feld.',
  'einsatz.rufname': 'Der Rufname ist zu lang: höchstens 30 Zeichen.',
};

/// Kanal im Funk in der Form der App, mit der Einstellung am Funkgerät (inc/funkplan_regeln.dart). Ohne Angaben fehlen die Felder.
J funkKanal(Object? kanal) {
  final k = kanal as J, g = k['funkgeraet'], nur = wahr(k['nurFunkgeraet']);
  return {
    'id': Ids.zahl(k['id'] as String),
    'name': k['name'],
    'speak': wahr(k['sprechen']) && !nur ? 1 : 0,
    if (g is J) 'fg': {'kanal': g['kanal'], 'ausweich': g['ausweichkanal'], 'zone': g['zone'], 'gruppe': g['sprechgruppe'], 'hinweis': g['hinweis']},
    if (nur) 'nur': 1,
    if (wahr(k['gewechselt'])) 'gw': 1,
  };
}

/// Rufnamen im Einsatz und Zeitpunkt der Angaben; leer bei einem älteren Server
J funkRufnamen(J f) => {
      if (f['rufnamen'] is List) ...{
        'rn': [
          for (final r in f['rufnamen'] as List)
            {'uid': Ids.zahl((r as J)['kontoId'] as String), 'name': r['name'], 'rufname': r['rufname'], 'q': r['quelle'], if (wahr(r['mehrfach'])) 'mf': 1},
        ],
        'stand': sek(f['stand']),
      },
    };

/// Text ohne Ränder, leer = null
String? _leer(Object? v) => switch ('${v ?? ''}'.trim()) { '' => null, final t => t };

/// Kennung aus dem QR-Code eines Gegenstands (wie kennungAus der Web-App): ganzer Link `…/material/q/<kennung>` oder nur die
/// Kennung bzw. Inventar-Nr.; leer wirft.
String materialKennung(Object? text) {
  final t = '${text ?? ''}'.trim();
  final m = RegExp(r'/material/q/([^/?#\s]+)').firstMatch(t);
  final k = m == null ? t : Uri.decodeComponent(m.group(1)!);
  if (k.isEmpty) throw StateError('Keine Kennung');
  return k;
}

/// Menge am Lagerort buchen: zugang, abgang, verbrauch oder umbuchen (mit Ziel); die Menge ist immer positiv, die Richtung sagt die Art.
J materialBuchung(J body) => {
      'artikelId': materialGuid(body['artikelId']),
      'lagerortId': materialGuid(body['lagerortId']),
      'delta': zahl(body['anzahl'])?.toInt() ?? 0,
      'nachLagerortId': body['art'] == 'umbuchen' ? materialGuid(body['nach']) : null,
      'art': body['art'],
      'text': _leer(body['text']),
      'einsatzId': null,
    };

/// Meldung zu Verlust, Schaden oder Verbrauch im Einsatz als Anfrage des Servers: Einzelstück oder Menge an einem Lagerort.
J materialMeldung(J body) {
  final g = body['gegenstandId'] is String ? materialGuid(body['gegenstandId']) : null;
  final text = '${body['text'] ?? ''}'.trim();
  return {
    'art': body['art'],
    'gegenstandId': g,
    'artikelId': g == null ? materialGuid(body['artikelId']) : null,
    'lagerortId': g == null ? materialGuid(body['lagerortId']) : null,
    'menge': g == null ? (zahl(body['menge'])?.toInt() ?? 1) : 0,
    'text': text.isEmpty ? null : text,
  };
}

J standortAnfrage(J body) {
  final manuell = wahr(body['manual']), akku = zahl(body['akku'])?.round();
  return {
    'breite': zahl(body['lat']),
    'laenge': zahl(body['lon']),
    'genauigkeit': zahl(body['acc']),
    'manuell': manuell,
    'abstandGewaesser': zahl(body['wd']),
    'bewegung': wahr(body['mv']) ? 'bewegt' : null,
    if (!manuell && akku != null) 'akku': akku,
    if (!manuell && akku != null && body['laedt'] != null) 'akkuLaedt': wahr(body['laedt']),
  };
}
bool wahr(Object? v) => v == true || v == 1 || v == '1';

/// Einsatzkategorie wie in der PHP-Version: 0 primär, 1 sekundär, 2 freies Ereignis.
int kat(Object? k) => switch (k) {
  'Sekundaer' => 1,
  'FreiesEreignis' => 2,
  _ => 0,
};

const _stufen = {'Kritisch': 'crit', 'Hoch': 'high', 'Normal': 'normal', 'Leise': 'low', 'Keine': 'none'};
const _formen = {'Punkt': 'point', 'Bereich': 'area', 'Linie': 'line'};
const _formenNeu = {'point': 'Punkt', 'area': 'Bereich', 'line': 'Linie'};

class Bruecke {
  Bruecke._(this.api, this.mandant);

  final NeueApi api;
  final String mandant;

  static final Map<String, Bruecke> _alle = {};

  /// Brücke zum Konto (Server-Adresse und Feld token); null, wenn das Konto nicht auf einem neuen Server liegt.
  static Bruecke? fuer(String base, String? token) {
    final api = Sitzungen.fuer(base, token);
    final n = NeuToken.aus(token);
    if (api == null || n == null) return null;
    final key = n.tokens.sitzung;
    final b = _alle[key];
    if (b != null && identical(b.api, api)) return b;
    return _alle[key] = Bruecke._(api, n.mandant);
  }

  // Zwischenspeicher für selten geänderte Daten
  _HwStand _hw = _HwStand(null);
  J? _konfig;
  DateTime _konfigZeit = DateTime(2000);
  J? _ich;
  List<String> _rechte = const [];
  String _orgName = '';
  final Map<String, J> _lageEinst = {};
  DateTime _lageZeit = DateTime(2000);

  /// Beacons der Fahrzeuge (Kennung der App → Fahrzeug mit uuid, major, minor) aus fahrzeuge/beacons.
  final Map<int, J> _beacons = {};

  /// Dokumentenablage (GET dokumente), kurz zwischengespeichert: incident/state und me brauchen sie bei jeder Abfrage.
  J? _ablage;
  DateTime _ablageZeit = DateTime(2000);

  /// Einsatzkonzepte des aktuellen Einsatzes (einsaetze/{id}/konzepte), kurz zwischengespeichert.
  J? _konzepte;
  String? _konzepteEinsatz;
  DateTime _konzepteZeit = DateTime(2000);

  /// Messstationen des BAFU (umwelt/messstationen), kurz zwischengespeichert; der Server hält die Werte 5 Minuten.
  J? _stationen;
  DateTime _stationenZeit = DateTime(2000);

  /// Fliessabschnitte und Vorhersage des Einsatzes, alle Abschnitte der Verwaltung («Ganzer Flusslauf»), kurz zwischengespeichert.
  final Map<String, (DateTime, Object?)> _fliess = {};

  /// Funk des aktuellen Einsatzes (einsaetze/{id}/funk), für Stummschaltungen beim Beitritt.
  J? _funk;

  /// Tokens neuer Links für Externe (Link-ID → Token); der Server zeigt sie nur beim Anlegen.
  final Map<String, String> _gastTokens = {};

  /// Kanal und Identität der aktuellen Konferenz (für Austritt und eigene Stummschaltung).
  String? _konfKanal;
  String? _konfIdent;

  /// Einsatz, auf den sich die Aktionen beziehen (der zuletzt in incident/state gelieferte).
  String? einsatz;

  /// Letzte Lage des aktuellen Einsatzes (für Aktionen, die Daten daraus brauchen).
  J? _lage;

  String _t(String pfad) => 'api/t/${Uri.encodeComponent(mandant)}/$pfad';

  Future<dynamic> _get(String pfad) => api.senden('GET', pfad, null);
  Future<dynamic> _post(String pfad, [Object? body]) => _schreiben('POST', pfad, body);
  Future<dynamic> _put(String pfad, Object? body) => _schreiben('PUT', pfad, body);
  Future<dynamic> _del(String pfad) => _schreiben('DELETE', pfad, null);

  /// Schreibende Anfrage. Verlangt der Server eine Ausnahme für Rang oder Ausbildung, geht nach dem Ja der Person genau diese Anfrage
  /// nochmals hinaus, mit rangBestaetigt bzw. ausbildungBestaetigt im Inhalt, ohne Inhalt als Query-Parameter; sonst bleibt es beim
  /// Fehler, und nichts ändert sich. Fehlt beides, gilt eine Antwort für beides.
  Future<dynamic> _schreiben(String methode, String pfad, Object? body) async {
    final leer = methode == 'POST' ? const <String, dynamic>{} : null;
    final Map<String, bool> ja;
    try {
      return await api.senden(methode, pfad, body ?? leer);
    } on ApiFehler catch (f) {
      if (f.code == codeRangBestaetigen && await rangausnahme(f.rang)) {
        ja = {'rangBestaetigt': true};
      } else if (f.code == codeAusbildungBestaetigen && await ausbildungsausnahme(f.mangel)) {
        ja = {'ausbildungBestaetigt': true, if (f.rang != null) 'rangBestaetigt': true};
      } else {
        rethrow;
      }
    }
    return body is Map
        ? api.senden(methode, pfad, {...body, ...ja})
        : api.senden(methode, '$pfad${pfad.contains('?') ? '&' : '?'}${ja.keys.map((k) => '$k=true').join('&')}', body ?? leer);
  }

  String _e([String pfad = '']) {
    final id = einsatz;
    if (id == null) throw ApiError('Kein aktiver Einsatz', 404);
    return _t('einsaetze/$id${pfad.isEmpty ? '' : '/$pfad'}');
  }

  /// Einsatz des Aufrufs: «inc» im Inhalt (vorgemerkte Aktion, Knopf einer Meldung), sonst der angezeigte
  String _fuer(J body) => Ids.guid(body['inc']) ?? einsatz ?? (throw ApiError('Kein aktiver Einsatz', 404));

  /// Vorgaben zur Ansicht «Anfahrt»; null auf einem Server, der sie nicht kennt. Bei einer Störung gilt der letzte Stand.
  Future<J?> _anfahrt() async {
    try {
      final a = await _fliessHolen('anfahrt', _t('anfahrt'), 300);
      return a is Map ? anfahrtAlt(Map<String, dynamic>.from(a)) : null;
    } on ApiFehler catch (_) {
      final a = _fliess['anfahrt']?.$2;
      return a is Map ? anfahrtAlt(Map<String, dynamic>.from(a)) : null;
    }
  }

  static const _ok = <String, dynamic>{'ok': true};

  /// Sitzung der Webansicht (NT-11): eigene Sitzung für die WebView, die vorherige dieser App endet dabei.
  String? _webansicht;

  /// Erneuerungstoken für die Web-App in der WebView (localStorage «sw.erneuerungstoken»).
  Future<String> webansicht() async {
    final t = await _post('api/konto/sitzungen/webansicht', {'vorherige': _webansicht}) as J;
    _webansicht = t['sitzungId'] as String?;
    return t['erneuerungstoken'] as String;
  }

  /// Seite der PHP-Version (admin.html#meine usw.) → Pfad der neuen Web-App.
  String webPfad(String page) {
    final m = Uri.encodeComponent(mandant);
    // Ziel einer Benachrichtigung: Seite der Organisation, mit «/» am Anfang eine ausserhalb (z. B. das eigene Konto)
    if (page.startsWith('ziel.html#')) {
      final z = page.substring('ziel.html#'.length);
      return z.startsWith('/') ? z.replaceFirst(RegExp('^/+'), '') : 'o/$m/$z';
    }
    final teile = page.split('#'), datei = teile.first.split('?').first, anker = teile.length > 1 ? teile[1] : '';
    final q = Uri.splitQueryString(page.contains('?') ? page.split('?')[1].split('#').first : '');
    return switch (datei) {
      'admin.html' => switch (anker) {
        'meine' => 'o/$m/meine-einsaetze',
        'kalender' => 'o/$m/kalender',
        _ => 'o/$m',
      },
      'hilfe.html' => 'hilfe',
      'legal.html' => 'rechtliches/$m',
      'kennlinie.html' => 'o/$m/sicherheit',
      'lagebild.html' => Ids.guid(q['inc']) == null ? 'o/$m/einsaetze' : 'o/$m/einsaetze/${Ids.guid(q['inc'])}',
      _ => 'o/$m',
    };
  }

  /// PLS aus dem Startformular, bis die startende Person ihn setzen darf.
  final _plsOffen = <String, J>{};

  Future<void> _plsNachtragen() async {
    final id = einsatz, p = id == null ? null : _plsOffen[id];
    if (p == null) return;
    try {
      await _put(_e('pls'), p);
      _plsOffen.remove(id);
    } on ApiFehler catch (f) {
      if (f.status != 403) _plsOffen.remove(id);
    }
  }

  /// Datei einer Route der PHP-Version (photo/get, doc/get, voice/get) über die neue API.
  Future<({List<int> daten, String typ})> datei(String route, Map<String, String> q, {int inc = 0, Duration timeout = const Duration(seconds: 60)}) async {
    try {
      if (inc > 0) einsatz = Ids.guid(inc) ?? einsatz;
      final String pfad;
      switch (route) {
        case 'photo/get':
          pfad = '${_e('fotos/${Ids.muss(q['id'])}/bild')}${q['t'] == '1' ? '?vorschau=true' : ''}';
        case 'doc/get':
          pfad = _t('dokumente/eintraege/${Ids.muss(q['id'])}/datei');
        case 'voice/get':
          pfad = _e('funk/durchsagen/${Ids.muss(q['id'])}/audio');
        case 'kataster/foto':
          pfad = '${_t('lage/stellen/${materialGuid(q['stelle'])}/fotos/${materialGuid(q['foto'])}')}${q['t'] == '1' ? '?vorschau=true' : ''}';
        case 'kataster/einsatzfoto':
          pfad = '${_t('einsaetze/${materialGuid(q['einsatz'])}/fotos/${materialGuid(q['foto'])}/bild')}${q['t'] == '1' ? '?vorschau=true' : ''}';
        case 'wetter/wind/bild':
          pfad = _t('umwelt/wetter/wind/bild${_abfrage({'einsatz': _wetterEinsatz(q), 'zeit': q['zeit']})}');
        case 'wetter/regen':
          pfad = _t('umwelt/wetter/regen${_abfrage({'einsatz': _wetterEinsatz(q), 'zeit': q['zeit'], 'prognose': q['prognose'] == '1' ? 'true' : null, 'stand': q['stand']})}');
        default:
          throw ApiError('Auf dem neuen Server noch nicht verfügbar', 501);
      }
      return await api.laden(pfad, timeout: timeout);
    } on ApiFehler catch (f) {
      throw ApiError(_text(f), f.status);
    } on StateError {
      throw ApiError('Eintrag nicht mehr vorhanden', 404);
    }
  }

  /// Was die App nach Beacons sucht (me.beacon_cfg), aus fahrzeuge/beacons; leer ohne Fahrzeuge oder Recht.
  Future<J> _beaconMe() async {
    J k;
    try {
      k = await _get(_t('fahrzeuge/beacons')) as J;
    } on ApiFehler catch (f) {
      if (f.status == 403 || f.status == 404) return {'beacon_cfg': null, 'beacon': 0};
      rethrow;
    }
    final liste = [
      for (final v in (k['fahrzeuge'] as List? ?? []).cast<J>())
        {
          'id': Ids.zahl(v['id'] as String),
          'name': v['name'],
          'uuid': '${v['uuid'] ?? ''}'.toUpperCase(),
          'major': zahl(v['major'])?.round(),
          'minor': zahl(v['minor'])?.round(),
          'mac': v['mac'],
          'water': 0,
        },
    ];
    _beacons
      ..clear()
      ..addAll({for (final v in liste) v['id'] as int: v});
    if (liste.isEmpty) return {'beacon_cfg': null, 'beacon': 0};
    final rssi = zahl(k['insassenRssi'])?.round() ?? -70;
    return {
      'beacon_cfg': {
        'uuids': [for (final u in (k['uuids'] as List? ?? [])) '$u'.toUpperCase()],
        'list': liste,
        'inc_s': zahl(k['abstandEinsatzS'])?.round() ?? 30,
        'home': wahr(k['ausserhalbErlaubt']) ? 1 : 0,
        'home_min': zahl(k['abstandAusserhalbMin'])?.round() ?? 15,
        'assign': 1,
        'link': 1,
        'assign_rssi': rssi,
        'link_rssi': rssi,
      },
      // Meldungen ausserhalb von Einsätzen regelt der neue Server allein über die Einstellung der Organisation
      'beacon': wahr(k['ausserhalbErlaubt']) ? 1 : 0,
    };
  }

  /// Gesehene Beacons ([{id, rssi}], Batterie [{id, pct}]) als Sichtung an fahrzeuge/sichtungen.
  Future<J?> _sichtung(List seen, List? batt, Object? lat, Object? lon, Object? acc, String? einsatzId) async {
    if (_beacons.isEmpty) await _beaconMe();
    final pct = {for (final x in (batt ?? const []).whereType<Map>()) zahl(x['id'])?.round(): zahl(x['pct'])?.round()};
    final beacons = [
      for (final x in seen.whereType<Map>())
        if (_beacons[zahl(x['id'])?.round()] case final v?)
          {'uuid': v['uuid'], 'major': v['major'], 'minor': v['minor'], 'rssi': zahl(x['rssi'])?.round(), 'batterieProzent': pct[zahl(x['id'])?.round()]},
    ];
    if (beacons.isEmpty || zahl(lat) == null || zahl(lon) == null) return null;
    return await _post(_t('fahrzeuge/sichtungen'), {'einsatzId': einsatzId, 'breite': zahl(lat), 'laenge': zahl(lon), 'genauigkeitM': zahl(acc), 'beacons': beacons}) as J?;
  }

  /// Fahrzeuge der Lage (FahrzeugeDto) in der Form von incident/state «veh».
  static J _fahrzeuge(J f, String? einsatzId) {
    final l = (f['fahrzeuge'] as List? ?? []).cast<J>();
    final arten = <String, J>{};
    for (final v in l) {
      arten[v['artId'] as String] = {
        'id': Ids.zahl(v['artId'] as String),
        'name': v['art'],
        'sym': v['symbol'] ?? (wahr(v['wasserfahrzeug']) ? '🚤' : '🚐'),
        'persons': wahr(v['nimmtPersonen']) ? 1 : 0,
        'water': wahr(v['wasserfahrzeug']) ? 1 : 0,
      };
    }
    // Platz je Träger: die DTO nennt je Fahrzeug die möglichen Träger, ohne Höchstzahl
    final platz = <String, Map<String, J>>{};
    for (final v in l) {
      for (final t in (v['traeger'] as List? ?? []).cast<String>()) {
        final art = '${Ids.zahl(v['artId'] as String)}';
        platz.putIfAbsent(t, () => {})[art] = {'n': l.where((x) => x['traegerId'] == t && x['artId'] == v['artId']).length, 'max': null};
      }
    }
    return {
      'kinds': arten.values.toList(),
      'list': [
        for (final v in l)
          {
            'id': Ids.zahl(v['id'] as String),
            'kind_id': Ids.zahl(v['artId'] as String),
            'name': v['name'],
            'abbr': v['kuerzel'],
            'color': v['farbe'],
            'lat': zahl(v['breite']),
            'lon': zahl(v['laenge']),
            'acc': zahl(v['genauigkeitM']),
            'seen_at': sek(v['gesehen']),
            'inc': einsatzId != null && v['gesehen'] != null ? 1 : 0,
            'batt': zahl(v['batterieProzent'])?.round(),
            'batt_at': null,
            'batt_mv': null,
            'carrier_id': Ids.zahl(v['traegerId'] as String?),
            'carrier_manual': wahr(v['vonHand']) ? 1 : 0,
            'room': platz[v['id']] ?? const <String, dynamic>{},
            'room_all': {'n': l.where((x) => x['traegerId'] == v['id']).length, 'max': null},
            'crew': [for (final k in (v['anBord'] as List? ?? []).cast<String>()) Ids.zahl(k)],
            'unready': v['nichtEinsatzbereit'] != null ? 1 : 0,
            'unready_note': v['nichtEinsatzbereit'],
            'defects': v['maengel'] ?? const [],
          },
      ],
      'hints': const [],
      'stale_min': zahl(f['blassMin'])?.round() ?? 30,
      'can_link': wahr(f['verbindbar']) ? 1 : 0,
    };
  }

  /// Fotos eines Einsatzes (FotosDto) in der Form von incident/state «photos».
  /// Funk im Format des alten Servers (incident/state.voice): Kanäle, Durchsagen, Konferenz, für die Leitung alle Kanäle und Links für Externe.
  /// Die Anwesenheit in den Konferenzen liefert der neue Server nicht; conf_list enthält nur die eigene Teilnahme (für die Stummschaltung).
  Future<J?> _funkZustand(bool mitDurchsagen) async {
    final f = _funk = await _get(_e('funk')) as J;
    if (!wahr(f['an'])) return null;
    final kanaele = [
      for (final k in (f['kanaele'] as List? ?? []))
        if (wahr((k as J)['hoeren']) || wahr(k['sprechen'])) k,
    ];
    final items = <J>[];
    if (mitDurchsagen && wahr(f['durchsagen'])) {
      final l = await _get(_e('funk/durchsagen')) as List? ?? [];
      for (final d in l.length > 200 ? l.sublist(l.length - 200) : l) {
        final x = d as J;
        items.add({
          'id': Ids.zahl(x['id'] as String),
          'ch': Ids.zahl(x['kanalId'] as String),
          'uid': Ids.zahl(x['kontoId'] as String?),
          'name': x['name'],
          'guest': wahr(x['extern']) ? 1 : 0,
          'rec_at': sek(x['aufgenommen']),
          'at': sek(x['gesendet']),
          'dur': x['dauerMs'],
          'audio': wahr(x['aufnahme']) ? 1 : 0,
          'tr': x['transkript'],
          'trs': x['transkriptStand'] == 'offen' ? 1 : 0,
        });
      }
    }
    final stumm = [for (final x in (f['stumm'] as List? ?? [])) '$x'];
    final letzte = items.isEmpty ? null : items.last;
    final leitung = wahr(f['leitung']);
    final an = {for (final k in kanaele) k['id']};
    return {
      'ch': [for (final k in kanaele) funkKanal(k)],
      ...funkRufnamen(f),
      'items': items,
      'v': letzte?['id'] ?? 0,
      'vu': letzte?['uid'],
      'ann': wahr(f['durchsagen']) ? 1 : 0,
      'conf': wahr(f['konferenz']) ? 1 : 0,
      'conf_list': [
        if (_konfKanal != null && _konfIdent != null) {'ch': Ids.zahl(_konfKanal), 'ident': _konfIdent, 'name': '', 'muted': stumm.contains('$_konfKanal:$_konfIdent') ? 1 : 0},
      ],
      'tr': 0,
      'max_s': f['maxSekunden'] ?? 60,
      'listen': wahr(f['mithoeren']) ? 1 : 0,
      'keep': '',
      if (leitung) ...{
        'all_ch': [
          for (final k in (f['alleKanaele'] as List? ?? [])) {...funkKanal(k), 'on': an.contains((k as J)['id']) ? 1 : 0},
        ],
        'inc_ch': 0,
        'guests': wahr(f['externe']) ? 1 : 0,
        'guest_speak': 1,
        'guest_links': [
          for (final g in (f['gaeste'] as List? ?? []))
            {
              'id': Ids.zahl((g as J)['id'] as String),
              'label': g['name'],
              'ch': Ids.zahl(g['kanalId'] as String),
              'speak': wahr(g['sprechen']) ? 1 : 0,
              'token': _gastTokens[g['id']] ?? '',
              'url': _gastTokens[g['id']] == null ? '' : _gastUrl(_gastTokens[g['id']]!),
              'created': sek(g['erstellt']),
              'opened_at': null,
            },
        ],
      },
    };
  }

  // ---------- Dokumente ----------
  static const _arten = {'datei': 'file', 'seite': 'page', 'link': 'link'};
  static const _abschnitte = {'bestaetigen': 'ack', 'favoriten': 'fav', 'standorte': 'place', 'einsatz': 'kind', 'zuletzt': 'recent', 'neu': 'new', 'ordner': 'folders'};
  static const _abschnittTitel = {
    'ack': 'Lesebestätigung offen',
    'fav': 'Favoriten',
    'place': 'An Standorten im Einsatzgebiet',
    'kind': 'Für diesen Einsatz',
    'recent': 'Zuletzt geöffnet',
    'new': 'Neu und geändert',
    'folders': 'Ordner',
  };
  static const _anzeige = {
    'pdf': 'pdf',
    'png': 'img',
    'jpg': 'img',
    'jpeg': 'img',
    'gif': 'img',
    'webp': 'img',
    'txt': 'text',
    'md': 'text',
    'csv': 'text',
    'mp3': 'audio',
    'm4a': 'audio',
    'wav': 'audio',
    'ogg': 'audio',
    'mp4': 'video',
    'webm': 'video',
    'mov': 'video',
  };

  /// Ablage laden (höchstens alle 30 s, frisch nach Änderungen); null ohne Recht.
  Future<J?> _ablageLaden({bool frisch = false}) async {
    if (!frisch && _ablage != null && DateTime.now().difference(_ablageZeit).inSeconds < 30) return _ablage;
    try {
      _ablage = await _get(_t('dokumente')) as J;
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
      _ablage = null;
    }
    _ablageZeit = DateTime.now();
    return _ablage;
  }

  static String _endung(String? name) {
    final n = name ?? '';
    final i = n.lastIndexOf('.');
    return i < 0 ? '' : n.substring(i + 1).toLowerCase();
  }

  /// Stand der eigenen Lesebestätigung (mine der PHP-Version: st ok/open/over, due).
  static J? _meinStand(J e) {
    if (!wahr(e['pflichtig'])) return null;
    final frist = sek(e['frist']);
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return {'st': wahr(e['bestaetigt']) ? 'ok' : (frist != null && frist < jetzt ? 'over' : 'open'), 'due': frist};
  }

  /// Eintrag in der Kurzform der PHP-Version (docShort).
  static J _eintrag(J e, List<String> zuletzt) {
    final art = _arten[e['art']] ?? 'page';
    final ext = _endung(e['dateiname'] as String?);
    final rang = zuletzt.indexOf(e['id'] as String);
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final pruefen = sek(e['ueberpruefenBis']);
    return {
      'id': Ids.zahl(e['id'] as String),
      'folder_id': Ids.zahl(e['ordnerId'] as String),
      'kind': art,
      'title': e['titel'],
      'descr': e['beschreibung'] ?? '',
      'tags': (e['schlagwoerter'] as List? ?? []).join(', '),
      'url': art == 'link' ? e['url'] : null,
      'ver': e['version'],
      'kinds': [for (final k in (e['einsatztypen'] as List? ?? [])) Ids.zahl(k as String)],
      'places': [for (final k in (e['standorte'] as List? ?? [])) Ids.zahl(k as String)],
      'offline': wahr(e['offline']) ? 2 : 1,
      'active': wahr(e['aktiv']) ? 1 : 0,
      'updated': sek(e['geaendert']),
      'review_at': pruefen,
      'review': pruefen != null && pruefen < jetzt ? 1 : 0,
      'file': art == 'file' && e['dateiname'] != null ? {'name': e['dateiname'], 'ext': ext, 'bytes': e['groesse'], 'pages': null, 'sha': null, 'show': _anzeige[ext] ?? 'dl', 'text': 0} : null,
      'fav': wahr(e['favorit']) ? 1 : 0,
      // zuletzt geöffnet: der neue Server liefert die Reihenfolge, nicht die Zeit
      'seen': rang < 0 ? null : jetzt - rang,
      'ack': wahr(e['pflichtig']) ? 1 : 0,
      'mine': _meinStand(e),
      'by': null,
      'imgs': 0,
    };
  }

  /// me.docs und me.docs_cfg (docMe, docCfgPub der PHP-Version).
  Future<J> _dokumenteMe() async {
    final a = await _ablageLaden();
    if (a == null) {
      return {
        'docs': {'on': 0, 'fav': <int>[], 'ack': <J>[], 'off': <J>[], 'edit': 0, 'sug_open': 0, 'sug': 0},
        'docs_cfg': null,
      };
    }
    final ordner = [for (final o in (a['ordner'] as List? ?? [])) o as J];
    final eintraege = [for (final e in (a['eintraege'] as List? ?? [])) e as J];
    final acks = [
      for (final e in eintraege)
        if (_meinStand(e) case final m? when m['st'] != 'ok') {'id': Ids.zahl(e['id'] as String), 'title': e['titel'], 'due': m['due'], 'st': m['st']},
    ]..sort((x, y) => ((x['due'] as int?) ?? 1 << 40).compareTo((y['due'] as int?) ?? 1 << 40));
    List<J> sicht(List? l) => [
      for (final k in l ?? [])
        if (_abschnitte[k] != null) {'k': _abschnitte[k], 'on': 1},
    ];
    return {
      'docs': {
        'on': ordner.isNotEmpty || eintraege.isNotEmpty ? 1 : 0,
        'fav': [
          for (final e in eintraege)
            if (wahr(e['favorit'])) Ids.zahl(e['id'] as String),
        ],
        'ack': acks,
        'off': [
          for (final e in eintraege)
            if (wahr(e['offline']) && (e['art'] != 'datei' || e['dateiname'] != null))
              {'id': Ids.zahl(e['id'] as String), 'ver': e['version'], 'kind': _arten[e['art']] ?? 'page', 'bytes': e['groesse'] ?? 0, 'sha': null, 'title': e['titel']},
        ],
        'edit': wahr(a['verwalten']) || ordner.any((o) => wahr(o['redigieren'])) ? 1 : 0,
        'sug_open': a['offeneVorschlaege'] ?? 0,
        'sug': ordner.any((o) => wahr(o['darfVorschlagen'])) ? 1 : 0,
      },
      'docs_cfg': {
        'types': <J>[],
        'n': 10,
        'menu_n': 5,
        'off_mb': a['offlineMb'],
        // eigene Anordnung der Abschnitte: der neue Server speichert sie nicht (Web-App: im Browser)
        'own': 0,
        'view': {'0': sicht(a['abschnitte'] as List?), for (final t in (a['jeTyp'] as List? ?? [])) '${Ids.zahl((t as J)['einsatztypId'] as String)}': sicht(t['abschnitte'] as List?)},
        'secs': _abschnittTitel,
        'ext': {'on': 0, 'guest': 0, 'link': 0, 'dl': 0},
      },
    };
  }

  /// incident/state.docs (docState): Einträge des Einsatztyps (kind_hit) und der festen Standorte im Einsatzgebiet.
  Future<J> _dokumenteEinsatz(String? typId, List orte) async {
    final a = await _ablageLaden();
    if (a == null) return {'on': 0, 'list': <J>[], 'ext': null};
    final zuletzt = [for (final z in (a['zuletzt'] as List? ?? [])) '$z'];
    final hier = orte.toSet();
    final l = <J>[];
    for (final e in (a['eintraege'] as List? ?? []).cast<J>()) {
      if (!wahr(e['aktiv'])) continue;
      final typ = typId != null && (e['einsatztypen'] as List? ?? []).contains(typId);
      final pl = [
        for (final s in (e['standorte'] as List? ?? []))
          if (hier.contains(Ids.zahl(s as String))) Ids.zahl(s),
      ];
      if (!typ && pl.isEmpty) continue;
      l.add({..._eintrag(e, zuletzt), 'places': pl, 'kind_hit': typ ? 1 : 0});
    }
    return {'on': 1, 'list': l, 'ext': null, 'ext_cfg': null};
  }

  /// Ordnerbaum, Einträge und Einstellungen wie die Route docs der PHP-Version; mit q zusätzlich die Treffer der Suche.
  Future<J> _dokumente(Map<String, String> q) async {
    final a = await _ablageLaden(frisch: true);
    if (a == null) throw ApiError('Dafür fehlt dir das Recht', 403);
    final zuletzt = [for (final z in (a['zuletzt'] as List? ?? [])) '$z'];
    final ordner = [for (final o in (a['ordner'] as List? ?? [])) o as J];
    final r = <String, dynamic>{
      'folders': [
        for (final o in ordner)
          {
            'id': Ids.zahl(o['id'] as String),
            'parent_id': Ids.zahl(o['elternId'] as String?),
            'name': o['name'],
            'descr': '',
            'active': 1,
            'lock': wahr(o['eingeschraenkt']) ? 1 : 0,
            'edit': wahr(o['redigieren']) ? 1 : 0,
            'sug': wahr(o['darfVorschlagen']) ? 1 : 0,
            'ext': wahr(o['teilbar']) ? 1 : 0,
          },
      ],
      'docs': [for (final e in (a['eintraege'] as List? ?? [])) _eintrag(e as J, zuletzt)],
      'cfg': (await _dokumenteMe())['docs_cfg'],
      'my_view': null,
    };
    final begriff = (q['q'] ?? '').trim();
    if (begriff.length == 1) r['hits'] = <J>[];
    if (begriff.length >= 2) {
      final t = await _get('${_t('dokumente/suche')}?begriff=${Uri.encodeQueryComponent(begriff)}') as List? ?? [];
      const felder = {'titel': 'title', 'schlagwoerter': 'tags', 'beschreibung': 'descr', 'inhalt': 'body', 'datei': 'file'};
      r['hits'] = [
        for (final h in t.cast<J>()) {'id': Ids.zahl(h['eintragId'] as String), 'where': felder[h['feld']] ?? h['feld'], 'page': h['seite'], 'snip': h['ausschnitt'], 'score': 0},
      ];
    }
    return r;
  }

  /// Ein Eintrag mit Inhalt und Versionen (Route doc der PHP-Version).
  Future<J> _dokument(String id) async {
    final d = await _get(_t('dokumente/eintraege/$id')) as J;
    final e = d['eintrag'] as J;
    final a = await _ablageLaden();
    final zuletzt = [for (final z in (a?['zuletzt'] as List? ?? [])) '$z'];
    return {
      ..._eintrag(e, zuletzt),
      'body': e['art'] == 'seite' ? (d['inhalt'] ?? '') : null,
      'url': e['url'],
      'imgs': <String, dynamic>{},
      'files': [
        for (final v in (d['versionen'] as List? ?? []).cast<J>())
          {
            'id': Ids.zahl(v['id'] as String),
            'ver': v['nummer'],
            'name': v['dateiname'],
            'ext': _endung(v['dateiname'] as String?),
            'bytes': v['groesse'],
            'pages': null,
            'at': sek(v['erstellt']),
            'by_name': v['von'],
            'has_text': 0,
            'show': _anzeige[_endung(v['dateiname'] as String?)] ?? 'dl',
          },
      ],
      'place_list': <J>[],
      'edit': wahr(e['redigieren']) ? 1 : 0,
      'sug': wahr(d['darfVorschlagen']) ? 1 : 0,
      'created': null,
      'created_by': null,
      'updated_by': null,
      'ext_ok': 0,
      'path': [
        for (final p in (d['pfad'] as List? ?? [])) {'id': 0, 'name': p},
      ],
      'my_ack': wahr(e['bestaetigt']) ? sek(e['geaendert']) : null,
    };
  }

  static const _vorschlagStand = {'offen': 'open', 'uebernommen': 'taken', 'abgelehnt': 'rejected', 'erledigt': 'done'};

  // ---------- Geodaten ----------
  /// Ausschnitt der Route overpass (around = [Radius, Breite, Länge] oder bbox = [Süd, West, Nord, Ost]) als Abfrage bzw. AusschnittAnfrage.
  static J _ausschnitt(J body) {
    final a = body['around'], b = body['bbox'];
    if (a is List && a.length >= 3) return {'radius': zahl(a[0]), 'breite': zahl(a[1]), 'laenge': zahl(a[2])};
    if (b is List && b.length >= 4) return {'sued': zahl(b[0]), 'west': zahl(b[1]), 'nord': zahl(b[2]), 'ost': zahl(b[3])};
    throw ApiError('Ungültiger Ausschnitt', 400);
  }

  /// Gewässernetz im Format von Overpass (elements mit nodes und geometry); steht es noch aus, wie die PHP-Version
  /// 502 mit query und servers, damit das Gerät selbst fragt (overpassNet).
  Future<J> _gewaessernetz(J body) async {
    final q = Uri(
      queryParameters: {
        for (final e in _ausschnitt(body).entries)
          if (e.value != null) e.key: '${e.value}',
      },
    ).query;
    final n = await _get('api/geodaten/gewaessernetz?$q') as J;
    if (n['stand'] == 'Ausstehend') {
      throw ApiError('Gewässernetz nicht verfügbar', 502, {'query': n['abfrage'], 'servers': n['server'] ?? <String>[]});
    }
    return {
      'elements': [
        for (final w in (n['wege'] as List? ?? []).cast<J>())
          {
            'type': 'way',
            'id': w['id'],
            'nodes': w['knoten'],
            'geometry': [
              for (final p in (w['punkte'] as List? ?? []).cast<List>()) {'lat': p[0], 'lon': p[1]},
            ],
            'tags': {'waterway': w['art'], 'name': w['name']},
          },
      ],
      'src': n['quelle'],
    };
  }

  static J _objekt(J o) => {
    'ref': o['ref'],
    'kind': o['art'],
    'name': o['name'] ?? '',
    'water': o['gewaesser'],
    'tags': o['merkmale'] ?? <String, dynamic>{},
    'lat': zahl(o['breite']),
    'lon': zahl(o['laenge']),
    'pts': o['punkte'],
    'line': wahr(o['linie']) ? 1 : 0,
  };

  /// Arten der Objekte am Gewässer (geo_kinds), einmal je Sitzung.
  List<J>? _objektarten;
  Future<List<J>> _geoArten() async {
    if (_objektarten != null) return _objektarten!;
    final l = await _get('api/geodaten/objektarten') as List? ?? [];
    return _objektarten = [
      for (final a in l.cast<J>()) {'k': a['schluessel'], 'name': a['bezeichnung'], 'abbr': a['kuerzel'], 'icon': a['symbol'], 'live': 1},
    ];
  }

  /// Adresse der Gastseite Funk in der Web-App (gast/funk/{mandant}/{token}).
  String _gastUrl(String token) => '${api.basis}gast/funk/${Uri.encodeComponent(mandant)}/${Uri.encodeComponent(token)}';

  static J _fotos(J f) {
    final e = f['einstellungen'] as J? ?? const {};
    return {
      'list': [
        for (final x in (f['fotos'] as List? ?? []).cast<J>())
          {
            'id': Ids.zahl(x['id'] as String),
            'uid': Ids.zahl(x['kontoId'] as String?),
            'name': x['person'],
            'at': sek(x['aufnahme']),
            'lat': zahl(x['breite']),
            'lon': zahl(x['laenge']),
            'acc': zahl(x['genauigkeit']),
            'dir': zahl(x['richtung']),
            'note': x['bemerkung'],
            'w': 0,
            'h': 0,
            'edit': wahr(x['aendern']) ? 1 : 0,
          },
      ],
      'px': zahl(e['kante'])?.round() ?? 1600,
      'q': zahl(e['qualitaet'])?.round() ?? 75,
      'mb': zahl(e['speicherMb'])?.round() ?? 50,
      'used': zahl(f['belegtBytes'])?.round() ?? 0,
    };
  }

  /// Luftfahrzeug (LuftfahrzeugDto) in der Form von incident/air: Höhe in Fuss, Geschwindigkeit in Knoten.
  static J _luftfahrzeug(J x) {
    final h = zahl(x['hoeheM']), v = zahl(x['geschwindigkeitMs']);
    return {
      'hex': x['hex'],
      'cs': x['rufzeichen'],
      'reg': x['kennzeichen'],
      'type': x['typ'] ?? x['beschreibung'],
      'rescue': x['rettung'],
      'cat': wahr(x['helikopter']) ? 'A7' : null,
      'lat': zahl(x['breite']),
      'lon': zahl(x['laenge']),
      'alt': h == null ? null : h / .3048,
      'gnd': wahr(x['amBoden']) ? 1 : 0,
      'gs': v == null ? null : v * 3.6 / 1.852,
      'trk': zahl(x['kurs']),
      'at': sek(x['gesehen']),
    };
  }

  /// Eine Route der PHP-Version beantworten.
  Future<J> call(String route, {J? body, Map<String, String>? query, int inc = 0}) async {
    final b = body ?? const <String, dynamic>{};
    try {
      if (inc > 0) einsatz = Ids.guid(inc) ?? einsatz;
      final h = _routen[route];
      if (h == null) throw ApiError('Auf dem neuen Server noch nicht verfügbar', 501);
      return await h(this, b, query ?? const {});
    } on ApiFehler catch (f) {
      throw ApiError(_text(f), f.status, null, f.code, f.mangel);
    } on StateError {
      throw ApiError('Eintrag nicht mehr vorhanden', 404);
    }
  }

  static String _text(ApiFehler f) {
    if (f.status == 0) return 'Keine Verbindung zum Server';
    if (f.status == 401) return 'Bitte neu anmelden';
    if (rangFehler[f.code] ?? ausbildungFehlerText(f.code, f.mangel) case final t?) return t;
    if (nachsorgeFehler[f.code] ?? meldungFehler[f.code] ?? massnahmeFehler[f.code] ?? rundgangFehler[f.code] ?? umfrageFehler[f.code] ?? funkFehler[f.code] case final t?) return t;
    if (f.status == 403) return f.titel ?? 'Keine Berechtigung';
    return f.titel ?? 'Fehler ${f.status} (${f.code})';
  }

  // ---------- Stammdaten ----------

  Future<J> _konfiguration({bool neu = false}) async {
    if (!neu && _konfig != null && DateTime.now().difference(_konfigZeit).inSeconds < 60) return _konfig!;
    _konfig = await _get(_t('einsatzkonfiguration')) as J;
    _konfigZeit = DateTime.now();
    return _konfig!;
  }

  Future<J> _lageEinstellungen(String? typ) async {
    final k = typ ?? '';
    if (DateTime.now().difference(_lageZeit).inSeconds > 120) _lageEinst.clear();
    final c = _lageEinst[k];
    if (c != null) return c;
    final j = await _get(_t('lage/einstellungen${typ == null ? '' : '?einsatztyp=$typ'}')) as J;
    _lageZeit = DateTime.now();
    return _lageEinst[k] = j;
  }

  static J _karte(J k) {
    final a = k['abdeckung'];
    return {
      'k': k['schluessel'],
      'label': k['name'],
      'url': k['url'],
      'attr': k['quellenangabe'],
      'nat': k['nativZoom'],
      'max': k['maxZoom'],
      'sub': k['subdomains'] ?? '',
      if (a is List && a.length == 4)
        'bounds': [
          [a[0], a[1]],
          [a[2], a[3]],
        ],
    };
  }

  static J _karten(J einst) => {
    'maps': [
      for (final k in (einst['karten'] as List? ?? []))
        if ((k as J)['art'] != 'vektor') _karte(k),
    ],
    'map_def': einst['standardKarte'],
    // Fachkarten von geo.admin.ch (Issue #184); fehlt bei älteren Servern
    if (einst['fachebenen'] is List) 'overlays': einst['fachebenen'],
  };

  J _typ(J t) {
    final aus = (t['funktionenAus'] as List? ?? []).cast<String>();
    final f = <String, int>{for (final x in (_konfig?['funktionen'] as List? ?? [])) '$x': aus.contains(x) ? 0 : 1};
    return {
      'id': Ids.zahl(t['id'] as String),
      'name': t['name'],
      'color': t['farbe'],
      'alarm': _stufen[t['alarmstufe']] ?? 'crit',
      'msg_lvl': _stufen[t['wirksameStufeNachrichten']] ?? 'normal',
      'end_lvl': _stufen[t['wirksameStufeEnde']] ?? 'normal',
      'rec': wahr(t['aufzeichnung']) ? 1 : 0,
      'air': wahr(t['helikopter']) ? 1 : 0,
      'persons': wahr(t['einzelpersonen']) ? 1 : 0,
      'open_all': wahr(t['fuerAlleSichtbar']) ? 1 : 0,
      'plans': wahr(t['planungen']) ? 1 : 0,
      'sec': kat(t['kategorie']),
      'ref': switch (t['bezug']) {
        'Pflicht' => 2,
        'Optional' => 1,
        _ => 0,
      },
      'snd': t['wirksamerTon'],
      'grp_off': [for (final g in (t['gruppenAus'] as List? ?? [])) Ids.zahl('$g')],
      'grp_def': [for (final g in (t['gruppenVorauswahl'] as List? ?? [])) Ids.zahl('$g')],
      // einen Sicherungsdienst startet man nur aus seiner Planung
      'can': !wahr(t['sicherungsdienst']) && (_rechte.contains('inc_lead') || _rechte.isNotEmpty) ? 1 : 0,
      'features': f,
      // Meldung beim Start: Format des Typs, sonst der Organisation, leer = Vorgabe; null = der Server kennt es nicht, dann kein Vorschlag
      'fmt': _kenntOrt ? '${t['meldungsformat'] ?? (_konfig?['einstellungen'] as J?)?['meldungsformat'] ?? ''}' : null,
    };
  }

  /// Einsatzort samt Meldungsformat und LS beim Start; ältere Server kennen die Funktion nicht
  bool get _kenntOrt => (_konfig?['funktionen'] as List? ?? const []).contains('ort');

  List<J> _typen(J k) => [
    for (final t in (k['einsatztypen'] as List? ?? []))
      if (wahr((t as J)['aktiv'])) _typ(t),
  ];

  J? _typVon(String? id) {
    for (final t in (_konfig?['einsatztypen'] as List? ?? [])) {
      if ((t as J)['id'] == id) return t;
    }
    return null;
  }

  Future<J> _me() async {
    final ich = _ich = await _get('api/konto/ich') as J;
    final r = await _get(_t('meine-rechte')) as J;
    _rechte = (r['rechte'] as List? ?? []).cast<String>();
    _orgName = '${r['name'] ?? ''}';
    final k = await _konfiguration(neu: true);
    final einst = await _lageEinstellungen(null);
    final typen = _typen(k);
    return {
      'me': {
        'id': Ids.zahl(ich['id'] as String),
        'username': ich['anmeldename'],
        'name': ich['name'],
        'email': ich['email'],
        'must_change': wahr(ich['passwortWechselNoetig']) ? 1 : 0,
        'totp': {'on': wahr(ich['zweiFaktorAktiv']) ? 1 : 0},
        'perms': _rechte,
        'module': r['module'],
        if (r['funktionen'] != null) 'funktionen': r['funktionen'], // ein älterer Server liefert das Feld nicht
        // Rangsystem eingeschaltet: Nur dann lädt die App die Ränge; ein älterer Server liefert das Feld nicht
        if (r['rangsystem'] == true) 'ranks': 1,
        if (r['ausbildungen'] == true) 'quals': 1, // ebenso die Ausbildungen
        'is_admin': wahr(r['istSystemadministrator']) ? 1 : 0,
        'exercise_mode': wahr(ich['uebungsmodus']) ? 1 : 0,
        'speed_unit': ich['geschwindigkeit'],
        // Ansicht «Anfahrt» (vorgabe|ein|aus) und Eintreffzeit; ein älterer Server liefert beides nicht
        if (ich['anfahrt'] != null) 'anfahrt': ich['anfahrt'],
        if (ich['eintreffzeitAutomatisch'] != null) 'eta_auto': wahr(ich['eintreffzeitAutomatisch']) ? 1 : 0,
        'lang': ich['sprache'],
        'org': _orgName,
        'org_info': {'name': _orgName},
        'coord_default': einst['koordinatensystem'],
        'speed_default': 'kmh',
        'rd_speeds': einst['vergleichsgeschwindigkeiten'] ?? [],
        'nav_apps': einst['navigationsApps'] ?? [],
        'nav_default': einst['navigationStandard'],
        'symbols': [
          for (final s in (einst['symbole'] as List? ?? [])) {'k': (s as J)['schluessel'], 'set': s['satz'], 'cat': s['kategorie'], 'name': s['name'], 'bottom': wahr(s['ankerUnten']) ? 1 : 0},
        ],
        'sym_free': wahr(einst['ohneSymbol']) ? 1 : 0,
        'kinds': typen,
        'features': {for (final t in typen) '${t['id']}': t['features']},
        'version': null,
        'app_min': await _appMin(),
        'lock_screen': await _sperre(),
        'session': 1,
        ..._karten(einst),
        ...await _beaconMe(),
        ...await _dokumenteMe(),
        'hydro': await _meineStationen(),
        'ai': await _assistentMe(),
        ...await _lsKuerzel(),
        ...await _kartenknoepfe(),
      },
    };
  }

  /// Kartenknöpfe: Vorgabe je Einsatztyp und eigene Wahl je Gerätetyp. Kennt der Server sie nicht oder ist er gestört, fehlt das Feld.
  Future<J> _kartenknoepfe() async {
    try {
      return {'knoepfe': kartenknoepfeAlt(await _get(_t('kartenknoepfe')) as J)};
    } catch (_) {
      return const {};
    }
  }

  static J kartenknoepfeAlt(J k) => {
    'vorgaben': {
      for (final v in (k['vorgaben'] as List? ?? [])) '${Ids.zahl((v as J)['einsatztypId'] as String)}': v['knoepfe'],
    },
    'handy': k['handy'],
    'computer': k['computer'],
  };

  /// Kürzel für die letzte Sichtung (Issue #129) aus den Einstellungen der Organisation (darf jedes Mitglied lesen).
  /// Dazu ice_lead: ob die Einsatzleitung Notfallkontakte ohne eigenes Recht abrufen darf.
  /// Schlägt der Aufruf fehl, fehlt ls_kuerzel, und die App nimmt das zuletzt bekannte Kürzel (lsAusMe).
  Future<J> _lsKuerzel() => lsKuerzelAus(() => _get(_t('einstellungen')));

  /// Antwort von GET einstellungen in ls_kuerzel übersetzen; Fehler und unerwartete Antworten ergeben nichts.
  static Future<J> lsKuerzelAus(Future<dynamic> Function() laden) async {
    try {
      final e = await laden();
      if (e is! J) return const {};
      // ice_lead 0: Die Einsatzleitung darf Notfallkontakte nur mit eigenem Recht abrufen; ein älterer Server liefert das Feld nicht
      return {'ls_kuerzel': '${e['lsKuerzel'] ?? ''}', if (e['notfallkontakteLeitung'] is bool) 'ice_lead': wahr(e['notfallkontakteLeitung']) ? 1 : 0};
    } catch (_) {
      return const {};
    }
  }

  J _rolle(J r) => {
    'id': Ids.zahl(r['id'] as String),
    'name': r['name'],
    'color': r['farbe'],
    'is_lead': wahr(r['leitung']) ? 1 : 0,
    'is_post': wahr(r['posten']) ? 1 : 0,
    'can_message': r.containsKey('nachrichtenSenden') ? (wahr(r['nachrichtenSenden']) ? 1 : 0) : 1,
    'can_voice': r.containsKey('funkSenden') ? (wahr(r['funkSenden']) ? 1 : 0) : 1,
    'sec': kat(r['kategorie']),
  };

  J _option(J o) => {
    'id': Ids.zahl(o['id'] as String),
    'code': o['code'] ?? o['id'],
    'name': o['name'],
    'share_location': wahr(o['standortTeilen']) ? 1 : 0,
    'active': wahr(o['aktiv']) ? 1 : 0,
    'lead_rights': wahr(o['leitungsrechte']) ? 1 : 0,
    'counts': wahr(o['zaehlt']) ? 1 : 0,
    'sec': kat(o['kategorie']),
  };

  String? _optionCode(String? id) {
    for (final o in (_konfig?['einrueckoptionen'] as List? ?? [])) {
      if ((o as J)['id'] == id) return '${o['code']}';
    }
    return null;
  }

  /// Codes können je Kategorie gleich lauten: die Option der Kategorie des Einsatzes gewinnt.
  String? _optionId(String code, [String? kategorie]) {
    String? treffer;
    for (final o in (_konfig?['einrueckoptionen'] as List? ?? [])) {
      if ((o as J)['code'] != code && o['id'] != code) continue;
      if (kategorie == null || o['kategorie'] == kategorie) return o['id'] as String;
      treffer ??= o['id'] as String;
    }
    return treffer;
  }

  // ---- Hinweise im Menü: offene Feedbacks, offene Checklisten, eigene Abwesenheit ----

  Future<J> _hinweise() async {
    final fb = await _fliessHolen('meine:feedback', _t('meine/einsaetze/feedback'), 60) as J?;
    final cl = await _fliessHolen('meine:checklisten', _t('meine/checklisten'), 60) as J?;
    return {
      'fb_open': (fb?['anfragen'] as List?)?.length ?? 0,
      'chk_open': ((cl?['listen'] as List?)?.length ?? 0) + ((cl?['kontrollen'] as List?)?.length ?? 0),
      'my_abs': (await _abwesenheitJetzt())['my_abs'],
    };
  }

  /// laufende Abwesenheit der Person in der Form von absNow (kind abs/sus, until_at, note)
  Future<J> _abwesenheitJetzt() async {
    final v = await _fliessHolen('meine:verfuegbarkeit', _t('ich/verfuegbarkeit'), 60) as J?;
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    for (final a in (v?['abwesenheiten'] as List? ?? []).cast<J>()) {
      final von = sek(a['von']) ?? 0, bis = sek(a['bis']);
      if (von > jetzt || (bis != null && bis <= jetzt)) continue;
      final abs = {'id': Ids.zahl(a['id'] as String), 'kind': a['art'] == 'ausgesetzt' ? 'sus' : 'abs', 'from_at': von, 'until_at': bis, 'note': a['bemerkung']};
      return {'my_abs': abs, 'absent': 1};
    }
    return {'my_abs': null, 'absent': 0};
  }

  /// Schalter «Helikopter auf der Karte» im Einsatz: nur für Personen, die ihn umlegen dürfen
  Future<int?> _helikopterSchalter(bool an) async {
    if (!an) return null;
    final h = await _fliessHolen('heli:$einsatz', _e('helikopter'), 60) as J?;
    if (h == null || !wahr(h['schaltbar'])) return null;
    return wahr(h['an']) ? 1 : 0;
  }

  // ---- Planungen: startbare Planungen, Übungsplan, Übungsleitung ----

  Future<J?> _planungen({bool frisch = false}) async => await _fliessHolen('planungen', _t('planungen'), 30, frisch: frisch) as J?;

  static J _startbar(J p) => {'id': Ids.zahl(p['id'] as String), 'title': p['titel'], 'invited': wahr(p['aufgebot']) ? 1 : 0, 'sec': kat(p['kategorie']), 'at': sek(p['beginn'])};

  static J _planeintrag(J p) {
    final a = p['anmeldung'] as J?;
    return {
      'id': Ids.zahl(p['id'] as String),
      'guid': p['id'], // für die Routen shift/*
      'shifts': zahl(p['schichten'])?.round() ?? 0, // mit Schichten gilt die Anmeldung je Schicht
      'cancelled': wahr(p['abgesagt']) ? 1 : 0,
      'title': p['titel'],
      'kind': {'name': p['typname'], 'color': p['typfarbe']},
      'running': wahr(p['laeuft']) ? 1 : 0,
      'at': sek(p['beginn']),
      'end': sek(p['ende']),
      'loc': p['ort'] ?? '',
      'info': p['angaben'] ?? '',
      'leads': p['leitung'] ?? const [],
      'su': a == null
          ? null
          : {
              'may': wahr(a['darf']) ? 1 : 0,
              'open': wahr(a['offen']) ? 1 : 0,
              'until': sek(a['schluss']),
              'yes': zahl(a['ja'])?.round() ?? 0,
              'no': zahl(a['nein'])?.round() ?? 0,
              'groups': const [],
              'mine': a['meine'] == null ? null : {'status': wahr(a['meine']) ? 'yes' : 'no', 'note': a['meineBemerkung'] ?? ''},
              if (a['liste'] is List)
                'list': [
                  for (final r in (a['liste'] as List).cast<J>()) {'name': r['name'], 'status': wahr(r['teilnahme']) ? 'yes' : 'no', 'note': r['bemerkung'] ?? ''},
                ],
            },
    };
  }

  Future<J> _planungenOhneEinsatz() async {
    final p = await _planungen();
    return {
      'ex_plans': [for (final x in (p?['startbar'] as List? ?? []).cast<J>()) _startbar(x)],
      'ex_sched': [for (final x in (p?['plan'] as List? ?? []).cast<J>()) _planeintrag(x)],
      'ex_led': [for (final x in (p?['geleitet'] as List? ?? []).cast<J>()) _startbar(x)], // selbst geleitet, später oder ohne Termin: noch nicht startbar
    };
  }

  static const _elementArten = {'pls': 'pls', 'rettling': 'res', 'sichtung': 'seen', 'extern': 'ext', 'extern_weg': 'extdel'};

  /// Übungsstand des Einsatzes: Übungsleitung, Elemente (ex_injects) und Einsatzplan
  Future<J> _uebungEinsatz({bool frisch = false}) async {
    final u = await _fliessHolen('uebung:$einsatz', _e('uebung'), 30, frisch: frisch) as J?;
    final p = await _planungen();
    final out = <String, dynamic>{
      'ex_lead': u != null && wahr(u['leitung']),
      'start_plans': p == null ? null : [for (final x in (p['startbar'] as List? ?? []).cast<J>()) _startbar(x)],
    };
    if (u == null || !wahr(u['uebung'])) return out;
    out['ex_title'] = u['titel'];
    var n = 0;
    out['ex_injects'] = [
      for (final x in (u['elemente'] as List? ?? []).cast<J>())
        () {
          final d = x['daten'] as J;
          n++;
          return {
            'id': Ids.zahl(x['id'] as String),
            'kind': _elementArten[d['art']] ?? d['art'],
            'label': '$n',
            'name': d['name'] ?? '',
            'lat': zahl(d['breite']),
            'lon': zahl(d['laenge']),
            'msg': d['meldung'] ?? '',
            'ago': zahl(d['vorlauf'])?.round(),
            'auto': zahl(d['automatisch'])?.round(),
            'ref_id': Ids.zahl(d['bezugId'] as String?),
            'released': sek(x['freigegeben']),
          };
        }(),
    ];
    final plan = u['plan'] as J?;
    if (plan != null) {
      out['plan'] = {
        'title': plan['titel'],
        'doc': {
          'at': sek(plan['beginn']),
          'meet': plan['treffpunkt'] ?? '',
          'goal': plan['auftrag'] ?? '',
          'tasks': [
            for (final z in '${plan['auftraege'] ?? ''}'.split('\n').map((z) => z.trim()).where((z) => z.isNotEmpty))
              z.contains(':') ? {'who': z.substring(0, z.indexOf(':')).trim(), 'task': z.substring(z.indexOf(':') + 1).trim()} : {'who': '', 'task': z},
          ],
          'info': plan['angaben'] ?? '',
        },
      };
    }
    return out;
  }

  /// aktive Vorlagen für externe Einsatzkräfte (EX-02), für die Auswahl der Einsatzleitung
  Future<List<J>> _vorlagenExterne() async {
    final l = await _fliessHolen('vorlagen-externe', _t('vorlagen-externe'), 300) as List?;
    return [
      for (final v in (l ?? []).cast<J>())
        if (wahr(v['aktiv']))
          {
            'id': Ids.zahl(v['id'] as String),
            'name': v['name'],
            'descr': v['beschreibung'] ?? '',
            'role_id': Ids.zahl(v['spezialrolleId'] as String?),
            'abbr': v['kuerzel'] ?? '',
            'color': v['farbe'] ?? '',
            'lat': zahl(v['breite']),
            'lon': zahl(v['laenge']),
          },
    ];
  }

  // ---- Gemeinsamer Einsatz mit Partnerorganisationen (PO-06 bis PO-09) ----

  /// joint in der Form von jointState: Partner, gemeinsamer Kanal und Konferenz
  J? _gemeinsam(J lage, Map<String, int> f) {
    final g = lage['gemeinsam'] as J?;
    if (g == null) return null;
    final beendet = g['beendet'] != null;
    return {
      'id': Ids.zahl(einsatz),
      'host': wahr(g['gastgeber']) ? 1 : 0,
      'ended': beendet ? 1 : 0,
      'partners': [
        for (final o in (g['organisationen'] as List? ?? []).cast<J>())
          {'name': o['organisation'] ?? o['name'], 'host': wahr(o['gastgeber']) ? 1 : 0, 'down': o['fehler'] != null ? 1 : 0, 'ended': wahr(o['beendet']) ? 1 : 0, 'kind_name': ''},
      ],
      'msg': f['msg'] == 1 ? 1 : 0,
      'can_msg': wahr(g['darfSchreiben']) ? 1 : 0,
      'conf': f['voice'] == 1 ? 1 : 0,
      'msgs': [
        for (final m in (g['nachrichten'] as List? ?? []).cast<J>())
          {'id': Ids.zahl(m['id'] as String), 'at': sek(m['zeit']), 'name': m['name'], 'org_name': m['organisation'], 'text': m['text'], 'mine': wahr(m['eigene']) ? 1 : 0},
      ],
    };
  }

  static List<List<double>> _punktListe(Object? v) => [
    for (final p in (v as List? ?? []))
      if (p is List && p.length >= 2 && zahl(p[0]) != null && zahl(p[1]) != null) [zahl(p[0])!, zahl(p[1])!],
  ];

  /// Lage der Partner als Einträge in others (joint = 1), nur lesend
  Future<List<J>> _partnerlage() async {
    final l = await _fliessHolen('partnerlage:$einsatz', _e('gemeinsam/lage'), 15) as List?;
    final out = <J>[];
    var i = 0;
    for (final o in (l ?? []).cast<J>()) {
      i++;
      final pls = o['pls'] as J?;
      final team = [
        for (final k in (o['einsatzkraefte'] as List? ?? []).cast<J>())
          {
            'id': Ids.zahl(k['id'] as String),
            'name': k['name'],
            'role': k['rolle'] ?? '',
            'role_color': k['farbe'],
            'lat': zahl(k['breite']),
            'lon': zahl(k['laenge']),
            'pos_at': sek(k['standortZeit']),
            'phone': k['telefon'] ?? '',
          },
      ];
      out.add({
        'joint': 1,
        'k': 'o$i',
        'id': -i,
        'org_name': o['organisation'],
        'kind_name': '',
        'kind_color': '#888888',
        'message': '',
        'down': o['fehler'] != null ? 1 : 0,
        'host': 0,
        'phone_cfg': wahr(o['anrufen']) ? {'show': 1, 'call': 1} : null,
        'pls': [
          if (pls != null) {'lat': zahl(pls['breite']), 'lon': zahl(pls['laenge']), 'at': sek(pls['zeit'])},
        ],
        'pois': [
          for (final m in (o['markierungen'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(m['id'] as String), 'kind': _formen[m['form']] ?? 'point', 'name': m['name'], 'color': m['farbe'], 'sym': m['symbol'], 'pts': _punktListe(m['punkte'])},
        ],
        'res': <J>[],
        'ppl': team,
        'team': team,
        'ext': [
          for (final x in (o['externe'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(x['id'] as String), 'name': x['name'], 'abbr': x['kuerzel'] ?? '', 'color': x['farbe'], 'lat': zahl(x['breite']), 'lon': zahl(x['laenge'])},
        ],
        'veh': [
          for (final v in (o['fahrzeuge'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(v['id'] as String), 'name': v['name'], 'abbr': v['kuerzel'] ?? '', 'color': v['farbe'], 'lat': zahl(v['breite']), 'lon': zahl(v['laenge']), 'seen': sek(v['gesehen'])},
        ],
        'places': [
          for (final p in (o['standorte'] as List? ?? []).cast<J>())
            {
              'id': Ids.zahl(p['id'] as String),
              'name': p['name'],
              'abbr': p['kuerzel'] ?? '',
              'color': p['farbe'] ?? '',
              'line': p['form'] == 'Linie' ? 1 : 0,
              'area': p['form'] == 'Bereich' ? 1 : 0,
              'pts': _punktListe(p['punkte']),
              'lat': zahl(p['breite']),
              'lon': zahl(p['laenge']),
            },
        ],
      });
    }
    return out;
  }

  /// Übrige laufende eigene Einsätze blass auf der Karte (Issue #167): je Einsatz Lage und Lagebild, 30 s zwischengespeichert
  Future<List<J>> _andereEinsaetze(List<J> laufend, String aktuell) async {
    final out = <J>[];
    for (final e in laufend.where((e) => e['id'] != aktuell).take(5)) {
      final id = e['id'] as String;
      final lage = await _fliessHolen('andere:$id', _t('einsaetze/$id'), 30) as J?;
      if (lage == null) continue;
      final bild = await _fliessHolen('andere-bild:$id', _t('einsaetze/$id/lagebild'), 30) as J? ?? const <String, dynamic>{};
      final pls = bild['pls'] as J?;
      out.add({
        'id': Ids.zahl(id),
        'k': 'i${Ids.zahl(id)}',
        'kind_name': e['typname'],
        'kind_color': e['typfarbe'],
        'message': e['meldung'],
        'down': 0,
        'pls': [
          if (pls != null) {'lat': zahl(pls['breite']), 'lon': zahl(pls['laenge'])},
        ],
        'pois': [
          for (final m in (bild['markierungen'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(m['id'] as String), 'kind': _formen[m['form']] ?? 'point', 'name': m['name'], 'color': m['farbe'], 'sym': m['symbol'], 'pts': m['punkte']},
        ],
        'res': [
          for (final r in (lage['rettlinge'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(r['id'] as String), 'name': r['name'] ?? 'Rettling ${r['nummer']}', 'lat': zahl(r['breite']), 'lon': zahl(r['laenge']), 'rescued': r['gerettet'] != null ? 1 : 0},
        ],
        'ppl': [
          for (final p in (lage['einsatzkraefte'] as List? ?? []).cast<J>())
            if (p['breite'] != null) {'id': Ids.zahl(p['kontoId'] as String), 'name': p['name'], 'role': '', 'lat': zahl(p['breite']), 'lon': zahl(p['laenge'])},
        ],
        'ext': [
          for (final x in (lage['externe'] as List? ?? []).cast<J>())
            {'id': Ids.zahl(x['id'] as String), 'name': x['name'], 'abbr': x['kuerzel'] ?? '', 'lat': zahl(x['breite']), 'lon': zahl(x['laenge'])},
        ],
      });
    }
    return out;
  }

  // ---------- Einsatzlage ----------

  Future<J> _state(J b, Map<String, String> q) async {
    final k = await _konfiguration();
    if (_ich == null) await _me();
    final liste = [for (final e in (await _get(_t('einsaetze')) as List)) e as J];
    final laufend = liste.where((e) => e['beendet'] == null).toList()..sort((a, b) => '${b['alarmzeit']}'.compareTo('${a['alarmzeit']}'));
    final typen = _typen(k);
    J kurz(J e) {
      final t = _typVon(e['einsatztypId'] as String?);
      return {
        'id': Ids.zahl(e['id'] as String),
        'message': e['meldung'],
        'ort': ortAlt(e['einsatzort']),
        'alarm_at': sek(e['alarmzeit']),
        'kind_id': Ids.zahl(e['einsatztypId'] as String?),
        'kind_name': e['typname'],
        'kind_color': e['typfarbe'],
        'sec': kat(e['kategorie']),
        'mine': wahr(e['teilnehmend']) ? 1 : 0,
        'joined': wahr(e['teilnehmend']) ? 1 : 0,
        'alarm': wahr(e['aufgeboten']) ? 1 : 0,
        // eigene Rückmeldung auf das Aufgebot (Issue #180); later_realarm: der Server alarmiert bei «später» nochmals
        'reply': rueckArt[e['rueckmeldung']],
        'reply_at': sek(e['rueckgemeldet']),
        'comes_at': sek(e['kommtUm']),
        'later_realarm': t?['spaeterErneutAlarmieren'] == false ? 0 : 1,
        'ex_lead': 0,
        'paused': sek(e['unterbrochen']),
        'paused_until': sek(e['unterbrochenBis']),
        // ein Ernstfall alarmiert alle im Dienst kritisch, gleich welche Stufe der Einsatztyp hat
        'level': e['dienstId'] != null ? 'crit' : (_stufen[t?['alarmstufe']] ?? 'crit'),
        'dienst': Ids.zahl(e['dienstId'] as String?),
        'end_level': _stufen[t?['wirksameStufeEnde']] ?? 'normal',
      };
    }

    final gewaehlt = einsatz != null ? laufend.where((e) => e['id'] == einsatz).firstOrNull : null;
    // Im Ernstfall nimmt man an zwei Einsätzen teil, am Dienst und am Ernstfall: Der angezeigte zählt, sonst wie im Server der Ernstfall
    final dabei = laufend.where((e) => wahr(e['teilnehmend']));
    final eigener = dabei.where((e) => e['id'] == gewaehlt?['id']).firstOrNull ?? dabei.where((e) => e['dienstId'] != null).firstOrNull ?? dabei.firstOrNull;
    final e = gewaehlt ?? eigener ?? laufend.firstOrNull;
    final myInc = eigener == null ? null : {'id': Ids.zahl(eigener['id'] as String), 'mode': null, 'message': eigener['meldung'], 'kind_name': eigener['typname']};
    // Einsatz sichtbar, Lage aber nicht zugänglich: nur ein Hinweis im Menü
    var gesperrt = false;
    J? lage;
    if (e != null) {
      try {
        lage = await _get(_t('einsaetze/${e['id']}')) as J;
      } on ApiFehler catch (f) {
        if (f.status != 403) rethrow;
        gesperrt = true;
      }
    }
    if (e == null || lage == null) {
      einsatz = null;
      _lage = null;
      final einst = await _lageEinstellungen(null);
      return {
        'incident': null,
        'incidents': <J>[],
        'my_inc': null,
        'kinds': typen,
        'features': {for (final t in typen) '${t['id']}': t['features']},
        'places': <J>[],
        ...await _orteOhneEinsatz(typen),
        'docs': await _dokumenteEinsatz(null, const []),
        'flow_map': await _fliessKarteInfo(),
        ...await _unwetterOhneEinsatz(),
        ...await _hinweise(),
        ...await _planungenOhneEinsatz(),
        if (gesperrt) 'blocked': 1,
        'now': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ..._karten(einst),
      };
    }
    einsatz = e['id'] as String;
    _lage = lage;
    final ein = lage['einsatz'] as J;
    final ich = lage['ich'] as J;
    final funktionen = (lage['funktionen'] as List? ?? []).cast<String>();
    final F = <String, int>{for (final x in (k['funktionen'] as List? ?? [])) '$x': funktionen.contains(x) ? 1 : 0};
    J bild = {};
    try {
      bild = await _get(_e('lagebild')) as J;
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
    }
    J sicher = {};
    Object? schmutz; // SWRescue/SwiftwaterRescue#248
    // Rückzugsalarm: bei jedem Einsatztyp, für die Einsatzleitung auch ohne Teilnahme. Fehlt der Schlüssel «rz», kennt ihn der Server nicht.
    final rueckzug = <String, dynamic>{};
    if (teilnehmendVorab(lage) || wahr(ich['leitung'])) {
      try {
        final s = await _get(_e('sicherheit')) as J;
        if (s.containsKey('rueckzug')) rueckzug['rz'] = rueckzugAlt(s['rueckzug']);
        schmutz = s['schmutzwasser'];
        if (teilnehmendVorab(lage) && (F['sos'] == 1 || F['wtime'] == 1 || F['dman'] == 1)) sicher = s;
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    // Ein anderer Einsatz wird angezeigt: Ein Rückzugsalarm im eigenen darf nicht untergehen, auch nicht im zweiten (Dienst und Ernstfall)
    for (final x in dabei.where((x) => x['id'] != einsatz)) {
      try {
        final r = rueckzugAlt((await _get(_t('einsaetze/${x['id']}/sicherheit')) as J)['rueckzug']);
        if (r?['me'] is Map && (r!['me'] as Map)['st'] == 'keine') rueckzug['rz_inc'] = Ids.zahl(x['id'] as String);
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    // Sicherungsdienst, auch aus der Sicht seines Ernstfalls. Wird ein fremder Einsatz angezeigt, bleiben die Frage der Postenkontrolle und
    // der Ernstfall trotzdem erreichbar.
    var dienst = dienstAlt(lage['dienst']);
    if (dienst == null && eigener != null && eigener['id'] != einsatz && (eigener['dienstId'] != null || wahr(_typVon(eigener['einsatztypId'] as String?)?['sicherungsdienst']))) {
      try {
        dienst = dienstAlt((await _get(_t('einsaetze/${eigener['id']}')) as J)['dienst']);
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    final orte = F['place'] == 1 ? await _standorte() : const <String, dynamic>{};
    J? checks;
    if (F['check'] == 1 && teilnehmendVorab(lage)) {
      try {
        checks = _checklisten(await _get(_e('checklisten')) as J);
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    J? fahrzeuge;
    if (F['veh'] == 1) {
      try {
        final f = await _get(_e('fahrzeuge')) as J;
        if (wahr(f['sichtbar'])) fahrzeuge = _fahrzeuge(f, einsatz);
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    J? fotos;
    if (F['photos'] == 1) {
      try {
        fotos = _fotos(await _get(_e('fotos')) as J);
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    J? funk;
    if (F['voice'] == 1 && teilnehmendVorab(lage)) {
      try {
        funk = await _funkZustand(q.containsKey('vs'));
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }
    final typ = _typVon(ein['einsatztypId'] as String?);
    final stufe = ein['dienstId'] != null ? 'crit' : (_stufen[typ?['alarmstufe']] ?? 'crit');
    final einst = bild['einstellungen'] is J ? bild['einstellungen'] as J : await _lageEinstellungen(ein['einsatztypId'] as String?);
    final pls = bild['pls'] as J?;
    final since = int.tryParse(q['since'] ?? '') ?? 0;
    final optionen = {for (final o in (lage['einrueckoptionen'] as List? ?? [])) (o as J)['id']: o};
    final leitung = wahr(ich['leitung']);
    final teilnehmend = wahr(ich['teilnehmend']);
    final kraefte = [for (final x in (lage['einsatzkraefte'] as List? ?? [])) x as J];
    final meins = ich['kontoId'] as String? ?? _ich?['id'] as String?;
    final eigen = kraefte.where((x) => x['kontoId'] == meins).firstOrNull;
    if (myInc != null && eigener!['id'] == einsatz) myInc['mode'] = _optionCode(ich['einrueckoptionId'] as String?);

    final msgs = <J>[];
    final marks = <J>[];
    final msgAsk = <int>[]; // Antwort verlangt; endet mit «Antwort erhalten», darum ebenfalls ausserhalb
    final msgRcv = <String, List<J>>{}; // Zustellung je Nachricht: ändert sich später, darum nicht in messages (nur neue)
    for (final m in (lage['nachrichten'] as List? ?? [])) {
      final n = m as J;
      final id = Ids.zahl(n['id'] as String)!;
      final x = {
        'id': id,
        'from_user': Ids.zahl(n['kontoId'] as String?),
        'from_name': n['name'],
        'text': n['text'],
        'created': sek(n['zeit']),
        'recipients': (n['empfaenger'] as List? ?? []).isEmpty ? null : [for (final r in n['empfaenger'] as List) Ids.zahl('$r')],
        'lat': zahl(n['breite']),
        'lon': zahl(n['laenge']),
        'mark_lat': zahl(n['markeBreite']),
        'mark_lon': zahl(n['markeLaenge']),
        'task_id': Ids.zahl(n['auftragId'] as String?),
        'spoken': wahr(n['gesprochen']) ? 1 : 0,
        'erf': sek(n['erfasstUm']),
      };
      if (wahr(n['antwortVerlangt'])) msgAsk.add(id);
      if ((n['zustellung'] as List? ?? const []).isNotEmpty) msgRcv['$id'] = zustellungAlt(n['zustellung']);
      if (id > since) msgs.add(x);
      if (x['mark_lat'] != null) {
        marks.add({'id': id, 'from_user': x['from_user'], 'from_name': x['from_name'], 'text': x['text'], 'created': x['created'], 'lat': x['mark_lat'], 'lon': x['mark_lon']});
      }
    }
    msgs.sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));

    final inc = <String, dynamic>{
      'id': Ids.zahl(ein['id'] as String),
      'kind_id': Ids.zahl(ein['einsatztypId'] as String?),
      'kind': typ == null ? {'name': ein['typname'], 'color': ein['typfarbe']} : _typ(typ),
      'message': ein['meldung'],
      'lat': zahl(pls?['breite']),
      'lon': zahl(pls?['laenge']),
      'ort': ortAlt(lage['einsatzort']),
      'alarm_at': sek(ein['alarmzeit']),
      'pls_at': pls == null ? null : sek(pls['zeit']),
      'created_at': sek(ein['gestartet']),
      'created_by': Ids.zahl(ein['gestartetVon'] as String?),
      'created_name': ein['gestartetVonName'],
      'ended_at': sek(ein['beendet']),
      // zwischen zwei Schichten eines Sekundäreinsatzes
      'paused': sek(ein['unterbrochen']),
      'paused_until': sek(ein['unterbrochenBis']),
      'flow_ms': zahl(bild['fliessgeschwindigkeit']),
      'flow_src': bild['fliessQuelle'],
      'record': ein['aufzeichnung'] == 'Laeuft' ? 1 : 0,
      'open_join': wahr(ein['beitrittFuerAlle']) ? 1 : 0,
      'stop_on': (bild['flusssperren'] as J?)?['an'] == false ? 0 : 1,
      'stop_off': [for (final s in ((bild['flusssperren'] as J?)?['aus'] as List? ?? [])) Ids.zahl('$s')],
      'parent': ein['bezugId'] == null ? null : {'id': Ids.zahl(ein['bezugId'] as String)},
      'dienst': Ids.zahl(ein['dienstId'] as String?), // Ernstfall dieses Sicherungsdienstes
      'aufgebot': {'all': wahr(ein['alleAufgeboten']) ? 1 : 0},
      'public': 0,
    };

    final ortsteil = _orte(orte, bild, F['area'] == 1);
    inc['stop_on'] = ortsteil.remove('stop_on');
    inc['stop_off'] = ortsteil.remove('stop_off');
    final st = {
      'incident': inc,
      'incidents': [for (final x in laufend) kurz(x)],
      'others': [...await _andereEinsaetze(laufend, ein['id'] as String), if (lage['gemeinsam'] != null) ...await _partnerlage()],
      'joint': _gemeinsam(lage, F),
      'my_inc': myInc,
      'kinds': typen,
      'features': F,
      'participants': [
        for (final p in kraefte)
          {
            'user_id': Ids.zahl(p['kontoId'] as String),
            'name': p['name'],
            'mode': _optionCode(p['einrueckoptionId'] as String?) ?? optionen[p['einrueckoptionId']]?['name'],
            'role_id': Ids.zahl(p['spezialrolleId'] as String?),
            'lat': zahl(p['breite']),
            'lon': zahl(p['laenge']),
            'loc_at': sek(p['standortZeit']),
            'left_at': null,
            'joined_at': sek(p['angenommen']),
            if (p['telefon'] != null) 'phone': p['telefon'],
            'st': p['status'],
            'st_at': sek(p['statusSeit']),
            'eta': sek(p['eta']),
            if (p['anfahrt'] case final Map a) 'anf': {'m': a['marke'], 'at': sek(a['zuletzt'])},
            // gültige Ausbildungen; was fehlt, erfährt nur die Einsatzleitung
            if (p['ausbildungen'] case final List l when l.isNotEmpty) 'quals': [for (final a in l) (a as J)['name']],
            if (p['ausbildungFehlt'] case final String t when t.isNotEmpty) 'qual_miss': t,
            if (F['relief'] == 1) ...abloesungAlt(p, lage['spezialrollen']),
          },
      ],
      'me': !teilnehmend
          ? null
          : {
              'user_id': Ids.zahl(meins),
              'mode': _optionCode(ich['einrueckoptionId'] as String?),
              'role_id': Ids.zahl(ich['spezialrolleId'] as String?),
              'left_at': null,
              'lat': zahl(eigen?['breite']),
              'lon': zahl(eigen?['laenge']),
              'loc_at': sek(eigen?['standortZeit']),
            },
      'messages': msgs,
      'msg_marks': marks,
      'msg_rcv': msgRcv,
      'msg_ask': msgAsk,
      'anf': await _anfahrt(),
      'rescuees': [
        for (final r in (lage['rettlinge'] as List? ?? []))
          {
            'id': Ids.zahl((r as J)['id'] as String),
            'name': r['name'] ?? 'Rettling ${r['nummer']}',
            'descr': r['beschreibung'],
            'lat': zahl(r['breite']),
            'lon': zahl(r['laenge']),
            'rescued_at': sek(r['gerettet']),
            ..._rettlingPls(bild, r['id'] as String),
          },
      ],
      'ext_templates': F['ext'] == 1 && leitung ? await _vorlagenExterne() : <J>[],
      'ext_inc_templates': <J>[],
      'externals': [
        for (final x in (lage['externe'] as List? ?? []))
          {
            'id': Ids.zahl((x as J)['id'] as String),
            'name': x['name'],
            'descr': x['beschreibung'],
            'role_id': Ids.zahl(x['spezialrolleId'] as String?),
            'abbr': x['kuerzel'],
            'color': x['farbe'],
            'lat': zahl(x['breite']),
            'lon': zahl(x['laenge']),
          },
      ],
      'pois': [
        for (final m in (bild['markierungen'] as List? ?? []))
          {
            'id': Ids.zahl((m as J)['id'] as String),
            'kind': _formen[m['form']] ?? 'point',
            'name': m['name'],
            'color': m['farbe'],
            'sym': m['symbol'],
            'pts': m['punkte'],
            'created_by': Ids.zahl(m['erstelltVon'] as String?),
            'created': sek(m['erstellt']),
            'cc_id': Ids.zahl(m['konzeptId'] as String?),
            'cc_role': Ids.zahl(m['auftragRolleId'] as String?),
          },
      ],
      'marks': <J>[],
      'groups': <J>[],
      'is_lead': leitung,
      'can_manage': leitung,
      'ai': await _assistentEinsatz(),
      'can_flow': leitung,
      'can_message': wahr(ich['nachrichtenSenden']),
      'can_read_messages': wahr(ich['nachrichtenLesen']),
      'critical': stufe == 'crit',
      'level': stufe,
      'msg_level': _stufen[typ?['wirksameStufeNachrichten']] ?? 'normal',
      'end_level': _stufen[typ?['wirksameStufeEnde']] ?? 'normal',
      'alarm': wahr(e['aufgeboten']),
      ...rueckmeldungAlt(lage, _optionCode),
      if (F['task'] == 1) ...auftraegeAlt(lage),
      'hw': await _hochwasser(lage, bild, pegel: F['gauge'] == 1, schmutz: schmutz),
      ...await _abwesenheitJetzt(),
      'air_inc': await _helikopterSchalter(F['air'] == 1),
      ...await _uebungEinsatz(),
      'phone_cfg': wahr(lage['anrufen']) ? {'show': 1, 'call': 1} : null,
      'place_near_km': zahl(einst['standortNaeheKm']),
      'status': F['status'] == 1 ? _statusListe(lage) : null,
      'checks': checks,
      'photos': fotos,
      'veh': fahrzeuge,
      'voice': funk,
      ...(F['hydro'] == 1 ? await _pegelEinsatz() : const {'hydro': <J>[]}),
      ...await _fliessEinsatz(bild, F['hydro'] == 1),
      'fue': fuehrungAlt(lage['fuehrung']),
      'cmd': fuehrungslageAlt(lage['fuehrungslage']),
      'abf': await _abfangEinsatz(lage, F['hydro'] == 1),
      'meteo': F['meteo'] == 1 ? await _unwetterEinsatz() : null,
      'meteo_types': F['meteo'] == 1 ? await _unwetterTypen() : const [],
      'cc': F['cc'] == 1 ? await _konzeptZustand() : null,
      'geo_kinds': F['geo'] == 1 ? await _geoArten() : <J>[],
      if (bild['absuche'] is J) 'swept': {'v': (bild['absuche'] as J)['stand'], 'm': (bild['absuche'] as J)['sichtweite'], 'h': (bild['absuche'] as J)['verblassen']},
      'suche': ?sucheAlt(lage['suche']),
      ..._sicherheit(sicher, leitung),
      ...rueckzug,
      'dienst': dienst,
      'see_r': zahl(bild['suchradius'])?.toInt(),
      'peil': [
        for (final p in (lage['peilungen'] as List? ?? const []).cast<J>())
          {'id': p['id'], 'name': p['name'], 'posten': p['posten'], 'lat': zahl(p['breite']), 'lon': zahl(p['laenge']), 'acc': zahl(p['genauigkeit']), 'r': zahl(p['richtung']), 'd': zahl(p['entfernung']), 'at': sek(p['zeit']), 'mine': wahr(p['eigene']) ? 1 : 0},
      ],
      if (leitung || (eigener != null && eigener['id'] != einsatz)) 'af': ?await _alarmfragen(),
      ...ortsteil,
      'docs': F['docs'] == 1 ? await _dokumenteEinsatz(ein['einsatztypId'] as String?, [for (final p in (ortsteil['places'] as List? ?? [])) (p as J)['id']]) : {'on': 0, 'list': <J>[], 'ext': null},
      'now': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      ..._karten(einst),
    };
    st['sources'] = _quellen(inc, (st['rescuees'] as List).cast<J>());
    return st;
  }

  // ---- Rückfrage bei einem weiteren Alarm ----

  List<J>? _afLetzte;

  /// Offene Fragen dieser Person; null bei einem älteren Server. Eine Störung hält den Stand des Einsatzes nicht auf und lässt eine
  /// gezeigte Frage nicht verschwinden: Es gelten die letzten.
  Future<List<J>?> _alarmfragen() async {
    try {
      return _afLetzte = alarmfragenAlt(await _get(_t('alarmrueckfragen')), DateTime.now().millisecondsSinceEpoch);
    } on ApiFehler catch (f) {
      return f.status == 403 || f.status == 404 ? _afLetzte = null : _afLetzte;
    }
  }

  // ---- Pegel & Abfluss ----

  /// Messstationen mit aktuellen Werten laden (höchstens jede Minute); null ohne Recht.
  Future<J?> _stationenLaden({bool frisch = false}) async {
    if (!frisch && _stationen != null && DateTime.now().difference(_stationenZeit).inSeconds < 60) return _stationen;
    try {
      _stationen = await _get(_t('umwelt/messstationen')) as J;
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
      _stationen = null;
    }
    _stationenZeit = DateTime.now();
    return _stationen;
  }

  Future<List<String>> _meineStationen() async {
    try {
      return ((await _stationenLaden())?['meine'] as List? ?? []).map((x) => '$x').toList();
    } catch (_) {
      return const [];
    }
  }

  /// Messstation in der Form von hydroRow der PHP-Version.
  static J _station(J x) => {
    'id': x['id'],
    'name': x['name'],
    'water': x['gewaesser'] ?? '',
    'type': wahr(x['see']) ? 'lake' : 'river',
    'lat': zahl(x['breite']),
    'lon': zahl(x['laenge']),
    'flow': zahl(x['abfluss']),
    'height': zahl(x['pegelMeereshoehe']),
    'level': zahl(x['pegel']),
    'temp': zahl(x['temperatur']),
    'danger': zahl(x['gefahrenstufe'])?.round(),
    'cls': x['einordnung'],
    'at': sek(x['messzeit']),
  };

  /// hydro: Stationen mit aktuellen Werten (ids = Auswahl, ohne ids alle).
  Future<J> _pegel(J body) async {
    final d = await _stationenLaden();
    if (d == null) throw ApiError('Pegel & Abfluss ist ausgeschaltet', 403);
    final alle = {for (final x in (d['stationen'] as List? ?? []).cast<J>()) '${x['id']}': x};
    final ids = body['ids'] is List ? [for (final i in body['ids'] as List) '$i'].take(60) : alle.keys;
    final l = (d['stationen'] as List? ?? []).isEmpty;
    return {
      'stations': [
        for (final i in ids)
          if (alle[i] != null) _station(alle[i]!),
      ],
      'at': sek(d['abgerufen']),
      'err': l ? 'Messstationen des BAFU nicht abrufbar' : (wahr(d['erreichbar']) ? null : 'Messwerte des BAFU nicht abrufbar'),
    };
  }

  /// st.hydro (Werte zu Beginn und am Ende) und st.hydro_rise (Warnung bei steigendem Pegel, Schwallbetriebe).
  Future<J> _pegelEinsatz() async {
    J d;
    try {
      d = await _get(_e('messstationen')) as J;
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
      return {'hydro': <J>[]};
    }
    final orte = {for (final x in (d['stationen'] as List? ?? []).cast<J>()) '${x['id']}': x};
    final u = d['ueberwachung'] as J?;
    final jetzt = DateTime.now();
    return {
      'hydro': [
        for (final m in (d['protokoll'] as List? ?? []).cast<J>())
          {
            'phase': m['phase'] == 'ende' ? 'end' : 'start',
            'ts': sek(m['zeit']),
            'station': m['stationId'],
            'name': m['name'],
            'water': orte['${m['stationId']}']?['gewaesser'] ?? '',
            'lat': zahl(orte['${m['stationId']}']?['breite']),
            'lon': zahl(orte['${m['stationId']}']?['laenge']),
            'dist': zahl(m['distanzM'])?.round(),
            'at': sek(m['messzeit']),
            'danger': zahl(m['gefahrenstufe'])?.round(),
            'v': {'flow': zahl(m['abfluss']), 'height': zahl(m['pegelMeereshoehe']), 'level': zahl(m['pegel']), 'temp': zahl(m['temperatur']), 'danger': zahl(m['gefahrenstufe'])?.round()},
          },
      ],
      if (u != null)
        'hydro_rise': {
          'on': wahr(u['an']) ? 1 : 0,
          'warn': [
            for (final w in (u['warnungen'] as List? ?? []).cast<J>())
              if (jetzt.difference(DateTime.tryParse('${w['zeit']}') ?? jetzt).inSeconds < 3600) _pegelwarnung(w),
          ],
          'st': [
            for (final x in (u['stationen'] as List? ?? []).cast<J>()) {'id': x['id'], 'name': x['name'], 'up': wahr(x['flussaufwaerts']) ? 1 : 0},
          ],
          'surge': [
            for (final x in (u['schwallbetriebe'] as List? ?? []).cast<J>())
              {'id': Ids.zahl(x['id'] as String?), 'name': x['name'], 'dist': zahl(x['distanzM'])?.round(), 'lat': zahl(x['breite']), 'lon': zahl(x['laenge'])},
          ],
        },
    };
  }

  static String _pegelZahl(num? v, int stellen) => v == null ? '?' : v.toStringAsFixed(stellen);

  /// Warnung in der Form der PHP-Version (Titel t, Text b).
  static J _pegelwarnung(J w) {
    final von = zahl(w['von']), bis = zahl(w['bis']);
    final (t, b) = switch (w['art']) {
      'pegel' => ('Pegel steigt', '${w['name']} +${((bis ?? 0) - (von ?? 0)) * 100 ~/ 1} cm'),
      'gefahrenstufe' => ('Höhere Gefahrenstufe', '${w['name']} Gefahrenstufe ${bis?.round()} (zuvor ${von?.round()})'),
      _ => ('Abfluss steigt', '${w['name']} ${_pegelZahl(von, 1)} → ${_pegelZahl(bis, 1)} m³/s'),
    };
    return {'st': w['stationId'], 'k': w['art'], 't': t, 'b': '$b${wahr(w['flussaufwaerts']) ? ', flussaufwärts' : ''}.', 'up': wahr(w['flussaufwaerts']) ? 1 : 0, 'at': sek(w['zeit'])};
  }

  /// hydro/flow: Fliessgeschwindigkeit an den Stationen mit Kennlinie.
  Future<J> _stationsgeschwindigkeit(J body) async {
    final ids = body['ids'] is List ? {for (final i in body['ids'] as List) '$i'} : null;
    final l = (await _get(_t('umwelt/fliessgeschwindigkeiten')) as List).cast<J>();
    return {
      'flow': {
        for (final x in l)
          if (ids == null || ids.contains('${x['stationId']}'))
            '${x['stationId']}': {
              'v': zahl(x['geschwindigkeit']),
              'd0': zahl((x['drift'] as J?)?['tief']),
              'd1': zahl((x['drift'] as J?)?['hoch']),
              'dm': zahl((x['drift'] as J?)?['mitte']), // Hauptströmung
              'hm': zahl((x['in12h'] as J?)?['mitte']),
              'h12': x['in12h'] is J ? [zahl((x['in12h'] as J)['tief']), zahl((x['in12h'] as J)['hoch'])] : null,
              'src': x['quelle'],
              'at': '',
              'fc_at': null,
            },
      },
    };
  }

  // ---- Fliessgeschwindigkeit je Abschnitt und Vorhersage ----

  /// Abruf mit Zwischenspeicher (sekunden); 403/404 = null.
  /// Mindestversion der App aus der eigenen Erreichbarkeit (VS-08); null ohne Vorgabe oder Recht.
  Future<String?> _appMin() async {
    final e = await _fliessHolen('meine:erreichbarkeit', _t('meine/erreichbarkeit'), 300) as J?;
    final v = '${e?['mindestversion'] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  /// Inhalt der Meldungen auf dem Sperrbildschirm, Einstellung der Organisation (alarme, alle, keine); älterer Server: null
  Future<String?> _sperre() async {
    final e = await _fliessHolen('meine:erreichbarkeit', _t('meine/erreichbarkeit'), 300) as J?;
    final v = '${e?['sperrbildschirm'] ?? ''}'.trim();
    return v.isEmpty ? null : v;
  }

  Future<Object?> _fliessHolen(String schluessel, String pfad, int sekunden, {bool frisch = false}) async {
    final c = _fliess[schluessel];
    if (!frisch && c != null && DateTime.now().difference(c.$1).inSeconds < sekunden) return c.$2;
    Object? d;
    try {
      d = await _get(pfad);
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404 && f.status != 409) rethrow;
    }
    _fliess[schluessel] = (DateTime.now(), d);
    return d;
  }

  Future<J?> _einsatzAbschnitte({bool frisch = false}) async => await _fliessHolen('abschnitte:$einsatz', _e('fliessabschnitte'), 60, frisch: frisch) as J?;

  /// Alle Abschnitte der Schweiz (der Server liefert höchstens 3° × 4° je Abruf, darum zwei Hälften).
  Future<List<J>> _alleAbschnitte() async {
    final w = (await _fliessHolen('alle-w', _t('umwelt/fliessabschnitte?sued=45.7&west=5.8&nord=48&ost=8.3'), 300) as List?) ?? const [];
    final o = (await _fliessHolen('alle-o', _t('umwelt/fliessabschnitte?sued=45.7&west=8.2&nord=48&ost=10.6'), 300) as List?) ?? const [];
    return {
      for (final a in [...w, ...o].cast<J>()) a['id']: a,
    }.values.toList();
  }

  /// Abstand eines Punkts zu einer Linie [[Breite, Länge, …]] in m (eben genähert).
  static double _linienAbstand(List l, double la, double lo) {
    final k = cos(la * pi / 180) * 111320;
    var d = double.infinity;
    for (var i = 0; i < l.length; i++) {
      final ax = ((zahl(l[i][1]) ?? 0) - lo) * k, ay = ((zahl(l[i][0]) ?? 0) - la) * 111320;
      if (i == l.length - 1) {
        d = min(d, sqrt(ax * ax + ay * ay));
        break;
      }
      final bx = ((zahl(l[i + 1][1]) ?? 0) - lo) * k, by = ((zahl(l[i + 1][0]) ?? 0) - la) * 111320, dx = bx - ax, dy = by - ay, q = dx * dx + dy * dy;
      final t = q > 0 ? (-(ax * dx + ay * dy) / q).clamp(0.0, 1.0) : 0.0;
      final ex = ax + t * dx, ey = ay + t * dy;
      d = min(d, sqrt(ex * ex + ey * ey));
    }
    return d;
  }

  /// Abschnitt an einem Punkt (höchstens 120 m daneben, wie abschnittBei im Web).
  static J? _abschnittBei(List<J> l, double la, double lo, [double grenze = 120]) {
    J? best;
    var bd = grenze;
    for (final a in l) {
      final d = _linienAbstand(a['punkte'] as List? ?? const [], la, lo);
      if (d < bd) {
        bd = d;
        best = a;
      }
    }
    return best;
  }

  /// GEWISS-Adresse des nächsten Punkts einer Linie.
  static double? _gewiss(J a, double la, double lo) {
    double? g;
    var bd = double.infinity;
    for (final p in (a['punkte'] as List? ?? const []).cast<List>()) {
      if (p.length < 3) continue;
      final d = _linienAbstand([p], la, lo);
      if (d < bd) {
        bd = d;
        g = zahl(p[2])?.toDouble();
      }
    }
    return g;
  }

  /// Länge einer Linie in m.
  static double _laenge(List l) {
    var m = 0.0;
    for (var i = 1; i < l.length; i++) {
      m += _linienAbstand([l[i - 1]], zahl(l[i][0])!.toDouble(), zahl(l[i][1])!.toDouble());
    }
    return m;
  }

  static List _pkt(List? l) => [
    for (final p in (l ?? const []).cast<List>()) [p[0], p[1]],
  ];

  /// st.flow_area, st.flow_pred und st.flow_map (flowAreaPub, flowIncPred, flowMapInfo der PHP-Version).
  Future<J> _fliessEinsatz(J bild, bool an) async {
    final fb = bild['fliessbereich'] as J? ?? const {};
    final basis = zahl(bild['fliessgeschwindigkeit'])?.toDouble();
    final ea = an ? await _einsatzAbschnitte() : null;
    final vg = ea?['vorgaben'] as J? ?? const {};
    final auto = fb['faktorenAuto'] == null ? wahr(vg['auto'] ?? true) : wahr(fb['faktorenAuto']);
    final ovr = {for (final u in (fb['uebersteuerungen'] as List? ?? []).cast<J>()) u['abschnittId']: zahl(u['meterProSekunde'])};
    final ausStationen = bild['fliessQuelle'] != null;
    final abschnitte = (ea?['abschnitte'] as List? ?? []).cast<J>();
    double? angewandt(J a) {
      final o = ovr[a['id']];
      if (o != null) return o.toDouble();
      if (basis == null) return null;
      if (!auto) return basis;
      final v = ausStationen && zahl(a['stationMs']) != null && zahl(a['stationMs'])! > 0 ? zahl(a['stationMs'])!.toDouble() : basis;
      return (v * (zahl(a['faktor']) ?? 1) * 100).round() / 100;
    }

    final pm = fb['punktmessung'] as J?;
    final pmA = pm == null ? null : abschnitte.where((a) => a['id'] == pm['abschnittId']).firstOrNull;
    return {
      'flow_area': {
        'pct': zahl(fb['zuschlagProzent']) ?? zahl(vg['zuschlagProzent']) ?? 0,
        'pct_own': fb['zuschlagProzent'] == null ? 0 : 1,
        'pct_def': zahl(vg['zuschlagProzent']) ?? 0,
        'auto': auto ? 1 : 0,
        'auto_own': fb['faktorenAuto'] == null ? 0 : 1,
        'auto_def': wahr(vg['auto'] ?? true) ? 1 : 0,
        'pt': pm == null
            ? null
            : {
                'lat': zahl(pm['breite']),
                'lon': zahl(pm['laenge']),
                'v': zahl(pm['meterProSekunde']),
                'at': sek(pm['zeit']),
                'rid': Ids.zahl(pm['abschnittId'] as String?),
                'rname': pmA?['name'],
                'fac': auto && pmA != null ? zahl(pmA['faktor']) : 1,
                'k': null,
                'vst': null,
              },
        'reaches': [
          for (final a in abschnitte)
            {'id': Ids.zahl(a['id'] as String), 'name': a['name'], 'kind': a['art'], 'fac': zahl(a['faktor']), 'v': angewandt(a), 'o': ovr[a['id']] != null ? 1 : 0, 'pts': _pkt(a['punkte'] as List?)},
        ],
        'src': pm != null ? 'pt' : (basis != null ? 'man' : null),
        'st': null,
        'k': null,
      },
      'flow_pred': an ? await _fliessVorhersage(abschnitte, angewandt) : null,
      'flow_map': an ? await _fliessKarteInfo() : null,
    };
  }

  /// st.abf: Vorgaben des Abfangplans (nur Einsatzleitung) mit der Driftspanne der Verwaltung; ok 0 = Driftspanne fehlt noch.
  Future<J?> _abfangEinsatz(J lage, bool an) async {
    final v = lage['abfang'];
    if (v is! Map) return null;
    final ea = an ? await _einsatzAbschnitte() : null;
    return {
      'res': zahl(v['reserveMin']),
      'prep': zahl(v['ruestMin']),
      'det': zahl(v['umwegfaktor']),
      'kmh': zahl(v['kmh']),
      'd0': zahl(ea?['driftTief']),
      'd1': zahl(ea?['driftHoch']),
      'ok': !an || ea != null ? 1 : 0,
    };
  }

  /// st.flow_pred: Driftspanne direkt vom Server; die Kennlinie a·Q^m wird mit a = m = 1 so gesetzt, dass fpDrift die Werte der Reihe unverändert zeigt.
  Future<J?> _fliessVorhersage(List<J> abschnitte, double? Function(J) angewandt) async {
    final v = await _fliessHolen('vorhersage:$einsatz', _e('fliessvorhersage'), 60) as J?;
    if (v == null || v['zustand'] != 'bereit') return null;
    final reihe = (v['reihe'] as List? ?? []).cast<J>();
    final gemessen = reihe.where((x) => wahr(x['gemessen'])).toList();
    final jetzt = gemessen.isNotEmpty ? sek(gemessen.last['zeit']) : sek(v['messzeit']);
    final ab = v['abweichung'] as J?;
    final geschw = await _stationsgeschwindigkeiten();
    final l = v['letzte'] as J?;
    return {
      'station': v['stationId'],
      'name': v['name'] ?? v['stationId'],
      'water': v['gewaesser'] ?? '',
      'lat': zahl(v['breite']),
      'lon': zahl(v['laenge']),
      'dist': zahl(v['distanzM'])?.round(),
      'rel': v['lage'],
      'a': 1,
      'm': 1,
      'surf': 1,
      'f_lo': 1,
      'f_hi': 1,
      'mg': 0,
      'haupt': 1, // die Mitte der Reihe ist die Hauptströmung
      'src': v['quelle'],
      'hor': zahl(v['horizontH']),
      'q': zahl(v['abfluss']),
      'at': jetzt,
      'ser': [
        for (final x in reihe) [sek(x['zeit']), zahl((x['drift'] as J?)?['mitte']), zahl((x['drift'] as J?)?['tief']), zahl((x['drift'] as J?)?['hoch'])],
      ],
      'fc_at': sek(v['vorhersageAusgabe']),
      'reaches': [for (final a in abschnitte) _abschnittZeit(a, geschw, va: angewandt(a))],
      'warn': ab == null
          ? null
          : {
              'h': zahl(ab['stunden']),
              'd0': zahl((ab['drift'] as J?)?['tief']),
              'd1': zahl((ab['drift'] as J?)?['hoch']),
              'dm': zahl((ab['drift'] as J?)?['mitte']),
              'q0': zahl(v['abfluss'])?.round(),
              'q': zahl(ab['abfluss'])?.round(),
              'fc': v['vorhersageAusgabe'] != null ? 1 : 0,
              'up': (zahl((ab['drift'] as J?)?['mitte']) ?? 0) > (zahl(v['eingestellt']) ?? 0) ? 1 : 0,
            },
      // Meldungen sendet der Server als Push; in der offenen App nicht noch einmal melden (me 0)
      'note': l == null ? null : {'id': '${l['zeit']}'.hashCode, 'kind': l['art'], 'at': sek(l['zeit']), 'title': l['titel'], 'text': l['text'], 'me': 0, 'lvl': 'normal'},
    };
  }

  Future<Map<String, J>> _stationsgeschwindigkeiten() async {
    final l = (await _fliessHolen('stationen', _t('umwelt/fliessgeschwindigkeiten'), 120) as List?) ?? const [];
    return {for (final x in l.cast<J>()) '${x['stationId']}': x};
  }

  /// Abschnitt mit Länge, Driftspanne (Bezugsstation × Faktor) und Treibzeit in Minuten (flowReachV der PHP-Version).
  static J _abschnittZeit(J a, Map<String, J> geschw, {double? va, double? laenge}) {
    final g = geschw['${a['stationId']}'], f = (zahl(a['faktor']) ?? 1).toDouble();
    final d = g?['drift'] as J?;
    final v0 = d == null ? null : (zahl(d['tief'])! * f), v1 = d == null ? null : (zahl(d['hoch'])! * f), vm = d == null ? null : (zahl(d['mitte'])! * f);
    final m = laenge ?? _laenge(a['punkte'] as List? ?? const []);
    return {
      'id': Ids.zahl(a['id'] as String),
      'name': a['name'],
      'kind': a['art'],
      'fac': f,
      'len_m': m.round(),
      'v0': v0,
      'v1': v1,
      'vm': vm,
      't0': v1 != null && v1 > 0 ? (m / v1 / 60).round() : null,
      't1': v0 != null && v0 > 0 ? (m / v0 / 60).round() : null,
      'va': va,
      'pts': _pkt(a['punkte'] as List?),
    };
  }

  /// st.flow_map: Anzahl und Stand aller Abschnitte der Verwaltung; null ohne Abschnitte.
  Future<J?> _fliessKarteInfo() async {
    try {
      final l = await _alleAbschnitte();
      if (l.isEmpty) return null;
      return {'n': l.length, 'v': '${l.length}:${l.map((a) => '${a['id']}${a['faktor']}${(a['punkte'] as List? ?? []).length}').join().hashCode}'};
    } catch (_) {
      return null;
    }
  }

  /// hydro/reaches/map: alle Abschnitte mit Linie.
  Future<J> _fliessKarte() async {
    final l = await _alleAbschnitte();
    return {
      'reaches': [
        for (final a in l)
          if ((a['punkte'] as List? ?? []).length >= 2)
            {
              'id': Ids.zahl(a['id'] as String),
              'grp': a['gwl'],
              'name': a['name'],
              'kind': a['art'],
              'fac': zahl(a['faktor']),
              'len_m': _laenge(a['punkte'] as List).round(),
              'arm': a['lauf'],
              'pts': _pkt(a['punkte'] as List),
            },
      ],
      'v': (await _fliessKarteInfo())?['v'] ?? '',
    };
  }

  /// hydro/along: Abschnitte zwischen A und B ([Breite, Länge]) am selben Gewässer mit Treibzeit.
  Future<J> _fliessStrecke(J body) async {
    final a = body['a'] as List?, b = body['b'] as List?;
    if (a == null || b == null || a.length < 2 || b.length < 2) throw ApiError('Punkte fehlen', 400);
    final la = zahl(a[0])!.toDouble(), loA = zahl(a[1])!.toDouble(), lb = zahl(b[0])!.toDouble(), loB = zahl(b[1])!.toDouble();
    final l = await _alleAbschnitte();
    final ra = _abschnittBei(l, la, loA, 1500), rb = _abschnittBei(l, lb, loB, 1500);
    if (ra == null || rb == null || ra['gwl'] != rb['gwl']) return {'reaches': <J>[]};
    final ga = _gewiss(ra, la, loA), gb = _gewiss(rb, lb, loB);
    if (ga == null || gb == null) return {'reaches': <J>[]};
    final oben = max(ga, gb), unten = min(ga, gb);
    final geschw = await _stationsgeschwindigkeiten();
    final teile = l.where((x) => x['gwl'] == ra['gwl'] && x['lauf'] == null && (zahl(x['gVon']) ?? 0) > unten && (zahl(x['gBis']) ?? 0) < oben).toList()
      ..sort((x, y) => (zahl(y['gVon']) ?? 0).compareTo(zahl(x['gVon']) ?? 0));
    return {
      'reaches': [
        for (final x in teile) {..._abschnittZeit(x, geschw, laenge: min(oben, (zahl(x['gVon']) ?? 0).toDouble()) - max(unten, (zahl(x['gBis']) ?? 0).toDouble()))}..remove('pts'),
      ],
      'station': ra['stationId'],
    };
  }

  /// incident/flow/area: Zuschlag, Faktoren, Geschwindigkeit je Abschnitt, Punktmessung, aus den Messstationen übernehmen.
  Future<J> _fliessBereich(J body) async {
    final pfad = _e('fliessbereich');
    final ea = await _einsatzAbschnitte();
    final abschnitte = (ea?['abschnitte'] as List? ?? []).cast<J>();
    final d = <String, dynamic>{'zuschlag': false, 'faktoren': false, 'punktmessungEntfernen': false};
    if (body.containsKey('pct')) {
      final p = body['pct'];
      d['zuschlag'] = true;
      d['zuschlagProzent'] = p == null || p == '' ? null : zahl(p)?.round();
    }
    if (body.containsKey('auto')) {
      final v = body['auto'];
      d['faktoren'] = true;
      d['faktorenAuto'] = v == null || v == '' ? null : wahr(v);
    }
    if (d['zuschlag'] == true || d['faktoren'] == true) await _put(pfad, d);
    if (wahr(body['ovr_clear'])) {
      final bild = await _get(_e('lagebild')) as J;
      for (final u in ((bild['fliessbereich'] as J?)?['uebersteuerungen'] as List? ?? []).cast<J>()) {
        await _put(pfad, {'zuschlag': false, 'faktoren': false, 'punktmessungEntfernen': false, 'abschnittId': u['abschnittId'], 'abschnittMs': null});
      }
    }
    if (body['ovr'] is Map) {
      for (final e in (body['ovr'] as Map).entries) {
        final id = Ids.muss(e.key);
        final v = e.value == null || e.value == '' ? null : zahl(e.value);
        if (v != null && (v <= 0 || v > 15)) throw ApiError('Fliessgeschwindigkeit muss zwischen 0 und 15 m/s liegen', 400);
        await _put(pfad, {
          'zuschlag': false,
          'faktoren': false,
          'punktmessungEntfernen': false,
          'abschnittId': id,
          'abschnittName': abschnitte.where((a) => a['id'] == id).firstOrNull?['name'],
          'abschnittMs': v,
        });
      }
    }
    if (body['pt'] is Map) {
      final p = (body['pt'] as Map).cast<String, dynamic>();
      final la = zahl(p['lat'])?.toDouble(), lo = zahl(p['lon'])?.toDouble(), v = zahl(p['v'])?.toDouble();
      if (la == null || lo == null) throw ApiError('Punkt fehlt', 400);
      if (v == null || v <= 0 || v > 15) throw ApiError('Fliessgeschwindigkeit muss zwischen 0 und 15 m/s liegen', 400);
      final a = _abschnittBei(abschnitte, la, lo);
      await _put(pfad, {
        'zuschlag': false,
        'faktoren': false,
        'punktmessungEntfernen': false,
        'punktmessung': {'breite': la, 'laenge': lo, 'meterProSekunde': v, 'zeit': DateTime.now().toUtc().toIso8601String(), 'abschnittId': a?['id']},
      });
      final bild = await _get(_e('lagebild')) as J;
      final fa = (bild['fliessbereich'] as J?)?['faktorenAuto'];
      final auto = fa == null ? wahr((ea?['vorgaben'] as J?)?['auto'] ?? true) : wahr(fa);
      final f = auto && a != null ? (zahl(a['faktor']) ?? 1).toDouble() : 1.0;
      final basis = (v / (f > 0 ? f : 1) * 100).round() / 100;
      if (basis <= 0 || basis > 15) throw ApiError('Die Grundgeschwindigkeit wäre ausserhalb von 0 bis 15 m/s', 400);
      await _put(_e('fliessgeschwindigkeit'), {'meterProSekunde': basis, 'quelle': null});
    }
    if (wahr(body['st'])) {
      final v = await _fliessHolen('vorhersage:$einsatz', _e('fliessvorhersage'), 0, frisch: true) as J?;
      final m = zahl((v?['vorschlag'] as J?)?['mitte']);
      if (m == null) throw ApiError('Keine Messstation mit Kennlinie bei der {LS}', 409);
      await _put(_e('fliessgeschwindigkeit'), {'meterProSekunde': (m * 100).round() / 100, 'quelle': 'Messstation ${v?['name'] ?? v?['stationId']}'});
      await _put(pfad, {'zuschlag': false, 'faktoren': false, 'punktmessungEntfernen': true});
    }
    _fliess.remove('abschnitte:$einsatz');
    _fliess.remove('vorhersage:$einsatz');
    return _ok;
  }

  // ---- Unwetterwarnungen ----

  static const _unwetterNamen = {
    'gewitter': 'Gewitter',
    'regen': 'Regen',
    'hochwasser': 'Hochwasser',
    'regen_hochwasser': 'Regen und Hochwasser',
    'wind': 'Wind',
    'schnee': 'Schnee und Glätte',
    'nebel': 'Nebel',
    'hitze': 'Hitze',
    'kaelte': 'Kälte',
    'waldbrand': 'Waldbrand',
    'lawinen': 'Lawinen',
  };
  static const _unwetterStufen = {'2': 'mässige Gefahr', '3': 'erhebliche Gefahr', '4': 'grosse Gefahr', '5': 'sehr grosse Gefahr'};

  /// Alle Warnungen mit Gebieten (umwelt/unwetter), 5 min zwischengespeichert; null = ausgeschaltet.
  Future<J?> _unwetterAlle() async => await _fliessHolen('unwetter:$einsatz', _t('umwelt/unwetter${einsatz == null ? '' : '?einsatz=$einsatz'}'), 300) as J?;

  /// Warnung in der Form der PHP-Version (meteo.php): Texte je Sprache, Gebietsschlüssel in ak.
  static J _unwetterWarnung(J w) => {
    'id': w['id'],
    'type': w['typ'],
    'lvl': zahl(w['stufe'])?.toInt(),
    'from': sek(w['beginn']),
    'to': sek(w['ende']),
    'area': w['gebiet'] ?? '',
    'ak': w['gebiete'] ?? const [],
    't': {
      for (final t in (w['texte'] as List? ?? []).cast<J>()) '${t['sprache']}': {'ev': t['ereignis'] ?? '', 'hd': t['titel'] ?? '', 'ds': t['beschreibung'] ?? '', 'in': t['anweisung'] ?? ''},
    },
  };

  /// meteo_types: eingeschaltete Gefahrentypen als [Schlüssel, Name].
  Future<List> _unwetterTypen() async {
    try {
      final d = await _unwetterAlle();
      return [
        for (final t in (d?['typen'] as List? ?? const [])) ['$t', _unwetterNamen['$t'] ?? '$t'],
      ];
    } catch (_) {
      return const [];
    }
  }

  /// st.meteo im Einsatz: Warnungen, die PLS oder Einsatzkräfte betreffen.
  Future<J?> _unwetterEinsatz() async {
    try {
      final d = await _fliessHolen('unwetter-einsatz:$einsatz', _e('unwetter'), 60) as J?;
      if (d == null) return null;
      return {
        'warn': [
          for (final w in (d['betroffen'] as List? ?? []).cast<J>())
            {
              ...(_unwetterWarnung(w)..remove('ak')),
              'at': [if (wahr(w['pls'])) 'pls', if (wahr(w['kraefte'])) 'team'],
            },
        ],
        'at': sek(d['abgerufen']),
        'err': wahr(d['erreichbar']) ? null : 'Warnungen nicht abrufbar',
      };
    } catch (_) {
      return {'warn': <J>[], 'at': null, 'err': 'Warnungen nicht abrufbar'};
    }
  }

  /// meteo_home und meteo_types ohne Einsatz («Auch ohne Einsatz» in der Verwaltung; sonst antwortet der Server mit 403).
  Future<J> _unwetterOhneEinsatz() async {
    try {
      final d = await _unwetterAlle();
      if (d != null) return {'meteo_home': 1, 'meteo_types': await _unwetterTypen()};
    } catch (_) {}
    return const {'meteo_home': 0, 'meteo_types': []};
  }

  /// Route meteo: alle aktuellen Warnungen mit den benutzten Gebieten (Ringe [Breite, Länge] und Umriss).
  Future<J> _unwetter() async {
    final d = await _unwetterAlle();
    if (d == null) throw ApiError('Unwetterwarnungen sind ausgeschaltet', 403);
    final areas = <String, J>{};
    for (final g in (d['gebiete'] as List? ?? []).cast<J>()) {
      final ringe = (g['ringe'] as List? ?? []).cast<List>();
      final la = <double>[], lo = <double>[];
      for (final r in ringe) {
        for (final p in r.cast<List>()) {
          la.add(zahl(p[0])!.toDouble());
          lo.add(zahl(p[1])!.toDouble());
        }
      }
      if (la.isEmpty) continue;
      areas['${g['schluessel']}'] = {
        'name': g['name'],
        'poly': ringe,
        'bb': [la.reduce(min), lo.reduce(min), la.reduce(max), lo.reduce(max)],
      };
    }
    return {
      'warn': [for (final w in (d['warnungen'] as List? ?? []).cast<J>()) _unwetterWarnung(w)],
      'areas': areas,
      'at': sek(d['abgerufen']),
      'types': _unwetterNamen,
      'lvl': _unwetterStufen,
      'err': wahr(d['erreichbar']) ? null : 'Warnungen nicht abrufbar',
    };
  }

  // ---- Regenradar, Regenprognose, Blitzgebiete und Wind ----
  // Kein Gegenstück in der PHP-Version: Die Antworten gehen unverändert weiter (Zeiten ISO 8601). Der Einsatz steht ausdrücklich in
  // der Anfrage (inc), ohne ihn gilt die Übersicht «auch ohne Einsatz».

  static String? _wetterEinsatz(Map<String, String> q) => q['inc'] == null ? null : Ids.muss(q['inc']);

  /// «?a=1&b=2» aus den gesetzten Werten, leer ohne
  static String _abfrage(Map<String, String?> w) {
    final l = [for (final e in w.entries) if (e.value != null) '${e.key}=${Uri.encodeQueryComponent(e.value!)}'];
    return l.isEmpty ? '' : '?${l.join('&')}';
  }

  Future<J> _wetter(Map<String, String> q) async => await _get(_t('umwelt/wetter${_abfrage({'einsatz': _wetterEinsatz(q)})}')) as J;
  Future<J> _wetterverlauf(Map<String, String> q) async => await _get(_t('umwelt/wetter/verlauf${_abfrage({'einsatz': _wetterEinsatz(q), 'wind': q['wind'] == '1' ? 'true' : null})}')) as J;
  Future<J> _wetterblitze(Map<String, String> q) async => await _get(_t('umwelt/wetter/blitze${_abfrage({'einsatz': _wetterEinsatz(q), 'zeit': q['zeit']})}')) as J;
  Future<J> _wetterwind(Map<String, String> q) async => await _get(_t('umwelt/wetter/wind${_abfrage({'einsatz': _wetterEinsatz(q), 'zeit': q['zeit']})}')) as J;
  Future<J> _wetterwindprognose(Map<String, String> q) async =>
      await _get(_t('umwelt/wetter/wind/prognose${_abfrage({'einsatz': _wetterEinsatz(q), 'zeit': q['zeit']})}')) as J;
  Future<J> _windOrt(Map<String, String> q) async => await _get(_t('einsaetze/${Ids.muss(q['inc'])}/wind')) as J;
  Future<J> _wetterOrt(Map<String, String> q) async => await _get(_t('einsaetze/${Ids.muss(q['inc'])}/regen')) as J;

  // ---- AI-Assistent ----

  static const _assistentModi = {'Aus': 'off', 'AufAbruf': 'cmd', 'Begleitend': 'comp'};
  static const _assistentNamen = {
    'aar': 'After Action Review',
    'log': 'Zusammenfassung des Einsatzlogs',
    'sit': 'Lagezusammenfassung im Einsatz',
    'plan': 'Übungsvorbereitung',
    'stats': 'Statistik in Worten',
    'chat': 'Freie Fragen',
  };

  Future<J?> _assistentModiLaden() async {
    try {
      return await _fliessHolen('assistent:$einsatz', _t('assistent/modi${einsatz == null ? '' : '?einsatz=$einsatz'}'), 60) as J?;
    } catch (_) {
      return null;
    }
  }

  /// me.ai: je Funktion Name, höchster erlaubter Modus und eigene Wahl; null ohne eingerichteten Assistenten.
  Future<J?> _assistentMe() async {
    final d = await _assistentModiLaden();
    if (d == null || !wahr(d['bereit'])) return null;
    final h = d['hoechst'] as J? ?? const {}, w = d['wahl'] as J? ?? const {};
    return {
      for (final e in h.entries)
        if (e.value != 'Aus') e.key: {'name': _assistentNamen[e.key] ?? e.key, 'max': _assistentModi[e.value] ?? 'cmd', 'choice': w[e.key] == null ? '' : _assistentModi[w[e.key]] ?? ''},
    };
  }

  /// st.ai: geltender Modus je Funktion im Einsatz.
  Future<J?> _assistentEinsatz() async {
    final d = await _assistentModiLaden();
    if (d == null || !wahr(d['bereit'])) return null;
    return {for (final e in (d['modi'] as J? ?? const {}).entries) e.key: _assistentModi[e.value] ?? 'off'};
  }

  /// ai/ask: Vorschlag einer Funktion (im Einsatz die Lagezusammenfassung) über assistent/fragen.
  Future<J> _assistentFragen(J body) async {
    final fn = '${body['fn'] ?? 'sit'}';
    final id = body['id'] == null ? einsatz : Ids.guid(zahl(body['id'])?.toInt()) ?? einsatz;
    final q = '${body['q'] ?? ''}'.trim();
    final r = await _post(_t('assistent/fragen'), {
      'funktion': fn,
      'einsatzId': id,
      'meine': false,
      'wunsch': fn == 'chat' || q.isEmpty ? null : q,
      'frage': fn == 'chat' ? q : null,
      'begleitend': false,
      'sprache': I18n.lang,
    }) as J;
    return {'text': r['text'] ?? '', 'ts': DateTime.now().millisecondsSinceEpoch ~/ 1000, 'tokens': null, 'cached': false, 'anon': wahr(r['anonymisiert']), 'fields': r['felder']};
  }

  // ---- Einsatzkonzepte ----

  static const _konzeptArten = {
    'posten': 'post',
    'markierung': 'point',
    'bereich': 'area',
    'linie': 'line',
    'extern': 'ext',
    'nachricht': 'msg',
    'nachbieten': 'invite',
    'dokumente': 'doc',
    'flusssperre': 'stop',
    'funkkanaele': 'voice',
    'einstellung': 'opt',
  };
  static const _konzeptZustaende = {'vorschlag': 'suggest', 'verworfen': 'dismissed', 'geladen': 'loaded', 'entfernt': 'removed'};

  /// Konzepte des Einsatzes laden (höchstens alle 10 s, frisch nach Aktionen); null ohne Recht oder ohne Funktion.
  Future<J?> _konzepteLaden({bool frisch = false}) async {
    final e = einsatz;
    if (e == null) return null;
    if (!frisch && _konzepteEinsatz == e && DateTime.now().difference(_konzepteZeit).inSeconds < 10) return _konzepte;
    try {
      _konzepte = await _get(_e('konzepte')) as J;
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
      _konzepte = null;
    }
    _konzepteEinsatz = e;
    _konzepteZeit = DateTime.now();
    return _konzepte;
  }

  static List<J> _konzeptListe(J? k) => [for (final x in (k?['konzepte'] as List? ?? [])) x as J];

  /// Element eines Konzepts in der Form der PHP-Version (ccPub).
  static J _konzeptElement(J x) {
    final pts = [for (final p in (x['punkte'] as List? ?? [])) p as List];
    final art = _konzeptArten[x['art']] ?? 'opt';
    final punkt = pts.length == 1 && const {'post', 'point', 'ext'}.contains(art);
    return {
      'id': Ids.zahl(x['id'] as String?),
      'kind': art,
      'name': x['name'],
      'lat': punkt ? zahl(pts[0][0]) : null,
      'lon': punkt ? zahl(pts[0][1]) : null,
      'pts': punkt ? null : pts,
      'refs': {
        'users': [for (final u in (x['personen'] as List? ?? [])) Ids.zahl(u as String)],
        'groups': [for (final g in (x['gruppen'] as List? ?? [])) Ids.zahl(g as String)],
        'off': wahr(x['ausnehmen']),
      },
      'role_id': Ids.zahl(x['spezialrolleId'] as String?),
      'sym': x['symbol'],
      'abbr': x['kuerzel'],
      'color': x['farbe'],
      'def_on': wahr(x['vorausgewaehlt']) ? 1 : 0,
      'descr': x['art'] == 'einstellung' ? x['einstellung'] : null,
      'text': x['text'],
    };
  }

  /// Zustand «cc» in incident/state (ccState der PHP-Version).
  Future<J?> _konzeptZustand() async {
    final k = await _konzepteLaden();
    if (k == null) return null;
    final leitung = wahr(k['leitung']);
    final l = _konzeptListe(k);
    String name(J c, String id) => ((c['elemente'] as List? ?? []).cast<J>().where((x) => x['id'] == id).firstOrNull?['name'] ?? '') as String;
    String art(J c, String id) => _konzeptArten[(c['elemente'] as List? ?? []).cast<J>().where((x) => x['id'] == id).firstOrNull?['art']] ?? 'opt';
    J eintrag(J c) => {'id': Ids.zahl(c['id'] as String), 'concept_id': Ids.zahl(c['id'] as String), 'name': c['name'], 'at': sek(c['zeit']), 'auto': wahr(c['automatisch']) ? 1 : 0, 'by_name': null};
    return {
      'loaded': [
        for (final c in l.where((c) => c['zustand'] == 'geladen'))
          {
            ...eintrag(c),
            'n': (c['geladen'] as List? ?? []).length,
            'docs': <int>[],
            if (leitung)
              'pend': [
                for (final i in (c['offen'] as List? ?? []).cast<String>()) {'item': Ids.zahl(i), 'kind': art(c, i), 'name': name(c, i)},
              ],
          },
      ],
      'can': leitung ? 1 : 0,
      if (leitung) ...{
        'sug': [
          for (final c in l.where((c) => c['zustand'] == 'vorschlag')) {...eintrag(c), 'n': (c['elemente'] as List? ?? []).length},
        ],
        'fit': [for (final c in l.where((c) => wahr(c['trifft']))) Ids.zahl(c['id'] as String)],
        'dismissed': [for (final c in l.where((c) => c['zustand'] == 'verworfen')) Ids.zahl(c['id'] as String)],
        'next': wahr(k['anschlussVorschlagen']) ? 1 : 0,
        'ver': l.length + l.fold<int>(0, (n, c) => n + (c['elemente'] as List? ?? []).length * 7 + (c['name'] as String? ?? '').hashCode % 1000),
      },
    };
  }

  /// incident/concepts: alle passenden Konzepte mit Elementen und Geltungsbereich.
  Future<J> _konzepteListe() async {
    final k = await _konzepteLaden(frisch: true);
    if (k == null) throw ApiError('Einsatzkonzepte nicht verfügbar', 403);
    if (!wahr(k['leitung'])) throw ApiError('Nur die Einsatzleitung kann Einsatzkonzepte laden', 403);
    return {
      'list': [
        for (final c in _konzeptListe(k))
          {
            'id': Ids.zahl(c['id'] as String),
            'name': c['name'],
            'descr': c['beschreibung'],
            'scope': c['geltung'] == 'gewaesser' ? 'river' : 'area',
            'area': c['bereich'] ?? const [],
            'river': {'lines': c['linien'] ?? const [], 'buf': zahl(c['puffer']) ?? 150},
            'items': [for (final x in (c['elemente'] as List? ?? [])) _konzeptElement(x as J)],
            'fit': wahr(c['trifft']) ? 1 : 0,
            'state': _konzeptZustaende[c['zustand']],
            'cc': c['zustand'] == 'passend' ? null : Ids.zahl(c['id'] as String),
            'done': [for (final i in (c['geladen'] as List? ?? [])) Ids.zahl(i as String)],
            'mode': null,
          },
      ],
      'post_m': 150,
    };
  }

  /// Konzeptaktion (laden, offen, entfernen, verwerfen) und danach frisch laden.
  Future<J> _konzeptAktion(dynamic id, String was, [Object? body]) async {
    final r = await _post(_e('konzepte/${Ids.muss(id)}/$was'), body);
    if (r is J) {
      _konzepte = r;
      _konzepteZeit = DateTime.now();
    } else {
      await _konzepteLaden(frisch: true);
    }
    return _ok;
  }

  /// Offene Elemente eines geladenen Konzepts auslösen oder verwerfen (items fehlt = alle).
  Future<J> _konzeptOffen(J body, bool ausloesen) async {
    final id = Ids.muss(body['id']);
    final c = _konzeptListe(await _konzepteLaden(frisch: true)).where((c) => c['id'] == id).firstOrNull;
    final offen = (c?['offen'] as List? ?? []).cast<String>();
    final wahl = body['items'] is List ? [for (final i in body['items'] as List) Ids.guid(i)].whereType<String>().toList() : offen;
    return _konzeptAktion(id, 'offen', {'elemente': wahl, 'ausloesen': ausloesen});
  }

  /// Konzept laden: items = Element-Kennungen, sonst die vorausgewählten, noch nicht geladenen.
  Future<J> _konzeptLaden(J body) async {
    final id = Ids.muss(body['id']);
    List<String> wahl;
    if (body['items'] is List) {
      wahl = [for (final i in body['items'] as List) Ids.guid(i)].whereType<String>().toList();
    } else {
      final c = _konzeptListe(await _konzepteLaden(frisch: true)).where((c) => c['id'] == id).firstOrNull;
      final da = (c?['geladen'] as List? ?? []).cast<String>().toSet();
      wahl = [
        for (final x in (c?['elemente'] as List? ?? []).cast<J>())
          if (wahr(x['vorausgewaehlt']) && !da.contains(x['id'])) x['id'] as String,
      ];
    }
    return _konzeptAktion(id, 'laden', {'elemente': wahl});
  }

  static const _phasen = {'annehmen': 'Beim Annehmen', 'abfahrt': 'Vor der Abfahrt', 'ende': 'Nach Einsatzende', 'periodisch': 'Periodisch'};
  static const _punktarten = {'haken': 'chk', 'zahl': 'num', 'text': 'txt'};

  /// Checkliste eines Einsatzes (ChecklistenlaufDto) in der Form von chkItem der PHP-Version.
  static J _checkliste(J l) {
    final punkte = (l['punkte'] as List? ?? []).cast<J>();
    final vals = <String, dynamic>{}, defects = <J>[];
    for (final p in punkte) {
      final id = Ids.zahl(_punktGuid(l, p['id'] as String));
      final w = p['wert'] as String?;
      if (w != null && w.isNotEmpty) vals['$id'] = p['art'] == 'haken' ? w == '1' : w;
      for (final m in (p['maengel'] as List? ?? []).cast<J>()) {
        defects.add({'id': Ids.zahl(m['id'] as String), 'item_id': id, 'note': m['bemerkung'], 'rel': wahr(m['einsatzrelevant']) ? 1 : 0, 'by': m['von'], 'fixed_at': null});
      }
    }
    return {
      'list_id': Ids.zahl(l['checklisteId'] as String),
      'veh_id': Ids.zahl(l['fahrzeugId'] as String?),
      'name': l['name'],
      'descr': l['beschreibung'],
      'veh': l['fahrzeug'],
      'phase': l['zeitpunkt'],
      'phase_name': _phasen[l['zeitpunkt']] ?? l['zeitpunkt'],
      'items': [
        for (final p in punkte) {'id': Ids.zahl(_punktGuid(l, p['id'] as String)), 'k': _punktarten[p['art']] ?? 'txt', 't': p['text']},
      ],
      'vals': vals,
      'defects': defects,
      'n': punkte.where((p) => (p['wert'] as String? ?? '').isNotEmpty && p['wert'] != '0').length,
      'total': punkte.length,
      'done_at': sek(l['erledigt']),
      'done_by': l['erledigtVon'],
    };
  }

  /// Punkte haben kurze Kennungen je Liste; für die Zahl der App daraus eine GUID-artige Kennung bilden und merken.
  static final Map<String, String> _punkte = {};
  static String _punktGuid(J l, String punkt) {
    final h = '${l['checklisteId']}|${l['fahrzeugId'] ?? ''}|$punkt'.hashCode.toUnsigned(48).toRadixString(16).padLeft(12, '0');
    final g = '00000000-0000-4000-8000-$h';
    _punkte[g] = punkt;
    return g;
  }

  static J _checklisten(J c) {
    final weitere = <String, J>{};
    for (final l in (c['weitere'] as List? ?? []).cast<J>()) {
      final f = l['fahrzeugId'] as String? ?? '';
      final v = weitere.putIfAbsent(f, () => {'veh_id': Ids.zahl(f), 'name': l['fahrzeug'], 'lists': <J>[]});
      (v['lists'] as List).add({'id': Ids.zahl(l['checklisteId'] as String), 'name': l['name'], 'phase_name': _phasen[l['zeitpunkt']] ?? l['zeitpunkt']});
      _checkliste(l);
    }
    return {
      'list': [for (final l in (c['listen'] as List? ?? []).cast<J>()) _checkliste(l)],
      'more': weitere.values.toList(),
      'can': 1,
    };
  }

  static bool teilnehmendVorab(J lage) => wahr((lage['ich'] as J?)?['teilnehmend']);

  /// Notruf, Wasserzeit und Totmann (GET sicherheit) in der Form von sosPub, wtState und dmState der PHP-Version.
  static J _sicherheit(J s, bool leitung) {
    if (s.isEmpty) return const {'sos': <J>[], 'sos_cfg': null, 'wtime': null, 'dman': null, 'alerts': <J>[]};
    final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final alerts = <J>[];
    final nb = s['notrufbedienung'] as J? ?? const {};
    final sos = [
      for (final n in (s['notrufe'] as List? ?? []).cast<J>())
        {
          'id': Ids.zahl(n['id'] as String),
          'user_id': Ids.zahl(n['kontoId'] as String),
          'name': n['name'],
          'at': sek(n['ausgeloest']),
          'lat': zahl(n['breite']),
          'lon': zahl(n['laenge']),
          'loc_at': sek(n['ausgeloest']),
          'ack_by': n['quittiert'] == null ? null : 1,
          'ack_name': n['quittiertVon'],
          'ack_at': sek(n['quittiert']),
          'mine': wahr(n['eigener']) ? 1 : 0,
          // Die Empfänger bestimmt der Server (Push); in der App sieht jede andere Einsatzkraft den Notruf.
          'to_me': wahr(n['eigener']) ? 0 : 1,
          'can_end': wahr(n['darfBeenden']) ? 1 : 0,
        },
    ];
    J? wtime;
    if (wahr(s['wasserzeitAn'])) {
      final temp = s['temperatur'] as J?;
      final run = <J>[], lim = <String, int>{};
      for (final w in (s['wasserzeiten'] as List? ?? []).cast<J>()) {
        run.add({
          'id': Ids.zahl(w['id'] as String),
          'user_id': Ids.zahl(w['kontoId'] as String),
          'name': w['name'],
          'start_at': sek(w['start']),
          'lim_s': w['richtwertS'],
          'suit': w['kaelteschutz'],
          'suit_name': _schutz[w['kaelteschutz']] ?? w['kaelteschutz'],
          'temp': zahl(temp?['grad']),
          'src': temp?['quelle'] == 'manuell' ? 'manual' : 'bafu',
          'warned': w['stufe'],
          'auto': wahr(w['automatisch']) ? 1 : 0,
        });
        lim['${w['kaelteschutz']}'] = (w['richtwertS'] as num).toInt();
      }
      wtime = {
        'auto': 1,
        'warn': 75,
        'suits': [
          for (final k in (s['kaelteschutze'] as List? ?? [])) {'k': k, 'name': _schutz[k] ?? k, 'hint': ''},
        ],
        'suit': s['meinKaelteschutz'],
        'ps': {for (final k in (s['kaelteschutz'] as List? ?? []).cast<J>()) '${Ids.zahl(k['kontoId'] as String)}': k['kaelteschutz']},
        'temp': zahl(temp?['grad']),
        'temp_src': temp == null ? null : (temp['quelle'] == 'manuell' ? 'manual' : 'bafu'),
        'temp_txt': temp?['station'] ?? '',
        'temp_at': sek(temp?['zeit']),
        'lim': lim,
        'run': run,
        'sum': <String, int>{},
        'n': <String, int>{},
        'can_temp': leitung ? 1 : 0,
      };
      for (final h in (s['hinweise'] as List? ?? []).cast<J>()) {
        final erreicht = h['art'] == 'wasserzeit_richtwert';
        alerts.add({
          'tag': h['schluessel'],
          't': erreicht ? 'Wasserzeit erreicht' : 'Wasserzeit',
          'b': '${h['text']}: ${erreicht ? 'Richtwert der Wasserzeit erreicht' : 'Vorwarnung Wasserzeit'}',
          'lvl': _stufen[h['stufe']] ?? 'high',
        });
      }
    }
    J? dman;
    if (wahr(s['totmannAn'])) {
      final list = <J>[];
      for (final t in (s['totmann'] as List? ?? []).cast<J>()) {
        final id = Ids.zahl(t['id'] as String), mine = wahr(t['eigene']), still = t['art'] == 'stillstand';
        list.add({
          'id': id,
          'user_id': Ids.zahl(t['kontoId'] as String),
          'name': t['name'],
          'kind': still ? 'still' : 'lost',
          'at': sek(t['beginn']),
          'esc': wahr(t['eskaliert']) ? 1 : 0,
          'lat': zahl(t['breite']),
          'lon': zahl(t['laenge']),
          'loc_at': sek(t['standortZeit']),
          'mine': mine ? 1 : 0,
        });
        if (mine) {
          alerts.add({'tag': 'd:$id', 't': 'Alles in Ordnung?', 'b': 'Du bewegst dich seit einiger Zeit nicht. Bitte bestätigen.', 'lvl': 'high'});
        } else if (!still) {
          alerts.add({'tag': 'd:$id:l', 't': 'Kein Kontakt', 'b': '${t['name']}: keine Standortmeldung', 'lvl': 'high'});
        } else if (wahr(t['eskaliert'])) {
          alerts.add({'tag': 'd:$id:e', 't': 'Totmann', 'b': '${t['name']} bewegt sich nicht und antwortet nicht. Bitte Kontakt aufnehmen.', 'lvl': 'high'});
        }
      }
      dman = {'list': list, 'watch': wahr(s['ichUeberwacht']) ? 1 : 0, 'motion': 1, 'sos_s': 0, 'now': jetzt};
    }
    return {
      'sos': sos,
      'sos_cfg': wahr(s['notrufAn']) ? {'hold': nb['haltenS'], 'countdown': nb['countdownS'], 'conf': wahr(nb['bestaetigen']) ? 1 : 0} : null,
      'wtime': wtime,
      'dman': dman,
      'alerts': alerts,
    };
  }

  /// Feste Standorte des Einsatzes bzw. ohne Einsatz und Codes. 60 s zwischengespeichert, ohne Einsatz 5 min: Sie ändern sich selten,
  /// die Messwerte der Stellen im Gefahrenkataster etwa alle 10 min.
  J? _orteCache;
  String? _orteFuer;
  DateTime _orteZeit = DateTime(2000);

  Future<J> _standorte() async {
    final id = einsatz;
    if (_orteCache != null && _orteFuer == id && DateTime.now().difference(_orteZeit).inSeconds < (id == null ? 300 : 60)) return _orteCache!;
    final r = Map<String, dynamic>.of(await _get('${_t('lage/standorte')}${id == null ? '' : '?einsatz=$id'}') as J);
    try {
      r['codes'] = (await _get(_t('lage/standortcodes')) as J)['codes'];
    } on ApiFehler catch (f) {
      if (f.status != 403) rethrow;
    }
    _orteFuer = id;
    _orteZeit = DateTime.now();
    return _orteCache = r;
  }

  /// Feste Standorte ohne Einsatz, sofern ein Einsatztyp sie zeigt
  Future<J> _orteOhneEinsatz(List<J> typen) async {
    if (typen.isNotEmpty && !typen.any((t) => (t['features'] as Map?)?['place'] == 1)) return const {};
    try {
      final o = _orte(await _standorte(), const {}, false);
      return {for (final k in const ['places', 'place_cats', 'place_props', 'place_codes']) k: o[k]};
    } on ApiFehler catch (f) {
      if (f.status != 403 && f.status != 404) rethrow;
      // gleich lange merken wie eine Antwort, sonst fragt die App bei jedem Stand erneut
      _orteFuer = einsatz;
      _orteZeit = DateTime.now();
      _orteCache = const {};
      return const {};
    }
  }

  /// Eigene Fotos mit Standort aus den zuletzt beendeten Einsätzen (der Server nennt sie 24 Stunden), für Vorschläge ins Gefahrenkataster
  Future<J> _katasterFotos() async {
    if (_ich == null) await _me();
    final ich = _ich?['id'], out = <J>[];
    for (final e in (await _get(_t('einsaetze')) as List).cast<J>()) {
      if (e['beendet'] == null || !wahr(e['teilnehmend'])) continue;
      final J r;
      try {
        r = await _get(_t('einsaetze/${e['id']}/fotos')) as J;
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
        continue;
      }
      for (final x in (r['fotos'] as List? ?? []).cast<J>()) {
        if (x['kontoId'] != ich || x['breite'] == null || x['laenge'] == null) continue;
        out.add({'einsatzId': e['id'], 'fotoId': x['id'], 'aufnahme': x['aufnahme'], 'lat': zahl(x['breite']), 'lon': zahl(x['laenge']), 'meldung': e['meldung'], 'bemerkung': x['bemerkung']});
      }
    }
    return {'fotos': out};
  }

  static const _wirkungen = {'Anzeige': 'none', 'Warnung': 'warn', 'Sperre': 'stop', 'Schwall': 'surge'};

  /// places, place_cats, place_props, place_codes und stops wie placesOf, placeCats, placeProps und incStops der PHP-Version.
  static J _orte(J o, J bild, bool gebiet) {
    final props = [
      for (final p in (o['eigenschaften'] as List? ?? []).cast<J>())
        if (wahr(p['aktiv']))
          {'id': Ids.zahl(p['id'] as String), 'name': p['name'], 'icon': p['symbol'], 'color': p['farbe'], 'effect': _wirkungen[p['wirkung']] ?? 'none', 'sort': p['sortierung'], 'active': 1},
    ];
    final places = <J>[];
    for (final f in (o['standorte'] as List? ?? []).cast<J>()) {
      if (!wahr(f['aktiv'])) continue;
      final form = f['form'];
      places.add({
        'id': Ids.zahl(f['id'] as String),
        'plan_id': null,
        'cat_id': Ids.zahl(f['kategorieId'] as String?),
        'name': f['name'],
        'descr': f['beschreibung'],
        'abbr': f['kuerzel'],
        'pic': form == 'Punkt' ? f['symbol'] : null, // Piktogramm statt Kürzel (nur an Punkten)
        'color': f['farbe'],
        'lat': zahl(f['breite']),
        'lon': zahl(f['laenge']),
        'pts': form == 'Punkt' ? null : f['punkte'],
        'line': form == 'Linie' ? 1 : 0,
        'sort': f['sortierung'],
        'props': [for (final e in (f['eigenschaften'] as List? ?? [])) Ids.zahl(e as String)],
        'nav': [
          for (final n in (f['navigation'] as List? ?? []).cast<J>()) {'lat': zahl(n['breite']), 'lon': zahl(n['laenge']), 'note': n['notiz'] ?? ''},
        ],
        'src_ref': (f['quelle'] as J?) == null ? null : 1,
        // Gefahrenkataster: Form der neuen API, dazu die Kennung für die Fotos
        if (f['stelle'] != null) ...{'stelle': f['stelle'], 'guid': f['id']},
      });
    }
    final sperren = bild['flusssperren'] as J?;
    final stops = <J>[];
    if (gebiet && sperren != null && wahr(sperren['an'])) {
      final aus = {for (final a in (sperren['aus'] as List? ?? [])) Ids.zahl(a as String)};
      final wirkt = {
        for (final p in props)
          if (p['effect'] == 'stop') p['id']: p['name'],
      };
      for (final f in places) {
        final why = [
          for (final i in f['props'] as List)
            if (wirkt.containsKey(i)) wirkt[i],
        ];
        if (why.isEmpty || aus.contains(f['id'])) continue;
        stops.add({'id': f['id'], 'name': f['name'], 'why': why.first, 'lat': f['lat'], 'lon': f['lon'], 'pts': f['pts'], 'line': f['line']});
      }
    }
    return {
      'places': places,
      'place_cats': [
        for (final k in (o['kategorien'] as List? ?? []).cast<J>())
          {'id': Ids.zahl(k['id'] as String), 'name': k['name'], 'def_on': wahr(k['eingeblendet']) ? 1 : 0, 'prio': wahr(k['priorisiert']) ? 1 : 0},
      ],
      'place_props': props,
      'place_codes': o['codes'] == null
          ? null
          : [
              for (final c in (o['codes'] as List).cast<J>()) {'id': Ids.zahl(c['id'] as String), 'place_id': Ids.zahl(c['standortId'] as String), 'label': c['bezeichnung'], 'note': c['bemerkung']},
            ],
      'stops': stops,
      'stop_on': sperren == null || wahr(sperren['an']) ? 1 : 0,
      'stop_off': [for (final a in (sperren?['aus'] as List? ?? [])) Ids.zahl(a as String)],
    };
  }

  /// Ausgangspunkte des Suchgebiets (plsSources der PHP-Version): der PLS des Einsatzes und die eigenen PLS der Rettlinge,
  /// die weder gerettet noch geortet sind; gleiche Punkte zusammengefasst mit den Namen.
  static List<J> _quellen(J inc, List<J> rettlinge) {
    final ip = inc['lat'] != null ? <String, dynamic>{'lat': inc['lat'], 'lon': inc['lon'], 'at': inc['pls_at'], 'own': 0} : null;
    if (rettlinge.isEmpty) {
      return ip == null
          ? []
          : [
              {...ip, 'names': <String>[], 'ids': <String>['pls']},
            ];
    }
    final o = <String, J>{};
    for (final r in rettlinge) {
      if (r['rescued_at'] != null || r['lat'] != null) continue;
      final p = r['pls_lat'] != null ? <String, dynamic>{'lat': r['pls_lat'], 'lon': r['pls_lon'], 'at': r['pls_at'], 'own': 1} : ip;
      if (p == null) continue;
      final k = '${p['lat']},${p['lon']},${p['at']}';
      final q = o[k] ??= {...p, 'names': <String>[], 'ids': <String>[]};
      (q['names'] as List).add('${r['name']}');
      if (Ids.guid(r['id']) case final g?) (q['ids'] as List).add(g);
    }
    return o.values.toList();
  }

  static const _schutz = {'none': 'Ohne', 'wet': 'Nassanzug', 'dry': 'Trockenanzug'};

  static J _rettlingPls(J bild, String id) {
    for (final p in (bild['rettlingPls'] as List? ?? [])) {
      if ((p as J)['rettlingId'] == id) return {'pls_lat': zahl(p['breite']), 'pls_lon': zahl(p['laenge']), 'pls_at': sek(p['zeit'])};
    }
    return const {'pls_lat': null, 'pls_lon': null, 'pls_at': null};
  }

  // pls = Einsatzort, ohne ihn die LS; ls = immer die LS
  static const _zielAlt = {'pls': 'pls', 'ls': 'ls', 'posten': 'cc', 'standort': 'place', 'markierung': 'poi', 'punkt': 'pt'};
  static const _zielNeu = {'pls': 'pls', 'ls': 'ls', 'cc': 'posten', 'place': 'standort', 'poi': 'markierung', 'pt': 'punkt', 'none': 'keins'};

  /// Statusmeldungen (Issue #306) in der Form von stState: list = Status des Einsatztyps, p = je Person.
  static J? _statusListe(J lage) {
    final l = lage['status'] as List? ?? [];
    if (l.isEmpty) return null;
    return {
      'list': [
        for (final s in l.cast<J>())
          {'code': s['code'], 'name': s['name'], 'color': s['farbe'], 'sys': wahr(s['system']) ? s['code'] : '', 'avail': wahr(s['verfuegbar']) ? 1 : 0, 'pick': wahr(s['system']) ? 0 : 1},
      ],
      'p': {
        for (final k in (lage['einsatzkraefte'] as List? ?? []).cast<J>())
          if (k['status'] != null || k['ziel'] != null)
            '${Ids.zahl(k['kontoId'] as String)}': {
              'st': k['status'],
              'at': sek(k['statusSeit']),
              'eta': sek(k['eta']),
              if (wahr(k['etaOhneSperren'])) 'eta_ohne': 1, // Sperren sind nicht eingerechnet (SWRescue/SwiftwaterRescue#248)
              'eta_src': k['etaQuelle'],
              'tgt': k['ziel'] is J
                  ? {
                      'k': _zielAlt[(k['ziel'] as J)['art']] ?? (k['ziel'] as J)['art'],
                      'name': (k['ziel'] as J)['name'],
                      'lat': zahl((k['ziel'] as J)['breite']),
                      'lon': zahl((k['ziel'] as J)['laenge']),
                      'task': Ids.zahl((k['ziel'] as J)['auftragId'] as String?),
                    }
                  : null,
              'next': (k['ziel'] as J?)?['folgeziel'],
            },
      },
    };
  }

  // ---------- Routen ----------

  static final Map<String, Future<J> Function(Bruecke b, J body, Map<String, String> q)> _routen = {
    ..._hochwasserRouten,
    'me': (b, _, _) => b._me(),
    'roles': (b, _, _) async {
      final k = await b._konfiguration();
      return {
        'data': [
          for (final r in (k['spezialrollen'] as List? ?? []))
            if (wahr((r as J)['aktiv'])) b._rolle(r),
        ],
      };
    },
    'modes': (b, _, _) async {
      final k = await b._konfiguration();
      return {
        'data': [for (final o in (k['einrueckoptionen'] as List? ?? [])) b._option(o as J)],
      };
    },
    'ranks': (b, _, _) async => {'data': await b._get(b._t('raenge'))},
    'quals': (b, _, _) async => {'data': await b._get(b._t('ausbildungen'))},
    'version': (b, _, _) async => {'version': null, 'app_min': await b._appMin(), 'neu': 1},
    'org': (b, _, _) async => {'name': b._orgName},
    'changes': (b, _, _) async => {'data': <J>[]},
    'logout': (b, _, _) async {
      await b.api.abmelden();
      return _ok;
    },
    'incident/state': (b, body, q) => b._state(body, q),
    'incident/join': (b, body, _) async {
      await b._konfiguration();
      final e = await b._get(b._e()) as J;
      final id = b._optionId('${body['mode']}', (e['einsatz'] as J?)?['kategorie'] as String?);
      if (id == null) throw ApiError('Ungültige Auswahl', 400);
      await b._post(b._e('annehmen'), {'einrueckoptionId': id, 'wechseln': body['wechseln'] == null || wahr(body['wechseln'])});
      await b._plsNachtragen();
      return _ok;
    },
    // «Annehmen» in der Alarmmeldung: mit der vorgeschlagenen Einrückoption und nie als Wechsel aus einem anderen Einsatz.
    // Der Vorschlag wird erst beim Senden geladen, darum lässt sich der Knopf auch im Funkloch vormerken.
    'incident/annehmen': (b, body, _) async {
      final id = b._fuer(body), e = await b._get(b._t('einsaetze/$id')) as J, ich = e['ich'] as J? ?? const {};
      if (wahr(ich['teilnehmend'])) return _ok;
      final o = ich['vorschlag'];
      if (o is! String) throw ApiError('Bitte wähle in der App, wie du einrückst.', 409);
      await b._post(b._t('einsaetze/$id/annehmen'), {'einrueckoptionId': o, 'wechseln': false});
      return _ok;
    },
    // Live-Aktivität auf dem Sperrbildschirm und im CarPlay-Dashboard: Der Server führt sie über Push nach
    'incident/live': (b, body, _) async {
      final pfad = wahr(body['an']) ? 'live-aktivitaet' : 'live-aktivitaet/abmelden';
      await b._post(b._t('einsaetze/${b._fuer(body)}/$pfad'), {'geraetToken': body['geraet'], 'token': body['token']});
      return _ok;
    },
    'incident/leave': (b, _, _) async {
      await b._post(b._e('austreten'));
      return _ok;
    },
    // Rückmeldung auf das Aufgebot (Issue #180): «komme nicht», «komme später» (Minuten) und zurücknehmen
    'incident/decline': (b, body, _) async {
      await b._post(b._t('einsaetze/${b._fuer(body)}/absagen'));
      return _ok;
    },
    'incident/later': (b, body, _) async {
      // ohne Minuten (Knopf der Meldung): die erste Stufe des Einsatztyps
      final id = b._fuer(body);
      var m = (body['minutes'] as num?)?.toInt();
      if (m == null) {
        final stufen = ((await b._get(b._t('einsaetze/$id')) as J)['spaeterStufen'] as List? ?? const []).whereType<num>().map((x) => x.toInt()).toList()..sort();
        m = stufen.firstOrNull ?? 15;
      }
      await b._post(b._t('einsaetze/$id/spaeter'), {'minuten': m});
      return _ok;
    },
    'incident/reply/undo': (b, _, _) async {
      await b._del(b._e('rueckmeldung'));
      return _ok;
    },
    'incident/role': (b, body, _) async {
      final ich = b._ich?['id'];
      await b._put(b._e('einsatzkraefte/$ich/rolle'), {'spezialrolleId': Ids.guid(body['role_id'])});
      return _ok;
    },
    'incident/role/set': (b, body, _) async {
      await b._put(b._e('einsatzkraefte/${Ids.muss(body['user_id'])}/rolle'), {'spezialrolleId': Ids.guid(body['role_id'])});
      return _ok;
    },
    // Führung und Übergabe der Einsatzleitung (SWRescue/SwiftwaterRescue#217)
    'incident/lead/state': (b, _, _) async => uebergabestandAlt(await b._get(b._e('uebergabe')) as J),
    'incident/lead/get': (b, body, _) async => uebergabeAlt(await b._get(b._e('uebergabe/${Ids.muss(body['id'])}')) as J),
    'incident/lead/offer': (b, body, _) async {
      final g = body['dev'] as Map? ?? const {};
      await b._post(b._e('uebergabe'), {
        'anKontoId': Ids.muss(body['to']),
        'hinweis': body['note'],
        'fassung': body['ver'],
        'geraet': {'suchgebietMeter': g['m'], 'absucheLinks': g['l'], 'absucheRechts': g['r'], 'abfangUnbesetzt': g['free'], 'abfangZuSpaet': g['late'], 'suchfelderAbgesucht': ?g['sf'], 'suchfelderGesamt': ?g['sfa']},
      });
      return _ok;
    },
    'incident/lead/answer': (b, body, _) async {
      await b._post(b._e('uebergabe/${Ids.muss(body['id'])}/antwort'), {
        'aktion': const {'accept': 'bestaetigen', 'decline': 'ablehnen', 'withdraw': 'zurueckziehen'}[body['action']],
        'grund': body['reason'],
      });
      return _ok;
    },
    'incident/lead/take': (b, body, _) async {
      await b._post(b._e('fuehrung/uebernehmen'), {'fassung': body['ver'], 'notfall': wahr(body['emergency'])});
      return _ok;
    },
    'incident/lead/deputy': (b, body, _) async {
      await b._post(b._e('fuehrung/stellvertretung'), {'kontoId': body['user_id'] == null ? null : Ids.muss(body['user_id'])});
      return _ok;
    },
    'incident/lead/ext': (b, body, _) async {
      await b._post(b._e('fuehrung/gesamtleitung'), {'organisation': body['org'], 'name': body['name']});
      return _ok;
    },
    // Führungsuhr, Lagerapport und eigene Pendenzen (SWRescue/SwiftwaterRescue#213)
    'incident/cmd/clock': (b, body, _) async {
      await b._post(b._e('fuehrung/uhr'), {'aktion': const {'on': 'an', 'off': 'aus', 'move': 'verschieben'}[body['do']], 'minuten': body['min']});
      return _ok;
    },
    // next: Minuten bis zum nächsten Rapport, 0 = Uhr aus, null = unverändert
    'incident/cmd/report': (b, body, _) async {
      await b._post(b._e('lagerapporte'), {
        'felder': [
          for (final f in (body['fields'] as List).cast<Map>()) {'id': f['id'], 'name': f['name'], 'text': f['text']},
        ],
        'naechsterMin': body['next'],
        'alsNachricht': wahr(body['all']),
        'titel': body['title'],
      });
      return _ok;
    },
    'incident/cmd/note': (b, body, _) async {
      await b._post(b._e('fuehrung/notizen'), {'text': body['text'], 'faellig': iso(body['due'])});
      return _ok;
    },
    'incident/cmd/note/set': (b, body, _) async {
      await b._put(b._e('fuehrung/notizen/${Ids.muss(body['id'])}'), {'aktion': wahr(body['done']) ? 'erledigt' : 'verschieben', 'faellig': iso(body['due'])});
      return _ok;
    },
    // Ablösungsplanung (SWRescue/SwiftwaterRescue#216): sich melden, Vorschläge, jetzt ablösen oder planen, aufheben
    'incident/relief/wish': (b, _, _) async {
      await b._post(b._e('abloesung'));
      return _ok;
    },
    'incident/relief/options': (b, body, _) async => abloesungsvorschlaegeAlt(await b._get(b._e('einsatzkraefte/${Ids.muss(body['user_id'])}/abloesung')) as J),
    'incident/relief/set': (b, body, _) async {
      await b._put(b._e('einsatzkraefte/${Ids.muss(body['user_id'])}/abloesung'), {
        'durchKontoId': Ids.muss(body['by']),
        'sofort': wahr(body['now']),
        'auftraegeUebergeben': wahr(body['tasks']),
      });
      return _ok;
    },
    'incident/relief/clear': (b, body, _) async {
      await b._del(b._e('einsatzkraefte/${Ids.muss(body['user_id'])}/abloesung'));
      return _ok;
    },
    // Weitere Gruppen oder Personen aufbieten; der Server alarmiert nur die neu Aufgebotenen
    'incident/invite/add': (b, body, _) async {
      try {
        await b._post(b._e('nachbieten'), {
          'alle': wahr(body['all']),
          'gruppen': [for (final g in (body['groups'] as List? ?? [])) Ids.muss(g)],
          'personen': [for (final p in (body['persons'] as List? ?? [])) Ids.muss(p)],
        });
      } on ApiFehler catch (f) {
        // Ohne Fehlercode des Servers fehlt der Endpunkt selbst (älterer Server)
        if ((f.status == 404 || f.status == 405) && f.code == 'allgemein.unerwartet') throw ApiError('Dieser Server kennt das Nachbieten noch nicht.', f.status);
        rethrow;
      }
      return _ok;
    },
    'incident/kick': (b, body, _) async {
      await b._del(b._e('einsatzkraefte/${Ids.muss(body['user_id'])}'));
      return _ok;
    },
    'incident/status': (b, body, _) async {
      // erfasst_um: vorgemerkter Status aus dem Funkloch, überschreibt keinen neueren
      await b._put(b._t('einsaetze/${b._fuer(body)}/status'), {'kontoId': Ids.guid(body['user_id']), 'code': body['code'], 'etaMinuten': body['eta_min'], 'verspaetungMinuten': ?body['delay_min'], 'erfasstUm': ?body['erfasst_um']});
      return _ok;
    },
    // Ansicht «Anfahrt»: Gebrauch und Stufe, regelmässig bestätigt
    'incident/anfahrt': (b, body, _) async {
      await b._post(b._e('anfahrt'), {'inGebrauch': wahr(body['on']), 'stufe': body['stufe'], 'bestaetigtZustellung': wahr(body['ack'])});
      return _ok;
    },
    // Zugestellt (d) und gesehen (s) je Auftrag oder Nachricht: items = [{art, id, d, s}], Zeiten in ISO
    'incident/zustellungen': (b, body, _) async {
      final l = [
        for (final x in (body['items'] as List? ?? const []).cast<Map>())
          if (Ids.guid(x['id']) case final String id) {'art': x['art'], 'id': id, 'zugestellt': ?x['d'], 'gesehen': ?x['s']},
      ];
      for (var i = 0; i < l.length; i += 100) {
        await b._post(b._t('einsaetze/${b._fuer(body)}/zustellungen'), {'eintraege': l.sublist(i, i + 100 > l.length ? l.length : i + 100)});
      }
      return _ok;
    },
    'incident/status/target': (b, body, _) async {
      final art = _zielNeu['${body['kind'] ?? 'none'}'] ?? 'keins';
      await b._put(b._e('ziel'), {'kontoId': Ids.guid(body['user_id']), 'art': art, 'id': Ids.guid(body['id']), 'breite': zahl(body['lat']), 'laenge': zahl(body['lon']), 'name': body['name']});
      return _ok;
    },
    // Standorte aus dem Funkloch nachtragen: points = [{t (ms), lat, lon, acc}], höchstens 500
    'incident/location/batch': (b, body, _) async {
      final l = (body['points'] as List? ?? const []).cast<Map>();
      final r = await b._post(b._t('standort/nachtrag'), {
        'punkte': [
          for (final p in l)
            {
              'zeit': DateTime.fromMillisecondsSinceEpoch((p['t'] as num).toInt(), isUtc: true).toIso8601String(),
              'breite': zahl(p['lat']),
              'laenge': zahl(p['lon']),
              'genauigkeit': zahl(p['acc']),
            },
        ],
      }) as J?;
      return {'ok': true, 'taken': r?['uebernommen'] ?? 0, 'dropped': r?['verworfen'] ?? 0};
    },
    'incident/location': (b, body, _) async {
      await b._post(b._t('standort'), standortAnfrage(body));
      if (body['beacons'] is List && b.einsatz != null) {
        try {
          await b._sichtung(body['beacons'] as List, body['batt'] as List?, body['lat'], body['lon'], body['acc'], b.einsatz);
        } on ApiFehler catch (f) {
          if (f.status != 403 && f.status != 404) rethrow;
        }
      }
      return _ok;
    },
    'incident/message': (b, body, _) async {
      final mark = wahr(body['mark']);
      await b._post(b._t('einsaetze/${b._fuer(body)}/nachrichten'), {
        'text': body['text'],
        'empfaenger': [for (final t in (body['to'] as List? ?? [])) Ids.muss(t)],
        if (mark) 'markeBreite': zahl(body['mark_lat']),
        if (mark) 'markeLaenge': zahl(body['mark_lon']),
        if (wahr(body['lead'])) 'anLeitung': true,
        'auftragId': ?Ids.guid(body['task_id']),
        if (wahr(body['spoken'])) 'gesprochen': true,
        if (wahr(body['ask'])) 'antwortVerlangt': true,
        'erfasstUm': ?body['erfasst_um'],
      });
      return _ok;
    },
    // Verlangte Antwort: genügt (done) oder die Fehlenden nochmals erinnern
    'incident/message/answer': (b, body, _) async {
      final pfad = b._e('nachrichten/${Ids.muss(body['id'])}/antwort');
      wahr(body['done']) ? await b._del(pfad) : await b._post(pfad);
      return _ok;
    },
    'incident/message/unmark': (b, body, _) async {
      await b._del(b._e('nachrichten/${Ids.muss(body['id'])}/marke'));
      return _ok;
    },
    'incident/rescuee/save': (b, body, _) async {
      final id = Ids.guid(body['id']);
      final r = id == null
          ? await b._post(b._e('rettlinge'), {'name': body['name'], 'beschreibung': body['descr']}) as J
          : await b._put(b._e('rettlinge/$id'), {'name': body['name'], 'beschreibung': body['descr']}) as J;
      final rid = r['id'] as String;
      if (body.containsKey('pls')) {
        final p = body['pls'];
        if (p is Map) {
          await b._put(b._e('rettlinge/$rid/pls'), {'breite': zahl(p['lat']), 'laenge': zahl(p['lon']), 'zeit': iso(p['at'])});
        } else {
          await b._del(b._e('rettlinge/$rid/pls'));
        }
      }
      return {'ok': true, 'id': Ids.zahl(rid)};
    },
    'incident/rescuee/locate': (b, body, _) async {
      final id = Ids.muss(body['id']);
      if (wahr(body['clear'])) {
        await b._put(b._e('rettlinge/$id/fundort'), {'breite': null, 'laenge': null});
      } else if (wahr(body['own'])) {
        final ich = b._lage?['einsatzkraefte'] is List ? (b._lage!['einsatzkraefte'] as List).cast<J>().where((x) => x['kontoId'] == b._ich?['id']).firstOrNull : null;
        if (ich?['breite'] == null) throw ApiError('Kein eigener Standort bekannt', 400);
        await b._put(b._e('rettlinge/$id/fundort'), {'breite': zahl(ich!['breite']), 'laenge': zahl(ich['laenge'])});
      } else {
        await b._put(b._e('rettlinge/$id/fundort'), {'breite': zahl(body['lat']), 'laenge': zahl(body['lon'])});
      }
      return _ok;
    },
    'incident/rescuee/rescued': (b, body, _) async {
      await b._put(b._e('rettlinge/${Ids.muss(body['id'])}/gerettet'), {'gerettet': wahr(body['rescued'])});
      return _ok;
    },
    'incident/rescuee/remove': (b, body, _) async {
      await b._del(b._e('rettlinge/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'incident/external/save': (b, body, _) async {
      final id = Ids.guid(body['id']);
      final a = {
        'name': body['name'],
        'beschreibung': body['descr'],
        'spezialrolleId': Ids.guid(body['role_id']),
        'kuerzel': body['abbr'],
        'farbe': body['color'],
        'breite': zahl(body['lat']),
        'laenge': zahl(body['lon']),
        'vorlageId': Ids.guid(body['tpl_id']),
      };
      final r = id == null ? await b._post(b._e('externe'), a) as J : await b._put(b._e('externe/$id'), a) as J;
      return {'ok': true, 'id': Ids.zahl(r['id'] as String)};
    },
    'incident/external/remove': (b, body, _) async {
      await b._del(b._e('externe/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'incident/poi': (b, body, _) async {
      final r =
          await b._post(b._e('markierungen'), {'form': _formenNeu['${body['kind']}'] ?? 'Punkt', 'name': body['name'], 'farbe': body['color'], 'symbol': body['sym'], 'punkte': body['pts']}) as J;
      return {'ok': true, 'id': Ids.zahl(r['id'] as String)};
    },
    'incident/poi/remove': (b, body, _) async {
      await b._del(b._e('markierungen/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'incident/pls': (b, body, _) async {
      if (wahr(body['clear'])) {
        await b._del(b._e('pls'));
      } else {
        await b._put(b._e('pls'), {'breite': zahl(body['lat']), 'laenge': zahl(body['lon']), 'zeit': iso(body['at'])});
      }
      return _ok;
    },
    // Einsatzort setzen, ändern und (clear) entfernen; die LS setzt der Server dabei nie
    'incident/ort': (b, body, _) async {
      if (wahr(body['clear'])) {
        await b._del(b._e('einsatzort'));
      } else {
        await b._put(b._e('einsatzort'), ortNeu(body));
      }
      return _ok;
    },
    'adresse/suchen': (b, body, _) async => adresssucheAlt(await b._post(b._t('adressen/suchen'), {'text': body['text']}) as J),
    'adresse/naechste': (b, body, _) async {
      final r = await b._post(b._t('adressen/naechste'), {'breite': zahl(body['lat']), 'laenge': zahl(body['lon'])}) as J, n = r['naechste'] as J?;
      return {'adr': n?['adresse'], 'm': zahl(n?['meter'])?.toInt()};
    },
    'incident/flow': (b, body, _) async {
      await b._put(b._e('fliessgeschwindigkeit'), {'meterProSekunde': zahl(body['flow_ms']), 'quelle': body['src']});
      return _ok;
    },
    'incident/stops': (b, body, _) async {
      if (body.containsKey('on')) {
        await b._put(b._e('flusssperren'), {'an': wahr(body['on'])});
      } else {
        await b._put(b._e('flusssperren'), {'standortId': Ids.muss(body['id']), 'aus': wahr(body['off'])});
      }
      return _ok;
    },
    // inc: der Einsatz, zu dem die Rückfrage gestellt wurde; belastend nur, wenn das Feld angezeigt wurde
    'incident/end': (b, body, _) async {
      await b._post(b._t('einsaetze/${b._fuer(body)}/beenden'), body['belastend'] is bool ? {'belastend': body['belastend']} : null);
      return _ok;
    },
    // Nachsorge und Unterstützung: kein Gegenstück in der PHP-Version, darum in der Form der neuen API. Nichts davon zwischenspeichern.
    'nachsorge/stand': (b, body, _) async => await b._get(b._t('einsaetze/${b._fuer(body)}/nachsorge')) as J,
    'nachsorge/einsaetze': (b, _, _) async => {'data': await b._get(b._t('ich/nachsorge/einsaetze')) as List},
    'nachsorge/kennzeichnen': (b, body, _) async => await b._post(b._t('einsaetze/${materialGuid(body['id'])}/nachsorge${_schichtAbfrage(body)}')) as J,
    'nachsorge/zuruecknehmen': (b, body, _) async => await b._del(b._t('einsaetze/${materialGuid(body['id'])}/nachsorge${_schichtAbfrage(body)}')) as J,
    'unterstuetzung': (b, _, q) async => await b._get(b._t('unterstuetzung?sprache=${Uri.encodeQueryComponent(q['sprache'] ?? 'de')}')) as J,
    // Notfallkontakte: kein Gegenstück in der PHP-Version, darum in der Form der neuen API. Nichts davon zwischenspeichern.
    'notfall/meine': (b, _, _) async => await b._get('api/konto/notfallkontakte') as J,
    'notfall/speichern': (b, body, _) async => await b._put('api/konto/notfallkontakte', {'kontakte': body['kontakte'], 'einverstanden': body['einverstanden']}) as J,
    'notfall/bestaetigen': (b, _, _) async => await b._post('api/konto/notfallkontakte/bestaetigen') as J,
    'notfall/abruf': (b, body, _) async =>
        await b._post(b._t('notfallkontakte/${Ids.muss(body['user_id'])}/abruf'), {'grund': body['grund'], 'einsatzId': b._fuer(body)}) as J,
    // Sicherheitsmeldungen: kein Gegenstück in der PHP-Version, darum in der Form der neuen API. Der Code steht nur im Inhalt, nie in der Adresse.
    'sicherheit/melden': (b, body, _) async => await b._post(b._t('sicherheitsmeldungen'), body) as J,
    'sicherheit/nachsehen': (b, body, _) async => await b._post(b._t('sicherheitsmeldungen/nachsehen'), {'code': body['code']}) as J,
    'sicherheit/antworten': (b, body, _) async => await b._post(b._t('sicherheitsmeldungen/antworten'), {'code': body['code'], 'text': body['text']}) as J,
    'sicherheit/erkenntnisse': (b, _, _) async => {'data': await b._get(b._t('erkenntnisse')) as List},
    // Eigene Massnahmen: kein Gegenstück in der PHP-Version, darum in der Form der neuen API
    'massnahmen': (b, _, _) async => await b._get(b._t('ich/massnahmen')) as J,
    'massnahmen/rueckmelden': (b, body, _) async => await b._post(b._t('ich/massnahmen/${materialGuid(body['id'])}/rueckmeldung'),
        {'art': body['art'], 'text': body['text'], 'frist': body['frist'], 'belege': body['belege']}) as J,
    // Terminumfragen, zu denen die Person gefragt ist (SWRescue/SwiftwaterRescue#411), in der Form der neuen API
    'terminumfragen': (b, _, _) async => {'data': await b._get(b._t('terminumfragen')) as List},
    'terminumfragen/antwort': (b, body, _) async =>
        {'data': await b._put(b._t('terminumfragen/${materialGuid(body['id'])}/antwort'), {'antworten': body['antworten']}) as List},
    // Rundgänge der Rekognoszierung (SWRescue/SwiftwaterRescue#403): ebenso in der Form der neuen API. Der Standort geht nie mit.
    'rundgaenge': (b, _, _) async => {'data': await b._get(b._t('ich/rundgaenge')) as List},
    'rundgang': (b, _, q) async => await b._get(b._t('lage/rundgaenge/${materialGuid(q['id'])}')) as J,
    'rundgang/kontrolle': (b, body, _) async => await b._post(b._t('lage/rundgaenge/${materialGuid(body['rundgang'])}/kontrollen'),
        {for (final k in const ['id', 'stelleId', 'ergebnis', 'bemerkung', 'zeit', 'fotos']) k: body[k]}) as J,
    'incident/status/nav': (b, body, _) async {
      // Navigationsabsprung: eigenes Ziel auf den Punkt setzen (wie stNav der PHP-Version)
      try {
        await b._put(b._e('ziel'), {'kontoId': null, 'art': 'punkt', 'id': null, 'breite': zahl(body['lat']), 'laenge': zahl(body['lon']), 'name': body['name']});
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 409) rethrow;
      }
      return _ok;
    },
    // Der neue Server erkennt «kein Standort» selbst (Status nopos)
    'incident/status/nopos': (b, body, _) async => _ok,
    'incident/event': (b, body, _) async {
      if (body['kind'] == 'area') await b._post(b._t('suchgebiet-erreicht'));
      return _ok;
    },
    'incident/swept': (b, body, _) async {
      final seit = (body['since'] as num?)?.toInt() ?? 0;
      final a = await b._get('${b._e('absuche')}${seit > 0 ? '?seit=${Uri.encodeQueryComponent(iso(seit)!)}' : ''}') as J;
      return absucheAlt(a);
    },
    // Aufträge der Einsatzleitung (SWRescue/SwiftwaterRescue#117)
    'incident/task/save': (b, body, _) async {
      final id = Ids.guid(body['id']), a = auftragAnfrage(body);
      id == null ? await b._post(b._e('auftraege'), a) : await b._put(b._e('auftraege/$id'), a);
      return _ok;
    },
    'incident/task/status': (b, body, _) async {
      await b._post(b._t('einsaetze/${b._fuer(body)}/auftraege/${Ids.muss(body['id'])}/status'), {
        'aktion': body['action'],
        'ergebnis': body['result'],
        'rueckmeldung': body['reply'],
        'absucheMarkieren': body['sweep'] == null ? null : wahr(body['sweep']),
        'erfasstUm': ?body['erfasst_um'],
        'suche': ?body['suche'],
      });
      return _ok;
    },
    // Abfangplan (SWRescue/SwiftwaterRescue#212): neu gerechnete Frist und Fahrzeiten des Routingdiensts
    'incident/task/ready': (b, body, _) async {
      await b._post(b._e('auftraege/${Ids.muss(body['id'])}/bereit-bis'), {'bereitBis': iso(body['ready']), 'bisher': body['was'], 'basis': body['basis']});
      return _ok;
    },
    'incident/abfang/times': (b, body, _) async {
      final l = await b._post(b._e('abfangplan/fahrzeiten'), {
        'stellen': [for (final x in (body['at'] as List).cast<Map>()) {'id': Ids.muss(x['id']), 'breite': x['lat'], 'laenge': x['lon']}],
      });
      return {
        'times': [for (final x in (l as List? ?? const []).cast<J>()) {'u': Ids.zahl(x['kontoId'] as String?), 's': Ids.zahl(x['stelleId'] as String?), 't': zahl(x['sekunden'])}],
      };
    },
    // Material (SWRescue/SwiftwaterRescue#200): nur auf dem neuen Server, ohne Gegenstück in der PHP-Version. Die Antworten
    // bleiben in der Form der neuen API (Kennungen als GUID, Zeiten ISO 8601); materialGuid prüft Kennungen aus der App.
    'material/incident': (b, _, _) async => await b._get(b._e('material')) as J,
    'material/incident/report': (b, body, _) async {
      await b._post(b._e('material/meldungen'), materialMeldung(body));
      return _ok;
    },
    'material/mine': (b, _, _) async => await b._get(b._t('material/meine')) as J,
    'material/catalog': (b, _, q) async =>
        await b._get(b._t('material/katalog?von=${Uri.encodeQueryComponent(q['von'] ?? '')}&bis=${Uri.encodeQueryComponent(q['bis'] ?? '')}')) as J,
    'material/scan': (b, _, q) async => await b._get(b._t('material/scan/${Uri.encodeComponent(materialKennung(q['kennung']))}')) as J,
    'material/reserve': (b, body, _) async => await b._post(b._t('material/reservationen'), body) as J,
    'material/reservation/cancel': (b, body, _) async {
      await b._del(b._t('material/reservationen/${materialGuid(body['id'])}'));
      return _ok;
    },
    'material/borrow': (b, body, _) async => await b._post(b._t('material/ausleihen'), {
          'kennung': materialKennung(body['kennung']),
          'bis': body['bis'],
          'zweck': body['zweck'],
          'privat': wahr(body['privat']),
        }) as J,
    'material/extend': (b, body, _) async {
      await b._put(b._t('material/ausleihen/${materialGuid(body['id'])}/frist'), {'bis': body['bis']});
      return _ok;
    },
    'material/return': (b, body, _) async {
      await b._post(b._t('material/ausleihen/${materialGuid(body['id'])}/rueckgabe'), {
        'zustand': body['zustand'] ?? 'ok',
        'text': body['text'],
        'belastet': wahr(body['belastet']),
        'einsatzId': null,
        'lagerortId': null,
      });
      return _ok;
    },
    // Materialverwaltung in der App (NFC-Tags, SWRescue/SwiftwaterRescue#297): Rechte prüft der Server
    'material/place': (b, _, q) async => await b._get(b._t('material/orte/${Uri.encodeComponent(q['kennung'] ?? '')}')) as J,
    'material/short': (b, _, _) async => await b._get(b._t('verwaltung/material/kurzliste')) as J,
    'material/people': (b, _, _) async => {'personen': await b._get(b._t('verwaltung/material/personen'))},
    'material/loans': (b, _, _) async => await b._get(b._t('verwaltung/material/ausgabe')) as J,
    'material/issue': (b, body, _) async => {'ausleihen': await b._post(b._t('verwaltung/material/ausgabe'), body)},
    'material/takeback': (b, body, _) async {
      await b._post(b._t('verwaltung/material/ausleihen/${materialGuid(body['id'])}/rueckgabe'), {
        'zustand': body['zustand'] ?? 'ok',
        'text': _leer(body['text']),
        'belastet': wahr(body['belastet']),
        'einsatzId': null,
        'lagerortId': null,
      });
      return _ok;
    },
    'material/check': (b, body, _) async => await b._post(b._t('verwaltung/material/gegenstaende/${materialGuid(body['id'])}/pruefungen'), {
          'datum': body['datum'],
          'art': _leer(body['art']),
          'ergebnis': body['ergebnis'],
          'bemerkung': _leer(body['bemerkung']),
        }) as J,
    'material/book': (b, body, _) async {
      await b._post(b._t('verwaltung/material/buchungen'), materialBuchung(body));
      return _ok;
    },
    'material/stocktake': (b, body, _) async => await b._post(b._t('verwaltung/material/inventuren'), {'lagerortId': materialGuid(body['lagerortId'])}) as J,
    'material/stocktake/count': (b, body, _) async => await b._post(b._t('verwaltung/material/inventuren/${materialGuid(body['id'])}/zaehlungen'), {
          'kennung': null,
          'gegenstandId': body['gegenstandId'] == null ? null : materialGuid(body['gegenstandId']),
          'artikelId': body['artikelId'] == null ? null : materialGuid(body['artikelId']),
          'gezaehlt': body['gezaehlt'],
        }) as J,
    'material/stocktake/finish': (b, body, _) async =>
        await b._post(b._t('verwaltung/material/inventuren/${materialGuid(body['id'])}/abschluss'), {'fehlendeVerloren': wahr(body['fehlendeVerloren'])}) as J,
    // Tag beschrieben; «ersetzt» ist die Kennung, die vorher darauf stand
    'material/nfc': (b, body, _) async {
      final id = materialGuid(body['id']), daten = {'ersetzt': _leer(body['ersetzt'])};
      wahr(body['ort']) ? await b._put(b._t('verwaltung/material/lagerorte/$id/nfc'), daten) : await b._put(b._t('verwaltung/material/gegenstaende/$id/nfc'), daten);
      return _ok;
    },
    // Fahrten und Schäden der Fahrzeuge: nur neuer Server, Antworten wie beim Material in der Form der neuen API
    'trips/mine': (b, _, _) async => await b._get(b._t('fahrten/meine')) as J,
    'trips/scan': (b, _, q) async {
      final k = fahrzeugKennung(q['kennung']);
      if (k.isEmpty) throw StateError('Keine Kennung');
      return await b._get(b._t('fahrten/kennung/${Uri.encodeComponent(k)}')) as J;
    },
    'trips/start': (b, body, _) async => await b._post(b._t('fahrten/start'), {
          'fahrzeugId': body['fahrzeugId'] == null ? null : materialGuid(body['fahrzeugId']),
          'kennung': body['kennung'] == null ? null : fahrzeugKennung(body['kennung']),
          'staende': body['staende'],
          'ohneAusbildung': wahr(body['ohneAusbildung']),
          if (wahr(body['rangBestaetigt'])) 'rangBestaetigt': true,
        }) as J,
    'trips/save': (b, body, _) async => (body['id'] == null
        ? await b._post(b._t('fahrten'), body['fahrt'])
        : await b._put(b._t('fahrten/${materialGuid(body['id'])}'), body['fahrt'])) as J,
    'trips/answer': (b, body, _) async {
      await b._post(b._t('fahrten/${materialGuid(body['id'])}/antwort'), {'art': body['art'], 'personIds': body['personIds']});
      return _ok;
    },
    'trips/consent': (b, body, _) async {
      await b._put(b._t('fahrten/zustimmung'), {'an': wahr(body['on'])});
      return _ok;
    },
    'trips/detected': (b, body, _) async {
      await b._post(b._t('fahrten/erkannt'), body);
      return _ok;
    },
    'damage/list': (b, _, _) async => await b._get(b._t('schaeden')) as J,
    'damage/report': (b, body, _) async => await b._post(b._t('schaeden'), body) as J,
    'damage/photo': (b, body, _) async {
      await b._post(b._t('schaeden/${materialGuid(body['id'])}/dateien'), {'name': body['name'], 'typ': body['typ'], 'daten': body['daten']});
      return _ok;
    },
    'incident/photo': (b, body, _) async {
      if (body['inc'] != null && Ids.guid(body['inc']) != null && Ids.guid(body['inc']) != b.einsatz) {
        throw ApiError('Der Einsatz dieses Fotos ist beendet', 410);
      }
      final at = zahl(body['at']);
      final f = await b._post(b._e('fotos'), {
        'bild': body['data'],
        'vorschau': null,
        'aufnahme': at == null ? null : iso(at.round()),
        'breite': zahl(body['lat']),
        'laenge': zahl(body['lon']),
        'genauigkeit': zahl(body['acc']),
        'richtung': zahl(body['dir']),
        'bemerkung': '${body['note'] ?? ''}'.trim().isEmpty ? null : '${body['note']}'.trim(),
      }) as J;
      return {'ok': true, 'id': Ids.zahl(f['id'] as String)};
    },
    'incident/photo/save': (b, body, _) async {
      final n = '${body['note'] ?? ''}'.trim();
      await b._put(b._e('fotos/${Ids.muss(body['id'])}'), {'bemerkung': n.isEmpty ? null : n});
      return _ok;
    },
    'incident/photo/remove': (b, body, _) async {
      await b._del(b._e('fotos/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'incident/voice': (b, body, _) async {
      if ((zahl(body['inc']) ?? 0) > 0) b.einsatz = Ids.guid(body['inc']) ?? b.einsatz;
      final daten = base64Decode('${body['data'] ?? ''}');
      final q = Uri(queryParameters: {'kanal': Ids.muss(body['ch']), 'dauerMs': '${(zahl(body['dur']) ?? 0).round()}', if (iso(body['rec_at']) != null) 'aufgenommen': iso(body['rec_at'])!}).query;
      final d = await b.api.senden('POST', '${b._e('funk/durchsagen')}?$q', null, roh: (daten: daten, typ: '${body['mime'] ?? 'audio/mp4'}')) as J;
      return {'ok': 1, 'id': Ids.zahl(d['id'] as String)};
    },
    'incident/voice/join': (b, body, _) async {
      final kanal = Ids.muss(body['ch']);
      final k = await b._post(b._e('funk/konferenz/$kanal')) as J;
      final stumm = [for (final x in (b._funk?['stumm'] as List? ?? [])) '$x'];
      b._konfKanal = kanal;
      b._konfIdent = k['identitaet'] as String?;
      return {'url': k['url'], 'token': k['token'], 'speak': wahr(k['sprechen']) ? 1 : 0, 'muted': stumm.contains('$kanal:${k['identitaet']}') ? 1 : 0, 'ident': k['identitaet']};
    },
    'incident/jmsg': (b, body, _) async {
      await b._post(b._e('gemeinsam/nachrichten'), {'text': '${body['text'] ?? ''}'});
      return _ok;
    },
    'incident/voice/jjoin': (b, _, _) async {
      final k = await b._post(b._e('funk/konferenz/gemeinsam')) as J;
      return {'url': k['url'], 'token': k['token'], 'speak': wahr(k['sprechen']) ? 1 : 0, 'muted': 0, 'ident': k['identitaet']};
    },
    'incident/voice/conf': (b, body, _) async {
      final ch = (zahl(body['ch']) ?? 0).round();
      final kanal = ch > 0 ? Ids.muss(ch) : b._konfKanal;
      if (kanal == null) return _ok;
      await b._post(b._e('funk/konferenz/beitritt'), {'kanalId': kanal, 'beigetreten': ch > 0});
      if (ch <= 0) b._konfKanal = b._konfIdent = null;
      return _ok;
    },
    'incident/voice/mute': (b, body, _) async {
      await b._put(b._e('funk/stumm'), {'kanalId': Ids.muss(body['ch']), 'identitaet': '${body['ident']}', 'stumm': wahr(body['on'])});
      return _ok;
    },
    'incident/voice/device': (b, body, _) async {
      final g = body['fg'];
      String? t(String k) => '${(g as Map)[k] ?? ''}'.trim().isEmpty ? null : '${g[k]}'.trim();
      await b._put(b._e('funk/kanaele/${Ids.muss(body['ch'])}/funkgeraet'), {
        'funkgeraet': g is Map ? {'kanal': t('kanal'), 'ausweichkanal': t('ausweich'), 'zone': t('zone'), 'sprechgruppe': t('gruppe'), 'hinweis': t('hinweis')} : null,
      });
      return _ok;
    },
    'incident/voice/callsign': (b, body, _) async {
      final n = '${body['rufname'] ?? ''}'.trim();
      await b._put(b._e('einsatzkraefte/${Ids.muss(body['uid'])}/rufname'), {'rufname': n.isEmpty ? null : n});
      return _ok;
    },
    'incident/voice/channels': (b, body, _) async {
      final ids = body['ids'];
      if (ids is! List) throw ApiError('Auf dem neuen Server werden die Kanäle immer ausgewählt.', 400);
      await b._put(b._e('funk/kanaele'), {
        'kanaele': [for (final i in ids) Ids.muss(i)],
      });
      return _ok;
    },
    'incident/voice/guest/save': (b, body, _) async {
      final l = '${body['label'] ?? ''}'.trim();
      final r = await b._post(b._e('funk/gaeste'), {'kanalId': Ids.muss(body['ch']), 'name': l.isEmpty ? null : l, 'sprechen': wahr(body['speak'])}) as J;
      final link = r['link'] as J;
      final token = r['token'] as String;
      b._gastTokens[link['id'] as String] = token;
      return {'ok': 1, 'id': Ids.zahl(link['id'] as String), 'token': token, 'url': b._gastUrl(token)};
    },
    'incident/voice/guest/remove': (b, body, _) async {
      final id = Ids.muss(body['id']);
      await b._del(b._e('funk/gaeste/$id'));
      b._gastTokens.remove(id);
      return _ok;
    },
    'hydro': (b, body, _) => b._pegel(body),
    'hydro/flow': (b, body, _) => b._stationsgeschwindigkeit(body),
    'hydro/reaches/map': (b, _, _) => b._fliessKarte(),
    'meteo': (b, _, _) => b._unwetter(),
    'wetter': (b, _, q) => b._wetter(q),
    // Gefahrenkataster (SWRescue/SwiftwaterRescue#402): eigene Vorschläge, Form der neuen API
    'kataster/vorschlaege': (b, _, _) async => {'data': await b._get(b._t('ich/stellenvorschlaege'))},
    'kataster/vorschlagen': (b, body, _) async => await b._post(b._t('lage/stellen/vorschlaege'), body) as J,
    'kataster/einsatzfotos': (b, _, _) => b._katasterFotos(),
    'wetter/verlauf': (b, _, q) => b._wetterverlauf(q),
    'wetter/blitze': (b, _, q) => b._wetterblitze(q),
    'wetter/ort': (b, _, q) => b._wetterOrt(q),
    'wetter/ort/wind': (b, _, q) => b._windOrt(q),
    'wetter/wind': (b, _, q) => b._wetterwind(q),
    'wetter/wind/prognose': (b, _, q) => b._wetterwindprognose(q),
    'ai/ask': (b, body, _) => b._assistentFragen(body),
    'hydro/along': (b, body, _) => b._fliessStrecke(body),
    'incident/flow/area': (b, body, _) => b._fliessBereich(body),
    'incident/concepts': (b, _, _) => b._konzepteListe(),
    'incident/concept/load': (b, body, _) => b._konzeptLaden(body),
    'incident/concept/run': (b, body, _) => b._konzeptOffen(body, true),
    'incident/concept/drop': (b, body, _) => b._konzeptOffen(body, false),
    'incident/concept/remove': (b, body, _) => b._konzeptAktion(body['id'], 'entfernen'),
    'incident/concept/dismiss': (b, body, _) => b._konzeptAktion(body['id'], 'verwerfen'),
    'docs': (b, _, q) => b._dokumente(q),
    'doc': (b, _, q) => b._dokument(Ids.muss(q['id'])),
    'doc/ack': (b, body, _) async {
      await b._post(b._t('dokumente/eintraege/${Ids.muss(body['id'])}/bestaetigen'));
      await b._ablageLaden(frisch: true);
      return _ok;
    },
    'doc/fav': (b, body, _) async {
      final p = b._t('dokumente/eintraege/${Ids.muss(body['id'])}/favorit');
      if (wahr(body['on'])) {
        await b._put(p, null);
      } else {
        await b._del(p);
      }
      await b._ablageLaden(frisch: true);
      return _ok;
    },
    'doc/sug': (b, body, _) async {
      final neu = body['kind'] == 'new';
      await b._post(b._t('dokumente/vorschlaege'), {
        'ordnerId': Ids.guid(body['folder_id']),
        'eintragId': neu ? null : Ids.guid(body['doc_id']),
        'art': neu ? 'neu' : 'hinweis',
        'titel': body['title'],
        'text': body['note'],
      });
      return _ok;
    },
    'doc/sug/remove': (b, body, _) async {
      await b._del(b._t('dokumente/vorschlaege/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'doc/sugs': (b, _, _) async {
      final l = await b._get(b._t('dokumente/vorschlaege')) as List? ?? [];
      final a = await b._ablageLaden();
      final ordner = {for (final o in (a?['ordner'] as List? ?? []).cast<J>()) o['id']: o['name']};
      return {
        'list': [
          for (final x in l.cast<J>())
            if (wahr(x['eigener']))
              {
                'id': Ids.zahl(x['id'] as String),
                'folder_id': Ids.zahl(x['ordnerId'] as String),
                'folder': ordner[x['ordnerId']] ?? '',
                'doc_id': Ids.zahl(x['eintragId'] as String?),
                'doc_title': x['eintragTitel'],
                'kind': x['art'] == 'neu' ? 'new' : 'note',
                'title': x['titel'],
                'note': x['text'],
                'file': x['dateiname'],
                'bytes': x['groesse'],
                'state': _vorschlagStand[x['stand']] ?? x['stand'],
                'reason': x['antwort'],
                'at': sek(x['erstellt']),
              },
        ],
      };
    },
    'overpass': (b, body, _) => b._gewaessernetz(body),
    'overpass/put': (b, body, _) async {
      await b._put('api/geodaten/gewaessernetz', {
        'ausschnitt': _ausschnitt(body),
        'wege': [
          for (final e in (body['elements'] as List? ?? []).cast<Map>())
            if (e['nodes'] is List && e['geometry'] is List)
              {
                'id': e['id'],
                'knoten': e['nodes'],
                'punkte': [
                  for (final p in (e['geometry'] as List).cast<Map>()) [zahl(p['lat']), zahl(p['lon'])],
                ],
                'art': '${(e['tags'] as Map?)?['waterway'] ?? 'river'}',
                'name': (e['tags'] as Map?)?['name'],
              },
        ],
      });
      return _ok;
    },
    'overpass/stat': (b, body, _) async {
      await b._post('api/geodaten/gewaessernetz/ergebnisse', {
        'ergebnisse': [
          for (final r in (body['results'] as List? ?? []).cast<Map>()) {'adresse': '${r['url']}', 'ok': wahr(r['ok']), 'ms': zahl(r['ms']) ?? 0, 'fehler': r['err']},
        ],
      });
      return _ok;
    },
    'geo/tile': (b, body, _) async {
      final t = await b._get('api/geodaten/objekte/${(zahl(body['x']) ?? 0).round()}/${(zahl(body['y']) ?? 0).round()}') as J;
      return {
        'x': t['x'],
        'y': t['y'],
        'items': [for (final o in (t['objekte'] as List? ?? []).cast<J>()) _objekt(o)],
        'src': t['quelle'],
        'at': sek(t['zeit']),
        'stale': wahr(t['veraltet']) ? 1 : 0,
      };
    },
    'ex/signup': (b, body, _) async {
      final v = '${body['status'] ?? ''}';
      await b._put(b._t('planungen/${Ids.muss(body['id'])}/anmeldung'), {'teilnahme': v.isEmpty ? null : v == 'yes', 'bemerkung': '${body['note'] ?? ''}'.isEmpty ? null : body['note']});
      b._fliess.remove('planungen');
      return _ok;
    },
    // Schichten einer Planung: wie material/* in der Form der neuen API (Kennungen als GUID, Zeiten ISO 8601)
    'shift/mine': (b, _, _) async => {'data': await b._get(b._t('planungen/schichten/meine')) as List},
    'shift/plan': (b, _, q) async => await b._get(b._t('planungen/${materialGuid(q['id'])}/schichten')) as J,
    'shift/signup': (b, body, _) async => await b._put(b._t('planungen/${materialGuid(body['id'])}/schichten/${materialGuid(body['schichtId'])}/anmeldung'),
        {'postenId': body['postenId'] == null ? null : materialGuid(body['postenId'])}) as J,
    'shift/reply': (b, body, _) async => await b._put(
        b._t('planungen/${materialGuid(body['id'])}/schichten/${materialGuid(body['schichtId'])}/rueckmeldung'), {'wert': body['wert'], 'bemerkung': _leer(body['bemerkung'])}) as J,
    'shift/confirm': (b, body, _) async {
      await b._put(b._t('planungen/${materialGuid(body['id'])}/schichten/${materialGuid(body['schichtId'])}/antwort'), {'ja': wahr(body['ja']), 'bemerkung': _leer(body['bemerkung'])});
      return _ok;
    },
    'shift/arrived': (b, body, _) async {
      await b._put(b._t('planungen/${materialGuid(body['id'])}/schichten/${materialGuid(body['schichtId'])}/eingetroffen'), {'da': wahr(body['da']), 'erfasstUm': ?body['erfasst_um']});
      return _ok;
    },
    // Reservationen von Fahrzeugen und Belegungsplan, ebenso
    'res/plans': (b, _, _) async => {'data': await b._get(b._t('reservationen/planungen')) as List},
    'res/list': (b, _, _) async => {'data': await b._get(b._t('fahrzeugreservationen')) as List},
    'res/vehicles': (b, _, q) async => await b._get(b._t(
        'fahrzeugreservationen/katalog?von=${Uri.encodeQueryComponent(q['von'] ?? '')}&bis=${Uri.encodeQueryComponent(q['bis'] ?? '')}${q['planung'] == null ? '' : '&planung=${materialGuid(q['planung'])}'}')) as J,
    'res/reserve': (b, body, _) async => {'data': await b._post(b._t('fahrzeugreservationen'), body) as List},
    'res/cancel': (b, body, _) async {
      await b._del(b._t('fahrzeugreservationen/${materialGuid(body['id'])}'));
      return _ok;
    },
    'res/ask': (b, body, _) async {
      await b._post(b._t('fahrzeugreservationen/${materialGuid(body['id'])}/absprache'), {'text': _leer(body['text'])});
      return _ok;
    },
    'res/calendar': (b, _, q) async =>
        await b._get(b._t('belegungsplan?von=${Uri.encodeQueryComponent(q['von'] ?? '')}&bis=${Uri.encodeQueryComponent(q['bis'] ?? '')}')) as J,
    'ex/start': (b, body, _) async {
      final r = await b._post(b._t('planungen/${Ids.muss(body['id'])}/start')) as J;
      b._fliess.remove('planungen');
      return {'ok': true, 'id': Ids.zahl(r['einsatzId'] as String)};
    },
    'ex/release': (b, body, _) async {
      final ago = body['ago'];
      await b._post(b._e('uebung/elemente/${Ids.muss(body['id'])}/freigabe'), {if (ago != null) 'minutenVorher': zahl(ago)?.round()});
      b._fliess.remove('uebung:${b.einsatz}');
      return _ok;
    },
    'incident/air/set': (b, body, _) async {
      await b._put(b._e('helikopter'), {'an': wahr(body['on'])});
      b._fliess.remove('heli:${b.einsatz}');
      return _ok;
    },
    'incident/air': (b, _, _) async {
      final h = await b._get(b._e('helikopter')) as J;
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      return {
        'air': [for (final x in (h['luftfahrzeuge'] as List? ?? []).cast<J>()) _luftfahrzeug(x)],
        'at': sek(h['abgerufen']),
        'src': {'name': 'ADS-B', 'site': ''},
        'err': wahr(h['erreichbar']) ? null : 'Luftlage zurzeit nicht verfügbar',
        if (!wahr(h['an'])) 'info': 'Helikopter für diesen Einsatz ausgeschaltet.',
        'radius_km': zahl(h['radiusKm'])?.round() ?? 15,
        'now': now,
      };
    },
    'incident/swept/mark': (b, body, _) async {
      await b._put(b._e('absuche'), {
        'abschnitte': [for (final k in body['keys'] as List? ?? []) '$k'],
        'abgesucht': wahr(body['v']),
        'laengeMeter': zahl(body['len']),
        'suche': ?body['suche'],
      });
      return _ok;
    },
    'incident/check': (b, body, _) async {
      final liste = Ids.muss(body['list_id']), fz = Ids.guid(body['veh_id']);
      final pfad = b._e('checklisten/$liste'), q = fz == null ? '' : '?fahrzeug=$fz';
      J? l;
      if (body['item'] != null) {
        final punkt = _punkte[Ids.muss(body['item'])] ?? (throw StateError('Unbekannter Punkt'));
        final v = body['v'];
        l = await b._put('$pfad/punkte/${Uri.encodeComponent(punkt)}$q', {'wert': v is bool ? (v ? '1' : null) : (v == null || '$v'.isEmpty ? null : '$v')}) as J;
      } else if (body['defect'] is Map) {
        final d = body['defect'] as Map;
        final punkt = _punkte[Ids.muss(d['item'])] ?? (throw StateError('Unbekannter Punkt'));
        l = await b._post('$pfad/maengel$q', {'punktId': punkt, 'bemerkung': d['note'] ?? '', 'einsatzrelevant': wahr(d['rel'])}) as J;
      } else if (body['undefect'] != null) {
        l = await b._del(b._e('checklisten/maengel/${Ids.muss(body['undefect'])}')) as J;
      } else if (body['done'] != null) {
        l = await b._put('$pfad/erledigt$q', {'erledigt': wahr(body['done'])}) as J;
      } else {
        // Liste eines weiteren Fahrzeugs öffnen
        final c = await b._get(b._e('checklisten')) as J;
        l = [
          ...(c['listen'] as List? ?? []),
          ...(c['weitere'] as List? ?? []),
        ].cast<J>().firstWhere((x) => x['checklisteId'] == liste && x['fahrzeugId'] == fz, orElse: () => throw ApiError('Eintrag nicht mehr vorhanden', 404));
      }
      return {'ok': true, 'item': _checkliste(l)};
    },
    'incident/record': (b, body, _) async {
      await b._post(b._e('aufzeichnung'), {'aktion': body['action']});
      return _ok;
    },
    'incident/start': (b, body, _) async {
      final direkt = b._kenntOrt, ls = body['lat'] != null && body['lon'] != null;
      final r = await b._post(b._t('einsaetze'), {
        'einsatztypId': Ids.muss(body['kind_id']),
        'meldung': body['message'],
        'alarmzeit': iso(body['alarm_at']),
        'gruppen': [for (final g in (body['groups'] as List? ?? [])) Ids.muss(g)],
        'personen': [for (final p in (body['persons'] as List? ?? [])) Ids.muss(p)],
        'alle': wahr(body['invite_all']) || (body['groups'] == null && body['persons'] == null),
        'bezugId': Ids.guid(body['parent_id']),
        'aufzeichnen': body.containsKey('record') ? wahr(body['record']) : null,
        'partner': <J>[],
        if (direkt) ...{'plsBreite': ls ? zahl(body['lat']) : null, 'plsLaenge': ls ? zahl(body['lon']) : null, 'einsatzort': ortNeu(body['ort'])},
      }) as J;
      final id = r['id'] as String;
      b.einsatz = id;
      if (ls && !direkt) {
        // Älterer Server: Den PLS darf nur die Einsatzleitung setzen, darum nach dem Einrücken nachtragen.
        b._plsOffen[id] = {'breite': zahl(body['lat']), 'laenge': zahl(body['lon']), 'zeit': null};
        await b._plsNachtragen();
      }
      return {'ok': true, 'id': Ids.zahl(id)};
    },
    // Auswahl des Aufgebots für einen Einsatztyp («kind»): beim Starten nach dem Startrecht, mit «add» zum Nachbieten im
    // angezeigten Einsatz nach der Einsatzleitung. Der Server liefert nur, was die Person aufbieten darf.
    'start/options': (b, _, query) async {
      final typen = b._typen(await b._konfiguration()), add = wahr(query['add']), kind = int.tryParse(query['kind'] ?? ''), typ = Ids.guid(kind);
      J? o;
      if (typ != null) {
        try {
          final einsatz = !add ? '' : '?einsatz=${b.einsatz ?? (throw ApiError('Kein aktiver Einsatz', 404))}';
          o = await b._get(b._t('einsatztypen/$typ/aufgebot$einsatz')) as J;
        } on ApiFehler catch (f) {
          final fehlt = (f.status == 404 || f.status == 405) && f.code == 'allgemein.unerwartet'; // älterer Server
          if (add) {
            if (fehlt) throw ApiError('Dieser Server kennt das Nachbieten noch nicht.', f.status);
            rethrow;
          }
          // Beim Starten geht es ohne Auswahl weiter; ob die Person darf, prüft der Server beim Auslösen
          if (!fehlt && f.status != 403) rethrow;
        }
      }
      return startauswahlAlt(o, kind, typen);
    },
    'incident/sos': (b, body, _) async {
      if (wahr(body['on'])) {
        await b._post(b._e('notrufe'), {'breite': zahl(body['lat']), 'laenge': zahl(body['lon'])});
      } else {
        var id = Ids.guid(body['id']);
        if (id == null) {
          final s = await b._get(b._e('sicherheit')) as J;
          id = (s['notrufe'] as List? ?? []).cast<J>().where((n) => wahr(n['eigener'])).firstOrNull?['id'] as String?;
        }
        if (id != null) await b._post(b._e('notrufe/$id/beenden'));
      }
      return _ok;
    },
    'incident/sos/ack': (b, body, _) async {
      await b._post(b._e('notrufe/${Ids.muss(body['id'])}/quittieren'));
      return _ok;
    },
    // Rückzugsalarm: Antwort der Person; auslösen, bestätigen, nochmals alarmieren und aufheben nur durch die Einsatzleitung
    'incident/rz/answer': (b, body, _) async {
      await b._post(b._t('einsaetze/${b._fuer(body)}/rueckzug/${Ids.muss(body['id'])}/antwort'), {'antwort': body['answer'], 'erfasstUm': ?body['erfasst_um']});
      return _ok;
    },
    'incident/rz/start': (b, body, _) async {
      await b._post(b._e('rueckzug'), {'art': body['art'], 'grund': body['grund'], 'text': body['text']});
      return _ok;
    },
    'incident/rz/confirm': (b, body, _) async {
      await b._post(b._e('rueckzug/${Ids.muss(body['id'])}/bestaetigen'), {'personId': Ids.muss(body['person'])});
      return _ok;
    },
    'incident/rz/again': (b, body, _) async {
      await b._post(b._e('rueckzug/${Ids.muss(body['id'])}/erneut'));
      return _ok;
    },
    'incident/af/answer': (b, body, _) async {
      await b._post(b._t('alarmrueckfragen/${Ids.muss(body['id'])}/antwort'), {'eigenes': wahr(body['own']), 'einsatzId': body['inc'] == null ? null : Ids.muss(body['inc'])});
      return _ok;
    },
    'incident/rz/lift': (b, body, _) async {
      await b._post(b._e('rueckzug/${Ids.muss(body['id'])}/aufheben'), {'auftraegeAbbrechen': wahr(body['tasks'])});
      return _ok;
    },
    'incident/rz/partners': (b, _, _) async => {
      'list': [
        for (final p in (await b._get(b._e('rueckzug/partner')) as List).cast<J>())
          {'org': p['organisation'], 'on': wahr(p['alarmiert']) ? 1 : 0, 'safe': zahl(p['sicher']) ?? 0, 'all': zahl(p['alle']) ?? 0, 'missing': p['fehlende'] ?? const [], 'err': p['fehler']},
      ],
    },
    // Sicherungsdienst. «inc» ist die Kennung des Dienstes bzw. des Ernstfalls, nie stillschweigend der angezeigte Einsatz.
    'incident/dienst/ernstfall': (b, body, _) async {
      final r = await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/ernstfall'), {'id': body['id'], 'postenId': body['posten'], 'zeit': body['erfasst_um'], 'text': body['text']});
      return {'ok': true, 'id': r is J ? Ids.zahl(r['einsatzId'] as String?) : null, 'neu': r is J && wahr(r['neu']) ? 1 : 0};
    },
    'incident/dienst/text': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/ernstfall/meldung'), {'text': body['text']});
      return _ok;
    },
    'incident/dienst/fehlalarm': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/ernstfall/fehlalarm'));
      return _ok;
    },
    'incident/dienst/kraefte': (b, body, _) async {
      List<String> l(Object? v) => [for (final x in (v as List? ?? const [])) Ids.muss(x)];
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/ernstfall/kraefte'), {'zumErnstfall': l(body['hin']), 'zurueck': l(body['zurueck'])});
      return _ok;
    },
    'incident/dienst/zurueck': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/rueckkehr'));
      return _ok;
    },
    'incident/dienst/kontrolle': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/kontrolle'), {'kontoId': body['user_id'] == null ? null : Ids.muss(body['user_id'])});
      return _ok;
    },
    'incident/dienst/posten': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/posten'),
          {'da': wahr(body['da']), 'postenId': body['posten'], 'kontoId': body['user_id'] == null ? null : Ids.muss(body['user_id']), 'freieId': body['frei']});
      return _ok;
    },
    'incident/dienst/betrieb': (b, body, _) async {
      await b._put(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/betrieb'), {'zustand': body['st'], 'grund': body['grund']});
      return _ok;
    },
    'incident/dienst/hilfe': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/hilfeleistungen'), {
        'id': body['id'],
        'art': body['art'],
        'anzahl': body['n'],
        'anSanitaet': body['san'],
        'bemerkung': body['bem'],
        'postenId': body['posten'],
        'zeit': body['erfasst_um'],
      });
      return _ok;
    },
    'incident/dienst/hilfe/weg': (b, body, _) async {
      await b._del(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/hilfeleistungen/${Ids.muss(body['id'])}'));
      return _ok;
    },
    'incident/dienst/zaehlung': (b, body, _) async {
      await b._put(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/zeitplan/${Ids.muss(body['id'])}/zaehlung'),
          {'gestartet': body['start'], 'imZiel': body['ziel'], 'abgemeldet': body['ab'], 'geklaert': wahr(body['ok'])});
      return _ok;
    },
    'incident/dienst/messung': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/messungen'), {'id': body['id'], 'werte': body['werte'], 'postenId': body['posten'], 'zeit': body['erfasst_um']});
      return _ok;
    },
    'incident/dienst/zahl': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/zaehlung'), {'id': body['id'], 'art': body['art'], 'anzahl': body['n'], 'postenId': body['posten'], 'zeit': body['erfasst_um']});
      return _ok;
    },
    'incident/dienst/zahl/klaeren': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/zaehlung/klaerung'), {'imWasser': body['wasser']});
      return _ok;
    },
    'incident/dienst/raeumung': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/raeumung'), {'id': body['id'], 'grund': body['grund']});
      return _ok;
    },
    'incident/dienst/raeumung/leer': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/raeumung/leer'), {'leer': wahr(body['leer']), 'postenId': body['posten'], 'zeit': body['erfasst_um']});
      return _ok;
    },
    'incident/dienst/raeumung/ende': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/raeumung/ende'), {'bestaetigt': wahr(body['ok'])});
      return _ok;
    },
    'incident/dienst/einstellungen': (b, body, _) async {
      await b._put(b._t('einsaetze/${Ids.muss(body['inc'])}/dienst/einstellungen'),
          {'funktionen': body['fkt'], 'windstation': body['station'], 'windeinheit': body['einheit'], 'wassergebiet': body['gebiet']});
      return _ok;
    },
    'incident/dienst/windstationen': (b, body, _) async => {
      'list': [
        for (final x in (await b._get(b._t('umwelt/windstationen?breite=${zahl(body['lat'])}&laenge=${zahl(body['lon'])}')) as List).cast<J>())
          {'id': x['id'], 'name': x['name'], 'd': zahl(x['distanzM']), 'w': (x['wert'] as J?)?['mittel'] == null ? null : zahl((x['wert'] as J)['mittel'])},
      ],
    },
    // Suche am See: Richtung zur letzten Sichtung, Suchradius der Leitung und Seeflächen
    'incident/peilung': (b, body, _) async {
      await b._post(b._t('einsaetze/${Ids.muss(body['inc'])}/peilungen'),
          {'id': body['id'], 'breite': body['lat'], 'laenge': body['lon'], 'genauigkeit': body['acc'], 'richtung': body['r'], 'entfernung': body['d'], 'zeit': body['erfasst_um']});
      return _ok;
    },
    'incident/suchradius': (b, body, _) async {
      await b._put(b._e('suchradius'), {'meter': body['m']});
      return _ok;
    },
    'geo/seen': (b, body, _) async => await b._get('api/geodaten/seen?sued=${zahl(body['s'])}&west=${zahl(body['w'])}&nord=${zahl(body['n'])}&ost=${zahl(body['o'])}') as J,
    'incident/wtime/start': (b, body, _) async {
      await b._post(b._e('wasserzeit/start'), {'kontoId': Ids.guid(body['user_id']), 'kaelteschutz': body['suit']});
      return _ok;
    },
    'incident/wtime/stop': (b, body, _) async {
      await b._post(b._e('wasserzeit/ende'), {'kontoId': Ids.guid(body['user_id'])});
      return _ok;
    },
    'incident/wtime/suit': (b, body, _) async {
      await b._put(b._e('kaelteschutz'), {'kontoId': Ids.guid(body['user_id']), 'kaelteschutz': body['suit']});
      return _ok;
    },
    'incident/wtime/temp': (b, body, _) async {
      await b._put(b._e('wassertemperatur'), {'grad': zahl(body['temp'])});
      return _ok;
    },
    'incident/dman/ok': (b, body, _) async {
      final e = 'einsaetze/${b._fuer(body)}', s = await b._get(b._t('$e/sicherheit')) as J;
      for (final t in (s['totmann'] as List? ?? []).cast<J>().where((t) => wahr(t['eigene']))) {
        await b._post(b._t('$e/totmann/${t['id']}'), {'antwort': 'ok', 'erfasstUm': ?body['erfasst_um']});
      }
      return _ok;
    },
    'incident/dman/end': (b, body, _) async {
      await b._post(b._e('totmann/${Ids.muss(body['id'])}'), {'antwort': 'kontakt'});
      return _ok;
    },
    'place/code/show': (b, body, _) async {
      final r = await b._post(b._t('lage/standortcodes/${Ids.muss(body['id'])}/abrufen'), {'einsatzId': b.einsatz}) as J;
      return {'ok': true, 'code': r['code'], 'label': r['bezeichnung'], 'note': r['bemerkung']};
    },
    'me/knoepfe': (b, _, _) async => {'knoepfe': kartenknoepfeAlt(await b._get(b._t('kartenknoepfe')) as J)},
    'me/knoepfe/set': (b, body, _) async {
      final daten = {'zusaetzlich': body['zusaetzlich'], 'entfernt': body['entfernt'], 'reihenfolge': body['reihenfolge']};
      return {'wahl': await b._put(b._t('kartenknoepfe/${body['geraet'] == 'computer' ? 'computer' : 'handy'}'), daten)};
    },
    'me/password': (b, body, _) async {
      await b._post('api/konto/passwort', {'aktuell': body['old'], 'neu': body['new'], 'andereAbmelden': body['keep'] == 0});
      return _ok;
    },
    'me/settings': (b, body, _) async {
      if (body['ai_modes'] is Map) {
        await b._put(b._t('assistent/wahl'), {
          'wahl': {
            for (final e in (body['ai_modes'] as Map).entries) '${e.key}': _assistentModi.entries.firstWhere((m) => m.value == '${e.value}', orElse: () => const MapEntry('AufAbruf', 'cmd')).key,
          },
        });
        b._fliess.removeWhere((k, _) => k.startsWith('assistent'));
        if (body.keys.every((k) => k == 'ai_modes')) return _ok;
      }
      if (body['hydro'] is List) {
        await b._put(b._t('umwelt/meine-messstationen'), {
          'stationen': [for (final x in body['hydro'] as List) '$x'],
        });
        await b._stationenLaden(frisch: true);
        if (body.keys.every((k) => k == 'hydro')) return _ok;
      }
      final ich = b._ich ?? await b._get('api/konto/ich') as J;
      await b._put('api/konto/profil', {
        'name': ich['name'],
        'email': ich['email'],
        'sprache': body['lang'] ?? ich['sprache'],
        'geschwindigkeit': body['speed_unit'] ?? ich['geschwindigkeit'],
        'uebungsmodus': body.containsKey('exercise_mode') ? wahr(body['exercise_mode']) : wahr(ich['uebungsmodus']),
        'anfahrt': ?body['anfahrt'],
        if (body['eta_auto'] != null) 'eintreffzeitAutomatisch': wahr(body['eta_auto']),
      });
      b._ich = null;
      return _ok;
    },
    'me/sessions': (b, _, _) async {
      final l = await b._get('api/konto/sitzungen') as List;
      return {
        'data': [
          for (final s in l.cast<J>())
            {
              'id': Ids.zahl(s['id'] as String),
              'device': s['geraet'] ?? s['art'],
              'created': sek(s['erstelltAm']),
              'last_seen': sek(s['zuletztVerwendetAm']),
              'current': wahr(s['aktuell']) ? 1 : 0,
              'app_ver': s['appVersion'],
            },
        ],
      };
    },
    'me/session/remove': (b, body, _) async {
      await b._del('api/konto/sitzungen/${Ids.muss(body['id'])}');
      return _ok;
    },
    // Abwesenheiten und regelmässige Einsatzzeiten (VF)
    'absences': (b, _, _) async {
      final v = await b._get(b._t('ich/verfuegbarkeit')) as J;
      final ich = b._ich ?? await b._get('api/konto/ich') as J;
      final jetzt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      return {
        'data': [
          for (final a in (v['abwesenheiten'] as List? ?? []).cast<J>())
            {
              'id': Ids.zahl(a['id'] as String),
              'guid': a['id'], // für die Stellvertretung
              'mandanten': a['mandanten'],
              'kind': a['art'] == 'ausgesetzt' ? 'sus' : 'abs',
              'from_at': sek(a['von']),
              'until_at': sek(a['bis']),
              'note': a['bemerkung'],
              'name': ich['name'],
              'by_name': ich['name'],
              'now': (sek(a['von']) ?? 0) <= jetzt ? 1 : 0,
              'removed': 0,
            },
        ],
      };
    },
    'absence/save': (b, body, _) async {
      final d = {
        'art': body['kind'] == 'sus' ? 'ausgesetzt' : 'abwesend',
        'von': iso(body['from']),
        'bis': iso(body['until']),
        'bemerkung': '${body['note'] ?? ''}'.trim().isEmpty ? null : '${body['note']}'.trim(),
        'mandanten': body['mandanten'], // leer = alle; was nur in gewählten Organisationen gilt, bleibt beim Ändern dort
        'stellvertretung': ?body['stellvertretung'], // fehlt die Angabe, bleibt es beim Bisherigen
      };
      final id = Ids.guid(body['id']);
      if (id == null) {
        await b._post(b._t('ich/abwesenheiten'), d);
      } else {
        await b._put(b._t('ich/abwesenheiten/$id'), d);
      }
      b._fliess.remove('meine:verfuegbarkeit');
      return _ok;
    },
    'absence/remove': (b, body, _) async {
      await b._post(b._t('ich/abwesenheiten/${Ids.muss(body['id'])}/beenden'));
      b._fliess.remove('meine:verfuegbarkeit');
      return _ok;
    },
    // «Bist du verfügbar?»: Anfragen der Organisation; kein Gegenstück in der PHP-Version, darum in der Form der neuen API
    'avail/requests': (b, _, _) async => {'data': await b._get(b._t('ich/verfuegbarkeitsanfragen')) as List},
    'avail/answer': (b, body, _) async {
      final teil = body['antwort'] == 'teilweise';
      final r = await b._post(b._t('ich/verfuegbarkeitsanfragen/${materialGuid(body['id'])}/antwort'), {
        'antwort': body['antwort'],
        'von': teil ? body['von'] : null,
        'bis': teil ? body['bis'] : null,
      }) as J;
      b._fliess.remove('meine:verfuegbarkeit'); // eine Zusage ändert die eigenen Abwesenheiten
      return r;
    },
    // Stellvertretung in der eigenen Abwesenheit: ebenfalls in der Form der neuen API
    'stellvertretung': (b, _, _) async => await b._get(b._t('ich/stellvertretungen')) as J,
    'stellvertretung/antwort': (b, body, _) async {
      await b._post(b._t('ich/stellvertretungen/${materialGuid(body['id'])}/antwort'), {'zusage': body['zusage'] == true});
      return _ok;
    },
    // Vorwarnung ohne Einsatz: laufende, freiwillige Antwort (null nimmt sie zurück) und Abschalten; in der Form der neuen API
    'vorwarn/laufend': (b, _, _) async => {'data': await b._get(b._t('ich/vorwarnungen/laufend')) as List},
    'vorwarn/antwort': (b, body, _) async {
      await b._put(b._t('ich/vorwarnungen/${materialGuid(body['id'])}/antwort'), {'bereit': body['bereit']});
      return _ok;
    },
    'vorwarn/erhalten': (b, body, _) async {
      if (body['erhalten'] is! bool) return await b._get(b._t('ich/vorwarnungen')) as J;
      await b._put(b._t('ich/vorwarnungen'), {'erhalten': body['erhalten']});
      return _ok;
    },
    // Mitteilungen der Organisation: kein Gegenstück in der PHP-Version, darum in der Form der neuen API
    'news': (b, _, _) async => await b._get(b._t('ich/mitteilungen')) as J,
    'news/gelesen': (b, body, _) async {
      await b._post(b._t('ich/mitteilungen/gelesen'), {'ids': [for (final id in body['ids'] as List) materialGuid(id)]});
      return _ok;
    },
    'news/bestaetigen': (b, body, _) async => await b._post(b._t('ich/mitteilungen/${materialGuid(body['id'])}/kenntnisnahme')) as J,
    'news/meldung': (b, body, _) async =>
        (body['an'] is bool ? await b._put(b._t('ich/mitteilungen/meldung'), {'eingeschaltet': body['an']}) : await b._get(b._t('ich/mitteilungen/meldung'))) as J,
    // Persönliche Benachrichtigungen (Glocke): ebenfalls in der Form der neuen API, die Wahl als Liste unter «bereiche»
    'hinweise': (b, _, q) async {
      final p = [if (q['anzahl'] != null) 'anzahl=${int.parse(q['anzahl']!)}', if (q['ungelesen'] == '1') 'ungelesen=true', if (q['vor'] != null) 'vor=${Uri.encodeQueryComponent(q['vor']!)}'];
      return await b._get('${b._t('ich/benachrichtigungen')}${p.isEmpty ? '' : '?${p.join('&')}'}') as J;
    },
    'hinweise/gelesen': (b, body, _) async =>
        await b._post(b._t('ich/benachrichtigungen/gelesen'), {'ids': [for (final id in body['ids'] as List? ?? const []) materialGuid(id)], 'alle': body['alle'] == true}) as J,
    'hinweise/push': (b, body, _) async => {
          'bereiche': body['push'] is bool
              ? await b._put(b._t('ich/benachrichtigungen/push'), {'bereich': body['bereich'], 'push': body['push']})
              : await b._get(b._t('ich/benachrichtigungen/push')),
        },
    'avail/rules': (b, _, _) async {
      final v = await b._get(b._t('ich/verfuegbarkeit')) as J;
      int min(Object? hm) {
        final t = '${hm ?? ''}'.split(':');
        return t.length < 2 ? 0 : (int.tryParse(t[0]) ?? 0) * 60 + (int.tryParse(t[1]) ?? 0);
      }

      return {
        'rules': [
          for (final r in (v['regeln'] as List? ?? []).cast<J>())
            {
              'id': Ids.zahl(r['id'] as String),
              'mode': r['art'] == 'einsatzzeit' ? 'on' : 'off',
              'days': zahl(r['tage'])?.round() ?? 0,
              't_from': min(r['von']),
              't_to': r['bis'] == null ? min(r['von']) : min(r['bis']),
              'note': r['bemerkung'],
            },
        ],
        'now': null,
      };
    },
    'avail/rule/save': (b, body, _) async {
      String hm(Object? m) {
        final n = zahl(m)?.round() ?? 0;
        return '${(n ~/ 60).toString().padLeft(2, '0')}:${(n % 60).toString().padLeft(2, '0')}';
      }

      final ganz = zahl(body['from']) == zahl(body['to']);
      final d = {
        'art': body['mode'] == 'on' ? 'einsatzzeit' : 'ausgesetzt',
        'tage': zahl(body['days'])?.round() ?? 0,
        'von': ganz ? null : hm(body['from']),
        'bis': ganz ? null : hm(body['to']),
        'bemerkung': '${body['note'] ?? ''}'.trim().isEmpty ? null : '${body['note']}'.trim(),
        'mandanten': null,
      };
      final id = Ids.guid(body['id']);
      if (id == null) {
        await b._post(b._t('ich/regeln'), d);
      } else {
        await b._put(b._t('ich/regeln/$id'), d);
      }
      return _ok;
    },
    'avail/rule/remove': (b, body, _) async {
      await b._del(b._t('ich/regeln/${Ids.muss(body['id'])}'));
      return _ok;
    },
    // Ausbildung (AU)
    'me/skills': (b, _, _) async {
      final a = await b._get(b._t('ich/ausbildung')) as J;
      final person = a['person'] as J? ?? const {};
      final ich = b._ich ?? await b._get('api/konto/ich') as J;
      final meine = Ids.zahl(ich['id'] as String);
      final staende = {for (final x in (person['staende'] as List? ?? []).cast<J>()) x['faehigkeitId']: x};
      final eintraege = (person['eintraege'] as List? ?? []).cast<J>();
      const zustand = {'gueltig': 'ok', 'laeuft_bald_ab': 'warn', 'abgelaufen': 'exp', 'fehlt': 'miss'};
      final zaehler = <String, int>{'exp': 0, 'warn': 0, 'miss': 0};
      final items = <J>[];
      for (final f in (a['faehigkeiten'] as List? ?? []).cast<J>()) {
        final st = staende[f['id']];
        if (st == null) continue;
        final z = zustand[st['stand']] ?? 'none';
        if (zaehler.containsKey(z)) zaehler[z] = zaehler[z]! + 1;
        final hist = [
          for (final e in eintraege)
            if (e['faehigkeitId'] == f['id']) e,
        ];
        items.add({
          'skill': {
            'id': Ids.zahl(f['id'] as String),
            'name': f['name'],
            'cat': f['kategorie'],
            'descr': f['beschreibung'],
            'req': wahr(st['pflicht']) ? 1 : 0,
            'self': wahr(f['selbstErfassbar']) ? 1 : 0,
            'exp': switch (f['gueltigkeit']) {
              'monate' => 'months',
              'jahresende' => 'year',
              _ => 'none',
            },
            'n': zahl(f['gueltigkeitWert'])?.round() ?? 0,
          },
          'state': z,
          'req': wahr(st['pflicht']) ? 1 : 0,
          'exp': sek(st['ablauf']),
          'done': sek(st['datum']),
          'note': hist.isEmpty ? null : hist.first['bemerkung'],
          'hist': [
            for (final e in hist)
              {
                'id': Ids.zahl(e['id'] as String),
                'done_at': sek(e['datum']),
                'note': e['bemerkung'],
                'created_by': wahr(e['selbstErfasst']) ? meine : 0,
                'by_name': wahr(e['selbstErfasst']) ? ich['name'] : '',
              },
          ],
        });
      }
      return {'items': items, 'exp': zaehler};
    },
    'skill/entry/save': (b, body, _) async {
      final t = zahl(body['done']);
      final d = t == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(t.round() * 1000);
      await b._post(b._t('ich/ausbildung'), {
        'faehigkeitId': Ids.muss(body['skill_id']),
        'datum': '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}',
        'bemerkung': '${body['note'] ?? ''}'.trim().isEmpty ? null : '${body['note']}'.trim(),
      });
      return _ok;
    },
    'skill/entry/remove': (b, body, _) async {
      await b._del(b._t('ich/ausbildung/${Ids.muss(body['id'])}'));
      return _ok;
    },
    // Testalarm (ER-05): 30 s Verzögerung, damit die App geschlossen werden kann
    'me/testalarm': (b, body, _) async {
      const stufen = {'crit': 'Kritisch', 'high': 'Hoch', 'normal': 'Normal', 'low': 'Leise'};
      final lvl = '${body['lvl'] ?? ''}';
      if (lvl.isEmpty) {
        await b._del(b._t('testalarm'));
        return _ok;
      }
      await b._post(b._t('testalarm'), {'stufe': stufen[lvl] ?? 'Normal', 'verzoegerungSekunden': 30});
      final at = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 30;
      return {'ok': true, 'id': at, 'at': at};
    },
    'me/photo': (b, body, _) async {
      final d = body['photo'];
      await b._put('api/konto/profilbild', {'bild': d is String && d.isNotEmpty ? d : null});
      b._ich = null;
      return _ok;
    },
    // Zwei-Faktor-Anmeldung (KO-05)
    'me/totp/setup': (b, body, _) async {
      final r = await b._post('api/konto/zwei-faktor/einrichten', {'passwort': body['password'] ?? ''}) as J;
      return {'uri': r['uri'], 'secret': r['schluessel']};
    },
    'me/totp/enable': (b, body, _) async {
      final r = await b._post('api/konto/zwei-faktor/bestaetigen', {'code': body['code'] ?? ''}) as J;
      return {'ok': true, 'codes': r['codes']};
    },
    'me/totp/recovery': (b, body, _) async {
      final r = await b._post('api/konto/zwei-faktor/codes', {'passwort': body['password'] ?? '', 'code': body['code'] ?? ''}) as J;
      return {'ok': true, 'codes': r['codes']};
    },
    'me/totp/disable': (b, body, _) async {
      await b._post('api/konto/zwei-faktor/ausschalten', {'passwort': body['password'] ?? '', 'code': body['code'] ?? ''});
      b._ich = null;
      return _ok;
    },
    // Fehler der App ins Applikationslog (VW-06), ohne Koordinaten
    'applog/client': (b, body, _) async {
      await b._post(b._t('skriptfehler'), {'text': '${body['msg'] ?? ''} (${body['ver'] ?? ''})', 'ort': body['page'] ?? 'app'});
      return _ok;
    },
    // Fahrzeuge (FZ): Sichtungen ausserhalb von Einsätzen, Verladen, Beacons zuordnen
    'beacon/report': (b, body, _) async {
      final seen = (body['seen'] as List? ?? const []).whereType<Map>().toList();
      if (seen.isEmpty) return {'ok': true, 'n': 0};
      final r = await b._sichtung(seen, body['batt'] as List?, seen.first['lat'], seen.first['lon'], seen.first['acc'], null);
      return {'ok': true, 'n': (r?['erkannt'] as List?)?.length ?? 0};
    },
    'incident/vehicle/link': (b, body, _) async {
      await b._put(b._e('fahrzeuge/${Ids.muss(body['id'])}/traeger'), {'traegerId': Ids.guid(body['carrier'])});
      return _ok;
    },
    'vehicle/link': (b, body, _) async {
      await b._put(b._t('verwaltung/fahrzeuge/${Ids.muss(body['id'])}/traeger'), {'traegerId': Ids.guid(body['carrier'])});
      return _ok;
    },
    'vehicles': (b, _, _) async {
      final v = await b._get(b._t('verwaltung/fahrzeuge')) as J;
      final e = v['einstellungen'] as J? ?? const {};
      return {
        'vehicles': [
          for (final f in (v['fahrzeuge'] as List? ?? []).cast<J>())
            {
              'id': Ids.zahl(f['id'] as String),
              'name': f['name'],
              'kind_id': Ids.zahl(f['artId'] as String),
              'uuid': f['uuid'] ?? '',
              'major': zahl(f['major'])?.round(),
              'minor': zahl(f['minor'])?.round(),
              'mac': f['mac'],
              'active': 1,
            },
        ],
        'cfg': {'uuid': '${e['standardUuid'] ?? ''}'.toUpperCase(), 'uuids': e['weitereUuids'] ?? const []},
      };
    },
    'vehicle/save': (b, body, _) async {
      final mac = '${body['mac'] ?? ''}';
      await b._put(b._t('verwaltung/fahrzeuge/${Ids.muss(body['id'])}/beacon'), {
        'uuid': '${body['uuid'] ?? ''}'.isEmpty ? null : body['uuid'],
        'major': zahl(body['major'])?.round() ?? 0,
        'minor': zahl(body['minor'])?.round() ?? 0,
        'mac': mac.isEmpty ? null : mac,
      });
      b._beacons.clear();
      return _ok;
    },
    'push/key': (b, body, _) async {
      final k = await b._get('api/push/konfiguration') as Map<String, dynamic>;
      return {'native': wahr(k['aktiv']) ? 1 : 0};
    },
    // Erreichbarkeit (ER-01 bis ER-04): Zustand des Geräts bzw. Quittung eines stillen Tests
    'reach/report': (b, body, _) async {
      final g = await geraeteKennung();
      if (body['ack'] != null) {
        await b._post(b._t('geraete/quittung'), {'geraet': g});
        return _ok;
      }
      final st = (body['st'] as Map?) ?? const {}, pa = body['push_at'];
      bool? ja(String k) => st[k] == null ? null : st[k] == 1;
      final loc = st['loc'];
      await b._post(b._t('geraete/zustand'), {
        'geraet': g,
        'plattform': Platform.isIOS ? 'Ios' : 'Android',
        'modell': null,
        'version': appVersion,
        'benachrichtigungen': ja('notif') ?? true,
        'push': wahr(body['push_on']),
        'standort': loc == 2 ? 'immer' : (loc == 1 ? 'app' : 'nie'),
        'kritisch': ja('crit') ?? false,
        'akkuOptimiert': st['bat'] == null ? null : st['bat'] != 1,
        'hintergrund': ja('svc'),
        'letzterPush': pa is int ? DateTime.fromMillisecondsSinceEpoch(pa * 1000, isUtc: true).toIso8601String() : null,
      });
      return _ok;
    },
    'push/native/subscribe': (b, body, _) async {
      await b._post('api/push/geraete', {'token': body['token'], 'plattform': body['platform'] ?? (Platform.isIOS ? 'Ios' : 'Android')});
      return _ok;
    },
    'push/native/unsubscribe': (b, body, _) async {
      await b._post('api/push/geraete/abmelden', {'token': body['token'], 'plattform': body['platform'] ?? (Platform.isIOS ? 'Ios' : 'Android')});
      return _ok;
    },
  };
}

/// Erkennt einen neuen Server: /api/health antwortet mit 200.
Future<bool> istNeuerServer(String base) async {
  try {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    final r = await (await c.getUrl(Uri.parse('${base}api/health'))).close().timeout(const Duration(seconds: 10));
    await r.drain<void>();
    c.close();
    return r.statusCode == 200;
  } catch (_) {
    return false;
  }
}
