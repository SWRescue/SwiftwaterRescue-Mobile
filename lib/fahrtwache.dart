// Fahrten ausserhalb von Einsätzen erkennen (nur neuer Server): Nur wenn die Organisation es erlaubt und die Person zugestimmt hat.
// Sieht das Betriebssystem das Beacon eines Fahrzeugs (beacon.dart, sw_sys), misst die App kurz mit. Fährt das Fahrzeug los, zählt sie
// Strecke und Zeit; nach der Ankunft meldet sie Beginn, Ende, Strecke, Zeit in Fahrt und die Ortschaften am Anfang und am Ende. Der
// Server fragt danach «Bist du gefahren?».
//
// Datenschutz: Der Weg wird nirgends abgelegt. Im Speicher liegt nur der letzte Punkt, um die Strecke zu zählen; auf dem Gerät warten
// höchstens fertige Meldungen auf Netz. Für die Ortschaft fragt die App bei geo.admin.ch mit einer auf etwa 1 km gerundeten Stelle, ohne
// Kennung. Im Einsatz ruht die Erkennung, dort erkennt der Server die Fahrten aus den geteilten Standorten.
//
// Läuft, wo auch der Standort läuft: unter Android im Vordergrunddienst (das Plugin startet ihn, wenn ein Beacon in der Nähe ist),
// unter iOS in der App, die das System beim Betreten der Region weckt. Braucht den Standort «Immer».
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:sw_sys/sw_sys.dart';

import 'accounts.dart';
import 'api.dart';
import 'ausgang.dart';
import 'beacon.dart';
import 'inc/util.dart' show J;
import 'monitor.dart';
import 'ortung.dart';
import 'sys.dart';
import 'track.dart';

typedef Stelle = ({double lat, double lon});

/// Kennung eines Beacons: UUID|Major|Minor
String beaconKennung(Object? uuid, Object? major, Object? minor) => '${'$uuid'.toUpperCase()}|$major|$minor';

/// Erkannte Fahrt: nur das Ergebnis, keine Wegpunkte
class ErkannteFahrt {
  const ErkannteFahrt(this.beacon, this.beginn, this.ende, this.streckeM, this.fahrzeitS, this.von, this.ziel);
  final String beacon;
  final int beginn, ende; // ms
  final double streckeM, fahrzeitS;
  final Stelle von, ziel;

  J anfrage(String? vonOrt, String? zielOrt) {
    final b = beacon.split('|');
    String iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();
    return {
      'uuid': b[0],
      'major': int.parse(b[1]),
      'minor': int.parse(b[2]),
      'beginn': iso(beginn),
      'ende': iso(ende),
      'streckeM': streckeM.roundToDouble(),
      'fahrzeitS': fahrzeitS.roundToDouble(),
      'von': vonOrt,
      'ziel': zielOrt,
    };
  }
}

class _Stand {
  const _Stand(this.ende, this.streckeM, this.fahrzeitS, this.ziel);
  final int ende;
  final double streckeM, fahrzeitS;
  final Stelle ziel;
}

/// Misst eine Fahrt aus Standorten und Sichtungen (reine Logik, gleiche Schwellen wie der Server im Einsatz). Eine Fahrt zählt nur,
/// solange das Beacon zu sehen ist: Wer aussteigt und mit dem Zug weiterfährt, beendet sie an der Stelle der letzten Sichtung.
class Fahrtmesser {
  static const tempoStrasse = 7.0, tempoWasser = 2.0, tempoStill = 1.0;
  static const mindestStrasse = 500.0, mindestWasser = 200.0;
  static const ankunftMs = 3 * 60000, frischMs = 2 * 60000, verlorenMs = 4 * 60000;

  /// Ungenauere Standorte und unmögliche Sprünge zählen nicht
  static const maxGenauigkeitM = 100.0, maxTempo = 70.0;

  /// Dichtere Standorte (iOS liefert jede Sekunde einen) zählen nicht: Das Rauschen sähe sonst wie Bewegung aus
  static const abstandMs = 5000;

  /// Beacons von Fahrzeugen, die nur auf dem Wasser fahren (langsamer, kürzer)
  Set<String> wasser = {};

  Stelle? _punkt;
  int _zeit = 0, _sichtung = 0, _ende = 0;
  int? _beginn;
  double _strecke = 0, _dauer = 0;
  Stelle? _von;
  _Stand? _gesehen;

