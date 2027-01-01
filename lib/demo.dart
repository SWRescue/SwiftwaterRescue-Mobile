// Demo-Modus der nativen App (Issue #74, Gegenstück zu web/demo.js): die Einsatz-App ohne Server und ohne Konto ausprobieren.
// - Ein eigenes Konto mit der Adresse demoBase, das nie gespeichert wird (Kontenliste, Überwachung, Push, Standortdienst und
//   Vordergrunddienst sehen es nicht). Api.call beantwortet seine Aufrufe hier statt über das Netz (Demo.i.call).
// - Zustand nur im Speicher: Er bleibt, solange die App läuft, und beginnt nach einem Neustart der App von vorn.
// - Beispieldaten: Szenarien aus assets/demo (Issue #135, gemeinsam mit der Web-App, Ablaufplan in demo_szenario.dart); simulierte
//   Einsatzkräfte 101, 102 … in der Reihenfolge der Personen des Szenarios. **Änderungen an der Simulation auch in der Web-App nachführen.**
// - Externe Dienste wie in der echten App direkt vom Gerät: Kartenkacheln und das Gewässernetz (overpass: 502 mit query/servers,
//   area.dart fragt dann selbst, Ergebnis über overpass/put nur im Speicher). Mit einem angemeldeten Konto holt das Demo das Gewässernetz
//   über die Route overpass dieses Servers (_netAcc, nur lesend, nichts wird hochgeladen).
import 'dart:convert';
import 'dart:math' as math;

import 'package:latlong2/latlong.dart' show LatLng;

import 'accounts.dart';
import 'api.dart';
import 'demo_szenario.dart';
import 'demo_wetter.dart';
import 'inc/hochwasser_regeln.dart';
import 'inc/kontrolle_regeln.dart';
import 'inc/rueckzug_regeln.dart' show rzArtName, rzArten, rzGrundName;
import 'inc/stellen_regeln.dart';
import 'inc/store.dart' show neueKennung;
import 'inc/uebergabe_regeln.dart' show ueGeraetPunkte, uePunkt;
import 'inc/see.dart' show seeRadiusMax, seeRadiusMin;
import 'inc/util.dart' show inPoly, parseC;
import 'monitor.dart' show prefs;
import 'neu/ids.dart';
import 'inc/dienst_regeln.dart' show dBetriebName;
import 'inc/wasser_regeln.dart' show dFunktionen, raeumTitel;

part 'demo_dienst.dart';
part 'demo_hochwasser.dart';
part 'demo_kataster.dart';

typedef _J = Map<String, dynamic>;
typedef _P = List<double>; // [lat, lon]

/// Vorgaben zur Ansicht «Anfahrt» im Demo-Modus (wie die Vorgaben eines neuen Servers)
const _anfDemo = {
  'land': 'CH',
  'auto': 1,
  'regel': 'halterung',
  'hinweis': '',
  'sprache': 'geraet',
  'bloecke': ['gefahr', 'auftrag', 'ziel', 'lage', 'nachrichten', 'kraefte', 'vorbereiten'],
  'knoepfe': ['kann_nicht', 'erledigt', 'verstanden', 'verspaetet'],
  'minuten': [5, 10, 20],
  'd': 1,
  's': 1,
  'laender': [
    {
      'land': 'CH',
      'regel': 'halterung',
      'nurnav': 0,
      'links': [
        {'t': 'VRV Art. 3', 'url': 'https://www.fedlex.admin.ch/eli/cc/1962/1364_1409_1420/de#art_3'},
      ],
    },
    {'land': 'DE', 'regel': 'halterung', 'nurnav': 0, 'links': <Map<String, dynamic>>[]},
    {'land': 'AT', 'regel': 'stand', 'nurnav': 0, 'links': <Map<String, dynamic>>[]},
    {'land': 'IT', 'regel': 'stand', 'nurnav': 0, 'links': <Map<String, dynamic>>[]},
    {'land': 'FR', 'regel': 'stand', 'nurnav': 1, 'links': <Map<String, dynamic>>[]},
  ],
};

/// Adresse des Demo-Kontos: kein Server, Api.call fragt Demo.i
const demoBase = 'demo://swiftwater/';
const demoId = 'demo';
bool isDemoBase(String base) => base.startsWith('demo:');
bool isDemoAcc(Account a) => a.id == demoId || isDemoBase(a.base);

