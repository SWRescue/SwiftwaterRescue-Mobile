// Rechnung des Abfangplans (SWRescue/SwiftwaterRescue#212, Gegenstück zu abfangplan.ts der Web-App): Wo ist ein Team vor der
// Person? Gerechnet wird im Gerät, weil nur es das Gewässernetz kennt. Alle Zeiten in Unix-Sekunden, Geschwindigkeit in m/s.
// Kennwert (abfBasis) und Kennung der Person (abfPart) müssen genau wie im Web entstehen: Sonst rechnen Web und App dieselbe
// Frist abwechselnd neu.
import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

import 'area.dart';
import 'gefahrenkataster_regeln.dart';
import 'util.dart';

/// Höchstens so viele Stellen in der Liste
const abfMax = 10;

/// Ältere Standorte bekommen einen Hinweis und zählen nicht für den Vorschlag
const abfAltS = 600;

/// Driftspanne ohne Einstellung der Verwaltung, bezogen auf die Hauptströmung (0.8 ÷ 1.15, oben mit 20 % Marge). Muss gleich
/// bleiben wie in der Web-App, sonst rechnen beide Geräte die Fristen gegenseitig neu.
const abfDrift = (tief: 0.696, hoch: 1.2);

/// Zählen nicht als verfügbar, sind aber unterwegs zum Einsatz und lassen sich umleiten
const _anrueckend = {'travel', 'base', 'nopos'};

/// Möglicher Posten am Gewässer: Konzeptposten (poi) oder fester Standort
class AbfStelle {
  const AbfStelle(this.id, this.name, this.p, {this.poi = false, this.nichtBenutzbar = false});
  final int id;
  final String name;
  final LatLng p;
  final bool poi;

  /// Zugang, der beim jetzigen Messwert nicht benutzbar ist (SWRescue/SwiftwaterRescue#402); vorgeschlagen wird er trotzdem
  final bool nichtBenutzbar;
}

/// Stelle mit der Ankunft der Person: Flussdistanz ab der letzten Sichtung, frühestens und spätestens
class AbfWeg {
  const AbfWeg(this.s, this.meter, this.frueh, this.spaet);
  final AbfStelle s;
  final double meter, frueh, spaet;
}

/// Vorgaben des Servers (st.abf)
class AbfVorgaben {
  const AbfVorgaben({required this.reserveMin, required this.ruestMin, required this.umweg, required this.kmh});
  AbfVorgaben.of(J a)
      : reserveMin = jd(a['res']) ?? 3,
        ruestMin = jd(a['prep']) ?? 5,
        umweg = jd(a['det']) ?? 1.3,
        kmh = jd(a['kmh']) ?? 50;
  final double reserveMin, ruestMin, umweg, kmh;
}

/// Grundlagen der Rechnung für Plan und Fristen
class AbfRechnung {
  const AbfRechnung(this.area, this.tempo, this.tief, this.hoch, this.abschnitte, this.stellen);
  final SearchArea area;

  /// angewendete Geschwindigkeit samt Zuschlag
  final double tempo, tief, hoch;

  /// Geschwindigkeiten der Abschnitte als Text für den Kennwert
  final String abschnitte;
  final List<AbfStelle> stellen;
}

/// Zeile des Plans; wahl: hand | auftrag | vorschlag
class AbfZeile {
  const AbfZeile(this.w, {this.team, this.wahl, this.fahrzeit = false, this.bereit, this.alt = false, this.reserve, this.ampel, this.task});
  final AbfWeg w;
  final J? team, task;
  final String? wahl, ampel;
  final bool fahrzeit, alt;
  final double? bereit, reserve;
}

/// Stellen zur Wahl: Konzeptposten (Punkte) und feste Standorte. Flusssperren (Wehre, Kraftwerke) und Gefahren des
/// Gefahrenkatasters sind keine Posten.
List<AbfStelle> abfStellen(List<J> pois, List<J> places, bool Function(J) sperre, [DateTime? jetzt]) => [
      for (final p in pois)
        if (p['kind'] == 'point' && (p['cc_id'] != null || p['cc_role'] != null) && !jb(p['removed']) && ji(p['id']) != null)
          for (final q in _pts(p['pts']).take(1)) AbfStelle(ji(p['id'])!, js(p['name']), q, poi: true),
      for (final f in places)
        if (ji(f['id']) != null && jd(f['lat']) != null && jd(f['lon']) != null && !sperre(f) && !istGefahr(f))
          AbfStelle(ji(f['id'])!, js(f['name']), LatLng(jd(f['lat'])!, jd(f['lon'])!), nichtBenutzbar: stellenurteil(f, jetzt)?.beurteilung == 'NichtBenutzbar'),
    ];

