// Zustand der nativen Einsatz-App eines Kontos (Gegenstück zum Polling in web/index.html): me, Rollen, Einrückoptionen,
// incident/state alle 4 s (Nachrichten inkrementell über since), Alarme und Hinweise mit den Schlüsseln der Web-App (i:, m:, k:, e:),
// Suchgebiet (area.dart), Standort teilen mit Erkennung «auf dem Gewässer» und «Suchgebiet erreicht» (incident/event).
// Solange die Seite sichtbar ist, meldet ein Herzschlag (setForeground) das Konto als offen: Überwachung (monitor.dart) und
// Standortdienst (track.dart) bleiben dann für dieses Konto still, die Seite teilt selbst. Pausiert die App, übernehmen sie wieder.
// Parallele Einsätze (Issue #167, wie incWatch/setSel in index.html): Api.inc (X-Inc) wählt den angezeigten Einsatz (incsel_<Konto>),
// incident/state mit oth=1 liefert incidents (alle sichtbaren laufenden), others (Lage der übrigen) und my_inc (eigene Teilnahme).
// Man nimmt höchstens an einem teil; der Standort geht immer an den eigenen (der Server wählt ihn bei incident/location selbst).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart' show LatLngBounds;
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../accounts.dart';
import '../i18n.dart' show lsAusMe, tr;
import '../akku.dart';
import '../api.dart';
import '../ausgang.dart';
import '../beacon.dart';
import '../fahrten.dart' show Fahrtenpuffer;
import '../demo.dart';
import '../monitor.dart';
import '../motion.dart';
import '../note_aktion.dart';
import '../notify.dart';
import '../rueckzug_merker.dart';
import '../service.dart';
import '../standort_puffer.dart';
import '../sys.dart';
import '../track.dart';
import '../neu/ausbildungsmangel.dart';
import '../neu/ids.dart';
import '../neu/rangfrage.dart' show voraussetzungFehlt;
import '../sprache.dart';
import '../zustellung.dart';
import '../sounds.dart' show sndRaeumung;
import '../tresor.dart';
import 'abfang_calc.dart';
import 'anfahrt_regeln.dart';
import '../auto/auto_stand.dart';
import '../auto/hinweise.dart';
import '../auto/live.dart';
import '../auto/unterhaltung.dart';
import 'area.dart';
import 'ausbildungen.dart';
import 'docs.dart';
import 'einsatzort_regeln.dart' show Ort;
import 'heading.dart' show headingWatch;
import 'gefahrenkataster_fotos.dart' show katasterBilderSync;
import 'hochwasser_regeln.dart';
import 'hydro.dart' show hyRise;
import 'kartenknoepfe_regeln.dart';
import 'kontrolle_regeln.dart';
import 'meteo.dart' show mtName, mtWhen;
import 'wetter_stand.dart';
import 'raenge.dart';
import 'pois.dart' show poiPts, placePts, placeEff;
import 'rd.dart' show durS;
import 'alarmfrage_regeln.dart';
import 'dienst_regeln.dart';
import 'rueckzug_regeln.dart';
import 'rundgang_ablage.dart' show Rundgangspeicher;
import 'see.dart';
import 'sos.dart' show sosList, sosDist;
import 'stellen_regeln.dart';
import 'status.dart' show stNoPos, stOf, stOn, stSysU;
import 'suchqualitaet.dart';
import 'swept.dart';
import 'tasks.dart' show taskByUser, taskLine, taskPlaceTxt, taskRuns, taskZiel;
import 'photos.dart' show IncPhotos;
import 'fach.dart';
import 'util.dart';
import 'voice.dart';
import 'wasser_regeln.dart';

part 'store_abfang.dart';
part 'store_alarm.dart';
part 'store_alarmfrage.dart';
part 'store_anfahrt.dart';
part 'store_dienst.dart';
part 'store_hochwasser.dart';
part 'store_hydro.dart';
part 'store_knoepfe.dart';
part 'store_meteo.dart';
part 'store_pos.dart';
part 'store_rueckzug.dart';
part 'store_see.dart';
part 'store_swept.dart';
part 'store_task.dart';
part 'store_wetter.dart';

/// Kategorien auf der Karte (VIEW in common.js): Schlüssel, Bezeichnung, Funktion
const viewCatsAll = [
  ('app', 'Einsatzkräfte mit App', ''),
  ('cone', 'Richtungskegel (eigener Standort)', ''), // Issue #317
  ('ext', 'Externe Einsatzkräfte', 'ext'),
  ('res', 'Rettlinge', 'res'),
  ('pls', '{LS}', ''),
  ('ort', 'Einsatzort', 'ort'), // SWRescue/SwiftwaterRescue#246
  ('place', 'Feste Standorte', 'place'),
  ('area', 'Suchgebiet', 'area'),
  ('sw', 'Abgesuchte Strecken', 'swept'), // Issue #243
  ('stellen', 'Einsatzstellen', 'esite'), // SWRescue/SwiftwaterRescue#248
  ('flut', 'Überflutete Fläche', 'flood'),
  ('sperren', 'Sperren', 'flood'),
  ('gefahren', 'Gefahren', 'flood'),
  ('pegelpunkte', 'Pegelpunkte', 'gauge'),
  ('posten', 'Posten des Sicherungsdienstes', ''),
  ('task', 'Aufträge', 'task'), // SWRescue/SwiftwaterRescue#117
  ('pt', 'Markierungen', 'poi'),
  ('ar', 'Bereiche', 'poi'),
  ('ln', 'Linien', 'poi'),
  ('ph', 'Fotos', 'photos'), // Issue #305
  ('mm', 'Nachrichten-Markierungen', 'msg'),
  ('air', 'Helikopter', ''),
  ('veh', 'Fahrzeuge', 'veh'),
  ('hydro', 'Messstationen', 'hydro'),
  ('flow', 'Fliessgeschwindigkeit je Abschnitt', 'hydro'), // Issue #254
  ('meteo', 'Unwetterwarnungen (MeteoSchweiz)', 'meteo'), // Issue #247
  ('geo', 'Geodaten (OpenStreetMap)', 'geo'), // Issue #182, zuerst ausgeblendet
];

/// Grundkarte (Issue #106, MAP_PROVIDERS/mapsSet in common.js): Liste vom Server (maps, map_def in me und incident/state), eingestellt in der Verwaltung,
/// global und je Einsatztyp, je mit Abdeckung (bounds). Die eigene Vektorkarte (vec, PMTiles) gibt es nativ noch nicht.
class MapProv {
  MapProv(this.k, this.label, this.url, this.attr, this.nat, {this.sub = const [], this.bounds});
  final String k, label, url, attr;
  final int nat;
  final List<String> sub;
  final LatLngBounds? bounds;

  /// Quellenangabe als Text (der Server liefert HTML für Leaflet)
  String get attrText => attr.replaceAll(RegExp(r'<[^>]*>'), '').replaceAll('&copy;', '©').replaceAll('&amp;', '&');

  static MapProv? of(J j) {
    if (j['vec'] != null && j['vec'] != 0) return null;
    final b = j['bounds'] is List && (j['bounds'] as List).length == 2 ? (j['bounds'] as List).map((p) => p is List && p.length == 2 ? LatLng(jd(p[0]) ?? 0, jd(p[1]) ?? 0) : null).toList() : null;
    final url = js(j['url']), k = js(j['k']);
    if (k.isEmpty || url.isEmpty) return null;
    return MapProv(k, js(j['label']), url, js(j['attr']), ji(j['nat']) ?? 19,
        sub: js(j['sub']).split('').where((x) => x.isNotEmpty).toList(), bounds: b != null && b[0] != null && b[1] != null ? LatLngBounds(b[0]!, b[1]!) : null);
  }
}