/// Konto für den Demo-Modus (nicht in Accounts gespeichert)
Account demoAccount() => Account(id: demoId, base: demoBase, username: 'demo', token: 'demo', name: 'Alex Demo', org: 'Demo-Modus', uid: 1);

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;
String _f5(num x) => x.toStringAsFixed(5);
String _hm(int t) {
  final d = DateTime.fromMillisecondsSinceEpoch(t * 1000);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

double _hav(double a, double b, double c, double d) {
  const r = 6371000.0;
  double rad(double x) => x * math.pi / 180;
  final x = rad(c - a), y = rad(d - b), h = math.pow(math.sin(x / 2), 2) + math.cos(rad(a)) * math.cos(rad(c)) * math.pow(math.sin(y / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// Versatz in Metern Ost/Nord
_P _off(_P p, num e, num n) => [p[0] + n / 111320, p[1] + e / (111320 * math.cos(p[0] * math.pi / 180))];

Never _fail(String m, [int st = 400]) => throw ApiError(m, st, {'error': m});

// ---------- feste Daten (wie web/demo.js) ----------
const _feat = {
  'area': 1,
  'res': 1,
  'msg': 1,
  'poi': 1,
  'ext': 1,
  'rd': 1,
  'pub': 0,
  'rec': 1,
  'nav': 1,
  'place': 1,
  'hydro': 1,
  'pinfo': 1,
  'geo': 0,
  'veh': 1,
  'vehp': 1,
  'call': 0,
  'wtime': 0, // Wasserzeit (Issue #241) im Demo nicht simuliert
  'dman': 0, // Totmann (Issue #242) im Demo nicht simuliert
  'check': 0, // Checklisten (Issue #248) im Demo nicht simuliert
  'sos': 1,
  'cc': 1,
  'sitrep': 0, // Lagebild (Issue #249): nativ über die Web-Fassung, im Demo nicht verfügbar
  'meteo': 0, // Unwetterwarnungen (Issue #247) brauchen den Server (Quelle MeteoAlarm)
  'swept': 1, // abgesuchte Strecken (Issue #243)
  'photos': 1, // Fotos (Issue #305), Bilder nur im Speicher
  'status': 1, // Statusmeldungen (Issue #306), vereinfacht (_stOut)
  'relief': 1, // Ablösungsplanung (SWRescue/SwiftwaterRescue#216), fester Richtwert
  'lead': 1, // Führungsuhr und Pendenzen (SWRescue/SwiftwaterRescue#213), ein Teil der Pendenzen des Servers
  'ort': 1, // Einsatzort (SWRescue/SwiftwaterRescue#246)
}; // öffentliche Ansicht und Geodaten-Ebene (#182) brauchen den Server, Direktanruf (#44) keine echten Nummern
_J _kind(int id, String name, String color, String alarm, String an, int modeUp, int rec) => {
  'id': id,
  'name': name,
  'color': color,
  'alarm': alarm,
  'alarm_name': an,
  'mode_up': modeUp,
  'msg_lvl': 'normal',
  'end_lvl': 'normal',
  'rec': rec,
  'air': 1,
  'grp_off': <int>[],
  'grp_def': <int>[],
  'persons': 0,
  'open_all': 0,
  'plans': 0,
  'snd': 'horn2',
  'can': 1,
  'no_grp': 0,
  'fmt': '', // Standardformat der Meldung
  'features': _feat,
};
final _kinds = [_kind(1, 'Einsatz', '#ff4d2e', 'high', 'Hoch', 0, 0), _kind(2, 'Übung', '#1d7fd1', 'normal', 'Normal', 1, 1)];
const _roles = [
  {'id': 1, 'name': 'Einsatzleitung', 'color': '#d62828', 'is_lead': 1, 'is_post': 0, 'can_message': 1},
  {'id': 2, 'name': 'Rettungsboot', 'color': '#1d7fd1', 'is_lead': 0, 'is_post': 0, 'can_message': 1},
  {'id': 3, 'name': 'Rettungsschlitten', 'color': '#e6a100', 'is_lead': 0, 'is_post': 0, 'can_message': 1},
  {'id': 4, 'name': 'Sicherungs- und Beobachtungsposten', 'color': '#2a9d5c', 'is_lead': 0, 'is_post': 1, 'can_message': 1},
  {'id': 5, 'name': 'Retter Wasser', 'color': '#0891b2', 'is_lead': 0, 'is_post': 0, 'can_message': 1},
  {'id': 6, 'name': 'Sanität', 'color': '#1e9e4a', 'is_lead': 0, 'is_post': 0, 'can_message': 1},
];

/// Rollen, Einrückoptionen und Fahrzeuge der Szenarien (Issue #135) auf die Demo-Daten
const _szRolle = {'leitung': 1, 'boot': 2, 'schlitten': 3, 'posten': 4, 'wasser': 5, 'sanitaet': 6};
const _szOption = {'ort': 'direct', 'depot': 'base', 'logistik': 'logistics', 'leitung': 'direct'};
const _szFahrzeug = {'bus': 1, 'anhaenger': 2, 'boot': 3, 'kdo': 4};
const _modes = [
  {'id': 1, 'code': 'base', 'name': 'Anfahrt via Stützpunkt', 'share_location': 1, 'active': 1, 'lead_rights': 0, 'counts': 1},
  {'id': 2, 'code': 'direct', 'name': 'Anfahrt direkt', 'share_location': 1, 'active': 1, 'lead_rights': 0, 'counts': 1},
  {'id': 3, 'code': 'logistics', 'name': 'Logistik', 'share_location': 1, 'active': 1, 'lead_rights': 0, 'counts': 1},
  {'id': 4, 'code': 'coordinator', 'name': 'Koordinator KP Rück', 'share_location': 0, 'active': 1, 'lead_rights': 1, 'counts': 0},
];
const _extT = [
  {'id': 1, 'name': 'Seepolizei Luzern', 'descr': 'Polizeiboot', 'role_id': null, 'abbr': 'POL', 'color': '#3949ab', 'lat': null, 'lon': null},
  {'id': 2, 'name': 'Feuerwehr – Beobachtungsposten', 'descr': '', 'role_id': 4, 'abbr': 'FW', 'color': '#e53935', 'lat': null, 'lon': null},
];
const _groups = [
  {'id': 1, 'name': 'Wasserrettung Stadt', 'color': '#1d7fd1'},
  {'id': 2, 'name': 'Wasserrettung Land', 'color': '#2a9d5c'},
];
const _symRaw = [
  ['sz-el', 'sz', 'Führung', 'Einsatzleitung (Ei Ltg)', 1],
  ['sz-warterm', 'sz', 'Führung', 'Warteraum Rettungsmittel (Warterm)', 0],
  ['sz-helipl', 'sz', 'Führung', 'Helikopterlandeplatz (Helipl)', 0],
  ['sz-patsst', 'sz', 'Sanität', 'Patientensammelstelle (Pat Sst)', 0],
  ['sz-sanhist', 'sz', 'Sanität', 'Sanitätshilfsstelle (San Hist)', 0],
  ['sz-tsst', 'sz', 'Sanität', 'Totensammelstelle (TSst)', 0],
  ['sz-sstunv', 'sz', 'Betreuung', 'Sammelstelle Unverletzte (Sst Unv)', 0],
  ['sz-betreu', 'sz', 'Betreuung', 'Betreuungsstelle (Betreu Stel)', 0],
  ['sz-medien', 'sz', 'Betreuung', 'Medientreffpunkt (Medien Tpt)', 0],
  ['sz-streugut', 'sz', 'Betreuung', 'Streugut-Sammelstelle (Streugut Sst)', 0],
  ['sw-ew', 'sw', 'Wasserrettung', 'Bootseinwasserung', 0],
  ['sw-bo', 'sw', 'Wasserrettung', 'Boot im Einsatz', 0],
  ['sw-sp', 'sw', 'Wasserrettung', 'Sicherungsposten', 0],
  ['sw-bp', 'sw', 'Wasserrettung', 'Beobachtungsposten', 0],
  ['sw-tr', 'sw', 'Wasserrettung', 'Seilsicherung / Traverse', 0],
  ['sw-st', 'sw', 'Wasserrettung', 'Rettungsstelle Ufer', 0],
  ['sw-kp', 'sw', 'Führung', 'Kommandoposten', 0],
  ['sw-tp', 'sw', 'Führung', 'Treffpunkt / Sammelplatz', 0],
  ['sw-br', 'sw', 'Führung', 'Bereitstellungsraum', 0],
  ['sw-sh', 'sw', 'Sanität', 'Sanitätshilfsstelle', 0],
  ['sw-ps', 'sw', 'Sanität', 'Patientensammelstelle', 0],
  ['sw-hl', 'sw', 'Sanität', 'Helikopter-Landeplatz', 0],
  ['sw-am', 'sw', 'Sanität', 'Ambulanz', 0],
  ['sw-fw', 'sw', 'Partner', 'Feuerwehr', 0],
  ['sw-po', 'sw', 'Partner', 'Polizei', 0],
  ['sw-zs', 'sw', 'Partner', 'Zivilschutz', 0],
  ['sw-we', 'sw', 'Gefahren', 'Gefahrenstelle (Wehr, Schwelle)', 0],
  ['sw-wa', 'sw', 'Gefahren', 'Walze / Rücklauf', 0],
  ['sw-ab', 'sw', 'Allgemein', 'Absperrung', 0],
  ['sw-md', 'sw', 'Allgemein', 'Materialdepot', 0],
  ['sw-pk', 'sw', 'Allgemein', 'Parkplatz Fahrzeuge', 0],
  ['sw-fo', 'sw', 'Allgemein', 'Fundort Gegenstand', 0],
];
final _syms = _symRaw.map((s) => <String, dynamic>{'k': s[0], 'set': s[1], 'cat': s[2], 'name': s[3], 'foot': s[4]}).toList();
_J? _sym(String? k) => k == null ? null : _syms.where((s) => s['k'] == k).firstOrNull;
const _meId = 1;
const _simNames = {101: 'Anna Muster', 102: 'Beat Beispiel', 103: 'Carla Probst', 104: 'David Fischer', 105: 'Eva Keller', 106: 'Fabian Roth'};
const _simGroups = {
  101: [1],
  102: [1],
  103: [1],
  104: [2],
  105: [2],
  106: [2],
};
const _overpass = ['https://overpass-api.de/api/interpreter', 'https://maps.mail.ru/osm/tools/overpass/api/interpreter', 'https://overpass.kumi.systems/api/interpreter'];
// Beispielort: Reuss in Luzern vom Nadelwehr bis zur Emmenmündung; Punkte und Wege auf der Landeskarte geprüft (Issue #134)
// Vorgaben ohne Szenario (Demo «ohne Daten», eigener Einsatz): Reuss in Luzern
const _pls = [47.05151, 8.30266], _sp = [47.05369, 8.29364], _ew = [47.06595, 8.28526];
final _places = [
  {
    'id': 1,
    'plan_id': null,
    'cat_id': 1,
    'name': 'Stützpunkt Wasserrettung (Demo)',
    'descr': 'Boote, Schlitten und Material. Fiktiver Standort für den Demo-Modus.',
    'abbr': 'SP',
    'color': '#1d7fd1',
    'lat': _sp[0],
    'lon': _sp[1],
    'pts': null,
    'line': 0,
    'active': 1,
    'sort': null,
  },
  {
    'id': 2,
    'plan_id': null,
    'cat_id': 1,
    'name': 'Bootseinwasserung Reusszopf (Demo)',
    'descr': 'Einwasserung für Boote, Zufahrt über die Uferstrasse. Fiktiv.',
    'abbr': 'EW',
    'color': '#2a9d5c',
    'lat': _ew[0],
    'lon': _ew[1],
    'pts': null,
    'line': 0,
    'active': 1,
    'sort': null,
  },
];
const _placeCats = [
  {'id': 1, 'name': 'Wasserrettung', 'def_on': 1},
];
const _hydro = [
  {
    'id': 'D2152',
    'name': 'Luzern, Geissmattbrücke (Demo)',
    'water': 'Reuss',
    'type': 'river',
    'lat': 47.05313,
    'lon': 8.29866,
    'flow': 118.4,
    'height': 432.71,
    'level': null,
    'temp': 9.8,
    'danger': 2,
    'cls': 'hoch',
  },
  {
    'id': 'D2025',
    'name': 'Emmenbrücke (Demo)',
    'water': 'Kleine Emme',
    'type': 'river',
    'lat': 47.0726,
    'lon': 8.2738,
    'flow': 34.2,
    'height': 427.35,
    'level': null,
    'temp': 8.9,
    'danger': 1,
    'cls': 'mittel',
  },
];
/// eigener Einsatz: [Annahme s, Start Ost/Nord m, Ziel Ost/Nord m, Ankunft s] relativ zum Bezugspunkt
const _genRoute = {
  101: [
    15,
    [-2600, 1800],
    [-60, 40],
    220,
  ],
  102: [
    25,
    [3100, 2400],
    [120, -90],
    280,
  ],
  103: [
    45,
    [-1800, -2600],
    [130, -80],
    300,
  ],
  104: [
    60,
    [2200, -3000],
    [260, 180],
    330,
  ],
  105: [
    100,
    [-3500, -900],
    [-700, -500],
    330,
  ],
  106: [
    130,
    [1500, 3300],
    [-40, 70],
    360,
  ],
};

class _Inc {
  _Inc(this.id, this.message, this.lat, this.lon, this.alarmAt, this.createdBy, this.kindId, this.record, this.air, this.script) : t0 = alarmAt;
  final int id;
  final String message;
  double? lat, lon;
  Map<String, dynamic>? ort; // Einsatzort
  int? plsAt;
  final int alarmAt;
  int? endedAt;
  double? flow;
  // Geschwindigkeit je Abschnitt (flow_area): Zuschlag, Faktoren an/aus, Punktmessung; im Demo ohne Abschnitte
  int? faPct, faAuto;
  Map<String, dynamic>? faPt;
  final int createdBy, kindId;
  int record, air, openJoin = 0, stopOn = 1;
  final stopOff = <int>[];
  late int recorded = record;
  final String script; // bsp | gen
  int t0;
  final done = <int>{};
  // eigene Rückmeldung auf das Aufgebot (Issue #180): no, later oder null
  String? reply;
  int? replyAt, comesAt;
  final nachgeboten = <int>{}; // Personen aus Demo._reserve
  final parts = <_J>[], log = <_J>[], msgs = <_J>[], pois = <_J>[], res = <_J>[], ext = <_J>[], sos = <_J>[]; // sos: Notrufe (Issue #240)
  final homes = <int, List<_P>>{};
  final cc = <_J>[]; // Einsatzkonzepte (Issue #260)
  List<int> ccFit = [];
  // abgesuchte Strecken (Issue #243, wie swRec in web/demo.js): Standortraster «lat,lon» → [lat, lon, at, uid], Markierungen Schlüssel → [at, v, uid]
  final swP = <String, List<num>>{}, swS = <String, List<num>>{};
  // Führung (SWRescue/SwiftwaterRescue#217): wer führt, Stellvertretung, externe Gesamtleitung, Fassung und Übergaben (die letzte kann offen sein)
  int? fueId, fueStv;
  int fueSeit = 0, fueVer = 0;
  _J? fueExt;
  final fueUeb = <_J>[];
  // Führungsuhr (SWRescue/SwiftwaterRescue#213): nächster Rapport (null = aus), Takt, Zahl und Zeit der Rapporte, eigene Pendenzen {id, text, at, due}
  int? uhrNaechster, uhrLetzter;
  int uhrAlle = 20, uhrN = 0;
  bool uhrDa = false;
  final notizen = <_J>[];
  // Suche am See: Radius der Leitung (m) und Peilungen {id, uid, lat, lon, acc, r, d, at}
  int? seeR;
  final peil = <_J>[];
  // Rückzugsalarm: {id, art, grund, text, at, by, done, a: Person → {seen, safe, water, by}}
  _J? rz;
  _J? hw; // Hochwasser (demo_hochwasser.dart); null = in diesem Einsatz nicht vorhanden
  // Fotos (Issue #305, wie web/demo.js): Angaben je Foto, Bilddaten in Demo._phM (Base64)
  final photos = <_J>[];
}

class _Step {
  const _Step(this.at, this.uid, this.fn);
  final int at, uid;
  final void Function(Demo d, int t) fn;
}

/// Simuliertes Backend (Routen wie web/api/index.php, soweit die Einsatz-App sie nutzt)
class Demo {
  /// vorlauf: Sekunden seit dem Alarm beim Start; das Beispiel beginnt beim Alarmeingang (T = 0), Tests setzen einen Vorlauf
  Demo._(String mode, {int vorlauf = 0, String? szenario})
    : sz = mode == 'bsp' ? szenarioVon(szenario) : null,
      mode = mode == 'bsp' && szenarioVon(szenario) == null ? 'leer' : mode {
    final z = sz;
    if (z != null) {
      _hy = _szHydro(z);
      _ps = _szKataster(z, _szPlaces(z), _hy);
      _bspStart(z, _now() - vorlauf);
    }
  }
  static Demo? _i;
  static Demo get i => _i ??= Demo._('bsp');

  /// neu beginnen: 'bsp' = Beispieldaten, 'leer' = ohne Einsatz; src: angemeldetes Konto, dessen Vorgaben «ohne Daten» übernimmt (_loadOrg)
  static Demo restart(String mode, {Account? src, int vorlauf = 0, String? szenario}) {
    final d = _i = Demo._(mode, vorlauf: vorlauf, szenario: szenario);
    if (mode == 'leer' && src != null) d._ready = d._loadOrg(src);
    return d;
  }

  static bool get started => _i != null;

  final String mode;
  final Szenario? sz; // Szenario der Beispieldaten (Issue #135)
  bool sim = true; // andere Einsatzkräfte simulieren
  bool lead = true; // Recht inc_lead: nach dem Annehmen alle Rechte der Einsatzleitung
  bool welcomed = false; // Erklärung beim ersten Öffnen gezeigt
  int _seqPh = 1;
  final _phM = <int, String>{};
  int _seqInc = 900000, _seqLog = 1, _seqMsg = 1, _seqPoi = 1, _seqRes = 1, _seqExt = 1, _seqAbs = 1, _seqSos = 1, _seqRz = 0;
  _Inc? _inc;
  // Sicherungsdienst (demo_dienst.dart): der andere laufende Einsatz (Dienst oder Ernstfall) und der Stand des Dienstes
  _Inc? _neben;
  late final _J _dienstDaten = {
    'betrieb': <String, dynamic>{'st': 'offen', 'grund': null, 'at': _now()},
    'best': <int, String?>{},
    'hilfe': <_J>[],
    'zaehl': <String, _J>{},
    'mess': <_J>[],
    'zahlen': <_J>[],
    'raeum': <_J>[],
  };
  static int pkNach = 180, pkAbstand = 1800; // Sekunden bis zur ersten und zwischen den weiteren Postenkontrollen
  _J? _last;
  final _katFotos = <_J>[], _vorschlaege = <_J>[]; // Gefahrenkataster (demo_kataster.dart)
  final abs = <_J>[];

  // ---------- Vorgaben der eigenen Organisation (nur «ohne Daten», wie loadOrg in web/demo.js) ----------
  // Einmal beim Start liest die App mit dem gewählten Konto (nur lesende Routen) feste Standorte, Einsatztypen, Spezialrollen,
  // Einrückoptionen, Messstationen, Symbole, Grundkarten und die eigenen Einstellungen. Geschrieben wird nie etwas; ohne Antwort die Demo-Daten.
  Future<void> _ready = Future.value();
  Map<String, dynamic>? org; // geladene Vorgaben (name = Organisation), null = Demo-Daten
  Account? _src;
  // Kopien mit Typ Map<String, dynamic> (die Konstanten sind Map<String, Object>, firstWhere mit orElse scheitert sonst zur Laufzeit)
  List<_J> _ks = [..._kinds], _ps = [..._places], _hy = [..._hydro], _sy = [..._syms], _ext = [..._extT];
  List<Map<String, dynamic>> _rs = [..._roles], _ms = [..._modes], _pc = [..._placeCats];

  Future<void> _loadOrg(Account a) async {
    final api = a.api;
    Future<dynamic> get(String r) async {
      try {
        final o = await api.call(r, timeout: const Duration(seconds: 8));
        return o.containsKey('data') && o.length == 1 ? o['data'] : o;
      } catch (_) {
        return null;
      }
    }

    final m = await get('me');
    final me = m is Map ? m['me'] : null;
    if (me is! Map || me['must_change'] == 1) return;
    final pm = me['perms'] is List ? me['perms'] as List : const [];
    final res = await Future.wait([get('roles'), get('modes'), get('demo/places'), get('hydro'), if (pm.contains('cfg_inc') || pm.contains('ex_plan')) get('ext_templates')]);
    List<_J>? l(dynamic x) => x is List ? x.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : null;
    // alle festen Standorte (demo/places); ältere Server ohne die Route: wie bisher aus incident/state
    final dp = res[2] is Map && (res[2] as Map)['places'] is List ? res[2] : await get('incident/state');
    final st = dp is Map ? dp : const {}, hy = res[3] is Map ? res[3] as Map : const {};
    final ks = (l(me['kinds']) ?? [])
        .map(
          (k) => {
            ...k,
            if (k['alarm'] == 'crit') 'alarm': 'high', // kein Dauerton im Demo
            if (k['alarm'] == 'crit') 'alarm_name': 'Hoch',
            'plans': 0,
            'persons': 0,
            'open_all': 0,
            'grp_off': <int>[],
            'grp_def': <int>[],
            'can': 1,
            'no_grp': 0,
            'features': {..._feat, if (k['features'] is Map) ...Map<String, dynamic>.from(k['features'] as Map), 'pub': 0, 'geo': 0},
          },
        )
        .toList();
    final ms = l(res[1]) ?? [];
    if (_inc != null) return;
    _src = a;
    // Funktion «Feste Standorte» im Demo an, sobald die Organisation Standorte hat
    if (st['places'] is List && (st['places'] as List).isNotEmpty) {
      for (final k in ks) {
        k['features'] = {...(k['features'] as Map), 'place': 1};
      }
    }
    if (ks.isNotEmpty) _ks = ks;
    _rs = l(res[0]) ?? _rs;
    if (ms.any((x) => x['active'] == 1)) _ms = ms;
    _ps = l(st['places']) ?? _ps;
    _pc = l(st['place_cats']) ?? _pc;
    _props = l(st['place_props']) ?? _props;
    if (st['place_near_km'] is num) _nearKm = (st['place_near_km'] as num).toDouble();
    _hy = l(hy['stations'])?.where((h) => h['lat'] is num && h['lon'] is num).toList() ?? _hy;
    if (l(me['symbols']) case final sy?) _sy = sy;
    if (res.length > 4 && l(res[4]) != null) _ext = l(res[4])!.where((x) => x['active'] == 1).map((x) => x..remove('active')).toList();
    for (final k in ['name', 'photo', 'coord_sys', 'speed_unit', 'nav_app', 'place_view', 'hydro', 'exercise_mode']) {
      if (me.containsKey(k)) _me[k] = me[k];
    }
    _veh = null;
    org = {
      'name': '${me['org'] ?? ''}',
      'cfg': {
        for (final k in ['coord_default', 'speed_default', 'rd_speeds', 'nav_apps', 'nav_default', 'symbols', 'sym_free', 'sym_sets', 'maps', 'map_def', 'version'])
          if (me[k] != null) k: me[k],
      },
      'maps': {
        for (final k in ['maps', 'map_def', 'overlays'])
          if (me[k] != null) k: me[k],
      },
    };
  }

  _J _featOf(_J? k) => {..._feat, if (k?['features'] is Map) ...Map<String, dynamic>.from(k!['features'] as Map), 'pub': 0, 'geo': 0, 'call': 0, 'wtime': 0, 'check': 0, 'meteo': 0, 'dman': 0};
  _J get _featAll => {for (final k in _ks) '${k['id']}': _featOf(k)};
  // Flusssperren (Issue #182, wie incStops): feste Standorte mit einer Eigenschaft der Wirkung stop, solange berücksichtigt und nicht ausgenommen
  List<_J> _props = [];
  double _nearKm = 10;
  // Codes an festen Standorten (Issue #331): ein Beispiel am ersten Standort, nie ein echter Code (wie demo.js)
  List<_J> get _codes => _ps.isEmpty ? [] : [{'id': 1, 'place_id': _ps.first['id'], 'label': 'Schlüsseltresor', 'note': 'Beispiel im Demo-Modus'}];
  _J get _placeOut => {'place_props': _props, 'place_near_km': _nearKm, 'geo_kinds': []};
  List<_J> _stops(_Inc i) {
    final f = _featOf(_kindOf(i)), eff = _props.where((p) => p['effect'] == 'stop').toList();
    if (f['area'] != 1 || f['place'] != 1 || i.stopOn != 1 || eff.isEmpty) return [];
    final o = <_J>[];
    for (final pl in _ps) {
      if (pl['active'] == 0 || i.stopOff.contains(pl['id'])) continue;
      final pr = pl['props'] is List ? pl['props'] as List : const [];
      final p = eff.where((e) => pr.contains(e['id'])).firstOrNull;
      if (p != null) o.add({'id': pl['id'], 'name': pl['name'], 'why': p['name'], 'lat': pl['lat'], 'lon': pl['lon'], 'pts': pl['pts'], 'line': pl['line']});
    }
    return o;
  }

  // Szenario im Ausland (Issue #135): Standard OpenStreetMap (swisstopo deckt nur Grenzgebiete ab)
  _J get _mapsOut => org != null
      ? Map<String, dynamic>.from(org!['maps'] as Map)
      : sz?.ausland == true
          ? {
              'maps': [
                {'k': 'osm', 'label': 'OpenStreetMap', 'url': 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', 'attr': '© OpenStreetMap-Mitwirkende', 'nat': 19},
                {'k': 'swisstopo_sat', 'label': 'Luftbild (swisstopo)', 'url': 'https://wmts.geo.admin.ch/1.0.0/ch.swisstopo.swissimage/default/current/3857/{z}/{x}/{y}.jpeg', 'attr': '© swisstopo', 'nat': 18},
              ],
              'map_def': 'osm',
            }
          : {'overlays': _demoFach};

  // Fachkarten (Issue #184) wie vom Server, eine Auswahl je Gruppe
  static _J _fe(String k, String name, String gruppe, String quelle, List<List<String>> felder, {double deck = 1}) => {
        'schluessel': k,
        'name': name,
        'gruppe': gruppe,
        'url': 'https://wmts.geo.admin.ch/1.0.0/$k/default/current/3857/{z}/{x}/{y}.png',
        'quellenangabe': '© $quelle',
        'nativZoom': 18,
        'abdeckung': [45.7, 5.8, 47.9, 10.6],
        'deckkraft': deck,
        'abfragbar': felder.isNotEmpty,
        'legende': 'https://api3.geo.admin.ch/static/images/legends/${k}_{lang}.png',
        'felder': [
          for (final f in felder) {'attribut': f[0], 'bezeichnung': f[1], 'faktor': f.length > 2 ? double.parse(f[2]) : 1, 'einheit': f.length > 3 ? f[3] : ''},
        ],
      };
  static final _demoFach = [
    _fe('ch.bafu.oekomorphologie-f_abstuerze', 'Abstürze (Schwellen, Wehre)', 'gewaesser', 'BAFU', [
      ['absttyp_{lang}', 'typ'],
      ['abstmat_{lang}', 'material'],
      ['absthoehe', 'hoehe', '0.01', 'm'],
    ]),
    _fe('ch.bafu.bundesinventare-auen', 'Auengebiete', 'schutz', 'BAFU', [
      ['name', 'name'],
      ['objnummer', 'objekt'],
    ]),
    _fe('ch.bazl.einschraenkungen-drohnen', 'Einschränkungen für Drohnen', 'luft', 'BAZL', [], deck: .45),
    _fe('ch.swisstopo.swissboundaries3d-gemeinde-flaeche.fill', 'Gemeindegrenzen', 'luft', 'swisstopo', [
      ['gemname', 'gemeinde'],
    ]),
  ];

  /// Mit Vorgaben die Spezialrollen und Einrückoptionen der Organisation: 1 = Einsatzleitung, 4 = Posten, 2/3 = übrige
  int? _rl(int n) {
    if (org == null) return n;
    final l = _rs.where((r) => r['is_lead'] == 1).firstOrNull, q = _rs.where((r) => r['is_post'] == 1).firstOrNull;
    final o = _rs.where((r) => r != l && r != q).toList();
    final r = n == 1 ? l : (n == 4 ? q : (n == 2 ? o.firstOrNull : (o.length > 1 ? o[1] : o.firstOrNull)));
    return r?['id'] as int?;
  }

  String _mc(String c) {
    if (org == null) return c;
    final a = _ms.where((m) => m['active'] == 1).toList();
    final m =
        a.where((m) => m['code'] == c && m['lead_rights'] != 1 && m['share_location'] == 1).firstOrNull ?? a.where((m) => m['share_location'] == 1 && m['lead_rights'] != 1).firstOrNull ?? a.first;
    return '${m['code']}';
  }

  final _reply = <_J>[];
  final _opc = <String, _J>{};
  final _me = <String, dynamic>{
    'id': _meId,
    'username': 'demo',
    'name': 'Alex Demo',
    'photo': null,
    'exercise_mode': 0,
    'coord_sys': null,
    'speed_unit': null,
    'nav_app': null,
    'place_view': <String, dynamic>{},
    'hydro': ['D2152'],
    'ai_modes': <String, dynamic>{},
    'anfahrt': 'vorgabe',
    'eta_auto': 1,
  };

  // ---------- Hilfen ----------
  String _uname(int? id) => id == _meId ? '${_me['name']}' : (_names[id] ?? _reserve[id] ?? '?');

  /// erfundene Personen, die nicht aufgeboten sind: zum Nachbieten im Fenster «Ablösungen»
  static const _reserve = {901: 'Gina Beispiel', 902: 'Hugo Muster'};

  /// simulierte Personen: die des Szenarios (101, 102 … in seiner Reihenfolge), sonst die Vorgabe
  late final Map<int, String> _names = sz == null ? _simNames : {for (final (k, p) in sz!.personen.indexed) 101 + k: '${p['name']}'};
  late final Map<int, List<int>> _groupsOf = sz == null
      ? _simGroups
      : {
          for (final (k, p) in sz!.personen.indexed) 101 + k: [(p['gruppe'] as int?) ?? 1],
        };
  int _uid(String? p) => 101 + (sz?.personen.indexWhere((x) => x['id'] == p) ?? 0);
  Map<String, dynamic> _role(int id) => _rs.firstWhere((r) => r['id'] == id, orElse: () => {'id': id, 'name': 'Rolle $id', 'is_lead': 0, 'is_post': 0});
  Map<String, dynamic>? _mode(String? c) => _ms.where((m) => m['code'] == c).firstOrNull;
  // abgesuchte Strecken (Issue #243): Standorte aller Teilnehmenden bei jeder Abfrage ins Raster (wie swLoc im Server, 4 Dezimalstellen)
  void _swRec(_Inc i, int t) {
    for (final p in i.parts) {
      if (p['lat'] == null || p['left_at'] != null || p['loc_at'] == null || t - (p['loc_at'] as num) > 60) continue;
      final a = ((p['lat'] as num) * 1e4).round() / 1e4, b = ((p['lon'] as num) * 1e4).round() / 1e4;
      i.swP['${a.toStringAsFixed(4)},${b.toStringAsFixed(4)}'] = [a, b, p['loc_at'] as num, p['user_id'] as num];
    }
  }

  _J? _swOut(_Inc i) {
    final f = _featOf(_kindOf(i));
    if (f['swept'] != 1 || f['area'] != 1) return null;
    final ts = [...i.swP.values.map((x) => x[2]), ...i.swS.values.map((x) => x[0])];
    return {'v': '${ts.length}:${ts.isEmpty ? 0 : ts.reduce(math.max)}', 'm': 30, 'h': 2};
  }

  // Fotos (Issue #305): Liste neueste zuerst wie phRows im Server
  _J? _phOut(_Inc i) {
    if (_featOf(_kindOf(i))['photos'] != 1) return null;
    final l = i.photos.where((p) => _phM.containsKey(p['id'])).map((p) => {...p, 'name': _uname(p['uid'] as int?)}).toList()
      ..sort((a, b) => (b['at'] as num).compareTo(a['at'] as num) != 0 ? (b['at'] as num).compareTo(a['at'] as num) : (b['id'] as int).compareTo(a['id'] as int));
    return {'list': l, 'px': 1600, 'q': 75, 'mb': 50, 'used': l.fold<int>(0, (n, p) => n + (_phM[p['id']]!.length * 3 ~/ 4))};
  }

  void _logev(int? uid, String kind, String text, [int? ts]) => _inc?.log.add({'id': _seqLog++, 'ts': ts ?? _now(), 'kind': kind, 'text': text, 'uid': uid});
  _J? _part([int id = _meId]) => _inc?.parts.where((p) => p['user_id'] == id).firstOrNull;
  bool _active([int id = _meId]) {
    final p = _part(id);
    return p != null && p['left_at'] == null && p['mode'] != 'declined';
  }

  bool _isLead() {
    final i = _inc, p = _part();
    if (i == null || p == null) return false;
    return i.createdBy == _meId || (p['role_id'] != null && _role(p['role_id'] as int)['is_lead'] == 1) || _mode(p['mode'] as String?)?['lead_rights'] == 1;
  }

  bool _canManage() => _active() && (_isLead() || lead);
  _Inc _needInc() => _inc ?? _fail('Kein aktiver Einsatz');
  _Inc _needLead([String m = 'Nur die Einsatzleitung kann das']) {
    final i = _needInc();
    if (!_canManage()) _fail(m, 403);
    return i;
  }

  _Inc _needPart([String m = 'Nur Personen, die den Einsatz angenommen haben, können das']) {
    final i = _needInc();
    if (!_active() && !_canManage()) _fail(m, 403);
    return i;
  }

  _J _kindOf(_Inc i) => _ks.firstWhere((k) => k['id'] == i.kindId, orElse: () => _ks.first);
  double _d(dynamic v) => v is num ? v.toDouble() : (double.tryParse('$v') ?? double.nan);
  bool _fin(dynamic v) => v != null && _d(v).isFinite;
  String _s(dynamic v) => v == null ? '' : '$v';
  List<_P> _ptsIn(dynamic v) => (v is List ? v : const []).map<_P>((q) {
    if (q is! List || q.length != 2 || !_fin(q[0]) || !_fin(q[1])) _fail('Ungültige Koordinaten');
    return [double.parse(_d(q[0]).toStringAsFixed(7)), double.parse(_d(q[1]).toStringAsFixed(7))];
  }).toList();
  String _unknownName() {
    final n = _inc!.res.where((r) => '${r['name']}'.startsWith('Unbekannter Rettling')).length;
    return n > 0 ? 'Unbekannter Rettling ${n + 1}' : 'Unbekannter Rettling';
  }

  _Inc _newInc(String message, double? lat, double? lon, int at, int by, int kindId, int record, int air, String script) => _Inc(++_seqInc, message, lat, lon, at, by, kindId, record, air, script);

  /// Rückmeldungen im Demo (Issue #180): die eigene, Zähler je Einrückoption und die Zahlen; die simulierten Personen kommen alle
  _J _replyOut(_Inc i) {
    final act = i.parts.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList();
    final later = i.reply == 'later' ? 1 : 0, no = i.reply == 'no' ? 1 : 0;
    return {
      'reply': {'kind': i.reply, 'at': i.replyAt, 'comes_at': i.comesAt, 'can': i.createdBy != _meId && !_active() && i.endedAt == null},
      'suggest': null,
      'later_steps': const [15, 30, 60],
      'later_max': 240,
      'mode_counts': {for (final m in _ms) '${m['code']}': act.where((p) => p['mode'] == m['code']).length},
      'replies': i.endedAt != null
          ? null
          : {
              'alarmed': act.length + later + no + i.nachgeboten.length,
              'come': act.length,
              'later': later,
              'no': no,
              'open': i.nachgeboten.length,
              'people': [
                if (i.reply != null && _isLead()) {'user_id': _meId, 'name': _uname(_meId), 'kind': i.reply, 'at': i.replyAt, 'comes_at': i.comesAt},
              ],
            },
    };
  }

  _J _addPart(int uid, String m, [int? ts]) {
    final i = _inc!;
    var p = _part(uid);
    final prev = p == null ? null : Map<String, dynamic>.from(p);
    if (p == null) {
      p = {'id': i.parts.length + 1, 'incident_id': i.id, 'user_id': uid, 'mode': m, 'role_id': null, 'lat': null, 'lon': null, 'loc_at': null, 'left_at': null, 'label': null, 'joined_at': _now()};
      i.parts.add(p);
    }
    p['mode'] = m;
    p['left_at'] = null;
    final md = _mode(m)!;
    if (md['share_location'] == 0) p['lat'] = p['lon'] = p['loc_at'] = null;
    if (md['lead_rights'] == 1) p['role_id'] = null;
    if (prev == null || prev['mode'] != m || prev['left_at'] != null) {
      _logev(uid, 'accept', '${prev != null && prev['left_at'] != null ? 'ist wieder eingestiegen' : 'hat den Einsatz angenommen'} (${md['name']})', ts);
    }
    return p;
  }

  void _setRole(int uid, int? rid, [int? ts]) {
    final p = _part(uid);
    if (p == null || p['role_id'] == rid) return;
    p['role_id'] = rid;
    _logev(uid, 'role', rid != null ? 'übernimmt die Rolle ${_role(rid)['name']}' : 'legt die Spezialrolle ab', ts);
  }

  _J _addMsg(int uid, String text, {int? ts, List<int>? to, _P? mark}) {
    final p = _part(uid);
    final m = <String, dynamic>{
      'id': _seqMsg++,
      'from_user': uid,
      'text': text,
      'created': ts ?? _now(),
      'recipients': to,
      'lat': p?['lat'],
      'lon': p?['lon'],
      'mark': mark != null ? 1 : 0,
      'mark_lat': mark?[0],
      'mark_lon': mark?[1],
    };
    _inc!.msgs.add(m);
    return m;
  }

  _J _addPoi(int uid, String kind, String name, String color, List<_P> pts, String? sym, [int? ts]) {
    final p = <String, dynamic>{'id': _seqPoi++, 'kind': kind, 'name': name, 'color': color, 'pts': pts, 'sym': sym, 'created_by': uid, 'created': ts ?? _now(), 'removed': null};
    _inc!.pois.add(p);
    String txt;
    if (kind == 'point') {
      final s = _sym(sym);
      txt = 'setzt die Markierung «$name»${s != null && name != s['name'] ? ' (Symbol ${s['name']})' : ''} (${_f5(pts[0][0])}, ${_f5(pts[0][1])})';
    } else if (kind == 'line') {
      var m = 0.0;
      for (var j = 1; j < pts.length; j++) {
        m += _hav(pts[j - 1][0], pts[j - 1][1], pts[j][0], pts[j][1]);
      }
      txt = 'zeichnet die Linie «$name» (${pts.length} Punkte, ca. ${(m / 1000).toStringAsFixed(m < 1e4 ? 2 : 1)} km)';
    } else {
      final k = 111320 * math.cos(pts[0][0] * math.pi / 180);
      var a = 0.0;
      for (var j = 0; j < pts.length; j++) {
        final u = pts[j], v = pts[(j + 1) % pts.length];
        a += u[1] * k * v[0] * 111320 - v[1] * k * u[0] * 111320;
      }
      txt = 'markiert den Bereich «$name» (${pts.length} Punkte, ca. ${(a.abs() / 2 / 1e4).toStringAsFixed(1)} ha)';
    }
    _logev(uid, 'poi', txt, ts);
    return p;
  }

  _J _addRes(int uid, String name, String descr, [int? ts]) {
    final r = <String, dynamic>{
      'id': _seqRes++,
      'name': name,
      'descr': descr,
      'lat': null,
      'lon': null,
      'loc_at': null,
      'loc_by': null,
      'rescued_at': null,
      'rescued_by': null,
      'created_by': uid,
      'created': ts ?? _now(),
      'pls_lat': null,
      'pls_lon': null,
      'pls_at': null,
      'removed': null,
    };
    _inc!.res.add(r);
    _logev(uid, 'rescuee', 'erfasst den Rettling «$name»${descr.isNotEmpty ? ': $descr' : ''}', ts);
    return r;
  }

  void _locRes(int uid, _J r, _P ll, bool own, [int? ts]) {
    r['lat'] = ll[0];
    r['lon'] = ll[1];
    r['loc_at'] = ts ?? _now();
    r['loc_by'] = uid;
    _logev(uid, 'resmark', 'markiert den Standort von «${r['name']}» ${own ? 'am eigenen Standort' : 'auf der Karte'} (${_f5(ll[0])}, ${_f5(ll[1])})', ts);
  }

  void _rescue(int uid, _J r, bool on, [int? ts]) {
    if (on == (r['rescued_at'] != null)) return;
    r['rescued_at'] = on ? ts ?? _now() : null;
    r['rescued_by'] = on ? uid : null;
    _logev(uid, 'rescued', on ? 'meldet «${r['name']}» als gerettet' : 'nimmt «gerettet» bei «${r['name']}» zurück', ts);
  }

  // ---------- Einsatzkonzepte (Issue #260): ein fiktives Konzept an der Reuss wie web/demo.js ----------
  // Konzept des Szenarios (Issue #135), ohne Szenario das Konzept an der Reuss
  late final _J _ccD = sz?.d['konzept'] != null ? _szKonzept(sz!.d['konzept'] as _J) : jsonDecode(_ccJson) as _J;
  static bool _ccPip(double la, double lo, List p) {
    var n = false;
    for (var a = 0, b = p.length - 1; a < p.length; b = a++) {
      final ya = (p[a][0] as num).toDouble(), xa = (p[a][1] as num).toDouble(), yb = (p[b][0] as num).toDouble(), xb = (p[b][1] as num).toDouble();
      if ((ya > la) != (yb > la) && lo < (xb - xa) * (la - ya) / ((yb - ya) == 0 ? 1e-12 : (yb - ya)) + xa) n = !n;
    }
    return n;
  }

  int? get _ccRole => _rs.where((r) => r['is_post'] == 1).map((r) => r['id'] as int).firstOrNull;
  List<_J> _ccItems() => [
        for (final x in (_ccD['items'] as List).cast<_J>())
          {
            'id': x['id'], 'concept_id': 1, 'kind': x['kind'], 'name': x['name'], 'descr': x['descr'], 'color': x['color'], 'sym': x['sym'], 'abbr': x['abbr'],
            'role_id': x['role'] != null ? _ccRole : null, 'lat': x['lat'], 'lon': x['lon'], 'pts': x['pts'], 'text': x['text'], 'refs': <String, dynamic>{}, 'def_on': x['def_on'], 'sort': x['id'],
          }
      ];
  void _ccCheck(_Inc i, List<_J> res) {
    final k = _kindOf(i);
    if (_featOf(k)['cc'] != 1) return;
    final fit = _sources(i, res).any((p) => _ccPip((p['lat'] as num).toDouble(), (p['lon'] as num).toDouble(), _ccD['area'] as List));
    i.ccFit = fit ? [1] : [];
    if (fit && k['plans'] != 1 && i.cc.isEmpty) {
      i.cc.add({'id': 1, 'state': 'suggest', 'at': _now(), 'by': null, 'done': <String, dynamic>{}});
      _logev(null, 'cc', 'schlägt das Einsatzkonzept «${_ccD['name']}» vor ({LS} im Geltungsbereich)');
    }
  }

  _J? _ccOut(_Inc i) {
    if (_featOf(_kindOf(i))['cc'] != 1) return null;
    final mgr = _canManage();
    return {
      'loaded': [
        for (final r in i.cc.where((r) => r['state'] == 'loaded'))
          {'id': 1, 'concept_id': 1, 'name': _ccD['name'], 'at': r['at'], 'auto': 0, 'by_name': r['by'] != null ? _uname(r['by'] as int) : null, 'n': (r['done'] as Map).length, 'docs': [], 'pend': []}
      ],
      'can': mgr ? 1 : 0,
      if (mgr) ...{
        'sug': [
          for (final r in i.cc.where((r) => r['state'] == 'suggest')) {'id': 1, 'concept_id': 1, 'name': _ccD['name'], 'at': r['at'], 'auto': 0, 'by_name': null, 'n': (_ccD['items'] as List).length}
        ],
        'fit': i.ccFit,
        'dismissed': [for (final r in i.cc.where((r) => r['state'] == 'dismissed')) r['id']],
        'next': 1,
        'ver': 1,
      },
    };
  }

  _J _ccLoad(List<int>? items) {
    final i = _inc!, f = _featOf(_kindOf(i)), nm = <String>[];
    if (i.cc.isEmpty) i.cc.add({'id': 1, 'state': 'loaded', 'at': _now(), 'by': _meId, 'done': <String, dynamic>{}});
    final r = i.cc.first;
    if (r['state'] != 'loaded') {
      r['state'] = 'loaded';
      r['at'] = _now();
      r['by'] = _meId;
      r['done'] = <String, dynamic>{};
    }
    final done = r['done'] as Map<String, dynamic>;
    for (final x in _ccItems().where((x) => items != null ? items.contains(x['id']) : x['def_on'] == 1)) {
      final d = done['${x['id']}'] as List?;
      if (d != null && (d[0] == 'msg' || (d[0] == 'poi' ? i.pois : i.ext).any((y) => y['id'] == d[1] && y['removed'] == null))) continue;
      final k = x['kind'] as String;
      if (['post', 'point', 'area', 'line'].contains(k) && f['poi'] == 1) {
        final pts = x['pts'] != null ? (x['pts'] as List).map((q) => <double>[(q[0] as num).toDouble(), (q[1] as num).toDouble()]).toList() : [<double>[(x['lat'] as num).toDouble(), (x['lon'] as num).toDouble()]];
        final p = _addPoi(_meId, k == 'post' ? 'point' : k, '${x['name']}', '${x['color'] ?? '#ff9f1c'}', pts, x['sym'] as String?);
        p['cc_id'] = 1;
        p['cc_role'] = k == 'post' ? x['role_id'] : null;
        done['${x['id']}'] = ['poi', p['id']];
        nm.add('${x['name']}');
      } else if (k == 'ext' && f['ext'] == 1) {
        final e = _addExt(_meId, {'name': x['name'], 'descr': x['descr'], 'role_id': x['role_id'], 'abbr': x['abbr'], 'color': x['color'], 'lat': x['lat'], 'lon': x['lon']});
        e['cc_id'] = 1;
        done['${x['id']}'] = ['ext', e['id']];
        nm.add('${x['name']}');
      } else if (k == 'msg' && f['msg'] == 1) {
        _addMsg(_meId, '${x['text']}');
        done['${x['id']}'] = ['msg', null];
        nm.add('${x['name']}');
      }
    }
    _logev(_meId, 'cc', 'lädt das Einsatzkonzept «${_ccD['name']}»${nm.isNotEmpty ? ': ${nm.join(', ')}' : ' (keine neuen Elemente)'}');
    return {'ok': true, 'cc': 1};
  }

  _J _addExt(int uid, _J o, [int? ts]) {
    final e = <String, dynamic>{
      'id': _seqExt++,
      'name': o['name'],
      'descr': o['descr'] ?? '',
      'role_id': o['role_id'],
      'abbr': o['abbr'],
      'color': o['color'],
      'lat': o['lat'],
      'lon': o['lon'],
      'created_by': uid,
      'created': ts ?? _now(),
      'moved': null,
      'removed': null,
      'manual': o['manual'] == true || o['manual'] == 1 ? 1 : 0,
    };
    _inc!.ext.add(e);
    _logev(
      uid,
      'ext',
      'erfasst die externe Einsatzkraft «${e['name']}» (${e['role_id'] != null ? _role(e['role_id'] as int)['name'] : 'ohne Spezialrolle'}, ${_f5(e['lat'] as num)}, ${_f5(e['lon'] as num)})',
      ts,
    );
    return e;
  }

  // Notruf (Issue #240, wie incident/sos im Server): alle Teilnehmenden werden alarmiert, nur nicht die auslösende Person
  _J? _sosOf(int uid) => _inc?.sos.where((x) => x['user_id'] == uid && x['ended_at'] == null).firstOrNull;
  void _sosAdd(int uid, [int? ts]) {
    final i = _inc, p = _part(uid);
    if (i == null || p == null || _sosOf(uid) != null) return;
    final t = ts ?? _now();
    i.sos.add({'id': _seqSos++, 'user_id': uid, 'at': t, 'lat': p['lat'], 'lon': p['lon'], 'loc_at': p['lat'] != null ? t : null, 'ack_by': null, 'ack_at': null, 'ended_at': null});
    _logev(uid, 'sos', 'löst einen Notruf (SOS) aus${p['lat'] != null ? ' bei ${_f5(p['lat'] as num)}, ${_f5(p['lon'] as num)}' : ' (ohne Standort)'}', t);
  }

  void _sosAck(int uid, _J? x, [int? ts]) {
    if (x == null || x['ended_at'] != null) return;
    if (x['ack_by'] == null) {
      x['ack_by'] = uid;
      x['ack_at'] = ts ?? _now();
    }
    _logev(uid, 'sos', 'quittiert den Notruf von ${_uname(x['user_id'] as int)}', ts);
  }

  void _sosEnd(int? uid, _J? x, [int? ts, String why = '']) {
    if (x == null || x['ended_at'] != null) return;
    x['ended_at'] = ts ?? _now();
    final n = _uname(x['user_id'] as int);
    _logev(why.isNotEmpty ? null : uid, 'sos', why.isNotEmpty ? 'Notruf von $n beendet$why' : (uid == x['user_id'] ? 'beendet den eigenen Notruf' : 'beendet den Notruf von $n'), ts);
  }

  // ---------- Rückzugsalarm (wie im Server; die simulierten Personen sehen ihn nach Sekunden und melden sich der Reihe nach) ----------
  static int rzGesehenNach = 6, rzSicherNach = 25, rzAbstand = 6; // Sekunden, je Person um den Abstand später (Tests verkürzen sie)

  List<_J> _rzLeute(_Inc i) => i.parts.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList();

  _J _rzA(_Inc i, int uid) => (i.rz!['a'] as Map<int, _J>).putIfAbsent(uid, () => <String, dynamic>{});

  void _rzAntwort(_Inc i, int uid, String antwort, int t) {
    final a = _rzA(i, uid);
    a['seen'] ??= t;
    if (antwort == 'im_wasser' && a['safe'] == null) a['water'] = 1;
    if (antwort == 'sicher') a['safe'] ??= t;
    _logev(
        uid,
        'rueckzug',
        switch (antwort) {
          'sicher' => 'meldet sich beim Rückzugsalarm in Sicherheit',
          'im_wasser' => 'meldet beim Rückzugsalarm: noch im Wasser',
          _ => 'hat den Rückzugsalarm gesehen',
        },
        t);
    _rzNachfuehren(i, t);
  }

  void _rzNachfuehren(_Inc i, int t) {
    final r = _rzOut(i, t);
    if (r == null || i.rz!['done'] == 1 || r['safe'] != r['all']) return;
    i.rz!['done'] = 1;
    _logev(null, 'rueckzug', 'Rückzugsalarm: alle ${r['all']} Personen in Sicherheit nach ${math.max(1, ((t - (r['at'] as int)) / 60).ceil())} min', t);
  }

  void _rzSim(_Inc i, int t) {
    final r = i.rz;
    if (r == null) return;
    for (final (n, p) in _rzLeute(i).where((p) => p['user_id'] != _meId).indexed) {
      final u = p['user_id'] as int, a = _rzA(i, u), seit = t - (r['at'] as int) - n * rzAbstand;
      if (a['seen'] == null && seit >= rzGesehenNach) _rzAntwort(i, u, 'gesehen', t);
      if (a['safe'] == null && seit >= rzSicherNach) _rzAntwort(i, u, 'sicher', t);
    }
  }

  _J? _rzOut(_Inc i, int t) {
    final r = i.rz;
    if (r == null) return null;
    final leute = <_J>[
      for (final p in _rzLeute(i))
        () {
          final u = p['user_id'] as int, a = _rzA(i, u), st = _stOne(i, p, t)['st'], sos = _sosOf(u) != null;
          final wasser = a['water'] == 1 || (a['safe'] == null && st == 'water'), weg = st == 'travel' && !wasser;
          final ok = !sos && (a['safe'] != null || (a['seen'] != null && !wasser && (weg || r['art'] == 'wasser')));
          return <String, dynamic>{
            'id': u, 'art': 'kraft', 'name': _uname(u), 'st': sos ? 'sos' : (a['safe'] != null ? 'sicher' : (a['seen'] != null ? 'gesehen' : 'keine')), 'dl_at': r['at'], //
            'water': wasser ? 1 : 0, 'way': weg ? 1 : 0, 'ok': ok ? 1 : 0, 'at': a['safe'] ?? a['seen'], 'by': a['by'] == null ? null : _uname(a['by'] as int), //
            'lat': p['lat'], 'lon': p['lon'], 'loc_at': p['loc_at'], 'task': null, 'left': 0,
          };
        }(),
      for (final x in i.ext.where((x) => x['removed'] == null))
        () {
          final a = _rzA(i, -(x['id'] as int)), ok = a['safe'] != null;
          return <String, dynamic>{
            'id': -(x['id'] as int), 'art': 'extern', 'name': x['name'], 'st': ok ? 'sicher' : 'keine', 'dl_at': null, 'water': 0, 'way': 0, 'ok': ok ? 1 : 0, //
            'at': a['safe'], 'by': a['by'] == null ? null : _uname(a['by'] as int), 'lat': x['lat'], 'lon': x['lon'], 'loc_at': null, 'task': null, 'left': 0,
          };
        }(),
    ];
    int rang(_J p) => (p['st'] == 'sos' ? 0 : p['ok'] == 1 ? 8 : p['way'] == 1 ? 6 : p['st'] == 'keine' ? 2 : 4) + (p['water'] == 1 ? 0 : 1);
    leute.sort((a, b) => rang(a) != rang(b) ? rang(a) - rang(b) : '${a['name']}'.compareTo('${b['name']}'));
    final da = leute.where((p) => p['way'] != 1), ich = leute.where((p) => p['id'] == _meId).firstOrNull, mgr = _canManage();
    return {
      'id': r['id'], 'art': r['art'], 'grund': r['grund'], 'text': r['text'], 'signal': null, 'at': r['at'], 'by': _uname(r['by'] as int), //
      'me': ich == null ? null : {'st': ich['st'], 'dl': 1, 'water': ich['water'], 'way': ich['way'], 'ok': ich['ok']},
      'safe': da.where((p) => p['ok'] == 1).length, 'all': da.length, 'people': mgr ? leute : <_J>[], 'tasks': 0, 'joint': 0, 'may': mgr ? 1 : 0,
    };
  }

  _J _rzRoute(String route, _J b, int t) {
    if (route == 'incident/rz/answer') {
      final i = _needPart();
      if (i.rz?['id'] == b['id'] && b['answer'] != 'zugestellt') _rzAntwort(i, _meId, '${b['answer']}', t);
      return {'ok': true};
    }
    final i = _needLead(), r = i.rz;
    if (route == 'incident/rz/start') {
      final art = '${b['art']}', text = _s(b['text']).trim();
      if (!rzArten.contains(art) || !rzGrundName.containsKey(b['grund'])) _fail('Ungültige Angaben zum Rückzugsalarm');
      if (r?['art'] == art) return {'ok': true};
      i.rz = {'id': ++_seqRz, 'art': art, 'grund': b['grund'], 'text': text.isEmpty ? null : text, 'at': t, 'by': _meId, 'done': 0, 'a': <int, _J>{_meId: {'seen': t}}};
      _logev(_meId, 'rueckzug', 'hat Rückzugsalarm «${rzArtName[art]}» ausgelöst: ${rzGrundName[b['grund']]}${text.isEmpty ? '' : ' ($text)'}', t);
      return {'ok': true};
    }
    if (r == null || r['id'] != b['id']) _fail('Der Rückzugsalarm läuft nicht mehr.', 404);
    switch (route) {
      case 'incident/rz/confirm':
        final u = b['person'] as int, a = _rzA(i, u);
        if (a['safe'] == null) {
          a['safe'] = t;
          a['by'] = _meId;
          final extern = i.ext.where((x) => x['id'] == -u).firstOrNull, name = extern == null ? _uname(u) : '${extern['name']}';
          _logev(_meId, 'rueckzug', 'hat $name per Funk als sicher bestätigt', t);
          _rzNachfuehren(i, t);
        }
      case 'incident/rz/again':
        _logev(_meId, 'rueckzug', 'hat alle, die noch fehlen, nochmals alarmiert', t);
      case 'incident/rz/lift':
        i.rz = null;
        _logev(_meId, 'rueckzug', 'hat den Rückzugsalarm aufgehoben', t);
      default: // incident/rz/partners
        return {'list': <_J>[]};
    }
    return {'ok': true};
  }

  void _endInc(int uid, [int? t]) {
    final i = _inc;
    if (i == null) return;
    for (final x in i.sos) {
      _sosEnd(null, x, t, ' (Einsatzende)');
    }
    for (final v in _vs) {
      v['inc'] = 0;
    }
    i.rz = null;
    i.record = 0;
    i.endedAt = t ?? _now();
    _logev(uid, 'end', 'hat den Einsatz beendet', t);
    _last = {'id': i.id, 'ended_at': i.endedAt};
    _katasterFotosMerken(i);
    _inc = _neben; // Sicherungsdienst: der andere Einsatz läuft weiter
    _neben = null;
  }

  // ---------- Szenarien ----------
  void _bspStart(Szenario z, int t0) {
    _inc = _newInc(z.meldung, z.pls[0], z.pls[1], t0, 101, z.uebung ? 2 : 1, 0, z.d['helikopter'] != null ? 1 : 0, 'bsp');
    _logev(
      101,
      'start',
      'hat den Einsatz gestartet (${z.uebung ? 'Übung' : 'Einsatz'}${z.d['helikopter'] != null ? ', mit Helikoptern' : ''}): ${_inc!.message}',
      t0,
    );
    if (_hwSzenario) {
      _inc!.hw = DemoHochwasser._hwNeu();
      _inc!.ort = {'adr': _hwAdressen.firstWhere((a) => a.strasse == 'Musterweg').adresse, 'lat': _hwAdressen[8].lat, 'lon': _hwAdressen[8].lon, 'obj': null, 'zus': null};
    }
    // Einsatz ohne LS: Sie kommt erst mit dem Schritt «pls»
    if (_plsSpaeter) _inc!.lat = _inc!.lon = null;
    _simRun(_now(), init: true);
  }

  bool get _plsSpaeter => sz?.ablauf.any((x) => x['art'] == 'pls' && x['jetzt'] == true) ?? false;

  /// Schritte und Wege des Szenarios aus dem Ablaufplan (Issue #135); Wege als [s, lat, lon, Fahrt 0/1]
  late final List<_Step> _bsp = sz == null
      ? const []
      : [for (final x in sz!.plan.schritte) _Step(x.t.ceil(), _uid(x.s['p'] as String?), (d, t) => d._szSchritt(x.s, t))];
  late final Map<int, List<List<double>>> _bspRoute = sz == null
      ? const {}
      : {
          for (final e in sz!.plan.routen.entries)
            _uid(e.key): [
              for (final p in e.value) [p.t, p.p[0], p.p[1], p.fahrt ? 1 : 0],
            ],
        };

  /// Ein Schritt des Szenarios (Issue #135, wie ausfuehren in demo-server.ts der Web-App)
  void _szSchritt(_J x, int t) {
    final i = _inc, z = sz;
    if (i == null || z == null) return;
    final uid = _uid(x['p'] as String?), r = i.res.firstOrNull;
    String tx(String k) => '${x[k] ?? ''}';
    _P pt(dynamic p) => p is List ? [(p[0] as num).toDouble(), (p[1] as num).toDouble()] : [i.lat ?? _pls[0], i.lon ?? _pls[1]];
    switch (x['art']) {
      case 'annahme':
        if (_part(uid) != null) return;
        _addPart(uid, _szOption[x['option']] ?? 'direct', t);
        if (x['rolle'] != null) _setRole(uid, _szRolle[x['rolle']], t);
        if (x['fahrzeug'] != null) _vehCrew(uid, _szFahrzeug[x['fahrzeug']]);
      case 'rolle':
        _setRole(uid, _szRolle[x['rolle']], t);
      case 'status':
        final p = _part(uid);
        if (p != null) _stSetD(p, tx('status'), uid);
      case 'hochwasser':
        _hwSchritt(i, x, uid, t);
      case 'auftrag':
        _hwAuftrag(i, x);
      case 'pls':
        if (!_plsSpaeter || i.lat != null) return;
        i
          ..lat = z.pls[0]
          ..lon = z.pls[1]
          ..plsAt = t;
        _logev(uid, 'pls', 'setzt den LS (${_f5(z.pls[0])}, ${_f5(z.pls[1])})', t);
      case 'rettling':
        _addRes(uid, x['name'] != null ? tx('name') : 'Unbekannter Rettling', tx('beschreibung'), t);
      case 'fliess':
        i.flow = (x['wert'] as num).toDouble();
        _logev(uid, 'flow', 'setzt die Fliessgeschwindigkeit auf ${i.flow} m/s', t);
      case 'externe':
        final o = pt(x['ort']);
        _addExt(uid, {
          'name': tx('name'),
          'descr': tx('beschreibung'),
          'role_id': x['rolle'] != null ? _szRolle[x['rolle']] : null,
          'abbr': tx('kuerzel'),
          'color': x['farbe'] ?? '#2c3e50',
          'lat': o[0],
          'lon': o[1],
        }, t);
      case 'markierung':
        final pts = ((x['weg'] != null ? z.wege[x['weg']] : x['punkte']) as List? ?? const []).map(pt).toList();
        final kind = x['form'] == 'linie' ? 'line' : (x['form'] == 'bereich' ? 'area' : 'point');
        _addPoi(uid, kind, tx('name'), '${x['farbe'] ?? '#ff9f1c'}', pts, x['symbol'] as String?, t);
      case 'nachricht':
        _addMsg(uid, tx('text'), ts: t, mark: x['markierung'] != null ? pt(x['markierung']) : null);
      case 'fundort':
        if (r != null && r['lat'] == null && r['removed'] == null) _locRes(uid, r, pt(x['ort']), true, t);
      case 'gerettet':
        if (r != null && r['removed'] == null && r['rescued_at'] == null) _rescue(uid, r, true, t);
      case 'notruf':
        _sosAdd(uid, t);
      case 'notruf_quittiert':
        _sosAck(uid, _sosOf(_uid(x['von'] as String?)), t);
      case 'notruf_ende':
        _sosEnd(uid, _sosOf(uid), t);
      case 'fahrzeug':
        _vehCrew(uid, _szFahrzeug[x['fahrzeug']]);
      case 'verladen':
        _vehAt(uid, t);
        _vehSet(_vById(_szFahrzeug[x['fahrzeug']]), x['auf'] != null ? _vById(_szFahrzeug[x['auf']]) : null, null, true, t);
      case 'ende':
        if (!lead && _inc != null) _endInc(uid, t);
    }
  }

  /// Feste Standorte und Messstationen des Szenarios (Issue #135)
  static List<_J> _szPlaces(Szenario z) => [
    for (final (k, x) in (z.d['standorte'] as List? ?? const []).cast<_J>().indexed)
      {
        'id': k + 1, 'plan_id': null, 'cat_id': 1, 'name': x['name'], 'descr': x['beschreibung'] ?? '', 'abbr': x['kuerzel'], 'pic': x['art'] == 'einwasserstelle' ? 'einstieg' : null,
        'color': x['art'] == 'depot' ? '#1d7fd1' : '#2a9d5c', 'lat': (x['ort'][0] as num).toDouble(), 'lon': (x['ort'][1] as num).toDouble(),
        'pts': null, 'line': 0, 'active': 1, 'sort': null,
      },
  ];
  static List<_J> _szHydro(Szenario z) => [
    for (final x in (z.d['stationen'] as List? ?? const []).cast<_J>())
      {
        'id': x['id'], 'name': x['name'], 'water': x['gewaesser'], 'type': x['see'] == true ? 'lake' : 'river', //
        'lat': (x['ort'][0] as num).toDouble(), 'lon': (x['ort'][1] as num).toDouble(), 'flow': x['abfluss'], 'height': x['pegel'], 'level': null,
        'temp': x['temperatur'], 'danger': x['gefahrenstufe'], 'cls': x['einordnung'],
      },
  ];

  /// Konzept des Szenarios im Format von _ccJson
  static _J _szKonzept(_J k) {
    const art = {'posten': 'post', 'punkt': 'point', 'bereich': 'area', 'linie': 'line', 'extern': 'ext', 'nachricht': 'msg'};
    return {
      'name': k['name'],
      'descr': k['beschreibung'],
      'area': k['bereich'],
      'items': [
        for (final (n, x) in (k['elemente'] as List).cast<_J>().indexed)
          {
            'id': n + 1,
            'kind': art[x['art']] ?? 'point',
            'name': x['name'] ?? (x['art'] == 'nachricht' ? 'Nachricht an alle' : ''),
            'sym': x['symbol'],
            'color': x['farbe'],
            'abbr': x['kuerzel'],
            'descr': x['beschreibung'],
            'text': x['text'],
            if (['bereich', 'linie'].contains(x['art'])) 'pts': x['punkte'],
            if (!['bereich', 'linie', 'nachricht'].contains(x['art']) && x['punkte'] != null) ...{'lat': x['punkte'][0][0], 'lon': x['punkte'][0][1]},
            if (x['rolle'] != null) 'role': 4,
            'def_on': x['vorausgewaehlt'] == false ? 0 : 1,
          },
      ],
    };
  }

  static final _gen = <_Step>[
    _Step(15, 101, (d, t) => d._addPart(101, d._mc('direct'), t)),
    _Step(18, 101, (d, t) => d._setRole(101, d._rl(1), t)),
    _Step(25, 102, (d, t) => d._addPart(102, d._mc('base'), t)),
    _Step(28, 102, (d, t) => d._setRole(102, d._rl(2), t)),
    _Step(40, 101, (d, t) => d._addMsg(101, 'Bin unterwegs zur {LS} und übernehme die Einsatzleitung vor Ort.', ts: t)),
    _Step(45, 103, (d, t) => d._addPart(103, d._mc('direct'), t)),
    _Step(48, 103, (d, t) => d._setRole(103, d._rl(2), t)),
    _Step(60, 104, (d, t) => d._addPart(104, d._mc('base'), t)),
    _Step(63, 104, (d, t) => d._setRole(104, d._rl(3), t)),
    _Step(90, 102, (d, t) => d._addMsg(102, 'Boot wird am Stützpunkt vorbereitet, ETA ca. 8 min.', ts: t)),
    _Step(100, 105, (d, t) => d._addPart(105, d._mc('direct'), t)),
    _Step(103, 105, (d, t) => d._setRole(105, d._rl(4), t)),
    _Step(130, 106, (d, t) => d._addPart(106, d._mc('logistics'), t)),
    _Step(220, 101, (d, t) => d._addMsg(101, 'Vor Ort bei der {LS}. Bitte Standort teilen und Suchgebiet gemäss Karte absuchen.', ts: t)),
    _Step(320, 105, (d, t) => d._addMsg(105, 'Posten flussabwärts bezogen.', ts: t)),
    // Fahrzeuge (Issue #177): Boot beim Ziel abgeladen
    _Step(15, 101, (d, t) => d._vehCrew(101, 4)),
    _Step(25, 102, (d, t) => d._vehCrew(102, 1)),
    _Step(300, 102, (d, t) {
      d._vehAt(102, t);
      d._vehSet(d._vById(3), null, null, true, t);
      d._vehCrew(102, 3);
    }),
  ];

  static const _demoAdr = 'Musterdorf, Demoweg 1';

  /// Einsatzort aus einer Anfrage, ohne jede Angabe null
  _J? _ortVon(Object? o) {
    if (o is! Map) return null;
    final p = _fin(o['lat']) && _fin(o['lon']);
    final x = {'adr': '${o['adr'] ?? ''}'.trim(), 'lat': p ? _d(o['lat']) : null, 'lon': p ? _d(o['lon']) : null, 'obj': '${o['obj'] ?? ''}'.trim(), 'zus': '${o['zus'] ?? ''}'.trim()};
    return x.values.every((v) => v == null || v == '') ? null : x;
  }

  /// Bezugspunkt eines eigenen Einsatzes: PLS, sonst PLS eines Rettlings, sonst eigener Standort
  _P? _anchor(_Inc i) {
    if (i.lat != null) return [i.lat!, i.lon!];
    final r = i.res.where((r) => r['pls_lat'] != null).firstOrNull;
    if (r != null) return [_d(r['pls_lat']), _d(r['pls_lon'])];
    final p = _part();
    return p != null && p['lat'] != null ? [_d(p['lat']), _d(p['lon'])] : null;
  }

  // ---------- Statusmeldungen (Issue #306, wie stDemo in demo.js) ----------
  // Simulierte Einsatzkräfte «Unterwegs» zum PLS bis zur Ankunft ihrer Anfahrt, danach «Vor Ort»; der eigene Status folgt dem eigenen Ziel
  // (Radius 300 m, Luftlinie × 1.4 bei 50 km/h), von Hand gemeldete Status bleiben bis zur nächsten Meldung oder einem neuen Ziel.
  static final _stL = [
    ['travel', 'Unterwegs', '#f59e0b', 'travel', 0],
    ['base', 'Am Stützpunkt', '#8b5cf6', 'base', 0],
    ['site', 'Vor Ort', '#16a34a', 'site', 1],
    ['task', 'Im Auftrag', '#2563eb', null, 0],
    ['water', 'Im Wasser', '#0891b2', 'water', 0],
    ['pause', 'Pause', '#6b7280', null, 0],
    ['relieved', 'Abgelöst', '#475569', 'relieved', 0],
    ['nopos', 'Kein Standort', '#9ca3af', 'nopos', 0],
    ['lost', 'Unterwegs / Ziel unbekannt', '#ea580c', 'lost', 0],
  ].map((x) => <String, dynamic>{'code': x[0], 'name': x[1], 'color': x[2], 'sys': x[3], 'avail': x[4], 'pick': x[3] == 'lost' || x[3] == 'nopos' ? 0 : 1}).toList();
  String _stName(String c) => '${_stL.where((x) => x['code'] == c).firstOrNull?['name'] ?? c}';
  _J? _stPls(_Inc i, {bool ls = false}) {
    if (!ls && i.ort?['lat'] != null) return {'k': 'pls', 'name': 'Einsatzort', 'lat': i.ort!['lat'], 'lon': i.ort!['lon']};
    final a = _anchor(i);
    return a == null ? null : {'k': 'pls', 'name': '{LS}', 'lat': a[0], 'lon': a[1]};
  }

  _J _stOne(_Inc i, _J p, int t) {
    final rt = _route(i, p['user_id'] as int), st = p['st'] as String?, man = st != null && !['travel', 'site', 'nopos'].contains(st);
    _J o(String s, num? at, {int auto = 1, num? eta, String? src, _J? tgt}) => {'st': s, 'at': at, 'auto': auto, 'eta': eta, 'eta_src': src, 'tgt': tgt, 'next': null};
    if (p['user_id'] != _meId && rt != null && p['tgt'] == null) {
      // Ankunft: Ende der letzten Fahrt (Szenario), sonst Ende des Wegs
      final arr = i.t0 + (rt.first.length > 3 ? rt.lastWhere((x) => x[3] == 1, orElse: () => rt.first) : rt.last)[0].round();
      if (man) return o(st, p['st_at'] as num?, auto: 0);
      return t < arr ? o('travel', i.t0 + rt.first[0].round(), eta: arr, src: 'line', tgt: _stPls(i)) : o('site', arr);
    }
    if (!p.containsKey('tgt')) p['tgt'] = ['direct', 'base', 'logistics'].contains(p['mode']) ? _stPls(i) : null; // Ziel der Einrückoption (wie stJoin)
    final g = p['tgt'] as _J?, eta = p['eta'] as num?;
    if (man || st == 'nopos' || g == null) return o(st ?? (g != null ? 'travel' : 'site'), (p['st_at'] ?? p['loc_at'] ?? i.t0) as num, auto: p['st_by'] != null ? 0 : 1, eta: eta, src: eta != null ? 'manual' : null, tgt: g);
    if (p['lat'] == null) return o('travel', (p['st_at'] ?? i.t0) as num, eta: eta, src: eta != null ? 'manual' : null, tgt: g);
    final d = _hav(_d(p['lat']), _d(p['lon']), _d(g['lat']), _d(g['lon']));
    if (d <= 300) {
      if (g['k'] != 'pls') {
        p['tgt'] = null;
        _logev(p['user_id'] as int, 'status', '${_uname(p['user_id'] as int)}: Vor Ort (Ziel ${g['name']} erreicht, automatisch)');
      }
      return o('site', p['loc_at'] as num?);
    }
    // eine gemeldete Verspätung geht der gerechneten Zeit vor
    return o('travel', (p['st_at'] ?? i.t0) as num, eta: eta ?? (t + d * 1.4 / (50 / 3.6)).round(), src: eta != null ? 'manual' : 'line', tgt: g);
  }

  // ---------- Führung und Übergabe der Einsatzleitung (SWRescue/SwiftwaterRescue#217, wie demo-server.ts der Web-App) ----------
  static int fueAngebotNach = 20, fueAntwortNach = 8; // Sekunden bis zum Angebot bzw. zur Antwort der simulierten Person (Tests verkürzen sie)

  /// Teilnehmende mit Leitungsrechten; für die eigene Person zählt die Wahl im Demo
  bool _fueKann(_Inc i, int? u) {
    final p = u == null ? null : i.parts.where((p) => p['user_id'] == u).firstOrNull;
    if (p == null || p['left_at'] != null || p['mode'] == 'declined') return false;
    if (u == _meId) return _canManage();
    return i.createdBy == u || (p['role_id'] != null && _role(p['role_id'] as int)['is_lead'] == 1) || _mode(p['mode'] as String?)?['lead_rights'] == 1;
  }

  _J? _fueOffen(_Inc i) => i.fueUeb.where((u) => u['st'] == 'offen').firstOrNull;

  void _fueEnde(_Inc i, _J u, String stand) {
    u['st'] = stand;
    i.fueVer++;
  }

  void _fueSetzen(_Inc i, int u, int t) {
    i.fueId = u;
    i.fueSeit = t;
    i.fueVer++;
    if (i.fueStv == u) i.fueStv = null;
  }

  /// Wie der Server: Die erste Leitung führt von selbst, danach wechselt die Führung nur ausdrücklich
  void _fueNachfuehren(_Inc i, int t) {
    final erste = i.fueVer == 0 ? i.parts.map((p) => p['user_id'] as int).where((u) => _fueKann(i, u)).firstOrNull : null;
    if (erste != null) {
      _fueSetzen(i, erste, t);
      _logev(erste, 'fuehrung', 'Einsatzleitung: ${_uname(erste)}', t);
    }
    if (i.fueStv != null && !_fueKann(i, i.fueStv)) {
      i.fueStv = null;
      i.fueVer++;
    }
    final u = _fueOffen(i);
    if (u != null && !(_fueKann(i, u['from'] as int) && _fueKann(i, u['to'] as int))) _fueEnde(i, u, 'zurueck');
    if (i.fueId != null && !_fueKann(i, i.fueId)) {
      _logev(null, 'fuehrung', 'Niemand führt den Einsatz: ${_uname(i.fueId)} führt nicht mehr', t);
      i.fueId = null;
      i.fueVer++;
    }
  }

  /// Simulation: Die angefragte Person bestätigt nach wenigen Sekunden; einmal bietet die simulierte Leitung mir die Führung an
  void _fueSim(_Inc i, int t) {
    _fueNachfuehren(i, t);
    final u = _fueOffen(i), ich = _part();
    if (u != null) {
      if (u['to'] != _meId && t - (u['at'] as int) >= fueAntwortNach) _fueBestaetigen(i, u, t);
    } else if (i.fueUeb.isEmpty && i.fueId != null && i.fueId != _meId && _fueKann(i, _meId) && t - (ich!['joined_at'] as int) >= fueAngebotNach) {
      _fueAnbieten(i, i.fueId!, _meId, null, const {}, t);
    }
  }

  void _fueAnbieten(_Inc i, int von, int an, String? hinweis, _J geraet, int t) {
    i.fueUeb.add({'id': i.fueUeb.length + 1, 'from': von, 'to': an, 'at': t, 'st': 'offen', 'note': hinweis, 'points': [..._fuePunkte(i, t), ...ueGeraetPunkte(geraet)]});
    i.fueVer++;
    _logev(von, 'fuehrung', 'hat ${_uname(an)} die Einsatzleitung angeboten', t);
  }

  void _fueBestaetigen(_Inc i, _J u, int t) {
    final an = u['to'] as int;
    _fueEnde(i, u, 'bestaetigt');
    _fueSetzen(i, an, t);
    _logev(an, 'fuehrung', 'hat die Leitung von ${_uname(u['from'] as int)} übernommen. Einsatzleitung: ${_uname(an)}', t);
  }

  /// Zusammenfassung nach festen Regeln, soweit das Demo die Angaben kennt
  List<_J> _fuePunkte(_Inc i, int t) {
    String iso(num x) => DateTime.fromMillisecondsSinceEpoch((x * 1000).round()).toUtc().toIso8601String();
    final res = i.res.where((r) => r['removed'] == null).toList(), da = i.parts.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList();
    final weg = da.where((p) => _stOne(i, p, t)['st'] == 'travel').length, gerettet = res.where((r) => r['rescued_at'] != null).length;
    return [
      for (final (k, r) in res.indexed)
        if (r['rescued_at'] == null) uePunkt('lage', 'vermisst', {'nummer': '${k + 1}', 'name': '${r['name'] ?? ''}'}),
      if (gerettet > 0) uePunkt('lage', 'gerettet', {'n': '$gerettet'}),
      if (i.lat != null) uePunkt('lage', 'sichtung', {'zeit': iso(i.plsAt ?? i.alarmAt)}),
      if (i.flow != null) uePunkt('lage', 'fliess', {'ms': '${i.flow}'}),
      for (final x in i.sos.where((x) => x['ended_at'] == null))
        x['ack_by'] == null
            ? uePunkt('risiken', 'notruf', {'name': _uname(x['user_id'] as int), 'zeit': iso(x['at'] as num? ?? t)}, true)
            : uePunkt('risiken', 'notruf_quittiert', {'name': _uname(x['user_id'] as int), 'zeit': iso(x['at'] as num? ?? t), 'von': _uname(x['ack_by'] as int)}, true),
      uePunkt('kraefte', 'vor_ort', {'n': '${da.length - weg}'}),
      if (weg > 0) uePunkt('kraefte', 'unterwegs', {'n': '$weg', 'reagieren': '$weg'}),
    ];
  }

  _J _fueOut(_Inc i) {
    final kann = _canManage(), u = kann ? _fueOffen(i) : null;
    return {
      'id': i.fueId,
      'name': i.fueId == null ? null : _uname(i.fueId),
      'since': i.fueId == null ? null : i.fueSeit,
      'dep': i.fueStv,
      'dep_name': i.fueStv == null ? null : _uname(i.fueStv),
      'ext': i.fueExt,
      'ver': i.fueVer,
      'may': kann && i.fueId != _meId ? 1 : 0,
      'offer': u == null ? null : _fueUeb(u),
      'shift': null,
    };
  }

  _J _fueUeb(_J u) => {'id': u['id'], 'from': u['from'], 'from_name': _uname(u['from'] as int), 'to': u['to'], 'to_name': _uname(u['to'] as int), 'at': u['at']};

  _J _fueRoute(String r, _J b, int t) {
    final i = _needLead('Dazu braucht es Leitungsrechte.');
    _fueNachfuehren(i, t);
    String? text(String k) => '${b[k] ?? ''}'.trim().isEmpty ? null : '${b[k]}'.trim();
    int person(String k) {
      final u = _fin(b[k]) ? _d(b[k]).toInt() : null;
      if (u == _meId || !_fueKann(i, u)) _fail('Diese Person nimmt nicht teil oder hat keine Leitungsrechte.');
      return u!;
    }

    _J uebergabe() => i.fueUeb.where((u) => u['id'] == b['id']).firstOrNull ?? _fail('Diese Übergabe gibt es nicht.', 404);
    void fuehrend() {
      if (i.fueId != _meId) _fail('Das kann nur, wer den Einsatz führt.', 403);
    }

    void fassung() {
      if (b['ver'] != i.fueVer) _fail('Die Einsatzleitung hat sich inzwischen geändert.', 409);
    }

    switch (r) {
      case 'incident/lead/state':
        fuehrend();
        return {
          'at': t,
          'points': _fuePunkte(i, t),
          'people': [
            for (final p in i.parts)
              if (p['user_id'] != _meId && _fueKann(i, p['user_id'] as int))
                {'id': p['user_id'], 'name': _uname(p['user_id'] as int), 'site': _stOne(i, p, t)['st'] == 'travel' ? 0 : 1, 'drives': 0, 'dep': p['user_id'] == i.fueStv ? 1 : 0},
          ],
        };
      case 'incident/lead/get':
        final u = uebergabe();
        return {..._fueUeb(u), 'phone': null, 'note': u['note'], 'points': u['points']};
      case 'incident/lead/offer':
        fuehrend();
        final an = person('to');
        if (_fueOffen(i) != null) _fail('Es ist bereits eine Übergabe offen. Ziehe sie zuerst zurück.', 409);
        fassung();
        _fueAnbieten(i, _meId, an, text('note'), Map<String, dynamic>.from(b['dev'] as Map? ?? const {}), t);
      case 'incident/lead/answer':
        final u = uebergabe();
        if (u['st'] != 'offen') _fail('Diese Übergabe ist nicht mehr offen.', 409);
        if (u[b['action'] == 'withdraw' ? 'from' : 'to'] != _meId) _fail('Diese Übergabe betrifft dich nicht.', 403);
        if (b['action'] == 'accept') {
          _fueBestaetigen(i, u, t);
        } else if (b['action'] == 'decline') {
          _fueEnde(i, u, 'abgelehnt');
          _logev(_meId, 'fuehrung', 'hat die Einsatzleitung abgelehnt${text('reason') == null ? '' : ': ${text('reason')}'}', t);
        } else {
          _fueEnde(i, u, 'zurueck');
          _logev(_meId, 'fuehrung', 'hat die Übergabe der Leitung zurückgezogen', t);
        }
      case 'incident/lead/take':
        final von = i.fueId, stv = i.fueStv == _meId, u = _fueOffen(i);
        if (von == _meId) _fail('Du führst diesen Einsatz bereits.');
        fassung();
        if (von != null && !stv && b['emergency'] != 1) _fail('Der Einsatz wird geführt. Bestätige, dass Leitung und Stellvertretung nicht erreichbar sind.', 409);
        if (u != null) _fueEnde(i, u, 'zurueck');
        if (von != null && !stv) i.fueStv = null;
        _fueSetzen(i, _meId, t);
        final wie = von == null ? 'hat die Leitung übernommen' : (stv ? 'hat als Stellvertretung von ${_uname(von)} übernommen' : 'hat im Notfall von ${_uname(von)} übernommen (Leitung nicht erreichbar)');
        _logev(_meId, 'fuehrung', '$wie. Einsatzleitung: ${_uname(_meId)}', t);
      case 'incident/lead/deputy':
        fuehrend();
        i.fueStv = b['user_id'] == null ? null : person('user_id');
        i.fueVer++;
        _logev(_meId, 'fuehrung', i.fueStv == null ? 'hat die Stellvertretung aufgehoben' : 'hat ${_uname(i.fueStv)} als Stellvertretung benannt', t);
      default: // incident/lead/ext
        final o = text('org'), n = text('name');
        if (o == null && n != null) _fail('Die Organisation der Gesamtleitung fehlt.');
        i.fueExt = o == null ? null : {'org': o, 'name': n};
        i.fueVer++;
        _logev(_meId, 'fuehrung', o == null ? 'hat die externe Gesamtleitung entfernt' : 'hat die externe Gesamtleitung vermerkt: ${[o, ?n].join(', ')}', t);
    }
    return {'ok': true};
  }

  /// Marke der Ansicht «Anfahrt»: die eigene nach dem Gebrauch, die übrigen je Person fest
  _J? _anfMarke(_Inc i, _J p, int t) {
    if (p['left_at'] != null || p['mode'] == 'declined' || _stOne(i, p, t)['st'] != 'travel') return null;
    final u = p['user_id'] as int;
    final m = u == _meId ? (p['anf'] ?? 'ohne') : const ['selbst', 'mitfahrt', 'ohne', 'mitfahrt'][u % 4];
    return {'m': m, 'at': t};
  }

  /// Zustellung der eigenen Nachrichten: nach 3 s zugestellt, nach 10 s gesehen
  _J _anfRcv(_Inc i, int t) => {
        for (final m in i.msgs.where((m) => m['from_user'] == _meId))
          '${m['id']}': [
            for (final p in i.parts.where((p) => p['user_id'] != _meId && p['left_at'] == null && p['mode'] != 'declined'))
              if (m['recipients'] == null || (m['recipients'] as List).contains(p['user_id']))
                () {
                  final c = (m['created'] as num).toInt(), s = t - c >= 10, d = t - c >= 3;
                  return {'id': p['user_id'], 'name': _uname(p['user_id'] as int), 'st': s ? 'gesehen' : (d ? 'zugestellt' : 'offen'), 'd': d ? c + 3 : null, 's': s ? c + 10 : null, 'a': null, 'aa': null};
                }(),
          ],
      };

  _J _stOut(_Inc i, int t) => {
        'list': _stL,
        'p': {for (final x in i.parts.where((x) => x['left_at'] == null && x['mode'] != 'declined')) '${x['user_id']}': _stOne(i, x, t)},
        'r': {'pls': 300, 'post': 100, 'place': 100, 'poi': 100},
        'warn': 0,
      };

  void _stSetD(_J p, String code, int by) {
    p['st'] = code;
    p['st_at'] = _now();
    p['st_by'] = by;
    p['eta'] = null;
    _logev(by, 'status', '${_uname(p['user_id'] as int)}: ${_stName(code)}${by != p['user_id'] ? ' (gesetzt von ${_uname(by)})' : ''}');
  }

  // ---------- Führungsuhr und Pendenzen (SWRescue/SwiftwaterRescue#213, wie demo-server.ts der Web-App) ----------
  /// Im Beispiel läuft die Uhr von Anfang an, im eigenen Einsatz schaltet man sie ein
  void _uhrStart(_Inc i, int t) {
    if (i.uhrDa) return;
    i.uhrDa = true;
    if (i.script == 'bsp') i.uhrNaechster = t + i.uhrAlle * 60;
  }

  _J _cmdOut(_Inc i, int t) {
    _uhrStart(i, t);
    final da = i.parts.where((p) => _da(p)).toList();
    _J person(int u) => {'id': u, 'name': _uname(u), 'st': null};
    _J neu(String art, int ref, String stufe, {num? since, num? due, List<int> wer = const [], _J v = const {}}) =>
        {'id': '$art:$ref', 'kind': art, 'lvl': stufe, 'since': since, 'due': due, 'ref': ref, 'people': wer.map(person).toList(), 'v': v};
    List<int> offen(_J m) => [
          for (final p in da)
            if (p['user_id'] != m['from_user'] && ((m['recipients'] as List?)?.contains(p['user_id']) ?? true))
              if (!i.msgs.any((x) => x['from_user'] == p['user_id'] && (x['id'] as int) > (m['id'] as int))) p['user_id'] as int,
        ];
    return {
      'clock': {'on': i.uhrNaechster == null ? 0 : 1, 'next': i.uhrNaechster, 'every': i.uhrAlle, 'rest': 0, 'n': i.uhrN, 'last': i.uhrLetzter},
      'items': [
        for (final m in i.msgs)
          if (m['ask'] == 1 && (m['created'] as int) <= t - 300)
            if (offen(m) case final l when l.isNotEmpty) neu('antwort', m['id'] as int, 'faellig', since: m['created'] as int, wer: l, v: {'text': m['text']}),
        for (final p in da) ...[
          if (p['user_id'] != _meId)
            if (_stOne(i, p, t) case final o when o['st'] == 'travel' && o['eta'] is num && (o['eta'] as num) <= t - 600)
              neu('eintreffen', p['user_id'] as int, 'faellig', since: o['eta'] as num, due: o['eta'] as num, wer: [p['user_id'] as int], v: {'name': _uname(p['user_id'] as int)}),
          if (_ablStand(i, p, t) case final a? when a['by'] == null && a['st'] != 'pause' && (a['st'] == 'faellig' || a['wish'] != null))
            neu('abloesung', p['user_id'] as int, a['st'] == 'faellig' ? 'dringend' : 'faellig',
                since: (a['st'] == 'faellig' ? a['due'] : a['wish']) as num?, wer: [p['user_id'] as int], v: {'name': _uname(p['user_id'] as int)}),
        ],
        ..._hwPendenzen(i, t),
        if (i.fueId == null) neu('niemand_fuehrt', i.id, 'dringend'),
        for (final n in i.notizen)
          neu('notiz', n['id'] as int, n['due'] != null && (n['due'] as num) <= t ? 'faellig' : 'hinweis', since: n['at'] as num, due: n['due'] as num?, v: {'text': n['text'], 'name': _uname(_meId)}),
      ],
      'fields': [
        for (final f in const ['lage', 'absicht', 'auftraege', 'mittel', 'naechster']) {'id': f, 'name': null},
      ],
    };
  }

  _J _cmdRoute(String r, _J b, int t) {
    final i = _needLead('Dazu braucht es Leitungsrechte.');
    _uhrStart(i, t);
    void termin() {
      if (b['due'] is num && (b['due'] as num) <= t) _fail('Der Termin liegt in der Vergangenheit oder zu weit voraus.');
    }

    switch (r) {
      case 'incident/cmd/clock':
        final min = _fin(b['min']) ? _d(b['min']).toInt() : i.uhrAlle;
        if (b['do'] == 'off') {
          i.uhrNaechster = null;
          _logev(_meId, 'fuehrung', 'hat die Führungsuhr ausgeschaltet', t);
        } else if (b['do'] == 'on') {
          i.uhrAlle = min;
          i.uhrNaechster = t + min * 60;
          _logev(_meId, 'fuehrung', 'hat die Führungsuhr eingeschaltet (alle $min min)', t);
        } else {
          i.uhrNaechster = math.max(i.uhrNaechster ?? _fail('Die Führungsuhr läuft nicht.', 409), t) + min * 60;
        }
      case 'incident/cmd/report':
        final text = [
          for (final f in (b['fields'] as List? ?? const []).whereType<Map>())
            if ('${f['text'] ?? ''}'.trim().isNotEmpty) '${f['name']}: ${'${f['text']}'.trim()}',
        ].join('\n');
        if (text.isEmpty) _fail('Der Lagerapport ist leer.');
        final next = _fin(b['next']) ? _d(b['next']).toInt() : null;
        i.uhrN++;
        i.uhrLetzter = t;
        if (next == 0) {
          i.uhrNaechster = null;
        } else if (next != null || i.uhrNaechster != null) {
          i.uhrNaechster = t + (next ?? i.uhrAlle) * 60;
        }
        _logev(_meId, 'lagerapport', 'Lagerapport ${i.uhrN}\n$text', t);
        if (b['all'] == 1) _addMsg(_meId, '${'${b['title'] ?? ''}'.replaceAll('{nummer}', '${i.uhrN}')}\n$text');
      case 'incident/cmd/note':
        final text = '${b['text'] ?? ''}'.trim();
        if (text.isEmpty || text.length > 500) _fail('Schreibe einen Text mit höchstens 500 Zeichen.');
        termin();
        i.notizen.add({'id': _seqMsg++, 'text': text, 'at': t, 'due': b['due']});
      case 'incident/cmd/note/set':
        final n = i.notizen.where((x) => x['id'] == b['id']).firstOrNull ?? _fail('Diese Pendenz gibt es nicht mehr.', 404);
        if (b['done'] == 1) {
          i.notizen.remove(n);
        } else {
          termin();
          n['due'] = b['due'];
        }
      default:
        _fail('Unbekannt', 404);
    }
    return {'ok': true};
  }

  // ---------- Ablösungsplanung (SWRescue/SwiftwaterRescue#216, wie demo-server.ts der Web-App) ----------
  static const _ablMin = 120; // Richtwert der Demo für jede Spezialrolle; jede Pause gilt als Erholung

  bool _da(_J? p) => p != null && p['left_at'] == null && p['mode'] != 'declined';
  bool _rolleLeitet(_J p) => p['role_id'] != null && _role(p['role_id'] as int)['is_lead'] == 1;
  bool _leitet(_Inc i, _J p) =>
      _rolleLeitet(p) || i.createdBy == p['user_id'] || _mode(p['mode'] as String?)?['lead_rights'] == 1 || (p['user_id'] == _meId && lead);

  /// Führung am Posten: Spezialrolle mit Leitungsrechten oder Leitung ohne Spezialrolle
  bool _ablPosten(_Inc i, _J p) => p['role_id'] != null ? _rolleLeitet(p) : _leitet(i, p);

  _J? _ablStand(_Inc i, _J p, int t) {
    final o = _stOne(i, p, t), st = o['st'], pause = st == 'pause' || st == 'relieved', rolle = p['role_id'] != null;
    if (pause) {
      p['abl_seit'] = null;
      p['abl_pause'] = 1;
    } else if (const ['site', 'task', 'water'].contains(st)) {
      p['abl_seit'] ??= p['abl_pause'] == 1 ? t : o['at'] ?? t; // nach einer Pause beginnt der Dienst neu
    }
    final seit = p['abl_seit'] as num?, due = rolle && seit != null ? seit + _ablMin * 60 : null;
    final d = _part(p['abl_durch'] as int? ?? -1), durch = _da(d) ? d : null;
    if (due == null && !(pause && rolle) && p['abl_wunsch'] == null && durch == null) return null;
    final eta = durch == null ? null : _stOne(i, durch, t)['eta'] as num?;
    return {
      'st': pause && rolle ? 'pause' : (due == null ? null : (due <= t ? 'faellig' : (due - t <= 1800 ? 'bald' : 'ok'))),
      'since': seit,
      'due': due,
      'pause': pause ? o['at'] : null,
      'wish': p['abl_wunsch'],
      'by': durch?['user_id'],
      'by_name': durch == null ? null : _uname(durch['user_id'] as int),
      'by_eta': eta,
      'ok': durch == null || (eta != null && due == null) ? null : eta == null || eta <= due!,
      'tasks': 0,
      'over': 0,
      'shift_to': null,
    };
  }

  /// Vorschläge: freie Teilnehmende vor Ort oder unterwegs, die nicht leiten und nicht selbst bald fällig sind
  _J _ablVorschlaege(_Inc i, _J von, int t) => {
    'lead': _ablPosten(i, von) ? 1 : 0,
    'skills': <String>[],
    'people': [
      if (!_ablPosten(i, von))
        for (final p in i.parts.where((p) => p != von && _da(p) && !_leitet(i, p)))
          if (const ['site', 'travel'].contains(_stOne(i, p, t)['st']) && !const ['bald', 'faellig'].contains(_ablStand(i, p, t)?['st']))
            {
              'id': p['user_id'],
              'name': _uname(p['user_id'] as int),
              'why': p['role_id'] == von['role_id'] ? 'rolle' : 'faehigkeit',
              'eta': _stOne(i, p, t)['eta'],
              'ok': _stOne(i, p, t)['eta'] == null ? true : null,
            },
    ],
    'invite': <_J>[
      if (!_ablPosten(i, von))
        for (final e in _reserve.entries) {'id': e.key, 'name': e.value, 'invited': i.nachgeboten.contains(e.key) ? 1 : 0, 'shift_to': null},
    ],
    'single': 1,
    'avail': <_J>[
      if (!_ablPosten(i, von))
        for (final h in const [2, 4, 8]) {'h': h, 'n': h < 8 ? _reserve.length : 1},
    ],
  };

  void _ablLoeschen(_J p) => p['abl_wunsch'] = p['abl_durch'] = null;

  _J? _stTgtD(_Inc i, _J b) {
    final k = '${b['kind'] ?? ''}';
    if (k == 'none') return null;
    if (k == 'ls') return _stPls(i, ls: true) ?? _fail('Der Einsatz hat keine {LS}');
    if (k == 'pls' || k == 'cc') return _stPls(i) ?? _fail('Der Einsatz hat keine {LS}');
    if (k == 'poi') {
      final q = i.pois.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Markierung nicht gefunden');
      final c = q['pts'] is List && (q['pts'] as List).isNotEmpty ? (q['pts'] as List).first as List : _fail('Markierung ohne Ort');
      return {'k': k, 'name': '${q['name'] ?? ''}'.isEmpty ? 'Markierung' : '${q['name']}', 'lat': _d(c[0]), 'lon': _d(c[1])};
    }
    if (k == 'place') {
      final q = _ps.where((x) => '${x['id']}' == '${b['id']}').firstOrNull ?? _fail('Fester Standort nicht gefunden');
      return {'k': k, 'name': q['name'], 'lat': _d(q['lat']), 'lon': _d(q['lon'])};
    }
    if (k == 'pt') {
      if (!_fin(b['lat']) || !_fin(b['lon'])) _fail('Punkt fehlt');
      final n = '${b['name'] ?? ''}';
      return {'k': k, 'name': n.isEmpty ? 'Kartenpunkt' : (n.length > 80 ? n.substring(0, 80) : n), 'lat': _d(b['lat']), 'lon': _d(b['lon'])};
    }
    _fail('Unbekannte Zielart');
  }

  List<List<double>>? _route(_Inc i, int uid) {
    if (i.script == 'bsp') return _bspRoute[uid];
    if (i.script == _skriptErnstfall) return null; // Standorte kommen aus dem Dienst
    final g = _genRoute[uid];
    if (g == null) return null;
    if (!i.homes.containsKey(uid)) {
      final a = _anchor(i);
      if (a == null) return null;
      final f = g[1] as List, to = g[2] as List;
      i.homes[uid] = [_off(a, f[0] as num, f[1] as num), _off(a, to[0] as num, to[1] as num)];
    }
    final h = i.homes[uid]!, a = h[0], z = h[1], t0 = (g[0] as int).toDouble(), t3 = (g[3] as int).toDouble();
    // Wie auf einem Strassenraster: zuerst nordsüdlich, dann ostwestlich, rund 80 m vor dem Ziel parkieren, Rest zu Fuss (Issue #134)
    final c = <double>[z[0], a[1]], dc = _hav(a[0], a[1], c[0], c[1]), dz = _hav(c[0], c[1], z[0], z[1]);
    if (dc + dz < 300) {
      return [
        [t0, a[0], a[1]],
        [t3, z[0], z[1]],
      ];
    }
    final f = dz > 120 ? 80 / dz : 0.0, p = <double>[z[0] + (c[0] - z[0]) * f, z[1] + (c[1] - z[1]) * f];
    final tp = f > 0 ? math.max(t0 + 1, t3 - 57) : t3, tc = t0 + (tp - t0) * dc / math.max(1, dc + dz - (f > 0 ? 80 : 0));
    return [
      [t0, a[0], a[1]],
      [tc, c[0], c[1]],
      [tp, p[0], p[1]],
      [t3, z[0], z[1]],
    ];
  }

  _P? _posAt(List<List<double>>? r, num t) {
    if (r == null || r.isEmpty) return null;
    if (t <= r[0][0]) return [r[0][1], r[0][2]];
    for (var j = 1; j < r.length; j++) {
      if (t <= r[j][0]) {
        final a = r[j - 1], b = r[j], f = (t - a[0]) / math.max(1, b[0] - a[0]);
        return [a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f];
      }
    }
    return [r.last[1], r.last[2]];
  }

  /// Simulation bis t: fällige Schritte einmal ausführen (auch rückwirkend), Standorte nachführen, Antworten senden
  void _simRun(int t, {bool init = false}) {
    final i = _inc;
    if (i == null || i.endedAt != null) return;
    if (!sim && !init) return;
    // eigener Notruf: die simulierte Einsatzleitung quittiert nach 15 s (Issue #240)
    for (final x in i.sos) {
      final at = x['sim_ack'];
      if (at is int && t >= at && x['ack_by'] == null && x['ended_at'] == null) {
        x.remove('sim_ack');
        _sosAck(101, x, t);
        _addMsg(101, 'Notruf von ${_uname(x['user_id'] as int)} gesehen, wir kommen.', ts: t);
      }
    }
    _rzSim(i, t);
    final steps = i.script == 'bsp' ? _bsp : (i.script == _skriptErnstfall ? const <_Step>[] : _gen), rel = t - i.t0;
    for (var k = 0; k < steps.length; k++) {
      final s = steps[k];
      if (i.done.contains(k) || rel < s.at) continue;
      i.done.add(k);
      if (_part(s.uid)?['kicked'] == 1) continue;
      s.fn(this, i.t0 + s.at);
      if (_inc == null) return;
    }
    for (final p in i.parts) {
      final u = p['user_id'] as int;
      if (u == _meId || p['left_at'] != null || p['mode'] == 'declined' || _mode(p['mode'] as String?)?['share_location'] == 0) continue;
      final ll = _posAt(_route(i, u), rel);
      if (ll == null) continue;
      final q = _off(ll, math.sin(t / 23 + u) * 4, math.cos(t / 31 + u) * 4);
      p['lat'] = double.parse(q[0].toStringAsFixed(7));
      p['lon'] = double.parse(q[1].toStringAsFixed(7));
      p['loc_at'] = t;
    }
    _vehSim(i, t);
    _reply.removeWhere((r) {
      if ((r['at'] as int) > t) return false;
      if (_inc != null && _active(r['uid'] as int)) _addMsg(r['uid'] as int, '${r['text']}', ts: r['at'] as int, to: [_meId]);
      return true;
    });
  }

  // ---------- Fahrzeuge (Issue #177, wie vehState/vehLinkSet/vehRoom im Server und vehOut in web/demo.js) ----------
  // Fiktive Fahrzeuge mit Beacons beim Stützpunkt bzw. beim ersten festen Standort der Organisation. Die Simulation setzt Einsatzkräfte in Fahrzeuge
  // (veh_id; echt erkennt das die App über die Beacons); ein Fahrzeug mit Besatzung fährt mit ihr, verladene Fahrzeuge mit dem Träger.
  static const _vKinds = <_J>[
    {
      'id': 1,
      'name': 'Zug-/Personenfahrzeug',
      'sym': '🚐',
      'persons': 1,
      'water': 0,
      'carries': {'2': 1},
      'carry_max': null,
    },
    {
      'id': 2,
      'name': 'Anhänger',
      'sym': '⛓',
      'persons': 0,
      'water': 0,
      'carries': {'3': 1},
      'carry_max': null,
    },
    {'id': 3, 'name': 'Boot', 'sym': '⛵', 'persons': 1, 'water': 1, 'carries': <String, dynamic>{}, 'carry_max': null},
  ];
  List<_J>? _veh;
  List<_J> get _vs => _veh ??= _vehFresh();
  List<_J> _vehFresh() {
    final f = _ps.where((p) => p['active'] != 0 && p['plan_id'] == null && _fin(p['lat']) && _fin(p['lon'])).firstOrNull;
    final _P h = f != null ? [_d(f['lat']), _d(f['lon'])] : [_sp[0], _sp[1]];
    final t = _now() - 3600;
    _J v(int id, int k, String name, String abbr, String color, String descr, int? c, num e, num n) {
      final q = _off(h, e, n);
      return {
        'id': id, 'kind_id': k, 'name': name, 'descr': descr, 'abbr': abbr, 'color': color, //
        'lat': double.parse(q[0].toStringAsFixed(7)), 'lon': double.parse(q[1].toStringAsFixed(7)), 'acc': 15.0, 'seen_at': t, 'inc': 0, 'carrier_id': c, 'carrier_manual': 0,
      };
    }

    return [
      v(1, 1, 'Bus 1', 'B1', '#1d7fd1', 'Mannschaftsbus mit Anhängerkupplung (Demo)', null, 10, 8),
      v(2, 2, 'Anhänger 1', 'A1', '#1d7fd1', 'Bootsanhänger (Demo)', 1, 10, 8),
      v(3, 3, 'Boot 1', 'RB1', '#1d7fd1', 'Rettungsboot (Demo)', 2, 10, 8),
      v(4, 1, 'Kommandofahrzeug', 'KDO', '#d62828', 'Fahrzeug der Einsatzleitung (Demo)', null, -12, -6),
    ];
  }

  _J? _vById(int? id) => id == null ? null : _vs.where((v) => v['id'] == id).firstOrNull;
  _J _vKind(_J v) => _vKinds.firstWhere((k) => k['id'] == v['kind_id'], orElse: () => _vKinds.first);
  Map<String, dynamic> _vCap(_J v) => Map<String, dynamic>.from(_vKind(v)['carries'] as Map);
  _J _vRoot(_J v) {
    var r = v;
    for (var n = 0; n < 20 && r['carrier_id'] != null && _vById(r['carrier_id'] as int) != null; n++) {
      r = _vById(r['carrier_id'] as int)!;
    }
    return r;
  }

  List<_J> _vTree(_J v) {
    final o = [v];
    for (var k = 0; k < o.length && k < 50; k++) {
      for (final x in _vs) {
        if (x['carrier_id'] == o[k]['id'] && !o.contains(x)) o.add(x);
      }
    }
    return o;
  }

  /// freie Plätze für die Art kid auf c: -1 = nimmt sie nicht auf; die Gesamtzahl (carry_max) begrenzt über alle Arten
  int _vRoom(_J c, int kid, int ex) {
    final cap = _vCap(c);
    if (!cap.containsKey('$kid')) return -1;
    final on = _vs.where((x) => x['carrier_id'] == c['id'] && x['id'] != ex).toList(), m = cap['$kid'], t = _vKind(c)['carry_max'];
    final r = m == null ? 1 << 30 : (m as int) - on.where((x) => x['kind_id'] == kid).length;
    return t == null ? r : math.min(r, (t as int) - on.length);
  }

  void _vMove(_J v, _P ll, int t, _Inc? i) {
    for (final x in _vTree(_vRoot(v))) {
      if (i != null && x['inc'] != 1) {
        x['inc'] = 1;
        _logev(null, 'veh', '«${x['name']}» gesehen (${_f5(ll[0])}, ${_f5(ll[1])})', t);
      }
      x['lat'] = double.parse(ll[0].toStringAsFixed(7));
      x['lon'] = double.parse(ll[1].toStringAsFixed(7));
      x['acc'] = 10.0;
      x['seen_at'] = t;
    }
  }

  /// Verbund setzen bzw. lösen (c null), Texte wie vehLinkText im Server
  void _vehSet(_J? v, _J? c, int? uid, bool auto, int t) {
    if (v == null || v['carrier_id'] == c?['id']) return;
    final old = _vById(v['carrier_id'] as int?), a = '«${v['name']}»';
    bool hang(_J x) => _vKind(x)['persons'] == 1;
    v['carrier_id'] = c?['id'];
    v['carrier_manual'] = c != null && !auto ? 1 : 0;
    if (c != null) {
      for (final x in _vTree(v)) {
        x['lat'] = c['lat'];
        x['lon'] = c['lon'];
        x['seen_at'] = c['seen_at'];
      }
      for (final p in _inc?.parts ?? const <_J>[]) {
        if (p['veh_id'] == v['id']) p['veh_id'] = null;
      }
    }
    if (_inc == null) return;
    final by = auto ? null : uid;
    if (old != null) {
      _logev(
        by,
        'veh',
        auto ? '$a von «${old['name']}» ${hang(old) ? 'abgehängt' : 'abgeladen'} (automatisch)' : (hang(old) ? 'hängt $a von «${old['name']}» ab' : 'lädt $a von «${old['name']}» ab'),
        t,
      );
    }
    if (c != null) {
      _logev(
        by,
        'veh',
        auto ? '$a ${hang(c) ? 'an' : 'auf'} «${c['name']}» ${hang(c) ? 'angehängt' : 'verladen'} (automatisch)' : (hang(c) ? 'hängt $a an «${c['name']}» an' : 'verlädt $a auf «${c['name']}»'),
        t,
      );
    }
  }

  void _vehCrew(int uid, int? vid) => _part(uid)?['veh_id'] = vid;

  /// Fahrzeug der Person an den Ort der Person zum Zeitpunkt t (Schritte laufen auch rückwirkend, z. B. nach einer Pause)
  void _vehAt(int uid, int t) {
    final i = _inc, p = _part(uid), v = _vById(p?['veh_id'] as int?);
    if (i == null || v == null || v['carrier_id'] != null) return;
    final ll = _posAt(_route(i, uid), t - i.t0);
    if (ll != null) _vMove(v, ll, t, i);
  }

  /// Fahrzeuge mit Besatzung fahren mit ihr (Kette beim obersten Fahrzeug)
  void _vehSim(_Inc i, int t) {
    if (_featOf(_kindOf(i))['veh'] != 1) return;
    for (final p in i.parts) {
      if (p['veh_id'] == null || p['left_at'] != null || p['mode'] == 'declined' || p['lat'] == null) continue;
      final v = _vById(p['veh_id'] as int);
      if (v != null && v['carrier_id'] == null) _vMove(v, [_d(p['lat']), _d(p['lon'])], t, i);
    }
  }

  _J _vehOut(_Inc? i) {
    final l = _vs;
    return {
      'kinds': _vKinds,
      'list': l.map((v) {
        final room = {
          for (final e in _vCap(v).entries) e.key: {'n': l.where((x) => x['carrier_id'] == v['id'] && '${x['kind_id']}' == e.key).length, 'max': e.value},
        };
        return {
          ...v,
          'inc': i != null && v['inc'] == 1 ? 1 : 0,
          'room': room,
          'room_all': {'n': l.where((x) => x['carrier_id'] == v['id']).length, 'max': _vKind(v)['carry_max']},
          'crew': i == null ? <int>[] : i.parts.where((p) => p['veh_id'] == v['id'] && p['left_at'] == null && p['mode'] != 'declined').map((p) => p['user_id'] as int).toList(),
        };
      }).toList(),
      'hints': [],
      'stale_min': 30,
      'can_link': i != null && (_active() || _canManage()) ? 1 : 0,
    };
  }

  /// Rega-Helikopter über dem Suchgebiet (Beispieldaten) bzw. über dem Bezugspunkt (eigener Einsatz)
  List<_J> _heli(int t) {
    final i = _inc;
    if (i == null || i.air == 0) return [];
    final h = i.script == 'bsp' ? sz?.d['helikopter'] as _J? : null;
    final c = h != null ? [(h['um'][0] as num).toDouble(), (h['um'][1] as num).toDouble()] : _anchor(i),
        from = h != null ? (h['ab'] as num).toInt() : 150,
        to = h != null ? (h['bis'] as num).toInt() : 480,
        rel = t - i.t0;
    if (c == null || rel < from - 60 || rel > to + 80) return [];
    (List<double>, double, int) at(int x) {
      final r = x - i.t0;
      List<double> ll;
      double trk;
      double alt;
      if (r < from) {
        final f = (r - from + 60) / 60;
        ll = _off(c, 6000 * (1 - f) + 600, 9000 * (1 - f));
        trk = 214;
        alt = 2600 - 1000 * f;
      } else if (r <= to) {
        final w = (r - from) / 90 * 2 * math.pi;
        ll = _off(c, 600 * math.cos(w), 600 * math.sin(w));
        trk = (360 - w * 180 / math.pi) % 360;
        alt = 1600;
      } else {
        final f = (r - to) / 80;
        ll = _off(c, 600 + 9000 * f, 6000 * f);
        trk = 56;
        alt = 1600 + 1500 * f;
      }
      return (ll, (trk + 360) % 360, alt.round());
    }

    final (ll, trk, alt) = at(t);
    final pl = i.lat != null ? _hav(i.lat!, i.lon!, ll[0], ll[1]) : null;
    return [
      {
        'hex': '4b0d3e',
        'cs': 'RGA3',
        'reg': 'HB-ZRD',
        'type': 'EC45',
        'desc': 'Airbus H145 (Demo)',
        'cat': 'A7',
        'lat': ll[0],
        'lon': ll[1],
        'alt': alt,
        'gnd': 0,
        'gs': rel >= from && rel <= to ? 60 : 110,
        'trk': trk,
        'vr': 0,
        'at': t,
        'rescue': 'Rega',
        'pls_m': pl?.round(),
        'near': null,
        'trail': [60, 45, 30, 15].map((d) => t - d).where((x) => x - i.t0 >= from - 60).map((x) {
          final (q, _, h) = at(x);
          return [x, double.parse(q[0].toStringAsFixed(6)), double.parse(q[1].toStringAsFixed(6)), h];
        }).toList(),
      },
    ];
  }

  // ---------- Antworten ----------
  _J? _absNow() {
    final t = _now();
    return abs.where((a) => a['removed'] == 0 && (a['from_at'] as int) <= t && (a['until_at'] == null || (a['until_at'] as int) > t)).firstOrNull;
  }

  /// eigene Kartenknöpfe je Gerätetyp, bis das Demo endet
  final _J _knoepfe = {};

  _J _meOut() => {
    ..._me,
    'must_change': 0,
    'uroles': [
      {
        'id': 3,
        'name': 'Einsatzkraft (Demo)',
        'sys': null,
        'perms': ['inc_start', 'ex_start'],
      },
    ],
    'is_admin': 0,
    'perms': ['inc_start', 'ex_start', if (lead) 'inc_lead'],
    'coord_default': sz?.ausland == true ? 'wgs84' : 'lv95', // im Ausland ohne Schweizer Koordinaten (Issue #135)
    'speed_default': 'ms',
    'rd_speeds': [10, 20, 30],
    'kinds': _ks,
    'knoepfe': {
      'vorgaben': {
        for (final k in _ks) '${k['id']}': ['markierungen', 'fotos'],
      },
      ..._knoepfe,
    },
    'nav_apps': ['google', 'apple', 'waze', 'geo'],
    'nav_default': 'google',
    'symbols': _sy,
    'sym_free': 1,
    'sym_sets': {'sz': 'Taktische Symbole', 'sw': 'Swiftwater'},
    if (org != null) ...Map<String, dynamic>.from(org!['cfg'] as Map),
    'features': _featAll,
    'my_runs': 'off',
    'groups': [_groups.first],
    'absent': _absNow(),
    'ai': null,
    'org': '${org?['name'] ?? ''}'.isNotEmpty ? 'Demo-Modus · ${org!['name']}' : 'Demo-Modus',
    'session': 0,
    'demo': mode,
  };

  List<_J> _sources(_Inc i, List<_J> res) {
    final ip = i.lat != null ? <String, dynamic>{'lat': i.lat, 'lon': i.lon, 'at': i.plsAt ?? i.alarmAt, 'own': 0} : null;
    if (res.isEmpty) {
      return ip != null
          ? [
              {...ip, 'names': <String>[]},
            ]
          : [];
    }
    final o = <String, _J>{};
    for (final r in res) {
      if (r['rescued_at'] != null || r['lat'] != null) continue;
      final p = r['pls_lat'] != null ? <String, dynamic>{'lat': r['pls_lat'], 'lon': r['pls_lon'], 'at': r['pls_at'], 'own': 1} : ip;
      if (p == null) continue;
      (o['${p['lat']},${p['lon']},${p['at']}'] ??= {...p, 'names': <String>[]})['names'].add(r['name']);
    }
    return o.values.toList();
  }

  List<_J> _logRows(_Inc i) {
    final rows = i.log
        .where((l) => l['kind'] != 'message')
        .map((l) => <String, dynamic>{'id': l['id'], 'ts': l['ts'], 'kind': l['kind'], 'text': l['text'], 'name': l['uid'] == null ? null : _uname(l['uid'] as int)})
        .toList();
    for (final m in i.msgs) {
      final rc = m['recipients'] as List<int>?, to = rc != null ? rc.map(_uname).join(', ') : 'alle';
      rows.add({
        'id': 1000000000 + (m['id'] as int),
        'ts': m['created'],
        'kind': 'message',
        'name': _uname(m['from_user'] as int),
        'text':
            'Nachricht an $to: ${m['text']}${m['lat'] != null ? ' · Standort ${_f5(m['lat'] as num)}, ${_f5(m['lon'] as num)}' : ''}'
            '${m['mark_lat'] != null ? ' · Kartenmarkierung ${_f5(m['mark_lat'] as num)}, ${_f5(m['mark_lon'] as num)}${m['mark'] == 1 ? '' : ' (entfernt)'}' : ''}',
      });
    }
    rows.sort((a, b) => (b['ts'] as int) != (a['ts'] as int) ? (b['ts'] as int) - (a['ts'] as int) : (b['id'] as int) - (a['id'] as int));
    return rows.take(1000).toList();
  }

  /// Warnung bei steigendem Pegel oder Abfluss (Issue #246): im Demo nur die überwachten Stationen, ohne Warnungen und Schwallbetriebe (die Messreihe führt der Server)
  _J _hydroRise(_Inc i) {
    final h = _hydroInc(i);
    return {
      'on': 1,
      'warn': <_J>[],
      'st': h.map((x) => {'id': x['station'], 'name': '${(x['water'] ?? '') != '' ? '${x['water']}, ' : ''}${x['name']}', 'up': 0}).toList(),
      'at': h.isEmpty ? null : DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'surge': <_J>[],
    };
  }

  List<_J> _hydroInc(_Inc i) {
    if (i.lat == null && !i.res.any((r) => r['pls_lat'] != null)) return [];
    final a = _anchor(i) ?? _pls, t = i.alarmAt + 30, bsp = i.script != 'gen';
    // Vorgaben der Organisation: wie der Server die nächsten Stationen mit Messwerten im Umkreis (15 km, höchstens 3, ohne Seen)
    final hs = org != null
        ? (_hy
                  .where((h) => h['type'] != 'lake' && (h['flow'] != null || h['height'] != null || h['level'] != null))
                  .map((h) => (_hav(a[0], a[1], _d(h['lat']), _d(h['lon'])), h))
                  .where((x) => x.$1 <= 15000)
                  .toList()
                ..sort((x, y) => x.$1.compareTo(y.$1)))
              .take(3)
              .map((x) => x.$2)
        : _hy.take(bsp ? 2 : 1);
    return hs.map((h) {
      final d = _hav(a[0], a[1], _d(h['lat']), _d(h['lon'])).round();
      return <String, dynamic>{
        'phase': 'start',
        'ts': t,
        'station': h['id'],
        'name': h['name'],
        'water': h['water'],
        'lat': h['lat'],
        'lon': h['lon'],
        'dist': bsp || org != null ? d : null,
        'at': t - 300,
        'danger': h['danger'],
        'v': {'flow': h['flow'], 'height': h['height'], 'level': h['level'], 'temp': h['temp'], 'danger': h['danger']},
      };
    }).toList();
  }

  _J? _ta; // persönlicher Testalarm (Issue #218)
  static const _taTxt = {'crit': 'Kritisch', 'high': 'Hoch', 'normal': 'Normal', 'low': 'Leise'};
  _J? _taDue() {
    final t = _ta, n = _now();
    if (t == null || (t['at'] as int) > n || n - (t['at'] as int) > 300) return null;
    return {...t, 't': 'TESTALARM', 'b': 'Persönlicher Testalarm, Stufe «${_taTxt[t['lvl']]}». Kein Einsatz, einfach quittieren.', 'tag': 't:${t['id']}'};
  }

  _J _state(Map<String, String> q) {
    final t = _now();
    _simBeide(t);
    final i = _inc;
    if (i == null) {
      return {
        'incident': null,
        'fb_open': 0,
        'chk_open': 0,
        'air_home': 0,
        'my_abs': _absNow(),
        'blocked': 0,
        'last_ended': _last,
        'places': _orteOut(),
        'place_cats': _pc,
        'place_codes': _codes,
        'kinds': _ks,
        'features': _featAll,
        'ex_plans': [],
        'ex_sched': [], // Übungsplan (Issue #169): im Demo keine vorbereiteten Übungen
        'veh': _ks.any((k) => _featOf(k)['veh'] == 1) ? _vehOut(null) : null,
        ..._mapsOut,
        ..._placeOut,
        'now': t,
      };
    }
    sim ? _fueSim(i, t) : _fueNachfuehren(i, t);
    final k = _kindOf(i), since = int.tryParse(q['since'] ?? '') ?? 0, mgr = _canManage(), act = _active();
    _swRec(i, t);
    final res = i.res.where((r) => r['removed'] == null).map((r) {
      final o = Map<String, dynamic>.from(r)..remove('removed');
      o['loc_name'] = r['loc_by'] != null ? _uname(r['loc_by'] as int) : null;
      o['rescued_name'] = r['rescued_by'] != null ? _uname(r['rescued_by'] as int) : null;
      return o;
    }).toList();
    final lvl = k['mode_up'] == 1 && _me['exercise_mode'] == 1 ? 'crit' : k['alarm'], canRead = act || mgr;
    _J msgOut(_J m) => {
      'id': m['id'],
      'from_user': m['from_user'],
      'text': m['text'],
      'created': m['created'],
      'recipients': m['recipients'],
      'lat': m['lat'],
      'lon': m['lon'],
      'mark_lat': m['mark_lat'],
      'mark_lon': m['mark_lon'],
      'from_name': _uname(m['from_user'] as int),
    };
    final itpl = <String, _J>{};
    for (final e in i.ext.reversed.where((e) => e['manual'] == 1)) {
      itpl.putIfAbsent('${e['name']}'.toLowerCase(), () => {'name': e['name'], 'descr': e['descr'], 'role_id': e['role_id'], 'abbr': e['abbr'], 'color': e['color']});
    }
    _ccCheck(i, res);
    return {
      'cc': _ccOut(i),
      'incident': {
        'id': i.id,
        'message': i.message,
        'lat': i.lat,
        'lon': i.lon,
        'ort': i.ort,
        'alarm_at': i.alarmAt,
        'ended_at': null,
        'dienst': i.script == _skriptErnstfall ? _dienstInc?.id : null,
        'flow_ms': i.flow,
        'created_by': i.createdBy,
        'is_exercise': 0,
        'record': i.record,
        'recorded': i.recorded,
        'public_anon': 1,
        'pls_at': i.plsAt ?? i.alarmAt,
        'plan_id': null,
        'public_log': 1,
        'rp_anon': null,
        'log_anon': 0,
        'air': i.air,
        'view_anon': 0,
        'txt_anon': 0,
        'part_anon': 0,
        'kind_id': k['id'],
        'open_join': i.openJoin,
        'stop_on': i.stopOn,
        'stop_off': i.stopOff,
        'kind_name': k['name'],
        'kind_color': k['color'],
        'kind': k,
        'public': 0,
        'aufgebot': null,
      },
      'pois': i.pois.where((p) => p['removed'] == null).map((p) {
        final s = _sym(p['sym'] as String?);
        return <String, dynamic>{
          'id': p['id'],
          'kind': p['kind'],
          'name': p['name'],
          'color': p['color'],
          'pts': p['pts'],
          'sym': p['sym'],
          'created_by': p['created_by'],
          'created': p['created'],
          'by_name': _uname(p['created_by'] as int),
          'cc_id': p['cc_id'],
          'cc_role': p['cc_role'],
          if (s != null) 'sym_name': s['name'],
          if (s != null) 'sym_foot': s['foot'],
        };
      }).toList(),
      'rescuees': res,
      'externals': i.ext
          .where((e) => e['removed'] == null)
          .map(
            (e) => Map<String, dynamic>.from(e)
              ..remove('removed')
              ..remove('manual')
              ..['by_name'] = _uname(e['created_by'] as int),
          )
          .toList(),
      'places': _orteOut(),
      'place_cats': _pc,
      'place_codes': _codes,
      ..._placeOut,
      'stops': _stops(i),
      'ext_templates': mgr ? _ext : [],
      'ext_inc_templates': mgr ? itpl.values.toList() : [],
      'sources': _sources(i, res),
      'participants': i.parts.map((p) {
        final u = p['user_id'] as int;
        return {
          'user_id': u,
          'mode': p['mode'],
          'role_id': p['role_id'],
          'lat': p['lat'],
          'lon': p['lon'],
          'loc_at': p['loc_at'],
          'left_at': p['left_at'],
          'name': _uname(u),
          'photo': u == _meId ? _me['photo'] : null,
          'groups': u == _meId ? [1] : (_groupsOf[u] ?? const []),
          if (_featOf(_kindOf(i))['veh'] == 1 && _featOf(_kindOf(i))['vehp'] == 1) 'veh_id': p['veh_id'],
          if (mgr) 'anf': ?_anfMarke(i, p, t),
          if (_featOf(k)['relief'] == 1) ...{
            'lp': _ablPosten(i, p) ? 1 : 0,
            'rl': _rolleLeitet(p) ? 1 : 0,
            if (_da(p) && (mgr || u == _meId)) 'abl': ?_ablStand(i, p, t),
          },
        };
      }).toList(),
      'groups': _groups,
      'marks': [],
      'messages': canRead ? i.msgs.where((m) => (m['id'] as int) > since).map(msgOut).toList() : [],
      'msg_marks': canRead
          ? i.msgs
                .where((m) => m['mark'] == 1)
                .map(
                  (m) => {
                    'id': m['id'],
                    'from_user': m['from_user'],
                    'text': m['text'],
                    'created': m['created'],
                    'lat': m['mark_lat'],
                    'lon': m['mark_lon'],
                    'from_name': _uname(m['from_user'] as int),
                  },
                )
                .toList()
          : [],
      'me': _part() != null ? (Map<String, dynamic>.from(_part()!)..remove('kicked')) : null,
      'anf': _anfDemo,
      'msg_rcv': mgr ? _anfRcv(i, t) : <String, dynamic>{},
      'cmd': mgr && _featOf(k)['lead'] == 1 ? _cmdOut(i, t) : null,
      'msg_ask': [for (final m in i.msgs) if (m['ask'] == 1) m['id']],
      'fue': _fueOut(i), // Führung (SWRescue/SwiftwaterRescue#217)
      'is_lead': _isLead(),
      'can_manage': mgr,
      'ai': null,
      'can_flow': act || mgr,
      'flow_area': {'pct': i.faPct ?? 0, 'pct_own': i.faPct == null ? 0 : 1, 'pct_def': 0, 'auto': i.faAuto ?? 1, 'auto_own': i.faAuto == null ? 0 : 1, 'auto_def': 1, 'pt': i.faPt, 'reaches': []},
      'can_message': act || mgr,
      'can_read_messages': canRead,
      'critical': lvl == 'crit',
      'level': lvl,
      'msg_level': k['msg_lvl'],
      'end_level': k['end_lvl'],
      'alarm': i.createdBy != _meId,
      ..._replyOut(i),
      'absent': 0,
      'my_abs': _absNow(),
      'features': _featOf(k),
      ..._mapsOut,
      'air': i.air,
      'air_inc': i.air,
      'ex_lead': false,
      'ex_title': null,
      'ex_injects': [],
      'log': act || mgr ? _logRows(i) : null,
      'hydro': _hydroInc(i),
      'hydro_rise': _hydroRise(i), // Warnung bei steigendem Pegel oder Abfluss (Issue #246)
      'veh': _featOf(_kindOf(i))['veh'] == 1 ? _vehOut(i) : null,
      'sos': _featOf(_kindOf(i))['sos'] == 1
          ? i.sos.where((x) => x['ended_at'] == null).map((x) => {...x, 'name': _uname(x['user_id'] as int), 'ack_name': x['ack_by'] == null ? null : _uname(x['ack_by'] as int), 'mine': x['user_id'] == _meId ? 1 : 0, 'to_me': x['user_id'] != _meId && act ? 1 : 0}).toList()
          : [],
      'sos_cfg': _featOf(_kindOf(i))['sos'] == 1 ? {'hold': 2, 'countdown': 5, 'conf': 1, 'radius_km': 2, 'to': 'near'} : null,
      'rz': _rzOut(i, t), // Rückzugsalarm
      'hw': ?_hwOut(i, t), // Hochwasser (SWRescue/SwiftwaterRescue#248)
      ..._dienstStand(t), // Sicherungsdienst
      'see_r': i.seeR,
      'peil': [for (final p in i.peil) {...p, 'posten': _peilPosten(p['uid'] as int, t), 'name': _uname(p['uid'] as int), 'mine': p['uid'] == _meId ? 1 : 0}],
      'swept': _swOut(i),
      'photos': _phOut(i),
      'status': _featOf(_kindOf(i))['status'] == 1 ? _stOut(i, t) : null,
      'now': t,
    };
  }

  String _opKey(_J b) => '${b['around'] ?? b['bbox']}';
  String _overpassQ(_J b) {
    String f(dynamic x) => _d(x).toStringAsFixed(5);
    String sel;
    if (b['around'] is List) {
      final a = (b['around'] as List).map(_d).toList();
      if (!(a[0] >= 100 && a[0] <= 30000)) _fail('Ungültiger Umkreis');
      sel = 'around:${a[0].round()},${f(a[1])},${f(a[2])}';
    } else if (b['bbox'] is List) {
      sel = (b['bbox'] as List).map(f).join(',');
    } else {
      _fail('Umkreis oder Ausschnitt fehlt');
    }
    return '[out:json][timeout:25];way($sel)["waterway"~"^(river|stream|canal)\$"];out geom;';
  }

  /// Konto für das Gewässernetz: das der Vorgaben, sonst das erste angemeldete (zuletzt verwendetes zuerst); ohne Konto null
  Account? _net;
  bool _netDone = false;
  Future<Account?> _netAcc() async {
    if (_src != null) return _src;
    if (_netDone) return _net;
    _netDone = true;
    try {
      final l = (await Accounts.load()).where((a) => !a.loggedOut && a.token.isNotEmpty).toList();
      final last = await prefs.getString('last_acc');
      _net = l.where((a) => a.id == last).firstOrNull ?? l.firstOrNull;
    } catch (_) {}
    return _net;
  }

  /// Aufruf wie Api.call: Antwort als Map (Listen als {'data': …}), Fehler als ApiError mit Status und Antwort
  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, int inc = 0}) async {
    await _ready;
    // öffentlich und nur lesend (Issue #175): mit Vorgaben vom Server des Kontos
    if ((route == 'version' || route == 'changes') && _src != null) return _src!.api.call(route, body: body, query: query);
    // Gewässernetz: angemeldet über den Server der Organisation (Cache, PostGIS, Overpass in deren Reihenfolge), nur lesend; overpass/put bleibt im Demo.
    // 502 (Gerät soll selbst fragen, mit den Servern der Organisation) und 503 (Overpass dort aus) gelten wie in der echten App; sonst wie bisher vom Gerät (realOverpass in web/demo.js)
    if (route == 'overpass' && !_opc.containsKey(_opKey(body ?? const {}))) {
      final a = await _netAcc();
      if (a != null) {
        try {
          return await a.api.call('overpass', body: {'around': body?['around'], 'bbox': body?['bbox']});
        } on ApiError catch (e) {
          if (e.status == 502 || e.status == 503) rethrow;
        } catch (_) {}
      }
    }
    await Future<void>.delayed(Duration(milliseconds: 40 + math.Random().nextInt(80))); // etwas Verzögerung wie übers Netz
    _waehlen(inc);
    final o = _handle(route, body ?? const {}, query ?? const {});
    return o is Map<String, dynamic> ? o : {'data': o};
  }

  /// Datei einer Route wie Api.datei; im Demo gibt es nur die erfundenen Bilder von Regen und Wind
  Future<({List<int> daten, String typ})> datei(String route, Map<String, String> q) async {
    if (route == 'kataster/einsatzfoto') {
      final d = _phM[int.tryParse(q['foto'] ?? '') ?? 0] ?? (throw ApiError('Das Foto ist im Demo-Modus nicht mehr verfügbar', 404));
      return (daten: base64Decode(d), typ: 'image/jpeg');
    }
    final zeit = DateTime.tryParse(q['zeit'] ?? '');
    final bild = switch (route) { 'wetter/regen' => demoRegenbild, 'wetter/wind/bild' => demoWindbild, _ => null };
    if (bild == null || zeit == null) throw ApiError('Im Demo-Modus nicht verfügbar', 404);
    return (daten: bild(zeit), typ: 'image/png');
  }

  /// Das erfundene Wetter zieht über den Einsatz, ohne Einsatz über das Gebiet des Szenarios
  LatLng get _wetterMitte => _inc?.lat != null && _inc?.lon != null ? LatLng(_inc!.lat!, _inc!.lon!) : LatLng(_sp[0], _sp[1]);

  dynamic _handle(String r, _J b, Map<String, String> q) {
    final t = _now();
    switch (r) {
      case 'wetter':
        return demoWetterlage(_wetterMitte, DateTime.now());
      case 'kataster/vorschlaege': // Gefahrenkataster (demo_kataster.dart)
        return [..._vorschlaege];
      case 'kataster/vorschlagen':
        return _vorschlagen(b);
      case 'kataster/einsatzfotos':
        return {'fotos': [..._katFotos]};
      case 'wetter/verlauf':
        return demoWetterverlauf(DateTime.now(), mitWind: q['wind'] == '1');
      case 'wetter/blitze':
        return demoBlitzlage(_wetterMitte, DateTime.parse(q['zeit']!));
      case 'wetter/ort':
        return demoRegenAmOrt(DateTime.now());
      case 'wetter/ort/wind':
        return demoWindAmOrt(_wetterMitte, DateTime.now());
      case 'wetter/wind':
        return demoWindlage(_wetterMitte, DateTime.now(), DateTime.tryParse(q['zeit'] ?? ''));
      case 'wetter/wind/prognose':
        return demoWindfeld(_wetterMitte, DateTime.parse(q['zeit']!), DateTime.now());
      case 'login':
        return {'token': 'demo'};
      case 'logout':
      case 'me/session/remove':
      case 'overpass/stat':
      case 'push/subscribe':
      case 'push/unsubscribe':
      case 'push/native/subscribe':
      case 'push/native/unsubscribe':
      case 'applog/client':
      case 'incident/mark/remove':
        return {'ok': true};
      case 'me':
        return {'me': _meOut()};
      case 'me/settings':
        for (final k in ['exercise_mode', 'coord_sys', 'speed_unit', 'nav_app', 'place_view', 'hydro', 'ai_modes', 'anfahrt', 'eta_auto']) {
          if (b.containsKey(k)) _me[k] = (k == 'coord_sys' || k == 'speed_unit' || k == 'nav_app') && '${b[k] ?? ''}'.isEmpty ? null : b[k];
        }
        return {'ok': true};
      case 'me/knoepfe':
        return {'knoepfe': _meOut()['knoepfe']};
      case 'me/knoepfe/set':
        final wahl = {for (final k in ['zusaetzlich', 'entfernt', 'reihenfolge']) k: b[k]};
        _knoepfe['${b['geraet']}'] = wahl;
        return {'wahl': wahl};
      case 'me/password':
        _fail('Im Demo-Modus gibt es kein Passwort.');
      case 'me/photo':
        _me['photo'] = b['photo'];
        return {'ok': true};
      case 'me/sessions':
        return [];
      case 'roles':
        return _rs;
      case 'modes':
        return _ms;
      case 'incident/state':
        return {..._state(q), 'test_alarm': _taDue()};
      case 'me/testalarm': // persönlicher Testalarm (Issue #218): im Demo nur über das Polling, ohne Push
        final l = '${b['lvl'] ?? ''}';
        if (l.isEmpty) {
          _ta = null;
          return {'ok': 1};
        }
        if (!_taTxt.containsKey(l)) _fail('Unbekannte Alarmstufe');
        _ta = {'id': 1 + math.Random().nextInt(2000000000), 'lvl': l, 'at': _now() + 30};
        return {'ok': 1, 'id': _ta!['id'], 'at': _ta!['at'], 'push': 0};
      case 'start/options':
        return {
          'groups': [],
          'kinds': _ks,
          'start': {'1': null, '2': null},
          'add': {'1': null, '2': null},
          'people': [],
          'kind_people': {'1': null, '2': null},
          'kind_absent': {'1': 0, '2': 0},
        };
      case 'incident/start':
        if (_inc != null) _fail('Es läuft bereits ein Einsatz');
        final msg = '${b['message'] ?? ''}'.trim();
        if (msg.isEmpty) _fail('Die Meldung ist Pflicht');
        final k = _ks.firstWhere((x) => '${x['id']}' == '${b['kind_id']}', orElse: () => _ks.first);
        final at = _fin(b['alarm_at']) ? math.min(_d(b['alarm_at']).toInt(), t) : t, pls = _fin(b['lat']) && _fin(b['lon']);
        final rec = (b['record'] == true || b['record'] == 1) ? 1 : 0, air = b['air'] == null ? ((k['air'] as num?)?.toInt() ?? 0) : (b['air'] == true || b['air'] == 1 ? 1 : 0);
        _inc = _newInc(msg, pls ? _d(b['lat']) : null, pls ? _d(b['lon']) : null, at, _meId, k['id'] as int, rec, air, 'gen')
          ..t0 = t
          ..ort = _ortVon(b['ort']);
        _logev(_meId, 'start', 'hat den Einsatz gestartet (${k['name']}${rec == 1 ? ', mit Aufzeichnung' : ''}${air == 1 ? ', mit Helikoptern' : ''}${pls ? '' : ', ohne {LS}'}): $msg');
        return {'id': _inc!.id};
      case 'incident/join':
        final i = _needInc();
        if (b['mode'] == 'declined') {
          if (_part() == null) {
            i.parts.add({'id': i.parts.length + 1, 'incident_id': i.id, 'user_id': _meId, 'mode': 'declined', 'role_id': null, 'lat': null, 'lon': null, 'loc_at': null, 'left_at': null});
            _logev(_meId, 'decline', 'hat den Einsatz abgelehnt');
          }
          return {'ok': true};
        }
        final m = _mode('${b['mode'] ?? ''}');
        if (m == null || m['active'] != 1) _fail('Ungültige Auswahl');
        if (i.reply != null) _logev(_meId, 'doch', 'kommt doch');
        i.reply = null; // die Annahme hebt die Rückmeldung auf (Issue #180)
        _addPart(_meId, m['code'] as String);
        return {'ok': true};
      // Rückmeldung auf das Aufgebot (Issue #180)
      case 'incident/decline' || 'incident/later':
        final i = _needInc();
        if (i.endedAt != null) _fail('Der Einsatz ist beendet');
        if (_active()) _fail('Du nimmst schon teil. Tritt stattdessen aus.');
        if (r == 'incident/decline') {
          if (i.reply != 'no') _logev(_meId, 'absage', 'kommt nicht');
          i.reply = 'no';
          i.comesAt = null;
        } else {
          final min = _fin(b['minutes']) ? _d(b['minutes']).toInt() : 0;
          if (min < 1 || min > 240) _fail('Diese Anzahl Minuten ist beim Einsatztyp nicht vorgesehen.');
          i.reply = 'later';
          i.comesAt = t + min * 60;
          _logev(_meId, 'spaeter', 'kommt später (in $min min)');
        }
        i.replyAt = t;
        return {'ok': true};
      case 'incident/reply/undo':
        final i = _needInc();
        if (i.reply != null) _logev(_meId, 'rueckmeldung_zurueck', 'nimmt die Rückmeldung zurück');
        i.reply = i.replyAt = i.comesAt = null;
        return {'ok': true};
      case 'incident/leave':
        _needInc();
        final p = _part();
        if (p != null && p['left_at'] == null && p['mode'] != 'declined') {
          p['left_at'] = t;
          p['role_id'] = null;
          _ablLoeschen(p);
          _logev(_meId, 'leave', 'hat den Einsatz verlassen');
          _sosEnd(null, _sosOf(_meId), t, ' (Einsatz verlassen)');
        }
        return {'ok': true};
      // Statusmeldungen (Issue #306)
      case 'incident/status':
        _needInc();
        final u = _fin(b['user_id']) ? _d(b['user_id']).toInt() : _meId;
        if (u != _meId && !_canManage()) _fail('Nur die Einsatzleitung', 403);
        final p = _part(u);
        if (p == null || p['left_at'] != null || p['mode'] == 'declined') _fail('Nicht im Einsatz');
        if (_fin(b['delay_min'])) { // Ansicht «Anfahrt»: «Ich verspäte mich»
          final eta = _stOne(_needInc(), p, t)['eta'] as num?;
          if (eta != null) p['eta'] = eta + _d(b['delay_min']) * 60;
          _logev(u, 'status', '${_uname(u)}: +${_d(b['delay_min']).toInt()} min');
          return {'ok': true};
        }
        if (!_stL.any((x) => x['code'] == b['code'])) _fail('Unbekannter Status');
        _stSetD(p, '${b['code']}', _meId);
        if (_fin(b['eta_min'])) p['eta'] = t + (_d(b['eta_min']) * 60).round();
        return {'ok': true};
      case final String x when x.startsWith('incident/rz/'):
        return _rzRoute(x, b, t);
      case final String x when x.startsWith('incident/hw/'):
        return _hwRoute(x, b, t);
      case final String x when x.startsWith('incident/dienst/'):
        return _dienstRoute(x, b, t);
      case final String x when x.startsWith('incident/cmd/'):
        return _cmdRoute(x, b, t);
      case final String x when x.startsWith('incident/lead/'):
        return _fueRoute(x, b, t);
      // Ablösungsplanung (SWRescue/SwiftwaterRescue#216)
      case 'incident/relief/wish' || 'incident/relief/options' || 'incident/relief/set' || 'incident/relief/clear':
        final i = _needInc(), u = r == 'incident/relief/wish' ? _meId : _d(b['user_id']).toInt(), von = _part(u);
        if (_featOf(_kindOf(i))['relief'] != 1) _fail('Die Funktion «Ablösungsplanung» ist ausgeschaltet', 403);
        if (!_da(von)) _fail('Diese Person nimmt nicht teil.', 404);
        if (r == 'incident/relief/wish') {
          von!['abl_wunsch'] ??= t;
          return {'ok': true};
        }
        if (u != _meId || r != 'incident/relief/clear') _needLead();
        if (r == 'incident/relief/clear') {
          _ablLoeschen(von!);
          return {'ok': true};
        }
        if (r == 'incident/relief/options') return _ablVorschlaege(i, von!, t);
        final an = _part(_d(b['by']).toInt());
        if (_ablPosten(i, von!) || (_da(an) && _rolleLeitet(an!))) _fail('Die Einsatzleitung wird übergeben, nicht abgelöst.', 409);
        if (!_da(an) || an == von) _fail('Ablösen kann nur eine andere Person, die am Einsatz teilnimmt.');
        if (b['now'] != 1) {
          von['abl_durch'] = an!['user_id'];
          _logev(_meId, 'abloesung', 'hat die Ablösung von ${_uname(u)} durch ${_uname(an['user_id'] as int)} geplant');
          return {'ok': true};
        }
        if (_stOne(i, von, t)['st'] == 'water') _fail('Die Person ist im Wasser. Zuerst die Wasserzeit beenden, dann ablösen.', 409);
        if (von['role_id'] != null) {
          an!['role_id'] = von['role_id'];
          von['role_id'] = null;
        }
        _ablLoeschen(von);
        _ablLoeschen(an!);
        _logev(_meId, 'abloesung', 'hat ${_uname(u)} durch ${_uname(an['user_id'] as int)} abgelöst');
        _stSetD(von, 'relieved', _meId);
        if (const ['pause', 'relieved'].contains(_stOne(i, an, t)['st'])) _stSetD(an, 'site', _meId);
        return {'ok': true};
      case 'incident/anfahrt':
        final p = _part(_meId);
        if (p != null) p['anf'] = b['on'] == 1 ? b['stufe'] : null;
        return {'ok': true};
      case 'incident/zustellungen':
        return {'ok': true};
      case 'incident/status/target':
        final i = _needInc();
        final u = _fin(b['user_id']) ? _d(b['user_id']).toInt() : _meId;
        if (u != _meId && !_canManage()) _fail('Nur die Einsatzleitung', 403);
        final p = _part(u) ?? _fail('Nicht im Einsatz');
        final g = _stTgtD(i, b);
        p['tgt'] = g;
        p['st'] = g != null ? 'travel' : null;
        p['st_by'] = null;
        p['st_at'] = t;
        p['eta'] = null;
        _logev(_meId, 'status', '${_uname(u)}: ${g != null ? 'neues Ziel ${g['name']}' : 'Ziel entfernt'}${u != _meId ? ' (gesetzt von ${_uname(_meId)})' : ''}');
        if (g != null && u != _meId) _addMsg(_meId, 'Neues Ziel: ${g['name']}', to: [u]);
        return {'ok': true};
      case 'incident/status/nav':
        _needInc();
        final p = _part();
        if (p == null || p['left_at'] != null || !_fin(b['lat']) || !_fin(b['lon'])) return {'ok': true};
        if (p['lat'] != null && _hav(_d(p['lat']), _d(p['lon']), _d(b['lat']), _d(b['lon'])) <= 100) return {'ok': true};
        final n = '${b['name'] ?? ''}';
        p['tgt'] = {'k': 'pt', 'name': n.isEmpty ? 'Navigationsziel' : (n.length > 80 ? n.substring(0, 80) : n), 'lat': _d(b['lat']), 'lon': _d(b['lon'])};
        p['st'] = 'travel';
        p['st_by'] = null;
        p['st_at'] = t;
        p['eta'] = null;
        _logev(_meId, 'status', '${_uname(_meId)}: navigiert zu ${(p['tgt'] as _J)['name']}');
        return {'ok': true};
      case 'incident/status/nopos':
        _needInc();
        final p = _part();
        if (p != null && (p['st'] == null || p['st'] == 'travel')) {
          p['st'] = 'nopos';
          p['st_by'] = null;
          p['st_at'] = t;
        }
        return {'ok': true};
      case 'incident/role':
        _needInc();
        final p = _part() ?? _fail('Nicht im Einsatz');
        if (_mode(p['mode'] as String?)?['lead_rights'] == 1) _fail('Mit dieser Einrückoption gibt es keine Spezialrolle');
        _setRole(_meId, _fin(b['role_id']) && _d(b['role_id']) > 0 ? _d(b['role_id']).toInt() : null);
        return {'ok': true};
      case 'incident/role/set':
        _needLead('Nur die Einsatzleitung kann Spezialrollen anderer Personen ändern');
        final u = _d(b['user_id']).toInt(), p = _part(u);
        if (p == null || p['left_at'] != null) _fail('Die Person ist nicht im Einsatz');
        if (_mode(p['mode'] as String?)?['lead_rights'] == 1) _fail('Mit dieser Einrückoption gibt es keine Spezialrolle');
        final rid = _fin(b['role_id']) && _d(b['role_id']) > 0 ? _d(b['role_id']).toInt() : null;
        if (rid != p['role_id']) {
          p['role_id'] = rid;
          _logev(_meId, 'role', rid != null ? 'teilt ${_uname(u)} die Rolle ${_role(rid)['name']} zu' : 'entfernt die Spezialrolle von ${_uname(u)}');
        }
        return {'ok': true};
      case 'incident/location':
        _needInc();
        final p = _part();
        if (p == null || p['left_at'] != null || p['mode'] == 'declined' || _mode(p['mode'] as String?)?['share_location'] == 0) return {'ok': true};
        p['lat'] = _d(b['lat']);
        p['lon'] = _d(b['lon']);
        p['loc_at'] = t;
        return {'ok': true};
      case 'incident/photo': // Fotos (Issue #305)
        final i = _needInc();
        if (_featOf(_kindOf(i))['photos'] != 1) _fail('Die Funktion «Fotos» ist für diesen Einsatztyp ausgeschaltet', 403);
        if (b['inc'] != null && _d(b['inc']) != i.id) _fail('Der Einsatz dieses Fotos ist beendet', 410);
        if (!_active() && !_canManage()) _fail('Nur Teilnehmende können Fotos senden', 403);
        final data = _s(b['data']);
        if (data.length < 100) _fail('Das Foto fehlt oder ist leer');
        final id = _seqPh++, ll = _fin(b['lat']) && _fin(b['lon']), note = _s(b['note']).trim();
        _phM[id] = data;
        i.photos.add({
          'id': id,
          'uid': _meId,
          'at': _fin(b['at']) && _d(b['at']) <= t + 60 && _d(b['at']) >= t - 86400 ? _d(b['at']).round() : t,
          'lat': ll ? _d(b['lat']) : null,
          'lon': ll ? _d(b['lon']) : null,
          'acc': ll && _fin(b['acc']) ? _d(b['acc']) : null,
          'dir': _fin(b['dir']) ? _d(b['dir']) % 360 : null,
          'note': note.isEmpty ? null : (note.length > 500 ? note.substring(0, 500) : note),
          'w': 0,
          'h': 0,
        });
        _logev(_meId, 'photo', 'sendet ein Foto${note.isEmpty ? '' : ' «$note»'}${ll ? '' : ' (ohne Standort)'}');
        return {'ok': true, 'id': id};
      case 'incident/photo/save':
      case 'incident/photo/remove':
        final i = _needInc(), p = i.photos.where((x) => x['id'] == _d(b['id'])).firstOrNull ?? _fail('Foto nicht gefunden', 404);
        if (p['uid'] != _meId && !_canManage()) _fail(r.endsWith('save') ? 'Nur wer das Foto aufgenommen hat oder die Einsatzleitung kann es ändern' : 'Nur wer das Foto aufgenommen hat oder die Einsatzleitung kann es löschen', 403);
        if (r.endsWith('save')) {
          final n = _s(b['note']).trim();
          p['note'] = n.isEmpty ? null : n;
        } else {
          i.photos.remove(p);
          _phM.remove(p['id']);
          _logev(_meId, 'photo', 'löscht ein Foto${p['note'] != null ? ' «${p['note']}»' : ''}');
        }
        return {'ok': true};
      case 'photo/get': // Bild als Data-URL (Vorschaubild = Foto)
        final d = _phM[int.tryParse(q['id'] ?? '') ?? 0] ?? _fail('Das Foto ist im Demo-Modus nicht mehr verfügbar', 404);
        return {'src': 'data:image/jpeg;base64,$d'};
      case 'photos/list':
        final i = _inc;
        return {'list': i == null ? [] : (_phOut(i)?['list'] ?? [])};
      case 'incident/swept': // abgesuchte Strecken (Issue #243)
        final i = _needInc();
        if (_featOf(_kindOf(i))['swept'] != 1) _fail('Die Funktion «Abgesuchte Strecken» ist für diesen Einsatztyp ausgeschaltet', 403);
        final s = _d(b['since'] ?? 0);
        return {
          'pts': i.swP.values.where((x) => x[2] >= s).toList(),
          'segs': i.swS.entries.where((e) => e.value[0] >= s).map((e) => [e.key, ...e.value]).toList(),
          'now': t,
        };
      case 'incident/swept/mark':
        final i = _needInc();
        if (!_canManage()) _fail('Nur die Einsatzleitung kann Abschnitte markieren', 403);
        final v = b['v'] == true || b['v'] == 1 ? 1 : 0, re = RegExp(r'^-?\d+:\d+$');
        final keys = (b['keys'] is List ? b['keys'] as List : const []).map((k) => '$k').where(re.hasMatch).toList();
        if (keys.isEmpty) _fail('Keine Abschnitte gewählt');
        for (final k in keys) {
          i.swS[k] = [t, v, _meId];
        }
        final l = _fin(b['len']) ? _d(b['len']) : 0.0;
        _logev(_meId, 'swept', '${v == 1 ? 'markiert ' : 'setzt '}${l > 0 ? '${l >= 1000 ? '${(l / 1000).toStringAsFixed(1)} km' : '${(l / 10).round() * 10} m'} ' : ''}im Suchgebiet ${v == 1 ? 'als abgesucht' : 'auf «nicht abgesucht» zurück'}');
        return {'ok': true};
      case 'incident/event':
        final i = _needInc();
        if (b['kind'] == 'area' && !i.log.any((l) => l['uid'] == _meId && l['kind'] == 'area')) _logev(_meId, 'area', 'hat das Suchgebiet erreicht');
        return {'ok': true};
      case 'incident/flow':
        final i = _needPart('Nur Personen, die am Einsatz teilnehmen, können die Fliessgeschwindigkeit setzen');
        final v = _d(b['flow_ms']);
        if (!(v > 0 && v <= 15)) _fail('Fliessgeschwindigkeit muss zwischen 0 und 15 m/s liegen');
        final w = (v * 100).round() / 100;
        i.flow = w;
        i.faPt = null;
        _logev(_meId, 'flow', 'setzt die Fliessgeschwindigkeit auf $w m/s (${(w * 36).round() / 10} km/h)');
        return {'ok': true};
      case 'incident/flow/area':
        final i = _needPart('Nur Personen, die am Einsatz teilnehmen, können die Fliessgeschwindigkeit setzen');
        if (b.containsKey('pct')) {
          final p = b['pct'];
          i.faPct = p == null || p == '' ? null : _d(p).round().clamp(-50, 200);
          _logev(_meId, 'flow', i.faPct == null ? 'setzt den Zuschlag fürs Suchgebiet auf die Vorgabe' : 'setzt den Zuschlag fürs Suchgebiet auf ${i.faPct! > 0 ? '+' : ''}${i.faPct} %');
        }
        if (b.containsKey('auto')) i.faAuto = b['auto'] == '' || b['auto'] == null ? null : (_d(b['auto']) > 0 ? 1 : 0);
        if (b['pt'] is Map) {
          final p = b['pt'] as Map, v = _d(p['v']);
          if (!(v > 0 && v <= 15)) _fail('Fliessgeschwindigkeit muss zwischen 0 und 15 m/s liegen');
          final w = (v * 100).round() / 100;
          i.flow = w;
          i.faPt = {'lat': _d(p['lat']), 'lon': _d(p['lon']), 'v': w, 'at': _now(), 'rid': null, 'rname': null, 'fac': 1};
          _logev(_meId, 'flow', 'misst an einem Punkt $w m/s (${(w * 36).round() / 10} km/h), Grundgeschwindigkeit $w m/s');
        }
        return {'ok': true};
      case 'incident/concepts':
        _needLead('Nur die Einsatzleitung kann Einsatzkonzepte laden');
        final i = _inc!, r = i.cc.firstOrNull;
        return {
          'list': [
            {
              'id': 1, 'name': _ccD['name'], 'descr': _ccD['descr'], 'scope': 'area', 'area': _ccD['area'], 'river': null, 'kinds': null, 'mode': _kindOf(i)['plans'] == 1 ? 'hand' : 'suggest', 'active': 1,
              'items': _ccItems(), 'fit': i.ccFit.isNotEmpty ? 1 : 0, 'state': r?['state'], 'cc': r?['id'],
              'done': r != null && r['state'] == 'loaded' ? (r['done'] as Map).keys.map((k) => int.parse('$k')).toList() : <int>[],
            }
          ],
          'post_m': 150,
        };
      case 'incident/concept/load':
        _needLead('Nur die Einsatzleitung kann Einsatzkonzepte laden');
        if ('${b['id']}' != '1') _fail('Einsatzkonzept nicht gefunden', 404);
        return _ccLoad(b['items'] is List ? (b['items'] as List).map((x) => (x as num).toInt()).toList() : null);
      case 'incident/concept/run':
      case 'incident/concept/drop':
        _needLead('Nur die Einsatzleitung kann das ändern');
        return {'ok': true, 'done': []};
      case 'incident/concept/remove':
        _needLead('Nur die Einsatzleitung kann Einsatzkonzepte entfernen');
        final i = _inc!, r = i.cc.where((x) => x['state'] == 'loaded').firstOrNull ?? _fail('Das Einsatzkonzept ist nicht geladen');
        var n = 0;
        for (final d in (r['done'] as Map).values.cast<List>()) {
          final y = d[0] == 'poi' ? i.pois.where((p) => p['id'] == d[1]).firstOrNull : d[0] == 'ext' ? i.ext.where((e) => e['id'] == d[1]).firstOrNull : null;
          if (y != null && y['removed'] == null) {
            y['removed'] = _now();
            n++;
          }
        }
        r['state'] = 'removed';
        _logev(_meId, 'cc', 'entfernt das Einsatzkonzept «${_ccD['name']}» (${n == 1 ? '1 Element' : '$n Elemente'})');
        return {'ok': true, 'n': n};
      case 'incident/concept/dismiss':
        _needLead('Nur die Einsatzleitung kann das ändern');
        final r = _inc!.cc.where((x) => x['state'] == 'suggest').firstOrNull;
        if (r != null) {
          r['state'] = 'dismissed';
          _logev(_meId, 'cc', 'lädt das vorgeschlagene Einsatzkonzept «${_ccD['name']}» nicht');
        }
        return {'ok': true};
      case 'incident/poi':
        _needLead('Nur die Einsatzleitung kann Markierungen und Bereiche setzen');
        final k = b['kind'] == 'area' || b['kind'] == 'line' ? b['kind'] as String : 'point', pts = _ptsIn(b['pts']);
        String? s;
        if (k == 'point') {
          s = '${b['sym'] ?? ''}'.trim();
          if (s.isEmpty) s = null;
          if (s != null && _sym(s) == null) _fail('Dieses Symbol steht nicht zur Wahl');
        }
        var n = '${b['name'] ?? ''}'.trim();
        if (n.isEmpty && s != null) n = '${_sym(s)!['name']}';
        if (n.isEmpty) _fail('Bezeichnung fehlt');
        if (k == 'point' ? pts.length != 1 : pts.length < (k == 'line' ? 2 : 3) || pts.length > 200) {
          _fail({'point': 'Für eine Markierung ist genau ein Punkt nötig', 'line': 'Eine Linie braucht 2 bis 200 Punkte', 'area': 'Ein Bereich braucht 3 bis 200 Punkte'}[k]!);
        }
        final col = RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch('${b['color'] ?? ''}') ? '${b['color']}' : '#ff9f1c';
        return {'ok': true, 'id': _addPoi(_meId, k, n.length > 80 ? n.substring(0, 80) : n, col, pts, s)['id']};
      case 'incident/poi/remove':
        final i = _needLead('Nur die Einsatzleitung kann Markierungen und Bereiche entfernen');
        final p = i.pois.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Markierung nicht gefunden', 404);
        p['removed'] = t;
        _logev(_meId, 'poidel', '${{'area': 'entfernt den Bereich «', 'line': 'entfernt die Linie «'}[p['kind']] ?? 'entfernt die Markierung «'}${p['name']}»');
        return {'ok': true};
      case 'incident/rescuee/save':
        final i = _needPart('Nur Personen, die den Einsatz angenommen haben, können Rettlinge erfassen');
        final r = b['id'] != null ? (i.res.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Rettling nicht gefunden', 404)) : null;
        var n = '${b['name'] ?? ''}'.trim();
        final d = '${b['descr'] ?? ''}'.trim();
        if (n.isEmpty) n = r != null && '${r['name']}'.startsWith('Unbekannter Rettling') ? '${r['name']}' : _unknownName();
        final has = b.containsKey('pls'), pj = has && b['pls'] is Map ? b['pls'] as Map : null;
        final pl = pj != null ? [_d(pj['lat']), _d(pj['lon']), _fin(pj['at']) ? _d(pj['at']).toInt() : (i.plsAt ?? i.alarmAt)] : [null, null, null];
        String plsTxt(String x) => pl[0] == null ? 'übernimmt für «$x» die {LS} des Einsatzes' : 'setzt die {LS} von «$x» (${_f5(pl[0]!)}, ${_f5(pl[1]!)}, ${_hm(pl[2] as int)})';
        if (r != null) {
          if (r['name'] != n || r['descr'] != d) {
            _logev(_meId, 'rescuee', '${r['name'] != n ? 'ändert den Rettling «${r['name']}» zu «$n»' : 'ändert die Beschreibung von «$n»'}${d.isNotEmpty ? ': $d' : ''}');
          }
          r['name'] = n;
          r['descr'] = d;
          if (has && (r['pls_lat'] != pl[0] || r['pls_lon'] != pl[1] || r['pls_at'] != pl[2])) {
            r['pls_lat'] = pl[0];
            r['pls_lon'] = pl[1];
            r['pls_at'] = pl[2];
            _logev(_meId, 'rescuee', plsTxt(n));
          }
          return {'ok': true, 'id': r['id']};
        }
        final x = _addRes(_meId, n, d);
        x['pls_lat'] = pl[0];
        x['pls_lon'] = pl[1];
        x['pls_at'] = pl[2];
        if (pl[0] != null) _logev(_meId, 'rescuee', plsTxt(n));
        return {'ok': true, 'id': x['id']};
      case 'incident/rescuee/locate':
        final i = _needPart('Nur Personen, die den Einsatz angenommen haben, können den Standort markieren');
        final r = i.res.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Rettling nicht gefunden', 404);
        if (b['clear'] == true || b['clear'] == 1) {
          if (r['lat'] != null) {
            r['lat'] = r['lon'] = r['loc_at'] = r['loc_by'] = null;
            _logev(_meId, 'resmark', 'setzt den Fundort von «${r['name']}» zurück');
          }
          return {'ok': true};
        }
        final own = b['own'] == true || b['own'] == 1;
        _P ll;
        if (own) {
          final p = _part();
          if (p == null || p['lat'] == null) _fail('Dein Standort ist nicht bekannt: Standortfreigabe erlauben oder Position auf der Karte wählen');
          ll = [_d(p['lat']), _d(p['lon'])];
        } else {
          if (!_fin(b['lat']) || !_fin(b['lon'])) _fail('Ungültige Koordinaten');
          ll = [_d(b['lat']), _d(b['lon'])];
        }
        _locRes(_meId, r, ll, own);
        return {'ok': true};
      case 'incident/rescuee/rescued':
        final i = _needPart('Nur Personen, die den Einsatz angenommen haben, können Rettlinge als gerettet markieren');
        final r = i.res.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Rettling nicht gefunden', 404);
        _rescue(_meId, r, b['rescued'] == true || b['rescued'] == 1);
        return {'ok': true};
      case 'incident/rescuee/remove':
        final i = _needLead('Nur die Einsatzleitung kann Rettlinge entfernen');
        final r = i.res.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Rettling nicht gefunden', 404);
        r['removed'] = t;
        _logev(_meId, 'rescuee', 'entfernt den Rettling «${r['name']}»');
        return {'ok': true};
      case 'incident/external/save':
        final i = _needLead('Nur die Einsatzleitung kann externe Einsatzkräfte erfassen');
        final n = '${b['name'] ?? ''}'.trim();
        if (n.isEmpty) _fail('Name fehlt');
        final ab = '${b['abbr'] ?? ''}'.trim(), col = RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch('${b['color'] ?? ''}') ? '${b['color']}' : null;
        final rid = _fin(b['role_id']) && _d(b['role_id']) > 0 ? _d(b['role_id']).toInt() : null, descr = '${b['descr'] ?? ''}';
        final ll = _fin(b['lat']) && _fin(b['lon']) ? [_d(b['lat']), _d(b['lon'])] : null;
        final st = {'abbr': ab.isEmpty ? null : (ab.length > 4 ? ab.substring(0, 4) : ab), 'color': col};
        if (b['id'] != null) {
          final e = i.ext.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Externe Einsatzkraft nicht gefunden', 404);
          if (e['name'] != n || e['descr'] != descr || e['role_id'] != rid) _logev(_meId, 'ext', 'ändert die externe Einsatzkraft «${e['name']}»${e['name'] != n ? ' zu «$n»' : ''}');
          e.addAll({'name': n, 'descr': descr, 'role_id': rid, ...st});
          if (ll != null && (ll[0] != e['lat'] || ll[1] != e['lon'])) {
            e['lat'] = ll[0];
            e['lon'] = ll[1];
            e['moved'] = t;
            _logev(_meId, 'ext', 'verschiebt die externe Einsatzkraft «$n» (${_f5(ll[0])}, ${_f5(ll[1])})');
          }
          return {'ok': true, 'id': e['id']};
        }
        if (ll == null) _fail('Standort fehlt');
        return {
          'ok': true,
          'id': _addExt(_meId, {'name': n, 'descr': descr, 'role_id': rid, ...st, 'lat': ll[0], 'lon': ll[1], 'manual': b['manual']})['id'],
        };
      case 'incident/external/remove':
        final i = _needLead('Nur die Einsatzleitung kann externe Einsatzkräfte entfernen');
        final e = i.ext.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == null).firstOrNull ?? _fail('Externe Einsatzkraft nicht gefunden', 404);
        e['removed'] = t;
        _logev(_meId, 'ext', 'entfernt die externe Einsatzkraft «${e['name']}»');
        return {'ok': true};
      case 'incident/kick':
        _needLead('Nur die Einsatzleitung kann Einsatzkräfte entfernen');
        final u = _d(b['user_id']).toInt();
        if (u == _meId) _fail('Zum Verlassen den Knopf «Einsatz verlassen» verwenden');
        final p = _part(u);
        if (p == null || p['left_at'] != null) _fail('Die Person ist nicht im Einsatz');
        p['left_at'] = t;
        p['role_id'] = null;
        p['kicked'] = 1;
        _logev(_meId, 'kick', 'hat ${_uname(u)} aus dem Einsatz entfernt');
        return {'ok': true};
      case 'incident/message':
        final i = _needInc();
        if (!_active()) _fail('Nachrichten können nur Personen senden, die den Einsatz angenommen haben');
        final tx = '${b['text'] ?? ''}'.trim();
        if (tx.isEmpty) _fail('Text fehlt');
        final act = i.parts.where((p) => p['left_at'] == null && p['mode'] != 'declined').map((p) => p['user_id'] as int).toList();
        List<int>? to;
        if (b['to'] is List && (b['to'] as List).isNotEmpty) {
          to = (b['to'] as List).map((x) => _d(x).toInt()).where(act.contains).toList();
          if (to.isEmpty) _fail('Die gewählten Personen haben den Einsatz nicht angenommen');
        }
        _P? mk;
        if (b['mark'] == true || b['mark'] == 1) {
          final p = _part()!;
          mk = _fin(b['mark_lat']) && _fin(b['mark_lon']) ? [_d(b['mark_lat']), _d(b['mark_lon'])] : (p['lat'] != null ? [_d(p['lat']), _d(p['lon'])] : null);
          if (mk == null) _fail('Für die Markierung ist ein Standort nötig: Position auf der Karte wählen');
        }
        final neu = _addMsg(_meId, tx, to: to, mark: mk);
        if (b['ask'] == 1 && _canManage()) neu['ask'] = 1;
        if (sim) {
          final r = (to ?? act).where((u) => u != _meId && _names.containsKey(u) && _active(u)).firstOrNull;
          if (r != null) _reply.add({'uid': r, 'at': t + 6, 'text': RegExp(r'\?\s*$').hasMatch(tx) ? 'Kläre ich ab und melde mich.' : 'Verstanden.'});
        }
        return {'ok': true};
      case 'incident/message/answer':
        final i = _needLead('Dazu braucht es Leitungsrechte.');
        final m = i.msgs.where((x) => x['id'] == b['id'] && x['ask'] == 1).firstOrNull ?? _fail('Nachricht nicht gefunden', 404);
        if (b['done'] == 1) m['ask'] = 0;
        return {'ok': true};
      case 'incident/message/unmark':
        final i = _needInc();
        final m = i.msgs.where((x) => '${x['id']}' == '${b['id']}').firstOrNull ?? _fail('Nachricht nicht gefunden', 404);
        if (m['from_user'] != _meId && !_canManage()) _fail('Nur die sendende Person oder die Einsatzleitung kann die Markierung entfernen', 403);
        if (m['mark'] == 1) {
          m['mark'] = 0;
          _logev(_meId, 'markdel', 'entfernt die Kartenmarkierung einer Nachricht');
        }
        return {'ok': true};
      case 'incident/pls':
        final i = _needLead('Nur die Einsatzleitung kann die {LS} des Einsatzes ändern');
        if (b['clear'] == true || b['clear'] == 1) {
          i.lat = i.lon = null;
          i.plsAt = null;
          _logev(_meId, 'pls', 'entfernt die {LS} des Einsatzes');
          return {'ok': true};
        }
        if (!_fin(b['lat']) || !_fin(b['lon'])) _fail('Ungültige Koordinaten');
        final had = i.lat != null, at = _fin(b['at']) ? _d(b['at']).toInt() : i.alarmAt;
        i.lat = _d(b['lat']);
        i.lon = _d(b['lon']);
        i.plsAt = at == i.alarmAt ? null : at;
        _logev(_meId, 'pls', '${had ? 'ändert' : 'setzt'} die {LS} des Einsatzes (${_f5(i.lat!)}, ${_f5(i.lon!)}, ${_hm(at)})');
        return {'ok': true};
      case 'incident/suchradius':
        final i = _needLead('Nur die Einsatzleitung kann den Radius setzen'), m = b['m'] as num?;
        if (m != null && (m < seeRadiusMin || m > seeRadiusMax)) _fail('Der Radius muss zwischen $seeRadiusMin und $seeRadiusMax m liegen');
        i.seeR = m?.round();
        _logev(_meId, 'area', m == null ? 'entfernt den Radius der Suche am See' : 'setzt den Radius der Suche am See auf ${m.round()} m');
        return {'ok': true};
      case 'incident/peilung':
        final i = [_inc, _neben].nonNulls.where((i) => i.id == b['inc']).firstOrNull ?? _needInc();
        if (!_fin(b['lat']) || !_fin(b['lon']) || !_fin(b['r'])) _fail('Ungültige Koordinaten');
        if (i.peil.any((p) => p['id'] == b['id'])) return {'ok': true};
        i.peil.add({'id': b['id'], 'uid': _meId, 'lat': b['lat'], 'lon': b['lon'], 'acc': b['acc'], 'r': b['r'], 'd': b['d'], 'at': t});
        _in(i, () => _logev(_meId, 'peilung', 'zeigt die Richtung: ${b['r']}°', t));
        return {'ok': true};
      case 'geo/seen': // die Seefläche des Szenarios
        final g = _demoSee;
        return {
          'seen': [if (g != null) {'name': sz?.d['gewaesser'], 'ringe': [g]}],
        };
      case 'incident/ort':
        final i = _needLead('Nur die Einsatzleitung kann den Einsatzort ändern');
        final o = _ortVon(b);
        if (b['clear'] == 1 || o == null) {
          i.ort = null;
          _logev(_meId, 'ort', 'entfernt den Einsatzort');
        } else {
          _logev(_meId, 'ort', i.ort == null ? 'setzt den Einsatzort' : 'ändert den Einsatzort');
          i.ort = o;
        }
        for (final p in i.parts) {
          if (p['tgt'] is Map && (p['tgt'] as Map)['k'] == 'pls') p['tgt'] = _stPls(i); // Ziele am Einsatzort wandern mit
        }
        return {'ok': true};
      // Ohne Server gibt es kein Adressverzeichnis: Koordinaten erkennt das Demo, dazu eine erfundene Adresse
      case 'adresse/suchen':
        final p = parseC('${b['text'] ?? ''}');
        return {
          'p': p == null ? null : {'lat': p.latitude, 'lon': p.longitude},
          'list': [
            if (p == null && _inc?.hw != null) ..._hwSuchen('${b['text'] ?? ''}') else if (p == null) {'adr': _demoAdr, 'region': '', 'nr': 1, 'lat': _pls[0], 'lon': _pls[1], 'off': 0, 'own': 1},
          ],
          'reg': ['Demo'],
          'load': <String>[],
        };
      case 'adresse/naechste':
        if (_inc?.hw != null) return _hwNaechste(_d(b['lat']), _d(b['lon']));
        return {'adr': _demoAdr, 'm': _hav(_pls[0], _pls[1], _d(b['lat']), _d(b['lon'])).round()};
      case 'incident/record':
        final i = _needLead('Nur die Einsatzleitung kann die Aufzeichnung steuern');
        final tr = {
          'start': ([0], 1, i.recorded == 1 ? 'nimmt die Aufzeichnung wieder auf' : 'startet die Aufzeichnung'),
          'pause': ([1], 2, 'pausiert die Aufzeichnung'),
          'resume': ([2], 1, 'setzt die Aufzeichnung fort'),
          'stop': ([1, 2], 0, 'beendet die Aufzeichnung'),
        }[b['action']];
        if (tr == null) _fail('Unbekannte Aktion');
        if (!tr.$1.contains(i.record)) return {'ok': true, 'record': i.record};
        i.record = tr.$2;
        if (tr.$2 > 0) i.recorded = 1;
        _logev(_meId, 'rec', tr.$3);
        return {'ok': true, 'record': i.record};
      case 'incident/public':
        _fail('Die öffentliche Ansicht gibt es im Demo-Modus nicht.');
      case 'place/code/show':
        return {'id': 1, 'label': 'Schlüsseltresor', 'note': 'Im Demo-Modus wird kein echter Code abgerufen.', 'code': '1234'};
      case 'incident/stops':
        final i = _needLead('Nur die Einsatzleitung kann Flusssperren ein- und ausschalten');
        if (b.containsKey('on')) {
          final on = b['on'] == true || b['on'] == 1 ? 1 : 0;
          if (on != i.stopOn) {
            i.stopOn = on;
            _logev(_meId, 'stop', on == 1 ? 'berücksichtigt die Flusssperren fester Standorte wieder im Suchgebiet' : 'berücksichtigt die Flusssperren fester Standorte im Suchgebiet nicht mehr');
          }
        }
        if (b['id'] != null) {
          final f = _ps.where((x) => '${x['id']}' == '${b['id']}').firstOrNull ?? _fail('Standort nicht gefunden', 404);
          final id = f['id'] as int, x = b['off'] == true || b['off'] == 1;
          if (x != i.stopOff.contains(id)) {
            x ? i.stopOff.add(id) : i.stopOff.remove(id);
            _logev(_meId, 'stop', 'berücksichtigt die Flusssperre «${f['name']}»${x ? ' im Suchgebiet nicht mehr' : ' wieder im Suchgebiet'}');
          }
        }
        return {'ok': true};
      case 'incident/open':
        _needLead().openJoin = b['on'] == true || b['on'] == 1 ? 1 : 0;
        return {'ok': true};
      case 'incident/sitrep': // Lagebild (Issue #249): nativ über die Web-Fassung (im Demo nicht verfügbar), hier nur der Log-Eintrag wie der Server
        _needLead('Nur die Einsatzleitung kann ein Lagebild erstellen');
        _logev(_meId, 'sitrep', b['anon'] == true || b['anon'] == 1 ? 'erstellt ein Lagebild (PDF, Namen anonym)' : 'erstellt ein Lagebild (PDF)');
        return {'ok': true};
      case 'incident/invite/add':
        final i = _needLead(), neu = [for (final p in b['persons'] as List? ?? const []) if (_reserve.containsKey(p) && !i.nachgeboten.contains(p)) p as int];
        if (neu.isEmpty) _fail('Im Demo-Modus sind bereits alle Personen aufgeboten.');
        i.nachgeboten.addAll(neu); // bleiben ohne Antwort
        _logev(_meId, 'invite', 'hat nachgeboten: ${neu.map(_uname).join(', ')}');
        return {'ok': true};
      case 'incident/air/set':
        final i = _needLead(), on = b['on'] == true || b['on'] == 1 ? 1 : 0;
        if (on != i.air) {
          i.air = on;
          _logev(_meId, 'air', on == 1 ? 'schaltet die Helikopter ein' : 'schaltet die Helikopter aus');
        }
        return {'ok': true};
      case 'incident/sos':
        if (_featOf(_kindOf(_needInc()))['sos'] != 1) _fail('Die Funktion «Notruf» ist ausgeschaltet', 403);
        if (b['on'] == 1 || b['on'] == true) {
          if (!_active()) _fail('Notruf nur mit Teilnahme am Einsatz', 403);
          _sosAdd(_meId);
          final x = _sosOf(_meId)!;
          if (_fin(b['lat']) && _fin(b['lon'])) {
            x['lat'] = _d(b['lat']);
            x['lon'] = _d(b['lon']);
            x['loc_at'] = t;
          }
          if (sim) x['sim_ack'] = t + 15; // Simulation: die Einsatzleitung quittiert nach 15 s
          return {'ok': true, 'id': x['id']};
        }
        final x = (_fin(b['id']) ? _inc!.sos.where((s) => s['id'] == _d(b['id']).toInt() && s['ended_at'] == null).firstOrNull : _sosOf(_meId)) ?? _fail('Kein laufender Notruf', 404);
        if (x['user_id'] != _meId && !_canManage()) _fail('Beenden kann nur die auslösende Person oder die Einsatzleitung', 403);
        _sosEnd(_meId, x);
        return {'ok': true};
      case 'incident/sos/ack':
        final x = (_fin(b['id']) ? _needInc().sos.where((s) => s['id'] == _d(b['id']).toInt() && s['ended_at'] == null).firstOrNull : null) ?? _fail('Kein laufender Notruf', 404);
        if (x['user_id'] == _meId) _fail('Den eigenen Notruf kann man nicht quittieren');
        _needPart('Nur Teilnehmende können einen Notruf quittieren');
        _sosAck(_meId, x);
        return {'ok': true};
      case 'incident/vehicle/link':
        if (_featOf(_kindOf(_needInc()))['veh'] != 1) _fail('Die Funktion «Fahrzeuge» ist ausgeschaltet', 403);
        _needPart('Nur Personen, die am Einsatz teilnehmen');
        final v = _vById(_fin(b['id']) ? _d(b['id']).toInt() : null) ?? _fail('Fahrzeug nicht gefunden', 404);
        final c = b['carrier'] == null ? null : (_vById(_fin(b['carrier']) ? _d(b['carrier']).toInt() : null) ?? _fail('Träger nicht gefunden', 404));
        if (c != null) {
          if (_vTree(v).contains(c)) _fail('«${c['name']}» wird selbst von «${v['name']}» getragen');
          if (v['carrier_id'] != c['id']) {
            final r = _vRoom(c, v['kind_id'] as int, v['id'] as int);
            if (r < 0) _fail('«${c['name']}» kann «${_vKind(v)['name']}» nicht aufnehmen');
            if (r < 1) _fail('«${c['name']}» ist voll');
          }
        }
        _vehSet(v, c, _meId, false, t);
        return {'ok': true};
      case 'incident/air':
        _needInc();
        return {
          'air': _heli(t),
          'at': t,
          'src': {'name': 'Demo (simuliert)', 'site': ''},
          'err': null,
          'radius_km': 15,
          'now': t,
        };
      case 'air/home':
        _fail('Helikopter ohne Einsatz gibt es im Demo-Modus nicht.', 403);
      case 'incident/end':
        _needLead('Nur die Einsatzleitung kann den Einsatz beenden');
        _endInc(_meId);
        return {'ok': true};
      case 'ex/start':
      case 'ex/release':
        _fail('Vorbereitete Übungen gibt es im Demo-Modus nicht.');
      case 'me/skills': // Ausbildung (Issue #117): im Demo keine
        return {'items': [], 'exp': {}};
      case 'absences':
        return abs
            .where((a) => a['removed'] == 0 && (a['until_at'] == null || (a['until_at'] as int) > t))
            .map((a) => {...a, 'name': _me['name'], 'by_name': _me['name'], 'now': (a['from_at'] as int) <= t ? 1 : 0})
            .toList();
      case 'absence/save':
        final from = _fin(b['from']) ? math.max(_d(b['from']).toInt(), t - 60) : t, until = _fin(b['until']) ? _d(b['until']).toInt() : null;
        if (until != null && until <= math.max(from, t)) _fail('«Bis» muss nach «Von» und in der Zukunft liegen');
        final k = b['kind'] == 'sus' ? 'sus' : 'abs', nt = '${b['note'] ?? ''}'.trim();
        if (b['id'] != null) {
          final a = abs.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == 0).firstOrNull ?? _fail('Eintrag nicht gefunden', 404);
          a.addAll({'from_at': from, 'until_at': until, 'kind': k, 'note': nt.isEmpty ? null : nt});
          return {'ok': true, 'id': a['id']};
        }
        final a = <String, dynamic>{
          'id': _seqAbs++,
          'user_id': _meId,
          'from_at': from,
          'until_at': until,
          'kind': k,
          'note': nt.isEmpty ? null : nt,
          'created_by': _meId,
          'created_at': t,
          'removed': 0,
        };
        abs.add(a);
        return {'ok': true, 'id': a['id']};
      case 'avail/rules': // regelmässige Einsatzzeiten (Issue #180): im Demo keine
        return {'rules': [], 'now': null};
      case 'avail/rule/save':
      case 'avail/rule/remove':
        _fail('Regelmässige Einsatzzeiten gibt es im Demo-Modus nicht.');
      case 'absence/remove':
        final a = abs.where((x) => '${x['id']}' == '${b['id']}' && x['removed'] == 0).firstOrNull ?? _fail('Eintrag nicht gefunden', 404);
        a['removed'] = 1;
        return {'ok': true};
      // Dokumente (Issue #229): im Demo keine Ablage (docBtn ist im Demo aus)
      case 'docs':
        return {'folders': [], 'docs': [], 'cfg': {'view': {}, 'secs': {}, 'n': 5, 'menu_n': 5, 'own': 0}, 'my_view': null};
      case 'doc':
        _fail('Dokumente gibt es im Demo-Modus nicht.', 404);
      case 'hydro/flow': // Fliessgeschwindigkeit an Stationen (Issue #254) braucht den Server
        return {'flow': {}};
      case 'hydro/along':
      case 'hydro/reaches/map': // Ganzer Flusslauf: im Demo keine Abschnitte
        return {'reaches': []};
      case 'hydro':
        final ids = b['ids'] is List ? (b['ids'] as List).map((x) => '$x').toList() : _hy.map((h) => '${h['id']}').toList();
        return {
          'stations': _hy.where((h) => ids.contains(h['id'])).map((h) => {...h, 'at': h['at'] ?? t - 240}).toList(),
          'at': t - 240,
          'err': null,
        };
      case 'overpass':
        final c = _opc[_opKey(b)];
        if (c != null) return c;
        const m = 'Gewässernetz vom Gerät laden';
        throw ApiError(m, 502, {'error': m, 'query': _overpassQ(b), 'servers': _overpass});
      case 'overpass/put':
        if (b['elements'] is List) _opc[_opKey(b)] = {'elements': b['elements']};
        return {'ok': true};
      case 'push/key':
        _fail('Im Demo-Modus gibt es keine Push-Benachrichtigungen.');
      case 'ai/ask':
        _fail('Den AI-Assistenten gibt es im Demo-Modus nicht.');
    }
    _fail('Im Demo-Modus nicht verfügbar', 404);
  }
}

// Einsatzkonzept des Demos (Issue #260), gleich wie CC_D in web/demo.js
const _ccJson = r'''{"id":1,"name":"Reuss Stadt Luzern (Demo)","descr":"Fiktives Beispiel: Lage für eine vermisste Person ab Seebrücke, Posten bis Emmen.","scope":"area","area":[[47.05038,8.31012],[47.05022,8.30606],[47.05027,8.30093],[47.05164,8.29879],[47.05327,8.29626],[47.05418,8.29177],[47.05494,8.28743],[47.05729,8.28519],[47.05927,8.28481],[47.06176,8.28379],[47.06438,8.28324],[47.06733,8.2844],[47.06838,8.28639],[47.07109,8.29339],[47.06843,8.29561],[47.06572,8.28859],[47.06597,8.28842],[47.06418,8.28772],[47.06242,8.28817],[47.05991,8.28919],[47.05825,8.28945],[47.05754,8.28979],[47.05712,8.29295],[47.05595,8.29838],[47.05378,8.30197],[47.05323,8.30203],[47.05328,8.30594],[47.05342,8.30988]],"items":[{"id":1,"kind":"post","name":"Sicherungsposten 1 – Geissmattbrücke","sym":"sw-sp","lat":47.0533,"lon":8.29886,"role":4,"descr":"Wurfsack bereit, Funk Kanal Einsatz","def_on":1},{"id":2,"kind":"point","name":"Gefahrenstelle Nadelwehr","sym":"sw-we","lat":47.05151,"lon":8.30266,"def_on":1},{"id":3,"kind":"point","name":"Sammelplatz Kasernenplatz","sym":"sw-tp","lat":47.05198,"lon":8.29814,"def_on":0},{"id":4,"kind":"post","name":"Beobachtungsposten 2 – Kreuzstutz","sym":"sw-bp","lat":47.05573,"lon":8.28915,"role":4,"def_on":1},{"id":5,"kind":"area","name":"Absperrung Nadelwehr","color":"#d62828","pts":[[47.05206,8.30223],[47.05206,8.30325],[47.05173,8.30341],[47.05173,8.30239]],"def_on":1},{"id":6,"kind":"area","name":"Suchsektor Boot – Reusszopf","color":"#1d7fd1","pts":[[47.06599,8.28534],[47.06665,8.28641],[47.06705,8.28749],[47.06679,8.28776],[47.06635,8.28684],[47.06577,8.28572]],"def_on":1},{"id":7,"kind":"line","name":"Ufersuche rechts – Kreuzstutz","color":"#2a9d5c","pts":[[47.05609,8.29161],[47.05659,8.28915],[47.05777,8.28791],[47.05923,8.28759],[47.06069,8.28738]],"def_on":1},{"id":8,"kind":"ext","name":"Polizei Emmen – Posten Reussbrücke Emmen","abbr":"PO","color":"#1d3557","lat":47.06635,"lon":8.28722,"role":4,"def_on":1},{"id":9,"kind":"msg","name":"Nachricht an alle","text":"Posten gemäss Einsatzkonzept «Reuss Stadt Luzern» beziehen.","def_on":1}]}''';