List<LatLng> _pts(Object? l) => [
      for (final p in (l is List ? l : const []))
        if (p is List && p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

/// «reicht», «knapp» oder «zuspaet»
String abfAmpel(double reserve, double reserveMin) => reserve < 0 ? 'zuspaet' : reserve < reserveMin * 60 ? 'knapp' : 'reicht';

/// Stellen flussabwärts mit der Ankunft der Person; vorbei = auch bei langsamer Drift schon passiert
({List<AbfWeg> wege, List<AbfStelle> vorbei}) abfWege(AbfRechnung r, AreaPart teil, num jetzt) {
  final wege = <AbfWeg>[], vorbei = <AbfStelle>[];
  if (r.tempo <= 0) return (wege: wege, vorbei: vorbei);
  final l = [
    for (final s in r.stellen)
      if (r.area.reach(teil.key, s.p) case final w?) (s: s, w: w),
  ]..sort((a, b) => a.w.d.compareTo(b.w.d));
  for (final x in l) {
    final frueh = teil.t + x.w.d / (r.tempo * r.hoch), spaet = teil.t + x.w.d / (r.tempo * r.tief);
    if (spaet <= jetzt) {
      vorbei.add(x.s);
      continue;
    }
    if (wege.length >= abfMax) break;
    wege.add(AbfWeg(x.s, x.w.meter, frueh, spaet));
  }
  return (wege: wege, vorbei: vorbei);
}

/// Schlüssel der Fahrzeiten: Einsatzkraft und Stelle
String abfFahrtKey(int uid, int sid) => '$uid|$sid';

/// Zeitpunkt, zu dem die Einsatzkraft bereit ist: Fahrzeit (s) oder Luftlinie × Umwegfaktor, dazu die Rüstzeit
double? abfBereit(J k, LatLng ziel, num jetzt, AbfVorgaben v, [num? fahrt]) {
  final p = llOf(k);
  if (p == null) return null;
  return jetzt + (fahrt ?? geoDist(p, ziel) * v.umweg / (v.kmh / 3.6)) + v.ruestMin * 60;
}

bool abfAlt(J k, num jetzt) => jn(k['loc_at']) != null && jetzt - jn(k['loc_at'])! > abfAltS;

/// Wer vorgeschlagen werden darf: aktueller Standort, kein laufender Auftrag und ein Status, der als verfügbar gilt oder zum
/// Anrücken gehört. Im Wasser, in der Pause oder abgelöst ist niemand frei.
List<J> abfFrei(List<J> kraefte, Set<int> belegt, Set<String> verfuegbar, num jetzt) => [
      for (final k in kraefte)
        if (llOf(k) != null && !abfAlt(k, jetzt) && !belegt.contains(ji(k['user_id'])) && (js(k['st']).isEmpty || verfuegbar.contains(js(k['st'])) || _anrueckend.contains(js(k['st'])))) k,
    ];

/// Laufender Auftrag zu einer Stelle: aus dem Abfangplan oder zur selben Markierung
J? _taskZu(AbfStelle s, List<J> tasks) => tasks
    .where((a) => (a['st'] == 'open' || a['st'] == 'taken') && (ji(jm(a['abf'])['sid']) == s.id || (s.poi && a['poi_id'] != null && ji(a['poi_id']) == s.id)))
    .firstOrNull;

/// Teams zu den Stellen: Wahl von Hand, sonst das beauftragte, sonst das freie Team, das zuerst bereit ist
List<AbfZeile> abfTeams(List<AbfWeg> wege, {required List<J> kraefte, required List<J> frei, required Map<int, int> hand, required Map<String, num> fahrzeiten, required List<J> tasks, required AbfVorgaben v, required num jetzt}) {
  final vergeben = hand.values.toSet(), offen = frei.where((k) => !vergeben.contains(ji(k['user_id']))).toList();
  num? fahrt(J k, AbfStelle s) => fahrzeiten[abfFahrtKey(ji(k['user_id']) ?? 0, s.id)];
  J? finde(int? id) => id == null ? null : kraefte.where((k) => ji(k['user_id']) == id).firstOrNull;
  return [
    for (final w in wege)
      () {
        final s = w.s, a = _taskZu(s, tasks), h = finde(hand[s.id]);
        // Ein Auftrag an eine Rolle oder ein Fahrzeug nennt keine Person; dann gibt es auch keinen Vorschlag
        final b = a == null ? null : finde(ji(jm(a['taken_by'])['id']) ?? ji(jl(a['users']).firstOrNull?['id']));
        J? best;
        if (a == null && h == null) {
          double? t;
          for (final k in offen) {
            final x = abfBereit(k, s.p, jetzt, v, fahrt(k, s));
            if (x != null && (t == null || x < t)) {
              t = x;
              best = k;
            }
          }
        }
        final team = h ?? b ?? best, f = team == null ? null : fahrt(team, s), t = team == null ? null : abfBereit(team, s.p, jetzt, v, f);
        final res = t == null ? null : w.frueh - t;
        return AbfZeile(w,
            team: team,
            wahl: h != null ? 'hand' : b != null ? 'auftrag' : best != null ? 'vorschlag' : null,
            fahrzeit: f != null,
            bereit: t,
            alt: t != null && abfAlt(team!, jetzt),
            reserve: res,
            ampel: res == null ? null : abfAmpel(res, v.reserveMin),
            task: a);
      }(),
  ];
}

/* ---------- Frist nachrechnen ---------- */

/// Feste Kennung der Person: Rettling oder «pls». Der Schlüssel des Suchgebiets wechselt mit der {LS}.
String abfPerson(AreaPart t) => t.ids.firstOrNull ?? 'pls';

/// Teilgebiet zu einer Kennung. «pls» gilt auch noch, wenn der einzige Rettling erst nach dem Auftrag erfasst wurde.
AreaPart? abfPart(List<AreaPart> teile, String kennung) =>
    teile.where((t) => abfPerson(t) == kennung || t.ids.contains(kennung)).firstOrNull ?? (kennung == 'pls' && teile.length == 1 ? teile.first : null);

int _imul(int a, int b) => (a * b) & 0xffffffff;

/// Kennwert der Grundlagen ({LS}, Geschwindigkeit, Drift): Nur wenn er wechselt, wird eine Frist neu gerechnet. Ein Streuwert
/// (cyrb53) wie im Web, damit keine Koordinaten am Auftrag stehen.
String abfBasis(AreaPart t, double tempo, double hoch, String abschnitte) {
  final text = [t.at.latitude.toStringAsFixed(6), t.at.longitude.toStringAsFixed(6), t.t.toInt(), tempo.toStringAsFixed(3), hoch.toStringAsFixed(3), abschnitte].join('|');
  var a = 0xdeadbeef, b = 0x41c6ce57;
  for (final c in text.codeUnits) {
    a = _imul(a ^ c, 2654435761);
    b = _imul(b ^ c, 1597334677);
  }
  a = _imul(a ^ (a >> 16), 2246822507) ^ _imul(b ^ (b >> 13), 3266489909);
  b = _imul(b ^ (b >> 16), 2246822507) ^ _imul(a ^ (a >> 13), 3266489909);
  return (4294967296 * (2097151 & b) + a).toRadixString(36);
}

/// Geschwindigkeit samt Zuschlag (höchstens 90 % weniger, wie das Suchgebiet)
double abfTempo(double flow, num? pct) => flow * (1 + math.max(-90, pct ?? 0) / 100);

/// Geschwindigkeiten der Abschnitte für den Kennwert; leer, wenn keiner gilt
String abfAbschnitte(List<J> reaches) =>
    reaches.any((r) => (jd(r['v']) ?? 0) > 0 && r['pts'] is List && (r['pts'] as List).length > 1) ? reaches.map((r) => (jd(r['v']) ?? 0).toStringAsFixed(3)).join(',') : '';

bool abfLaeuft(J a) => a['st'] == 'open' || a['st'] == 'taken';

typedef AbfFrist = ({int id, String bisher, String basis, double bis});

/// Laufende Aufträge aus dem Abfangplan, deren Grundlagen sich geändert haben. pruefen: Zu diesen gibt es keine Uhrzeit mehr
/// (Stelle entfernt, Person gefunden oder Stelle nicht mehr flussabwärts der {LS}), oder der Server warnt davor. Rechnet der Server
/// selbst nach (abf.srv), ist nichts zu tun; die App ist nur Rückfall.
({List<AbfFrist> neu, List<J> pruefen}) abfFristen(AbfRechnung r, List<J> tasks) {
  final neu = <AbfFrist>[], pruefen = <J>[];
  for (final a in tasks) {
    final v = a['abf'];
    if (v is! Map || jb(v['srv']) || !abfLaeuft(a) || r.tempo <= 0) continue;
    final t = abfPart(r.area.parts, js(v['teil'])), s = r.stellen.where((x) => x.id == ji(v['sid'])).firstOrNull;
    if (t == null || s == null) {
      pruefen.add(a);
      continue;
    }
    final basis = abfBasis(t, r.tempo, r.hoch, r.abschnitte);
    // Gewässernetz lädt noch oder fehlt: später
    if (!t.netOk || basis == js(v['basis'])) {
      if (jb(v['prf'])) pruefen.add(a);
      continue;
    }
    final w = r.area.reach(t.key, s.p);
    if (w == null) {
      pruefen.add(a);
      continue;
    }
    neu.add((id: ji(a['id'])!, bisher: js(v['basis']), basis: basis, bis: t.t + w.d / (r.tempo * r.hoch)));
  }
  return (neu: neu, pruefen: pruefen);
}