  /// Beacon → Anzahl Sichtungen in Fahrt und stärkstes Signal
  final _in = <String, (int, int)>{};
  Map<String, int> _nahe = {};

  bool get faehrt => _beginn != null;

  /// Zuletzt gesehen (ms), 0 = nie
  int get letzteSichtung => _sichtung;

  /// Ergebnis eines Scans, nur Beacons mit genügend starkem Signal: Beacon → Signalstärke
  void sichtung(Map<String, int> beacons, int jetzt) {
    if (beacons.isEmpty) return;
    // In Fahrt zählt nur ein Fahrzeug von Beginn an: ein anderes, an dem man vorbeifährt, verlängert die Fahrt nicht
    if (faehrt && !beacons.keys.any(_in.containsKey)) return;
    _nahe = beacons;
    _sichtung = jetzt;
    if (!faehrt) return;
    for (final e in beacons.entries) {
      final (n, r) = _in[e.key] ?? (0, -999);
      _in[e.key] = (n + 1, math.max(r, e.value));
    }
    _festhalten();
  }

  void _festhalten() => _gesehen = _Stand(_ende, _strecke, _dauer, _punkt!);

  /// Neuer Standort; liefert die Fahrt, wenn sie eben zu Ende ging
  ErkannteFahrt? punkt(double lat, double lon, double genauigkeit, int jetzt) {
    final p = _punkt;
    if (genauigkeit > maxGenauigkeitM || (p != null && jetzt - _zeit < abstandMs)) return pruefen(jetzt);
    final neu = (lat: lat, lon: lon);
    if (p == null) {
      _punkt = neu;
      _zeit = jetzt;
      return null;
    }
    final d = abstandM(p.lat, p.lon, lat, lon), dt = (jetzt - _zeit) / 1000, v = d / dt;
    if (v > maxTempo) return pruefen(jetzt);
    if (!faehrt) {
      final nurWasser = _nahe.isNotEmpty && _nahe.keys.every(wasser.contains);
      if (_sichtung > 0 && jetzt - _sichtung <= frischMs && d > genauigkeit && v >= (nurWasser ? tempoWasser : tempoStrasse)) {
        _beginn = _zeit;
        _von = p;
        for (final e in _nahe.entries) {
          _in[e.key] = (1, e.value);
        }
      }
    }
    if (faehrt && v >= tempoStill) {
      _strecke += d;
      _dauer += dt;
      _ende = jetzt;
    }
    _punkt = neu;
    _zeit = jetzt;
    if (faehrt && jetzt - _sichtung <= frischMs) _festhalten();
    return pruefen(jetzt);
  }

  /// Ist die Fahrt zu Ende (angekommen oder das Beacon weg)? Auch ohne neuen Standort aufrufen.
  ErkannteFahrt? pruefen(int jetzt) {
    if (!faehrt || (jetzt - _ende < ankunftMs && jetzt - _sichtung < verlorenMs)) return null;
    final g = _gesehen, beginn = _beginn!, von = _von!;
    // das Fahrzeug, das unterwegs am häufigsten zu sehen war, bei Gleichstand das mit dem stärksten Signal
    final l = _in.entries.toList()..sort((a, b) => a.value.$1 != b.value.$1 ? b.value.$1 - a.value.$1 : b.value.$2 - a.value.$2);
    zuruecksetzen();
    if (g == null || l.isEmpty) return null;
    final b = l.first.key;
    if (g.streckeM < (wasser.contains(b) ? mindestWasser : mindestStrasse) || g.ende <= beginn) return null;
    return ErkannteFahrt(b, beginn, g.ende, g.streckeM, g.fahrzeitS, von, g.ziel);
  }

  void zuruecksetzen() {
    _punkt = null;
    _zeit = _sichtung = _ende = 0;
    _beginn = null;
    _strecke = _dauer = 0;
    _von = null;
    _gesehen = null;
    _in.clear();
    _nahe = {};
  }
}

/// Wie lange die App nach einer Sichtung ohne Fahrt wartet, bis sie wieder misst: Steht das Fahrzeug nebenan (Lokal, Nachbarschaft),
/// soll das nicht den Akku leeren. Beginnt neu, sobald das Beacon eine Weile weg war.
Duration wachPause(int vergeblich) => Duration(minutes: math.min(15, 1 << vergeblich.clamp(1, 4)));

