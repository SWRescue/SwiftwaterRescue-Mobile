// Regeln der Ansicht «Anfahrt» ohne Oberfläche: Bedienung am Steuer nach Organisation und Land, Erkennung «fährt» am Tempo,
// Blöcke und Knöpfe, Marken für die Einsatzleitung, Reserve zur Frist und Vorschläge für den Treffpunkt.
// Das Land bestimmt die App auf dem Gerät mit vereinfachten Grenzen (assets/laender.json), der Standort geht dafür an keinen Dienst.
import 'dart:convert';

import 'package:latlong2/latlong.dart';

import 'util.dart';

/// Bedienung am Steuer, von locker nach streng: nur in der Halterung, nur im Stand, nur Vorlesen
const anfRegeln = ['halterung', 'stand', 'vorlesen'];

/// die strengere zweier Regeln; Unbekanntes gilt als «nur im Stand»
String anfStrenger(String a, String b) {
  int r(String x) => anfRegeln.contains(x) ? anfRegeln.indexOf(x) : 1;
  return anfRegeln[r(a) >= r(b) ? r(a) : r(b)];
}

/// Blöcke der Ansicht in der Reihenfolge der Vorgabe
const anfBloecke = ['gefahr', 'auftrag', 'ziel', 'lage', 'nachrichten', 'kraefte', 'vorbereiten'];

/// Blöcke der Organisation: nur bekannte, jeder einmal, «Gefahr» immer zuoberst
List<String> anfOrdnung(dynamic l) {
  final x = l is List ? l.map((e) => '$e').where((e) => anfBloecke.contains(e) && e != 'gefahr').toSet().toList() : anfBloecke.skip(1).toList();
  return ['gefahr', ...x];
}

/// Text der Plattform für Fahrende, wenn die Organisation keinen eigenen hat
const anfHinweis = 'Bediene das Handy nur in der Halterung und nur, wenn es der Verkehr zulässt. Es gelten die Verkehrsregeln des Landes.';

/// Status auf dem Weg (wie der Server): «Unterwegs», «Kein Standort», «Ziel unbekannt», am Stützpunkt
const anfUnterwegs = {'travel', 'nopos', 'lost', 'base'};

/// Landesgrenzen: je Land Ringe mit Breite und Länge in Tausendstelgrad
class Laender {
  Laender(this._ringe);

  factory Laender.ausJson(String json) => Laender({
        for (final e in (jsonDecode(json) as Map).entries) '${e.key}': [for (final r in e.value as List) (r as List).cast<int>()],
      });

  final Map<String, List<List<int>>> _ringe;

  /// Land am Ort (CH, DE, AT, IT, FR), null ausserhalb. In Liechtenstein gelten die Regeln der Schweiz.
  String? an(LatLng p) {
    final y = p.latitude * 1000, x = p.longitude * 1000;
    for (final e in _ringe.entries) {
      var drin = false; // auch Löcher (Enklaven) zählen: gerade Anzahl Schnitte = ausserhalb
      for (final r in e.value) {
        for (var i = 0, j = r.length - 2; i < r.length; j = i, i += 2) {
          final yi = r[i], xi = r[i + 1], yj = r[j], xj = r[j + 1];
          if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) drin = !drin;
        }
      }
      if (drin) return e.key == 'LI' ? 'CH' : e.key;
    }
    return null;
  }
}

/// Fährt das Gerät? Ab Schritttempo ja, nein erst nach einigen Sekunden im Stand. Ohne (aktuellen) Standort gilt es als fahrend.
class Fahrtwaechter {
  static const fahrtAb = 2.2, standBis = 1.0; // m/s
  static const standNach = Duration(seconds: 8), altNach = Duration(seconds: 30);

  bool _faehrt = true;
  DateTime? _still, _zeit;
  LatLng? _ort;

  /// tempo in m/s; negativ oder fehlend = unbekannt, dann aus der Distanz zur letzten Position
  void ort(LatLng p, double? tempo, DateTime zeit) {
    var v = tempo != null && tempo >= 0 ? tempo : null;
    final z = _zeit, o = _ort;
    if (v == null && z != null && o != null) {
      final s = zeit.difference(z).inMilliseconds / 1000;
      if (s >= 1) v = geoDist(o, p) / s;
    }
    if (z == null || zeit.difference(z) > altNach) {
      _still = null; // nach einem Unterbruch neu beurteilen
      _faehrt = true;
    }
    _zeit = zeit;
    _ort = p;
    if (v == null) return;
    if (v >= fahrtAb) {
      _faehrt = true;
      _still = null;
    } else if (v < standBis) {
      final s = _still ??= zeit;
      if (zeit.difference(s) >= standNach) _faehrt = false;
    } else {
      _still = null;
    }
  }

  bool faehrt(DateTime jetzt) => _zeit == null || jetzt.difference(_zeit!) > altNach || _faehrt;
}

/// Was in der Stufe «Ich fahre» gesperrt ist: nichts, die Bedienung bis zum Halt, die Bedienung bis zur Ankunft oder auch die Anzeige
enum AnfSperre { keine, stand, vorlesen, navigation }

AnfSperre anfSperre({required bool selbst, required String regel, required bool nurNavigation, required bool faehrt}) {
  if (!selbst) return AnfSperre.keine;
  if (faehrt && nurNavigation) return AnfSperre.navigation;
  if (regel == 'vorlesen') return AnfSperre.vorlesen;
  return regel == 'stand' && faehrt ? AnfSperre.stand : AnfSperre.keine;
}

/// Marken der Einsatzleitung: Zeichen, Bezeichnung
const anfMarken = {
  'mitfahrt': ('👥', 'kann reagieren'),
  'selbst': ('🚗', 'Knopf oder Stimme'),
  'ohne': ('📵', 'ohne «Anfahrt»'),
  'still': ('⚠', 'keine Verbindung'),
};

/// Wer auf der Anfahrt reagieren kann: (mit «Anfahrt», alle unterwegs); null, wenn niemand unterwegs ist
(int, int)? anfSumme(Iterable<J> kraefte) {
  final m = [for (final p in kraefte) if (p['anf'] is Map) js(jm(p['anf'])['m'])].where(anfMarken.containsKey).toList();
  return m.isEmpty ? null : (m.where((x) => x == 'mitfahrt' || x == 'selbst').length, m.length);
}

/// Reserve in Minuten zwischen Ankunft und Frist, negativ = zu spät; null ohne eine der beiden
int? anfReserve(num? eta, num? bereit) => eta == null || bereit == null ? null : ((bereit - eta) / 60).floor();

/// Vorschläge für den Treffpunkt: Navigationspunkte fester Standorte bis 3 km um den Ort des Auftrags, nächste zuerst
List<({String name, LatLng p, double d})> treffVorschlaege(Iterable<({String name, LatLng p})> punkte, List<LatLng> ort) {
  if (ort.isEmpty) return const [];
  final l = <({String name, LatLng p, double d})>[];
  for (final x in punkte) {
    final d = ort.map((o) => geoDist(o, x.p)).reduce((a, b) => a < b ? a : b);
    if (d <= 3000) l.add((name: x.name.length > 120 ? x.name.substring(0, 120) : x.name, p: x.p, d: d));
  }
  l.sort((a, b) => a.d.compareTo(b.d));
  return l.take(8).toList();
}

/// Empfänger, bei denen etwas weder gesehen noch beantwortet ist
List<J> nichtGesehen(List<J> rcv) => rcv.where((z) => z['s'] == null && js(z['a']).isEmpty).toList();