/// Rückfall, bis die Liste vom Server da ist (älterer Server)
final mapFallback = [
  MapProv('swisstopo_sat', 'Luftbild (swisstopo)', 'https://wmts.geo.admin.ch/1.0.0/ch.swisstopo.swissimage/default/current/3857/{z}/{x}/{y}.jpeg', '© swisstopo', 18),
  MapProv('swisstopo', 'Landeskarte (swisstopo)', 'https://wmts.geo.admin.ch/1.0.0/ch.swisstopo.pixelkarte-farbe/default/current/3857/{z}/{x}/{y}.jpeg', '© swisstopo', 18),
  MapProv('osm', 'OpenStreetMap', 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', '© OpenStreetMap-Mitwirkende', 19),
];
const defaultBase = 'swisstopo_sat';

class AlarmItem {
  AlarmItem(this.title, this.body, this.key, this.lvl, [this.kind, this.ksnd]);
  final String title, body, key, lvl;
  final int? kind; // Einsatztyp und Vorgabe des Tons (kritisch, Issue #171)
  final String? ksnd;

  /// Stand schon im Vollbild und wurde von Dringenderem verdrängt: Seine Meldung auf dem Gerät steht noch
  bool gezeigt = false;

  /// Je höher, desto dringender: Räumung, Notruf, Rückfrage «Alles in Ordnung?», Alarm eines Einsatzes, alles Übrige
  int get rang {
    final r = vorRang(key);
    return r >= vorTotmann ? r : (key.startsWith('i:') ? 1 : 0);
  }
}

class Toast {
  Toast(this.text, this.kind, [this.title]);
  final String text, kind; // ok | info | err
  final String? title;
}

class IncStore extends ChangeNotifier with WidgetsBindingObserver {
  IncStore(this.acc);

  /// Gemeinsamer Stand eines Kontos für Handy und Fahrzeugdisplay: Beide leihen denselben, damit sie nie zwei verschiedene zeigen und nur
  /// einmal abfragen. Jeder Aufruf braucht ein [freigeben]; mit dem letzten endet der Stand.
  factory IncStore.leihen(Account acc) {
    final da = _geliehen[acc.id];
    if (da != null && !da.closed && !da.unauth && !da.demo) return da.._leiher += 1;
    final neu = IncStore(acc).._leiher = 1;
    if (!neu.demo) _geliehen[acc.id] = neu;
    return neu;
  }
  static final _geliehen = <String, IncStore>{};
  int _leiher = 1;
  bool _gestartet = false;

  void freigeben() {
    if (--_leiher > 0) return;
    if (identical(_geliehen[acc.id], this)) _geliehen.remove(acc.id);
    dispose();
  }

  /// CarPlay ist mit diesem Stand verbunden (auto/carplay.dart): Er fragt auch bei gesperrtem Handy ab, liest vor und teilt den Standort
  bool auto = false;
  String _autoAuftraegeText = '';
  void autoSetzen(bool an) {
    if (auto == an) return;
    auto = an;
    if (WidgetsBinding.instance.lifecycleState case final l? when l != AppLifecycleState.resumed && l != AppLifecycleState.inactive) _visible = false;
    if (an) {
      _beat();
    } else if (!_visible) {
      if (!demo) setForeground(null);
      _stopPos();
    }
    if (st != null) _anfPruefen();
    unawaited(_syncPos());
    notifyListeners();
  }

  final Account acc;
  late final Api api = acc.api;

  /// Demo-Modus (Issue #74): kein Server, kein Teilen im Hintergrund, kein Dienst, keine Überwachung, nichts gespeichert
  late final bool demo = isDemoAcc(acc);

  J? me;
  List<J> roles = [], modes = [];
  J? st; // letzter Stand von incident/state
  double wtSkew = 0; // Wasserzeit (Issue #241): Serverzeit minus Gerätezeit, damit die Zeiten sekundengenau laufen
  final msgs = <J>[];
  int _lastMsg = 0;

  // ---------- Verknüpfter Einsatz mit Partnerorganisationen (Issue #60, jointMerge in index.html) ----------
  /// gemeinsamer Kanal: Nachrichten aller beteiligten Organisationen (inkrementell über jm)
  final List<J> jMsgs = [];
  int _jLast = 0;
  int? _jId;

  J? get joint => st?['joint'] is Map ? jm(st!['joint']) : null;
  Map<String, String> _jmQ() => _jId != null ? {'jm': '$_jLast'} : {};
  void _jointMerge(J nx) {
    final j = nx['joint'] is Map ? jm(nx['joint']) : null;
    if (j == null) {
      jMsgs.clear();
      _jLast = 0;
      _jId = null;
      return;
    }
    if (ji(j['id']) != _jId) {
      _jId = ji(j['id']);
      jMsgs.clear();
      _jLast = 0;
    }
    for (final m in jl(j['msgs'])) {
      final id = ji(m['id']) ?? 0;
      if (id > _jLast) {
        _jLast = id;
        jMsgs.add(m);
      }
    }
    if (jMsgs.length > 300) jMsgs.removeRange(0, jMsgs.length - 300);
  }
  int? _lastIncId;

  /// Rangsystem; aus, solange der Server es nicht als eingeschaltet meldet (me.ranks)
  Raenge raenge = Raenge.aus;
  Object? _raengeRoh;

  /// Ausbildungen als Voraussetzung; aus, solange der Server sie nicht als eingeschaltet meldet (me.quals)
  Ausbildungen ausbildungen = Ausbildungen.aus;
  Object? _ausbildungenRoh;
  DateTime? _voraussetzungenAt;
  bool _msgInit = false;
  bool _taskInit = false; // Aufträge (store_task.dart): erster Stand gilt als gesehen
  final _taskSeen = <int, num>{}; // eigener Auftrag → zuletzt gesehene Erinnerung
  final _taskReady = <int, num?>{}; // eigener Auftrag → zuletzt gesehene Frist «Bereit bis»
  final _taskReadyOwn = <int, num?>{}; // selbst gesetzte Frist: dazu keine Meldung
  final _taskRun = <int>{}; // eigene laufende Aufträge: ein Abbruch wird gemeldet
  // Ansicht «Anfahrt» (store_anfahrt.dart): Stand je Einsatz, gemerkt unter anf_<Konto>
  int? _anfInc;
  bool? anfOffen; // null = noch nicht entschieden, dann öffnet sie sich nach der Einstellung
  bool anfKarte = false; // kurz die Karte zeigen, die Ansicht bleibt in Gebrauch
  String? anfStufe; // selbst | mitfahrt, null = noch nicht beantwortet (gilt als selbst)
  bool anfTon = true; // Neues vorlesen (Gerät)
  bool anfGeteilt = true; // Navigation im geteilten Bildschirm öffnen (Gerät)
  bool geteiltDa = false; // das Gerät kann es
  final gefahrOk = <String>{}; // quittierte Gefahren
  Set<String>? _gefahrBekannt;
  final fahrt = Fahrtwaechter();
  Laender? _laender;
  String? anfLand; // Land, in dem man gerade ist
  LatLng? _anfLandBei;
  int _anfGemeldet = 0; // letzte Meldung von Gebrauch und Stufe (ms)
  String _anfMeldung = '';
  String _anfKnoepfe = '';
  final _zuOffen = <String, ZuEintrag>{}; // noch zu melden
  final _zuD = <String>{}, _zuS = <String>{}; // schon als zugestellt bzw. gesehen erfasst
  Timer? _zuUhr;
  bool _zuLaeuft = false;
  // Abfangplan (store_abfang.dart): Wahl der Person und der Teams von Hand, Fahrzeiten (s), Versand neuer Fristen
  String? abfWahl;
  final abfHand = <int, int>{}; // Stelle → Person
  Map<String, num> abfFahrt = {};
  String _abfFahrtKey = '', _abfSig = '';
  bool _abfFehler = false;
  Timer? _abfUhr;
  final _abfGesendet = <String, num>{};
  bool ready = false, offline = false, closed = false;
  String? fatal; // Start fehlgeschlagen
  int? offAt; // Zeitpunkt der letzten Verbindung (ms)
  bool unauth = false; // Server hat den Schlüssel abgelehnt
  bool mustChange = false;
  bool pwWeak = false; // Issue #268: Passwort erfüllt die Regeln nicht
  // Passwortregeln (Issue #268) als Hinweis aus me.pw_rules {min, user, common, classes, words}, ohne Angabe (ältere Server) die Vorgaben
  List<String> get pwRules {
    final v = me?['pw_rules'];
    final Map r = v is Map ? v : const {'min': 10, 'user': 1, 'common': 1};
    int n(String k) => (r[k] as num?)?.toInt() ?? 0;
    return [
      'Mindestens ${n('min')} Zeichen',
      if (n('classes') > 0) 'mindestens ${n('classes')} der Zeichenarten Kleinbuchstaben, Grossbuchstaben, Ziffern und Sonderzeichen',
      if (n('user') > 0) 'nicht der Benutzername',
      if (n('common') > 0) 'kein häufiges Passwort',
      if (n('words') > 0) 'keine von der Organisation verbotenen Begriffe',
    ];
  }

  // Suchgebiet
  final nets = <String, NetSlot>{};
  int? _netsInc;
  SearchArea? area;

  /// ETA (Issue #258): wann das Suchgebiet eine Stelle flussabwärts erreicht (Uhrzeit und relativ); pts = Punkte einer Position (Bereiche und Linien:
  /// Mitte und Eckpunkte, es zählt der früheste). Leer, wenn die Stelle schon im Suchgebiet liegt oder nicht flussabwärts davon (etaOf in index.html).
  String etaTxt(Iterable<LatLng?> pts) {
    final a = area;
    if (a == null || inc == null) return '';
    ({num at, double d, bool inside})? best;
    for (final p in pts) {
      if (p == null) continue;
      final e = a.eta(p);
      if (e == null) continue;
      if (e.inside) return '';
      if (best == null || e.at < best.at) best = e;
    }
    if (best == null) return '';
    final at = best.at, t = at - now > 72000 ? fmtDT(at) : fmtHM(at);
    return 'Suchgebiet hier ca. $t (in ${durS((at - now).toDouble())})';
  }
  final _areaLogged = <int>{};

  // eigener Standort
  Position? devPos;
  LatLng? manualPos; // manuell gesetzt (Test), hat Vorrang
  String locStatus = '', locErr = '';
  StreamSubscription<Position>? _posSub;
  int _lastSent = 0;
  LatLng? _lastPos;
  Timer? _hb, _poll, _fg;
  bool _visible = true, _polling = false;

  // Alarme und Hinweise
  final alarmQ = <AlarmItem>[];

  /// Ausgang im Funkloch: vorgemerkte Aktionen, Anzahl für die Anzeige, Notruf noch nicht beim Server
  late final Ausgang ausgang = Ausgang(acc.id);
  int ausgangN = 0;
  bool sosWartet = false;

  /// Fehler beim Annehmen im Alarm-Vollbild: Text und laufende Wiederholung
  String? alarmFehler;

  /// letzte act() wurde vorgemerkt statt gesendet, bzw. ihr Fehlertext
  bool vorgemerkt = false;
  String? letzterFehler;
  AlarmItem? alarm;
  final toasts = StreamController<Toast>.broadcast();
  final _acked = <String>{};

  // Ansicht (pro Gerät, wie localStorage der Web-App)
  SharedPreferences? _sp;
  Set<String> viewHide = {};
  String base = defaultBase;
  List<MapProv> maps = mapFallback;
  String mapDef = defaultBase;
  String _mapsKey = '';
  // Fachkarten (Issue #184): angeboten vom Server, eingeblendet nach Wahl dieses Geräts (fk_an), Deckkraft in % (fk_deckkraft)
  List<FachEbene> fach = [];
  Set<String> fachAn = {};
  int fachDeck = 75;
  int? _baseInc;
  bool autoView = false;
  Set<String> poiHide = {};
  int? _poiInc;
  int msgSeen = 0;

  /// Ereignisse an die Karte (z. B. Einsatz neu: Startansicht)
  final events = StreamController<String>.broadcast();

  /// Funk & Konferenz (Issue #113): Durchsagen, Mithören, Live-Konferenz (voice.dart)
  late final VoiceStore vx = VoiceStore(this);

  // ---------- Parallele Einsätze (Issue #167) ----------
  /// Wunsch von aussen (Antippen einer Alarmmeldung, openAccount): (Konto, Einsatz) anzeigen
  static final selReq = ValueNotifier<(String, int)?>(null);
  int _selGen = 0; // Wahl geändert: laufende Abfrage verwerfen
  bool _again = false;
  List<J>? _incPrev; // laufende Einsätze der letzten Abfrage (Ende der übrigen melden)
  Set<String> othHide = {}; // ausgeblendete übrige Einsätze (oth_hide_<Konto>, wie sw_othhide; Schlüssel othK)

  /// Schlüssel eines Eintrags in others: verknüpfte Einsätze anderer Organisationen `o<Org>-<Einsatz>` (Issue #60), sonst die ID
  static String othK(J o) => js(o['k']).isNotEmpty ? js(o['k']) : '${ji(o['id'])}';

  /// alle laufenden Einsätze, die man sehen darf (leer bei älteren Servern und im Demo)
  List<J> get incidents => jl(st?['incidents']);

  /// Lage der übrigen laufenden Einsätze für die Karte (nur im Einsatz)
  List<J> get others => inc == null ? <J>[] : jl(st?['others']);

  /// Eintrag eines laufenden Einsatzes aus incidents
  J? incOf(int? id) => incidents.where((x) => ji(x['id']) == id).firstOrNull;

  /// Server mit parallelen Einsätzen? (liefert my_inc, auch als null)
  bool get _par => st != null && st!.containsKey('my_inc');

  /// eigene Teilnahme an einem laufenden Einsatz (id, mode, message, kind_name); ältere Server und Demo: nach me
  J? get myInc {
    if (_par) return st!['my_inc'] is Map ? jm(st!['my_inc']) : null;
    return joined ? {'id': inc!['id'], 'mode': myPart!['mode'], 'message': inc!['message'], 'kind_name': kindOf(inc!).name} : null;
  }

  int? get myIncId => ji(myInc?['id']);

  /// angezeigter Einsatz ist nicht der eigene (man nimmt an einem anderen teil)
  bool get otherShown => inc != null && myIncId != null && myIncId != ji(inc!['id']);

  /// angezeigten Einsatz wählen (setSel); 0 = der Server wählt
  Future<void> setSel(int id) async {
    if (api.inc == id && ji(inc?['id']) == id) return;
    api.inc = id;
    _sp?.setInt('incsel_${acc.id}', id);
    _selGen++;
    if (_polling) {
      _again = true;
      return;
    }
    await poll();
  }

  void _onSelReq() {
    final r = selReq.value;
    if (r == null || r.$1 != acc.id) return;
    selReq.value = null;
    unawaited(setSel(r.$2));
  }

  void setOthHide(String id, bool hide) {
    hide ? othHide.add(id) : othHide.remove(id);
    _sp?.setStringList('oth_hide_${acc.id}', othHide.toList());
    notifyListeners();
  }

  /// Alarme und Ende der übrigen Einsätze melden (der angezeigte wie bisher); true = neu alarmiert ohne eigene Teilnahme, Anzeige gewechselt
  bool _incWatch(J nx) {
    if (nx['incidents'] is! List) return false;
    final il = jl(nx['incidents']), cur = nx['incident'] is Map ? (ji(jm(nx['incident'])['id']) ?? 0) : 0;
    var sw = false;
    if (cur != 0 && api.inc != cur) {
      api.inc = cur; // gewählter beendet bzw. erste Abfrage: der Server hat gewählt
      _sp?.setInt('incsel_${acc.id}', cur);
    }
    final nme = nx['me'] is Map ? jm(nx['me']) : null, inNow = nme != null && nme['left_at'] == null && nme['mode'] != 'declined';
    for (final x in il) {
      final id = ji(x['id']) ?? 0, k = '${x['kind_name'] ?? 'Einsatz'}';
      if (!jb(x['alarm']) || jb(x['joined'])) continue;
      // «später» fällig: auch der angezeigte Einsatz alarmiert nochmals; sonst kein Alarm, wenn quittiert oder beantwortet (Issue #180)
      final faellig = _spaeterFaellig(x);
      if (!faellig && (id == cur || _acked.contains('i:$id') || x['reply'] != null)) continue;
      final lv = js(x['level']).isEmpty ? 'crit' : js(x['level']); // auch none: Vollbild in der App (Issue #226)
      final kd = jl(nx['kinds']).where((y) => ji(y['id']) == ji(x['kind_id'])).firstOrNull;
      notify(k.toUpperCase(), js(x['message']), 'i:$id', lv, kind: ji(x['kind_id']), ksnd: kd?['snd'] as String?);
      // Im Sicherungsdienst zeigt der Alarm gleich den Ernstfall: Man nimmt am Ernstfall zusätzlich teil
      final ernstfall = x['dienst'] != null && nx['my_inc'] is Map && ji(jm(nx['my_inc'])['id']) == ji(x['dienst']);
      if (!sw && (ernstfall || (nx['my_inc'] == null && !inNow))) {
        sw = true;
        api.inc = id;
        _sp?.setInt('incsel_${acc.id}', id);
      }
    }
    final p = _incPrev, oid = ji(inc?['id']);
    if (p != null) {
      for (final x in p) {
        final id = ji(x['id']);
        if (il.any((y) => ji(y['id']) == id) || id == cur || (cur == 0 && id == oid)) continue;
        final el = js(x['end_level']).isEmpty ? 'normal' : js(x['end_level']), k = '${x['kind_name'] ?? 'Einsatz'}';
        if (jb(x['alarm']) || jb(x['mine'])) notify('${k.toUpperCase()} BEENDET', '$k beendet.', 'e:$id', el);
      }
    }
    _incPrev = il;
    return sw;
  }

  /// «Komme später» fällig (Issue #180): Die Zeit ist um, man nimmt noch nicht teil und der Einsatztyp alarmiert nochmals.
  /// Gibt einmal je Rückmeldung true und gibt dafür den quittierten Alarm des Einsatzes wieder frei (der Server schickt dazu einen Push).
  bool _spaeterFaellig(J x) {
    final id = ji(x['id']), at = jn(x['comes_at']);
    if (id == null || at == null || x['reply'] != 'later' || !jb(x['later_realarm']) || at > now) return false;
    final k = 'r:$id:${at.toInt()}';
    if (_acked.contains(k)) return false;
    _acked.remove('i:$id');
    _ack(k);
    return true;
  }

  // Felder der Teil-Dateien store_hydro.dart und store_alarm.dart (Extensions haben keine Felder)
  Map<String, J> hyData = {};
  Map<String, J> hyFlow = {}; // Fliessgeschwindigkeit je Station (hydro/flow, Issue #254)
  bool hyFlowOk = false;
  String? hyErr;
  List<J>? hyAll; // alle Stationen (Suche im Profil), einmal geladen
  int _hyAt = 0;
  String _hyKey = '';
  bool _hyBusy = false;
  // abgesuchte Strecken (Issue #243, store_swept.dart): Standortraster und Markierungen (incident/swept), Abschnitte aus dem Suchgebiet
  final swPts = <String, List<num?>>{}, swMk = <String, List<num?>>{};
  // Suchqualität (SWRescue/SwiftwaterRescue#215): frühere Zeiten je Rasterzelle, Weiteres je Markierung, Bewertung je Abschnitt und Seite
  final _swPtsFr = <String, List<num>>{};
  final _swMkX = <String, J>{};
  Suchbewertung? swBewertung;
  Map<String, Map<String, Suchqualitaet>>? swQual;
  int? _swInc;
  String? _swV;
  num _swMax = 0;
  bool _swBusy = false;
  List<SwSeg> swSegs = [];
  Map<String, SwRun> swRuns = {};
  // Suche am See (store_see.dart): Seeflächen je Ausschnitt, Suchfelder, weggelassene Peilungen und gewählte Felder
  final _seen = <String, List<Seeflaeche>>{}, _seenWieder = <String, int>{}, _seenLaedt = <String>{};
  List<Suchfeld> seeFelder = const [];
  bool zuVieleFelder = false;
  final peilungenAus = <String>{}, feldwahl = <String>{};
  J? mtData; // Unwetterwarnungen (Issue #247, store_meteo.dart): Antwort der Route meteo
  int _mtAt = 0;
  bool _mtBusy = false;
  String _mtMode = '';
  /// Regenradar, Regenprognose, Blitzgebiete und Wind (wetter_stand.dart, store_wetter.dart); meldet sich selbst, unabhängig von diesem Stand
  late final Wetterstand wetter = Wetterstand(api, sichtbar: () => _visible);
  bool flAll = false;
  List<J> flMap = [];
  String? _flMapV;
  bool _flMapBusy = false;
  Set<int>? _sosKnown;
  // Rückzugsalarm (store_rueckzug.dart): laufender Alarm und sein Einsatz, Antwort dieses Geräts, bis der Server sie kennt
  int? _rzId, _rzInc, _rzZugestellt;
  (int, String)? _rzLokal;
  bool _rzNoteWartet = false; // die Antwort aus dem Knopf einer Meldung wartet auf das Netz
  int _rzGen = 0, _rzSendet = 0;
  bool _rzErneut = false; // die Einsatzleitung alarmiert nochmals
  int _rzErneutN = 0;
  String _rzTonFuer = '', _rzStillFuer = '';
  Timer? _rzUhr;
  String? rzFehler; // Antwort abgelehnt: Text im Vollbild
  String rzGrund = 'pegel'; // vorgewählter Grund, z. B. aus der Unwetterwarnung geöffnet
  bool _pkSendet = false; // Antwort auf die Postenkontrolle ist unterwegs (store_dienst.dart)
  (int, String)? _raeumung; // gemeldete Räumung: Dienst und Kennung
  // Rückfrage bei einem weiteren Alarm (store_alarmfrage.dart): hier gezeigt, hier beantwortet oder geschlossen, klingelt noch
  final _afGesehen = <int>{}, _afWeg = <int>{}, _afKlingelt = <int>{};
  bool dmMotion = false; // Totmann (Issue #242): ich werde überwacht und der Bewegungssensor ist eingeschaltet

  /// notifyListeners für die Extensions in den Teil-Dateien (dort als @protected nicht erlaubt)
  void _changed() => notifyListeners();

  // ---------- Hilfen ----------
  int get uid => ji(me?['id']) ?? acc.uid;
  J? get inc => st?['incident'] is Map ? jm(st!['incident']) : null;
  /// Kategorie des laufenden Einsatzes (Feedback zu #164): 0 Primäreinsatz, 1 Sekundäreinsatz, 2 Freies Ereignis; Einrückoptionen und Spezialrollen gelten je für eine Kategorie
  int get incCat => inc?['kind'] is Map ? (ji(jm(inc!['kind'])['sec']) ?? 0) : 0;
  List<J> get iModes => modes.where((x) => (ji(x['sec']) ?? 0) == incCat).toList();
  List<J> get iRoles => roles.where((r) => (ji(r['sec']) ?? 0) == incCat).toList();
  J? get myPart => st?['me'] is Map ? jm(st!['me']) : null;
  num get now => jn(st?['now']) ?? DateTime.now().millisecondsSinceEpoch / 1000;
  bool get joined {
    final m = myPart;
    return inc != null && m != null && m['left_at'] == null && m['mode'] != 'declined';
  }

  /// Eigene Rückmeldung auf das Aufgebot (Issue #180): kind no («komme nicht»), later («komme später», comes_at) oder null;
  /// can: aufgeboten und nicht dabei, also darf man so antworten
  J get reply => st?['reply'] is Map ? jm(st!['reply']) : const {};
  String? get replyKind => js(reply['kind']).isEmpty ? null : js(reply['kind']);
  bool get canReply => jb(reply['can']) && !joined;
  /// so viele nehmen mit dieser Einrückoption teil (Zähler auf den Tasten des Alarms)
  int modeCount(String? code) => ji(jm(st?['mode_counts'] ?? {})[code]) ?? 0;
  /// Rückmeldungen aller Alarmierten (Zahlen für alle, Namen nur für die Leitung); null ohne laufenden Einsatz
  J? get replies => st?['replies'] is Map ? jm(st!['replies']) : null;

  bool get canManage => jb(st?['can_manage']);

  /// Einsatzort (SWRescue/SwiftwaterRescue#246): ältere Server kennen die Funktion nicht, darum anders als [feat] nur, wenn sie genannt ist.
  /// Ohne Einsatz an, wenn sie für einen der Einsatztypen an ist.
  bool get ortOn {
    final f = jm(st?['features'] ?? (inc != null ? null : (me ?? const {})['features']));
    return inc != null ? f['ort'] == 1 : f.values.any((x) => x is Map && x['ort'] == 1);
  }

  J? get ort => ortOn && inc?['ort'] is Map ? jm(inc!['ort']) : null;

  /// Mit «Adresse suchen» gefundener Punkt, nur auf diesem Gerät
  Ort? gesucht;
  void setGesucht(Ort? o) {
    gesucht = o;
    ping();
  }

  bool get exLead => jb(st?['ex_lead']);
  List<J> get participants => jl(st?['participants']);
  List<J> get externals => feat('ext') ? jl(st?['externals']) : [];
  List<J> get rescuees => jl(st?['rescuees']);
  List<J> get pois => jl(st?['pois']);
  List<J> get places => feat('place') ? jl(st?['places']) : [];
  List<J> get placeCats => jl(st?['place_cats']);

  J modeOf(String? k) => modes.firstWhere((x) => x['code'] == k, orElse: () => {'code': k, 'name': k ?? '', 'share_location': 1, 'active': 0, 'lead_rights': 0, 'counts': 1});
  bool shares(String? k) => jb(modeOf(k)['share_location']);
  bool leadMode(String? k) => jb(modeOf(k)['lead_rights']);
  /// Nötiger Rang einer Einrückoption oder Spezialrolle ([art]) im Einsatztyp des angezeigten Einsatzes
  Rang? mindestrang(String art, J x) => raenge.mindestrang(art, x['id'], inc?['kind_id']);

  /// Nötiger Rang, wenn ich diese Einrückoption oder Spezialrolle nicht selbst wählen kann, sonst null
  Rang? gesperrt(String art, J x) => raenge.gesperrt(art, x['id'], inc?['kind_id'],
      person: uid, leitung: canManage, leitungsfunktion: jb(x[art == 'einrueckoption' ? 'lead_rights' : 'is_lead']), niemandFuehrt: st?['fue'] is! Map || jm(st!['fue'])['id'] == null);

  /// Was mir an Ausbildungen fehlt, wenn ich diese Einrückoption oder Spezialrolle darum nicht selbst wählen kann, sonst null. Offen wie
  /// beim Rang mit Leitungsrechten oder für eine Leitungsfunktion, solange niemand führt; dann fragt der Server nach.
  Ausbildungsmangel? ausbildungGesperrt(String art, J x) =>
      canManage || (jb(x[art == 'einrueckoption' ? 'lead_rights' : 'is_lead']) && (st?['fue'] is! Map || jm(st!['fue'])['id'] == null)) ? null : ausbildungen.fehltMir(art, x['id'], inc?['kind_id']);

  /// Rang oder Ausbildung sperrt die eigene Wahl
  bool wahlGesperrt(String art, J x) => gesperrt(art, x) != null || ausbildungGesperrt(art, x) != null;

  /// Voraussetzungen einer Einrückoption oder Spezialrolle, z. B. «ab Rang Offizier · Ausbildung: Taucher»; leer ohne Vorgabe
  String voraussetzung(String art, J x) => [
        if (mindestrang(art, x) case final r?) rangAb(r),
        if (ausbildungen.text(art, x['id'], inc?['kind_id']) case final t when t.isNotEmpty) ausbildungNoetig(t),
      ].join(' · ');

  /// Dasselbe als Zusatz zum Namen in Klammern
  String mitVoraussetzung(String art, J x) {
    final v = voraussetzung(art, x);
    return v.isEmpty ? '' : ' ($v)';
  }

  /// Warum eigene Einträge gesperrt sind, je eine Zeile für Rang und Ausbildung
  List<String> gesperrtTexte(String art, Iterable<J> l) => [
        if (l.any((x) => gesperrt(art, x) != null)) rangGesperrtText(raenge.von(uid)),
        if (l.any((x) => ausbildungGesperrt(art, x) != null)) ausbildungGesperrtText(),
      ];

  /// Hinweis zur Ausbildung, bevor [person] die Funktion übernimmt (art und id wie bei den Mindesträngen)
  String? ausbildungHinweis(String art, Object? id, Object? person, [Object? typ]) => ausbildungen.hinweis(art, id, person, typ: typ, ich: person == uid);

  /// Name einer Person mit ihrem Rang für Auswahllisten
  String mitRang(Object? person, String name) {
    final r = raenge.von(person);
    return r == null ? name : '$name (${r.name})';
  }

  /// Ränge laden, nur bei eingeschaltetem Rangsystem. Bei einem Fehler gilt der letzte Stand.
  Future<void> raengeLaden() async {
    if (!jb(me?['ranks'])) {
      _raengeRoh = null;
      raenge = Raenge.aus;
      return;
    }
    try {
      final r = (await api.call('ranks'))['data'];
      _raengeRoh = r;
      raenge = Raenge.ausJson(r);
      _changed();
    } catch (_) {}
  }

  /// Ausbildungen laden, nur eingeschaltet. Bei einem Fehler gilt der letzte Stand.
  Future<void> ausbildungenLaden() async {
    if (!jb(me?['quals'])) {
      _ausbildungenRoh = null;
      ausbildungen = Ausbildungen.aus;
      return;
    }
    try {
      final r = (await api.call('quals'))['data'];
      _ausbildungenRoh = r;
      ausbildungen = Ausbildungen.ausJson(r);
      _changed();
    } catch (_) {}
  }

  DateTime? _meAt;
  Future<void> voraussetzungenLaden() async {
    _voraussetzungenAt = DateTime.now();
    await Future.wait([raengeLaden(), ausbildungenLaden()]);
  }

  /// Ränge, Ausbildungen und Vorgaben ändern sich selten: alle fünf Minuten und bei einem neuen Einsatz
  void _voraussetzungenFrisch() {
    _umfangFrisch();
    final t = _voraussetzungenAt;
    if ((jb(me?['ranks']) || jb(me?['quals'])) && (t == null || DateTime.now().difference(t).inMinutes >= 5)) unawaited(voraussetzungenLaden());
  }

  /// Was die Organisation ein- und ausschaltet, gilt in der offenen App spätestens nach einer Viertelstunde; nie während eines Einsatzes
  void _umfangFrisch() {
    final t = _meAt;
    if (demo || inc != null || t == null || DateTime.now().difference(t).inMinutes < 15) return;
    _meAt = DateTime.now();
    unawaited(reloadMe());
  }

  J? roleOf(dynamic id) => id == null ? null : roles.where((r) => '${r['id']}' == '$id').firstOrNull;
  bool can(String p) => (me?['perms'] is List) && (me!['perms'] as List).contains(p);

  /// Modul der Lizenz eingeschaltet? Ohne Angabe (älterer Server) gelten alle.
  bool modul(String m) => switch (me?['module']) { final List l => l.contains(m), _ => true };

  /// Einzelne Funktion für die ganze Organisation eingeschaltet, z. B. «org.mitteilungen»? Ohne Angabe (älterer Server) gelten alle.
  bool funktion(String f) => switch (me?['funktionen']) { final List l => l.contains(f), _ => true };

  /// Fahrzeugdisplay (CarPlay, Android Auto) eingeschaltet? Anders als [modul] nur, wenn der Server es ausdrücklich nennt.
  bool get autoOn => me?['module'] is List && (me!['module'] as List).contains(autoModul);
  bool get isAdmin => jb(me?['is_admin']);

  String get csys => js(me?['coord_sys']).isNotEmpty ? js(me!['coord_sys']) : (js(me?['coord_default']).isNotEmpty ? js(me!['coord_default']) : 'lv95');
  String fc(dynamic lat, dynamic lon) => fmtC(jd(lat), jd(lon), csys);
  /// Einheit der Geschwindigkeiten (Issue #259): eigene Wahl, sonst Standard der Organisation, sonst m/s
  String get spdU => js(me?['speed_unit']).isNotEmpty ? js(me!['speed_unit']) : (js(me?['speed_default']).isNotEmpty ? js(me!['speed_default']) : 'ms');
  String spd(dynamic ms) => fmtSpd(jd(ms), spdU);
  String kmh(dynamic k) => fmtKmh(jd(k), spdU);
  String fcs(dynamic lat, dynamic lon, [String pre = ' · ', String post = '']) {
    final t = fc(lat, lon);
    return t.isEmpty ? '' : '$pre$t$post';
  }

  /// Funktion an? Im Einsatz gemäss features, ohne Einsatz an, wenn für einen der Einsatztypen an (feat)
  bool feat(String k) {
    final i = inc, f = st?['features'];
    if (i != null && f is Map) return f[k] != 0 && !(k == 'rd' && amSee) && !(k == 'hydro' && _ohnePegel);
    final m = (i == null && f is Map) ? f : me?['features'];
    if (m is! Map || m.isEmpty) return true;
    return m.values.any((x) => x is! Map || x[k] != 0);
  }

  List<(String, String, String)> viewCats() =>
      viewCatsAll.where((v) => v.$1 == 'air' ? jb(st?['air']) : v.$1 == 'geo' ? feat('geo') && geoKinds.isNotEmpty : v.$1 == 'veh' ? (st?['veh'] is Map) : v.$1 == 'meteo' ? mtOn : v.$1 == 'stellen' ? stellenOn : const {'flut', 'sperren', 'gefahren'}.contains(v.$1) ? flutAn : v.$1 == 'pegelpunkte' ? pegelAn : v.$1 == 'sw' ? swOn : v.$1 == 'task' ? taskOn : v.$1 == 'posten' ? dienst != null : v.$1 == 'ort' ? ortOn : (v.$3.isEmpty || feat(v.$3))).toList(); // Fahrzeuge nur, wenn der Server sie liefert (Issue #177)

  /// Objektarten der Geodaten-Ebene, die die Verwaltung anbietet (Issue #182)
  List<J> get geoKinds => jl(st?['geo_kinds']).where((k) => jb(k['live'])).toList();

  /// aufgeklappte Gruppen im Fenster «Ansicht», pro Gerät (view_open; Unterlisten standardmässig zu, viewFold im Web)
  Set<String> viewOpen = {};
  void toggleViewOpen(String k) {
    viewOpen.contains(k) ? viewOpen.remove(k) : viewOpen.add(k);
    _sp?.setStringList('view_open', viewOpen.toList());
    notifyListeners();
  }

  /// Rückfrage der Kartenseite vor dem Navigieren (Sperre auf dem Weg); null = abgebrochen
  Future<Naviziel?> Function(Naviziel ziel)? naviFrage;
  HwWahl _hwWahl = HwWahl(); // SWRescue/SwiftwaterRescue#248, siehe hwWahl

  /// ausgeblendete Gefahrentypen der Unwetterwarnungen, pro Gerät (mt_off; nur Kartenebene)
  Set<String> mtOff = {};
  void setMtOff(String k, bool off) {
    off ? mtOff.add(k) : mtOff.remove(k);
    _sp?.setStringList('mt_off', mtOff.toList());
    notifyListeners();
  }

  /// ausgeblendete Objektarten der Geodaten-Ebene, pro Gerät (geo_off)
  Set<String> geoOff = {};
  void setGeoOff(String k, bool off) {
    off ? geoOff.add(k) : geoOff.remove(k);
    _sp?.setStringList('geo_off', geoOff.toList());
    notifyListeners();
  }
  bool vis(String k) => !viewHide.contains(k);

  /// Art des Einsatzes (kindOf)
  ({String name, String color}) kindOf(J x) => js(x['kind_name']).isNotEmpty
      ? (name: js(x['kind_name']), color: js(x['kind_color']))
      : (jb(x['is_exercise']) ? (name: 'Übung', color: '#1d7fd1') : (name: 'Einsatz', color: '#ff4d2e'));

  // ---------- Start ----------
  Future<void> start() async {
    if (_gestartet) return;
    _gestartet = true;
    WidgetsBinding.instance.addObserver(this);
    _sp = await SharedPreferences.getInstance();
    _loadView();
    api.inc = demo ? 0 : (_sp!.getInt('incsel_${acc.id}') ?? 0);
    othHide = (_sp!.getStringList('oth_hide_${acc.id}') ?? []).toSet();
    selReq.addListener(_onSelReq);
    rueckzugStand.addListener(_onRueckzug);
    _onSelReq();
    unawaited(anfStart());
    try {
      final a = await accState(acc.id);
      _acked.addAll((_sp!.getStringList('ack_${acc.id}') ?? []));
      _acked.addAll(a.tags.where((t) => !t.startsWith('i:') && !t.startsWith('t:') && !istPk(t) && !istRaeum(t))); // Alarme (auch Testalarm) zeigt die App trotzdem als Vollbild // Nachrichten und Einsatzende, die schon gemeldet wurden, nicht nochmals
    } catch (_) {}
    _beat();
    _fg = Timer.periodic(const Duration(seconds: 5), (_) => _beat());
    await boot();
  }

  Future<void> boot() async {
    fatal = null;
    unawaited(_ausgangStand()); // vorgemerkte Aktionen aus der letzten Sitzung
    try {
      me = jm((await api.call('me'))['me']);
      _meAt = DateTime.now();
      unawaited(lsAusMe(acc.id, me)); // Kürzel der letzten Sichtung (Issue #129)
      unawaited(Beacons.putMe(acc.id, me)); // Fahrzeuge (Issue #177)
      unawaited(sperreMerken(acc.id, me)); // Sperrbildschirm der Meldungen (Einstellung der Organisation)
      unawaited(docOffSync(this)); // Dokumente offline (Issue #229)
      mustChange = jb(me!['must_change']);
      pwWeak = jb(me!['pw_weak']);
      if (mustChange) {
        ready = true;
        notifyListeners();
        return;
      }
      roles = jl((await api.call('roles'))['data']);
      modes = jl((await api.call('modes'))['data']);
      await voraussetzungenLaden();
      await _knoepfeBehalten();
      _bootMerken();
      offline = false;
    } on ApiError catch (e) {
      if (e.unauth) {
        unauth = true;
        notifyListeners();
        return;
      }
      // offline: gemerkte Anmeldung und letzten Stand zeigen (bootOffline)
      final b = await Tresor.textLesen(_sp?.getString('boot_${acc.id}'));
      if (!e.offline || b == null) {
        fatal = e.message;
        notifyListeners();
        _poll?.cancel();
        _poll = Timer(const Duration(seconds: 5), boot);
        return;
      }
      final j = jm(jsonDecode(b));
      me = jm(j['me']);
      unawaited(lsAusMe(acc.id, null)); // offline: zuletzt bekanntes Kürzel der Organisation
      roles = jl(j['roles']);
      modes = jl(j['modes']);
      raenge = Raenge.ausJson(_raengeRoh = j['ranks']);
      ausbildungen = Ausbildungen.ausJson(_ausbildungenRoh = j['quals']);
      final l = await Tresor.textLesen(_sp?.getString('last_${acc.id}'));
      if (l != null) {
        st = jm(jsonDecode(l));
        msgs.addAll(jl(st!['messages']));
        _lastMsg = msgs.fold(0, (a, m) => (ji(m['id']) ?? 0) > a ? ji(m['id'])! : a);
        _lastIncId = ji(inc?['id']);
        _msgInit = true;
      }
      _meAt = DateTime.now(); // gemerkter Stand: mit Netz nach einer Viertelstunde neu laden
      offline = true;
      offAt ??= _sp?.getInt('lastAt_${acc.id}') ?? DateTime.now().millisecondsSinceEpoch;
    }
    _mapsSet(me);
    _baseSync();
    ready = true;
    notifyListeners();
    await poll();
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => poll());
  }

  /// Anmeldung für den Start ohne Netz merken
  void _bootMerken() => unawaited(_merken('boot_${acc.id}', jsonEncode({'me': me, 'roles': roles, 'modes': modes, 'ranks': ?_raengeRoh, 'quals': ?_ausbildungenRoh})));

  /// Nach geänderten persönlichen Einstellungen
  Future<void> reloadMe() async {
    try {
      final knoepfe = me?['knoepfe'];
      me = jm((await api.call('me'))['me']);
      if (knoepfe != null) me!.putIfAbsent('knoepfe', () => knoepfe);
      unawaited(Beacons.putMe(acc.id, me)); // Fahrzeuge (Issue #177)
      unawaited(voraussetzungenLaden());
      notifyListeners();
    } catch (_) {}
  }

  void _loadView() {
    final p = _sp!;
    viewHide = (p.getStringList('v_hide') ?? []).toSet();
    // Geodaten-Ebene (Issue #182) auf jedem Gerät zuerst ausgeblendet (VIEW_OFF)
    if (!(p.getBool('v_def_geo') ?? false)) {
      viewHide.add('geo');
      p.setStringList('v_hide', viewHide.toList());
      p.setBool('v_def_geo', true);
    }
    geoOff = (p.getStringList('geo_off') ?? []).toSet();
    mtOff = (p.getStringList('mt_off') ?? []).toSet();
    viewOpen = (p.getStringList('view_open') ?? []).toSet();
    wetter.wahlLaden(p);
    fachAn = (p.getStringList('fk_an') ?? []).toSet();
    fachDeck = fachDeckkraft(p.getInt('fk_deckkraft'));
    flAll = p.getBool('fl_all') ?? false;
    final b = p.getString('v_base');
    base = _hasMap(b) ? b! : defaultBase;
    autoView = p.getBool('v_auto') ?? false;
  }

  void setVis(Iterable<String> keys, bool on) {
    for (final k in keys) {
      on ? viewHide.remove(k) : viewHide.add(k);
    }
    _sp?.setStringList('v_hide', viewHide.toList());
    notifyListeners();
    if (keys.contains('meteo')) unawaited(meteoPoll()); // Unwetterwarnungen erst laden, wenn eingeblendet (Issue #247)
  }

  /// Im Einsatz gilt die Wahl bis zum Einsatzende (`v_base_<Konto>_<Einsatz>`), ohne Einsatz `v_base`
  void setBase(String k) {
    if (!_hasMap(k)) return;
    base = k;
    _sp?.setString(_baseInc != null && _baseInc != 0 ? 'v_base_${acc.id}_$_baseInc' : 'v_base', k);
    notifyListeners();
  }

  /// eingeblendete unter den angebotenen Fachkarten, in der Reihenfolge des Katalogs
  List<FachEbene> get fachSichtbar => fach.where((e) => fachAn.contains(e.k)).toList();

  void setFach(Iterable<String> keys, bool on) {
    for (final k in keys) {
      on ? fachAn.add(k) : fachAn.remove(k);
    }
    _sp?.setStringList('fk_an', fachAn.toList());
    notifyListeners();
  }

  void setFachDeck(num v) {
    fachDeck = fachDeckkraft(v);
    _sp?.setInt('fk_deckkraft', fachDeck);
    notifyListeners();
  }

  bool _hasMap(String? k) => k != null && maps.any((m) => m.k == k);
  MapProv get prov => maps.firstWhere((m) => m.k == base, orElse: () => maps.first);

  /// Liste vom Server übernehmen; true = geändert
  bool _mapsSet(J? src) {
    if (src != null && src['overlays'] is List) fach = fachListe(src['overlays']);
    if (src == null || src['maps'] is! List) return false;
    final key = jsonEncode([src['maps'], src['map_def']]);
    if (key == _mapsKey) return false;
    final l = jl(src['maps']).map(MapProv.of).whereType<MapProv>().toList();
    if (l.isEmpty) return false;
    _mapsKey = key;
    maps = l;
    mapDef = _hasMap(js(src['map_def'])) ? js(src['map_def']) : l.first.k;
    return true;
  }

  /// Wie baseSync in index.html: beim ersten Mal in einem Einsatz die eigene Wahl für diesen Einsatz, sonst die Standardkarte des Einsatztyps;
  /// ohne Einsatz v_base. Nicht mehr erlaubte Karten fallen auf den Standard zurück.
  void _baseSync() {
    final id = ji(inc?['id']) ?? 0, ch = _mapsSet(st);
    if (!ch && id == _baseInc && _hasMap(base)) return;
    if (!(id == _baseInc && _hasMap(base))) {
      final sv = _sp?.getString(id != 0 ? 'v_base_${acc.id}_$id' : 'v_base');
      base = _hasMap(sv) ? sv! : mapDef; // im Einsatz ohne eigene Wahl: Standard des Einsatztyps
    }
    if (st != null && _baseInc != id) {
      for (final k in _sp?.getKeys().where((k) => k.startsWith('v_base_${acc.id}_') && k != 'v_base_${acc.id}_$id' && !incidents.any((x) => k == 'v_base_${acc.id}_${x['id']}')).toList() ?? <String>[]) {
        _sp?.remove(k); // Wahl beendeter Einsätze verwerfen
      }
    }
    _baseInc = id;
  }

  void setAuto(bool on) {
    autoView = on;
    _sp?.setBool('v_auto', on);
    notifyListeners();
  }

  /// ausgeblendete Markierungen, Bereiche und feste Standorte je Einsatz (`sw_poihide_<id>`, ohne Einsatz 0)
  void _poiHideLoad() {
    final id = ji(inc?['id']) ?? 0;
    if (_poiInc == id) return;
    _poiInc = id;
    poiHide = (_sp?.getStringList('poihide_${acc.id}_$id') ?? []).toSet();
    msgSeen = _sp?.getInt('msgseen_${acc.id}_$id') ?? 0;
  }

  void setPoiHidden(Iterable<String> keys, bool hide) {
    _poiHideLoad();
    for (final k in keys) {
      hide ? poiHide.add(k) : poiHide.remove(k);
    }
    _sp?.setStringList('poihide_${acc.id}_${_poiInc ?? 0}', poiHide.toList());
    notifyListeners();
  }

  void setMsgSeen(int id) {
    if (id <= msgSeen) return;
    msgSeen = id;
    _sp?.setInt('msgseen_${acc.id}_${_poiInc ?? 0}', id);
  }

  /// Ergebnisse eines Rundgangs, die auf das Netz warten; was der Server ablehnt, soll auch auf der Karte auffallen
  Future<void> _rundgangSenden() async {
    try {
      final r = await Rundgangspeicher.fuer(acc.id).nachsenden(api);
      if (r.abgelehnt.isNotEmpty) toast('Ergebnis eines Rundgangs abgelehnt: ${r.abgelehnt.first.$2}', 'err');
    } catch (_) {}
  }

  // ---------- Polling ----------
  Future<void> poll() async {
    if (_polling || closed || mustChange) return;
    _polling = true;
    final g = _selGen;
    unawaited(ausgangSenden()); // Funkloch: vorgemerkte Aktionen, unabhängig vom Stand
    if (api.neu && !demo) unawaited(Fahrtenpuffer.fuer(acc.id).nachsenden(api).then((_) {}, onError: (_) {})); // Fahrten und Schäden
    if (api.neu && !demo) unawaited(_rundgangSenden()); // Ergebnisse eines Rundgangs (SWRescue/SwiftwaterRescue#403)
    final rzStand = await _rzVorher() ? _rzGen : -1; // seither beantwortet: Dieser Stand kennt die Antwort noch nicht
    try {
      var nx = await api.call('incident/state', query: {'since': '$_lastMsg', ...vx.query(), 'oth': '1', ..._jmQ()});
      if (g != _selGen) {
        _again = true; // Wahl inzwischen geändert: diese Antwort gilt nicht mehr
        return;
      }
      // neu alarmiert zu einem anderen Einsatz ohne eigene Teilnahme: diesen anzeigen
      if (_incWatch(nx)) nx = await api.call('incident/state', query: {'since': '0', ...vx.query(), 'oth': '1'});
      _jointMerge(nx);
      _askBt(nx);
      if (nx['test_alarm'] is Map) { // persönlicher Testalarm (Issue #218), Stufe wie ein Alarm
        final t = jm(nx['test_alarm']);
        notify(js(t['t']), js(t['b']), js(t['tag']), js(t['lvl']));
      }
      // Wasserzeit (Issue #241): Warnungen an die Person und die Einsatzleitung, entdoppelt über den Schlüssel w:<id>:<Stufe>
      if (jn(nx['now']) != null) wtSkew = jn(nx['now'])! - DateTime.now().millisecondsSinceEpoch / 1000;
      for (final a in jl(nx['alerts'])) {
        notify(js(a['t']), js(a['b']), js(a['tag']), js(a['lvl']));
      }
      _sosPoll(nx);
      _dmPoll(nx); // Totmann (Issue #242)
      final i = nx['incident'] is Map ? jm(nx['incident']) : null;
      if (i != null) {
        final id = ji(i['id'])!, lv = js(nx['level']).isEmpty ? 'crit' : js(nx['level']);
        // Stufe für Nachrichten je Einsatztyp (Issue #168), ältere Server ohne msg_level wie bisher
        final cr = js(nx['msg_level']).isNotEmpty ? js(nx['msg_level']) : (lv == 'none' ? 'low' : lv), kr = cr == 'none' ? 'low' : cr;
        if (_lastIncId != id) {
          _lastIncId = id;
          _voraussetzungenAt = _voraussetzungenAt?.subtract(const Duration(minutes: 4, seconds: 30)); // neu laden, ausser gerade eben beim Start
          _lastMsg = 0;
          _msgInit = false;
          _taskInit = false;
          _taskSeen.clear();
          _taskReady.clear();
          _taskReadyOwn.clear();
          _taskRun.clear();
          _anfWechsel();
          _abfReset();
          msgs.clear();
          if (nx['alarm'] != false && nx['reply'] is Map && jm(nx['reply'])['kind'] != null) {
            // schon geantwortet (Issue #180), z. B. auf einem anderen Gerät: kein Alarm
          } else if (nx['alarm'] != false && !(nx['me'] is Map && jm(nx['me'])['left_at'] == null && jm(nx['me'])['mode'] != 'declined')) {
            notify(kindOf(i).name.toUpperCase(), js(i['message']), 'i:$id', lv, kind: ji(i['kind_id']), ksnd: i['kind'] is Map ? jm(i['kind'])['snd'] as String? : null);
          }
          events.add('inc');
        }
        final nm = nx['me'] is Map ? jm(nx['me']) : null;
        final inNow = nm != null && nm['left_at'] == null && nm['mode'] != 'declined';
        for (final m in jl(nx['messages'])) {
          final mid = ji(m['id']) ?? 0;
          if (mid > _lastMsg) _lastMsg = mid;
          if (msgs.any((x) => x['id'] == m['id'])) continue;
          msgs.add(m);
          if (_msgInit && cr != 'none' && ji(m['from_user']) != uid && inNow && msgForMe(m)) {
            notify('Nachricht von ${js(m['from_name'])}', js(m['text']), 'm:$mid', cr,
                vor: '${tr('Nachricht von ${autoName(m['from_name'], m['from_user'])}')}. ${js(m['text'])}', bezug: (zuNachricht, mid));
          }
        }
        _msgInit = true;
        _taskNote(nx, inNow, cr);
        final was = ji(inc?['id']) == id ? myPart : null; // nur derselbe Einsatz (parallele Einsätze: Anzeige gewechselt)
        if (was != null && was['left_at'] == null && was['mode'] != 'declined' && nm != null && nm['left_at'] != null && !selfLeft) {
          final zurueck = i['dienst'] != null; // vom Ernstfall zurück an den Posten, der Dienst läuft weiter
          notify(zurueck ? 'ZURÜCK AN DEN POSTEN' : 'AUS EINSATZ ENTFERNT',
              zurueck ? 'Die Einsatzleitung braucht dich nicht mehr beim Ernstfall. Geh zurück an deinen Posten.' : 'Die Einsatzleitung hat dich aus dem Einsatz entfernt.', 'k:$id:${nm['left_at']}', kr);
        }
        st = nx;
        _anfPruefen();
        _rzPruefen(bekannt: rzStand == _rzGen);
        _afPruefen();
        _dienstPruefen();
        _flowNote();
        // über den Knopf einer Meldung oder auf einem anderen Gerät angenommen: nicht weiter alarmieren
        if (joined && !ausgang.eintraege.any((e) => e.art == 'join')) {
          final a = [?alarm, ...alarmQ].where((q) => q.key == 'i:$id').firstOrNull;
          if (a != null) unawaited(alarmQuittieren(a));
        }
        unawaited(vx.onState(nx));
        final mine = myIncId; // Issue #167: Teilnahme an irgendeinem laufenden Einsatz
        if (_joinedSeen != mine && mine != null) _trackNow(); // angenommen: Teilen im Hintergrund sofort vorbereiten, nicht erst beim nächsten Polling
        _joinedSeen = mine;
      } else {
        final o = inc;
        if (o != null) {
          final k = kindOf(o).name, lv = js(st?['level']).isEmpty ? 'crit' : js(st!['level']);
          final el = js(st?['end_level']).isNotEmpty ? js(st!['end_level']) : (lv == 'none' ? 'low' : lv); // Issue #168
          unawaited(cancelIncNotes(acc.id, (o['id'] as num?)?.toInt())); // Issue #174, nur dieser Einsatz (#167): Meldungen des Einsatzes zurücknehmen
          if (el != 'none' && (st?['alarm'] != false || st?['me'] != null)) notify('${k.toUpperCase()} BEENDET', '$k beendet.', 'e:${o['id']}', el);
        }
        st = nx;
        _anfPruefen();
        _rzPruefen(bekannt: rzStand == _rzGen);
        _afPruefen();
        _dienstPruefen();
        unawaited(vx.onState(nx));
        _joinedSeen = null;
        _lastIncId = null;
        msgs.clear();
        _lastMsg = 0;
      }
      selfLeft = false;
      _voraussetzungenFrisch();
      _baseSync();
      hyPoll();
      unawaited(meteoPoll());
      wetterSync();
      unawaited(sweptSync());
      unawaited(phFlush()); // Fotos ohne Verbindung (Issue #305)
      unawaited(katasterBilderSync(this)); // Vorschaubilder für unterwegs (SWRescue/SwiftwaterRescue#402)
      unawaited(flMapSync());
      _poiHideLoad();
      _calcArea();
      _abfPruefen();
      _syncPos();
      _checkArea();
      _saveLast();
      if (offline) {
        offline = false;
        offAt = null;
      }
    } on ApiError catch (e) {
      if (e.unauth) {
        unauth = true;
        _poll?.cancel();
      } else if (e.offline) {
        offline = true;
        offAt ??= _sp?.getInt('lastAt_${acc.id}') ?? DateTime.now().millisecondsSinceEpoch;
      }
    } catch (e) {
      debugPrint('Poll $e');
    } finally {
      _polling = false;
      if (_again && !closed) {
        _again = false;
        scheduleMicrotask(poll); // Wahl während der Abfrage geändert (setSel)
      }
    }
    if (!closed) notifyListeners();
  }

  int? msgAn; // Person, die das Fenster «Nachrichten» beim Öffnen vorwählt (Rückfrage zur Übergabe)
  bool selfLeft = false; // selbst ausgetreten: keine Meldung «entfernt»
  int? _joinedSeen; // Einsatz, an dem man zuletzt teilnahm

  /// Stand des Kontos für die Überwachung sofort nachführen und das Teilen im Hintergrund starten (Issue #183). Vorher geschah das erst
  /// beim nächsten Polling der App (Standard 15 s); unter iOS ist dieses im Hintergrund gestoppt, wer annahm und gleich sperrte, teilte nie.
  /// Unter Android teilt der Vordergrunddienst in seinem eigenen Isolate, er erhält nur den Auftrag, sofort abzufragen.
  /// Android (Issue #179): Mit Push läuft der Dienst nur im Einsatz (serviceNeeded); damit er gleich startet, zuerst die Teilnahme
  /// im Stand der Überwachung festhalten (setJoined).
  void _trackNow() {
    if (demo) return;
    if (Platform.isAndroid) {
      unawaited(setJoined(acc.id, myIncId, true).then((_) => syncService()).catchError((Object e) => debugPrint('Dienst $e')));
      return;
    }
    unawaited(pollOne(acc).then((_) => Tracker.sync()).catchError((Object e) => debugPrint('Tracker $e')));
  }

  void _saveLast() {
    if (st == null || demo) return;
    try {
      unawaited(_merken('last_${acc.id}', jsonEncode({...st!, 'messages': msgs})));
      _sp?.setInt('lastAt_${acc.id}', DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Stand für den Betrieb ohne Netz merken, nur verschlüsselt (tresor.dart); ohne Schlüssel nichts merken.
  /// Nacheinander, damit ein älterer Stand nicht einen neueren überschreibt (grosse Stände verschlüsselt ein eigenes Isolate).
  Future<void> _merkenLauf = Future.value();
  Future<void> _merken(String k, String json) => _merkenLauf = _merkenLauf.then((_) async {
        try {
          await _sp?.setString(k, await Tresor.text(json));
        } catch (_) {
          await _sp?.remove(k); // kein älterer Stand bleibt stehen
        }
      });

  List<int> msgIds(J m) {
    final r = m['recipients'];
    if (r == null || r == '') return [];
    try {
      final l = r is String ? jsonDecode(r) : r;
      return l is List ? l.map((e) => (e as num).toInt()).toList() : [];
    } catch (_) {
      return [];
    }
  }

  bool msgForMe(J m) {
    final r = m['recipients'];
    if (r == null || r == '') return true;
    return msgIds(m).isEmpty || msgIds(m).contains(uid);
  }

  // ---------- Lebenszyklus ----------
  void _beat() {
    if ((_visible || auto) && !closed && !demo) setForeground(acc.id);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _visible = true;
      _beat();
      poll();
      wetter.erwacht();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      // Hintergrund: Überwachung und Standortdienst übernehmen (monitor.dart, track.dart)
      _visible = false;
      headingWatch(false); // Kompass nur im Vordergrund (Issue #317); beim nächsten Zeichnen wieder an
      if (auto) return; // das Auto zeigt weiter an: weder Standort noch Abfrage enden
      if (!demo) setForeground(null);
      if (Platform.isIOS && !demo) {
        // Erst das Teilen im Hintergrund anhängen, dann den eigenen Strom beenden: So läuft die Ortung ohne Unterbruch weiter
        // (unter iOS darf sie mit «Beim Verwenden» nur im Vordergrund starten).
        Tracker.sync().catchError((Object e) => debugPrint('Tracker $e')).whenComplete(() {
          if (!_visible && !auto) _stopPos();
        });
      } else {
        _stopPos();
      }
    }
  }

  bool get visible => _visible;

  @override
  void dispose() {
    closed = true;
    selReq.removeListener(_onSelReq);
    rueckzugStand.removeListener(_onRueckzug);
    _rzUhr?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _fg?.cancel();
    _abfUhr?.cancel();
    _zuUhr?.cancel();
    if (anfOffen == true) unawaited(Vorleser.i.stopp());
    _stopPos();
    if (!demo) setForeground(null);
    vx.dispose();
    wetter.dispose();
    toasts.close();
    events.close();
    super.dispose();
  }
}