/// Adresse der Abfrage der Ortschaft; die Stelle ist auf zwei Nachkommastellen (etwa 1 km) gerundet
Uri ortschaftUri(Stelle s) => Uri.parse('https://api3.geo.admin.ch/rest/services/api/MapServer/identify').replace(queryParameters: {
      'geometryType': 'esriGeometryPoint',
      'geometry': '${s.lon.toStringAsFixed(2)},${s.lat.toStringAsFixed(2)}',
      'sr': '4326',
      'tolerance': '0',
      'returnGeometry': 'false',
      'lang': 'de',
      'layers': 'all:ch.swisstopo-vd.ortschaftenverzeichnis_plz',
    });

String? ortschaftAus(Object? json) {
  final r = json is Map ? json['results'] : null;
  final a = r is List && r.isNotEmpty && r.first is Map ? (r.first as Map)['attributes'] : null;
  final n = a is Map ? a['langtext'] : null;
  return n is String && n.trim().isNotEmpty ? (n.length > 100 ? n.substring(0, 100) : n) : null;
}

String fahrtwacheSchluessel(String konto) => 'fahrtwache_$konto';
String _wartendSchluessel(String konto) => 'fahrterk_$konto';

class Fahrtwache {
  static const _standMs = 30 * 60000, _wachMs = 3 * 60000, _scanMs = 45000, _taktS = 15, _maxAlter = Duration(days: 7);
  static const _aktivSchluessel = 'fahrtwache_aktiv', _vergeblichSchluessel = 'fahrtwache_vergeblich';

  static final _messer = Fahrtmesser();
  static List<Account> _konten = [];
  static StreamSubscription<Position>? _strom;
  static Timer? _takt;
  static int _wachBis = 0, _scanAm = 0, _naechste = 0, _zuletztGesehen = 0;
  static bool _scannt = false, _startet = false;

  /// Misst die App gerade oder will sie noch etwas senden? Dann braucht es unter Android den Dienst (serviceNeeded).
  static Future<bool> aktiv() async => ((await prefs.getInt(_aktivSchluessel)) ?? 0) > DateTime.now().millisecondsSinceEpoch;

  static Future<void> _aktivBis(int ms) => ms == 0 ? prefs.remove(_aktivSchluessel) : prefs.setInt(_aktivSchluessel, ms);

  /// Stand aus fahrten/meine merken: erlaubt die Organisation es, stimmt die Person zu, welche Fahrzeuge haben nur Betriebsstunden (Boote)
  static Future<bool> standMerken(String konto, J meine) async {
    final an = meine['ausserhalbErlaubt'] == true && meine['ausserhalbZugestimmt'] == true;
    final boote = [
      for (final f in (meine['fahrzeuge'] as List? ?? const []).whereType<Map>())
        if ((f['zaehler'] as List? ?? const []) case final z when z.isNotEmpty && z.whereType<Map>().every((x) => x['schluessel'] != 'km')) '${f['name']}',
    ];
    await prefs.setString(fahrtwacheSchluessel(konto), jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'an': an, 'boote': boote}));
    return an;
  }

  static Future<J?> _stand(String konto) async {
    try {
      final s = await prefs.getString(fahrtwacheSchluessel(konto));
      return s == null ? null : (jsonDecode(s) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Darf und will dieses Konto erkennen? Höchstens alle 30 min beim Server nachgefragt; ohne Netz gilt der letzte Stand.
  static Future<bool> an(Account a) async {
    if (!a.api.neu) return false;
    final s = await _stand(a.id);
    if (s != null && DateTime.now().millisecondsSinceEpoch - (s['at'] as num) < _standMs) return s['an'] == true;
    try {
      return await standMerken(a.id, await a.api.call('trips/mine'));
    } on ApiError catch (e) {
      // Organisation ohne das Modul: nicht mehr erkennen und erst nach 30 min wieder fragen
      return e.code == 'lizenz.modul_fehlt' ? await standMerken(a.id, const {}) : s?['an'] == true;
    } catch (_) {
      return s?['an'] == true;
    }
  }

  static Future<void> vergessen(String konto) async {
    await prefs.remove(fahrtwacheSchluessel(konto));
    await AusgangPrefs().schreiben(_wartendSchluessel(konto), null);
  }

  /// Sichtungen des Hintergrund-Scans: messen beginnen, sofern ein Konto es will, keines im Einsatz ist und der Standort «Immer» erlaubt ist
  /// [bewegt]: Das System meldet eine grössere Ortsveränderung (iOS), dann ohne Pause messen.
  static Future<void> gesehen(List<J> sichtungen, {bool bewegt = false}) async {
    final konten = <Account>[];
    for (final a in await Accounts.load()) {
      if (!a.active || a.loggedOut) continue;
      if ((await accState(a.id)).joined) return beenden();
      if (await an(a)) konten.add(a);
    }
    _konten = konten;
    if (konten.isEmpty) return beenden();
    final jetzt = DateTime.now().millisecondsSinceEpoch;
    if (!await _eintragen(sichtungen, jetzt)) return;
    // Beacon war eine Weile weg: neue Annäherung, ohne Pause messen
    if (bewegt || jetzt - _zuletztGesehen > 10 * 60000) _naechste = 0;
    _zuletztGesehen = jetzt;
    if (_strom != null || _startet || jetzt < _naechste) return;
    _startet = true;
    try {
      if (await locLevel() == locAlways) await _messen(jetzt);
    } finally {
      _startet = false;
    }
  }

  static Future<void> _messen(int jetzt) async {
    _wachBis = jetzt + _wachMs;
    await _aktivBis(_wachBis + 60000);
    _strom = Geolocator.getPositionStream(locationSettings: locSettings(android: const Duration(seconds: 10))).listen(
        (p) => _ergebnis(_messer.punkt(p.latitude, p.longitude, p.accuracy, p.timestamp.millisecondsSinceEpoch)),
        onError: (Object e) {
      debugPrint('Fahrtwache ${e.runtimeType}');
      unawaited(beenden());
    });
    _takt = Timer.periodic(const Duration(seconds: _taktS), (_) => unawaited(_schritt().catchError((Object e) => debugPrint('Fahrtwache ${e.runtimeType}'))));
  }

  /// Zählt vergebliche Messungen hintereinander; auf dem Gerät gemerkt, weil der Dienst dazwischen endet
  static Future<Duration> _naechstePause(int jetzt) async {
    var n = 0;
    try {
      final j = jsonDecode(await prefs.getString(_vergeblichSchluessel) ?? '{}') as Map;
      // länger her als Pause und eine Weile dazu: Das Fahrzeug war weg, von vorne zählen
      if (jetzt - (j['at'] as num? ?? 0) < (wachPause((j['n'] as num? ?? 1).toInt()) + const Duration(minutes: 13)).inMilliseconds) n = (j['n'] as num).toInt();
    } catch (_) {}
    await prefs.setString(_vergeblichSchluessel, jsonEncode({'n': n + 1, 'at': jetzt}));
    return wachPause(n + 1);
  }

  /// Sichtungen, die zu einem Fahrzeug der Konten gehören und stark genug sind («im Fahrzeug»), an den Messer geben
  static Future<bool> _eintragen(List<J> sichtungen, int jetzt) async {
    final nahe = <String, int>{}, boote = <String>{};
    for (final a in _konten) {
      final c = (await Beacons.cfg(a))?['cfg'];
      if (c is! Map) continue;
      final namen = ((await _stand(a.id))?['boote'] as List? ?? const []).toSet();
      final schwelle = (c['assign_rssi'] as num?)?.toInt() ?? -70;
      final bekannt = {for (final v in (c['list'] as List? ?? const []).whereType<Map>()) beaconKennung(v['uuid'], v['major'], v['minor']): v['name']};
      for (final b in sichtungen) {
        final k = beaconKennung(b['uuid'], b['major'], b['minor']), r = (b['rssi'] as num?)?.toInt() ?? -127;
        final am = (b['at'] as num?)?.toInt();
        if (!bekannt.containsKey(k) || r < schwelle || (am != null && jetzt - am * 1000 > Fahrtmesser.frischMs)) continue;
        nahe[k] = math.max(nahe[k] ?? -999, r);
        if (namen.contains(bekannt[k])) boote.add(k);
      }
    }
    _messer.wasser.addAll(boote);
    _messer.sichtung(nahe, jetzt);
    return nahe.isNotEmpty;
  }

  static Future<void> _schritt() async {
    final jetzt = DateTime.now().millisecondsSinceEpoch;
    for (final a in _konten) {
      if ((await accState(a.id)).joined) return beenden(); // Einsatz: ab jetzt misst der Server
    }
    await _ergebnis(_messer.pruefen(jetzt));
    if (_strom == null) return;
    if (_messer.faehrt) {
      await prefs.remove(_vergeblichSchluessel);
      _wachBis = jetzt + _wachMs;
      await _aktivBis(_wachBis + 60000);
    } else if (jetzt > _wachBis) {
      return beenden(pause: await _naechstePause(jetzt));
    }
    if (!_scannt && jetzt - _scanAm > _scanMs) {
      _scannt = true;
      _scanAm = jetzt;
      try {
        final uuids = <String>{};
        for (final a in _konten) {
          final c = (await Beacons.cfg(a))?['cfg'];
          if (c is Map) uuids.addAll([for (final v in (c['list'] as List? ?? const []).whereType<Map>()) '${v['uuid']}'.toUpperCase()]);
        }
        if (uuids.isNotEmpty) await _eintragen(await beaconScan(uuids.toList()), DateTime.now().millisecondsSinceEpoch);
      } finally {
        _scannt = false;
      }
    }
  }

  static Future<void> _ergebnis(ErkannteFahrt? f) async {
    if (f == null) return;
    final konten = [..._konten];
    await beenden();
    await _aktivBis(DateTime.now().millisecondsSinceEpoch + 2 * 60000); // der Dienst bleibt, bis die Meldung hinaus ist
    final body = f.anfrage(await _ortschaft(f.von), await _ortschaft(f.ziel));
    for (final a in konten) {
      final c = (await Beacons.cfg(a))?['cfg'];
      final kennt = c is Map && (c['list'] as List? ?? const []).whereType<Map>().any((v) => beaconKennung(v['uuid'], v['major'], v['minor']) == f.beacon);
      if (!kennt) continue;
      final l = await _wartend(a.id);
      await _wartendSchreiben(a.id, [...l, body]);
      await nachsenden(a);
    }
    if (_strom == null) await _aktivBis(0);
  }

  static Future<String?> _ortschaft(Stelle s) async {
    try {
      final r = await http.get(ortschaftUri(s), headers: {'User-Agent': appUa}).timeout(const Duration(seconds: 10));
      return r.statusCode == 200 ? ortschaftAus(jsonDecode(utf8.decode(r.bodyBytes))) : null;
    } catch (_) {
      return null; // ohne Netz fehlt nur der Ort
    }
  }

  static Future<List<J>> _wartend(String konto) async {
    try {
      final s = await AusgangPrefs().lesen(_wartendSchluessel(konto));
      final grenze = DateTime.now().subtract(_maxAlter);
      return [
        for (final x in s == null ? const [] : jsonDecode(s) as List)
          if (DateTime.parse('${(x as Map)['ende']}').isAfter(grenze)) x.cast<String, dynamic>(),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _wartendSchreiben(String konto, List<J> l) => AusgangPrefs().schreiben(_wartendSchluessel(konto), l.isEmpty ? null : jsonEncode(l));

  /// Fertige Meldungen senden. Doppelt ist unschädlich: Der Server führt überlappende Meldungen zu einer Fahrt zusammen.
  static Future<void> nachsenden(Account a) async {
    if (!a.api.neu) return;
    for (final m in await _wartend(a.id)) {
      try {
        await a.api.call('trips/detected', body: m);
      } on ApiError catch (e) {
        if (voruebergehend(e) || e.unauth) return;
        // Zustimmung oder Erlaubnis weg: sofort aufhören, nicht erst nach 30 min
        if (e.status == 403) await prefs.setString(fahrtwacheSchluessel(a.id), jsonEncode({'at': DateTime.now().millisecondsSinceEpoch, 'an': false}));
      }
      await _wartendSchreiben(a.id, [
        for (final x in await _wartend(a.id))
          if (x['beginn'] != m['beginn'] || x['uuid'] != m['uuid'] || x['minor'] != m['minor'] || x['major'] != m['major']) x,
      ]);
    }
  }

  static Future<void> beenden({Duration pause = Duration.zero}) async {
    _takt?.cancel();
    _takt = null;
    final s = _strom;
    _strom = null;
    _messer.zuruecksetzen();
    await s?.cancel();
    await _aktivBis(0);
    _naechste = pause == Duration.zero ? 0 : DateTime.now().add(pause).millisecondsSinceEpoch;
    if (!Platform.isAndroid) return;
    try {
      await swSys.invokeMethod('fahrtPause', {'ms': pause.inMilliseconds});
    } catch (_) {}
  }
}
