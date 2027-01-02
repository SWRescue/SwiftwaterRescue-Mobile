// Überwachung aller aktiven Konten: fragt je Backend incident/state ab (wie das Polling der Web-App) und meldet neue Alarme,
// Nachrichten an mich und das Einsatzende als Benachrichtigung des Geräts. Läuft unter Android im Vordergrunddienst (service.dart),
// unter iOS nur, solange die App offen ist (im Hintergrund übernimmt Push, push.dart).
// Stand je Konto in SharedPreferencesAsync (ohne Zwischenspeicher, damit Dienst und Oberfläche dasselbe sehen).
// Parallele Einsätze (Issue #167): ohne X-Inc liefert der Server den Einsatz, an dem man teilnimmt (sonst den neusten); Nachrichten und
// Durchsagen gelten diesem. Alarme und Ende meldet die Überwachung für alle laufenden aus incidents (Stand incs), ältere Server wie bisher.
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts.dart';
import 'akku.dart';
import 'api.dart';
import 'aufraeumen.dart';
import 'beacon.dart';
import 'fahrten.dart';
import 'inc/alarmfrage_regeln.dart';
import 'inc/dienst_regeln.dart';
import 'inc/funkplan_regeln.dart';
import 'inc/rueckzug_regeln.dart';
import 'inc/wasser_regeln.dart';
import 'neu/ids.dart';
import 'note_aktion.dart';
import 'notify.dart';
import 'ortung.dart';
import 'rueckzug_merker.dart';
import 'track.dart';
import 'zustellung.dart';

final prefs = SharedPreferencesAsync();

const intervals = [10, 15, 30, 60];
Future<int> pollInterval() async => (await prefs.getInt('interval')) ?? 15;

/// Sekunden bis zur nächsten Abfrage ohne Push (adaptiv, ortung.dart): eingestelltes Intervall, im Einsatz höchstens 15 s, ausserhalb
/// von Einsätzen bei tiefem Akku länger.
Future<int> naechsteAbfrage() async {
  final basis = await pollInterval();
  var imEinsatz = false;
  for (final a in (await Accounts.load()).where((a) => a.active && !a.loggedOut)) {
    if ((await accState(a.id)).joined) imEinsatz = true;
  }
  final ak = await Akku.stand();
  return abfrageIntervall(basis, imEinsatz: imEinsatz, akku: ak?.prozent, laedt: ak?.laedt ?? false);
}

/// Stand eines Kontos für die Anzeige in der Kontenliste.
class AccState {
  AccState(this.j);
  final Map<String, dynamic> j;
  int? get inc => (j['inc'] as num?)?.toInt();
  int get since => (j['since'] as num?)?.toInt() ?? 0;
  bool get init => j['init'] == true; // schon einmal abgefragt (vorhandene Nachrichten nicht melden)
  bool get joined => j['joined'] == true;
  bool get alarmed => j['alarmed'] == true;
  bool get blocked => j['blocked'] == true;
  String get title => j['title'] as String? ?? '';
  String get kind => j['kind'] as String? ?? '';
  String? get color => j['color'] as String?;
  String? get err => j['err'] as String?;
  int get at => (j['at'] as num?)?.toInt() ?? 0; // letzte erfolgreiche Abfrage (ms)
  List<String> get tags => ((j['tags'] as List?) ?? []).map((e) => '$e').toList(); // gemeldete Schlüssel (quittierte Alarme)
}

Future<AccState> accState(String id) async {
  try {
    final s = await prefs.getString('st_$id');
    if (s != null) return AccState(Map<String, dynamic>.from(jsonDecode(s) as Map));
  } catch (_) {}
  return AccState({});
}

Future<void> _saveState(String id, Map<String, dynamic> j) => prefs.setString('st_$id', jsonEncode(j));
Future<void> clearState(String id) => prefs.remove('st_$id');

/// Schlüssel als gemeldet merken (höchstens 300 je Konto), z. B. auch nach einer Push-Nachricht.
Future<bool> markTag(String id, String tag) async {
  final st = await accState(id);
  final t = st.tags;
  if (t.contains(tag)) return false;
  t.add(tag);
  st.j['tags'] = t.length > 300 ? t.sublist(t.length - 300) : t;
  await _saveState(id, st.j);
  return true;
}

/// Konto, dessen Web-App gerade im Vordergrund offen ist: dort meldet die Web-App selbst, die App bleibt still.
Future<void> setForeground(String? id) async {
  if (id == null) {
    await prefs.remove('fg');
  } else {
    await prefs.setString('fg', '$id|${DateTime.now().millisecondsSinceEpoch}');
  }
}

Future<bool> isForeground(String id) async {
  final s = await prefs.getString('fg');
  if (s == null) return false;
  final p = s.split('|');
  return p.length == 2 && p[0] == id && DateTime.now().millisecondsSinceEpoch - (int.tryParse(p[1]) ?? 0) < 15000;
}

/// Meldung zu einer Verfügbarkeitsanfrage (push.dart): Antippen führt zur Antwortseite.
bool istAnfrage(String? tag) => tag == 'verfuegbarkeit' || (tag?.startsWith('verfuegbarkeit:') ?? false);

/// Zählt hoch, wenn sich eigene Verfügbarkeitsanfragen geändert haben (Meldung bei offener App, Antwort): Offene Ansichten laden neu.
final anfragenStand = ValueNotifier<int>(0);

/// Meldung zu einer Vorwarnung ohne Einsatz (push.dart): Antippen führt zu den laufenden Vorwarnungen.
bool istVorwarnung(String? tag) => tag == 'vorwarnung' || (tag?.startsWith('vorwarnung:') ?? false);

/// Zählt hoch, wenn sich laufende Vorwarnungen geändert haben (Meldung bei offener App, Antwort): Offene Ansichten laden neu.
final vorwarnStand = ValueNotifier<int>(0);

/// Meldung zu eigenen Schichten (push.dart): Antippen führt zu «Meine Schichten».
bool istSchicht(String? tag) => tag == 'schicht' || (tag?.startsWith('schicht:') ?? false);

/// Zählt hoch, wenn sich Schichten geändert haben (Meldung bei offener App): Offene Ansichten laden neu.
final schichtStand = ValueNotifier<int>(0);

/// Meldung zu einer Reservation eines Fahrzeugs (push.dart): Antippen führt zu den eigenen Reservationen.
bool istReservation(String? tag) => tag == 'reservation' || (tag?.startsWith('reservation:') ?? false);

/// Zählt hoch, wenn sich Reservationen geändert haben (Meldung bei offener App): Offene Ansichten laden neu.
final reservationStand = ValueNotifier<int>(0);

/// Meldung zu einer Mitteilung der Organisation (push.dart): Antippen führt zu «Mitteilungen».
bool istMitteilung(String? tag) => tag == 'mitteilung' || (tag?.startsWith('mitteilung:') ?? false);

/// Zählt hoch, wenn sich Mitteilungen geändert haben (Meldung bei offener App, gelesen, bestätigt): Offene Ansichten laden neu.
final mitteilungStand = ValueNotifier<int>(0);

/// Hinweis auf eine eigene Massnahme (neu, bald fällig, überfällig; push.dart): Antippen führt zu «Meine Massnahmen».
bool istMassnahme(String? tag) => tag == 'massnahme' || (tag?.startsWith('massnahme:') ?? false);

/// Zählt hoch, wenn sich eigene Massnahmen geändert haben (Hinweis bei offener App, Rückmeldung): Offene Ansichten laden neu.
final massnahmeStand = ValueNotifier<int>(0);

/// Hinweis zu einer Terminumfrage (neu, geändert, Erinnerung; push.dart): Antippen führt zu «Offene Terminumfragen».
bool istUmfrage(String? tag) => tag == 'terminumfrage' || (tag?.startsWith('terminumfrage:') ?? false);

/// Der Termin einer Umfrage steht fest (push.dart): Antippen führt zur Liste der Benachrichtigungen.
bool istTerminFest(String? tag) => tag == 'termin_fest' || (tag?.startsWith('termin_fest:') ?? false);

/// Zählt hoch, wenn sich Terminumfragen geändert haben (Hinweis bei offener App, Antwort): Offene Ansichten laden neu.
final umfrageStand = ValueNotifier<int>(0);

/// Hinweis zu einer Stellvertretung (Anfrage, Antwort, Rückkehr; push.dart): Antippen führt zur Seite «Stellvertretung».
bool istStellvertretung(String? tag) => tag == 'stellvertretung' || (tag?.startsWith('stellvertretung:') ?? false);

/// Zählt hoch, wenn sich Stellvertretungen geändert haben (Hinweis bei offener App, Antwort, Abwesenheit): Offene Ansichten laden neu.
final stellvertretungStand = ValueNotifier<int>(0);

/// Nimmt die Person in der offenen Einsatz-App an einem Einsatz teil oder steht ein Alarm an? Die Einsatz-App setzt es (IncPage).
bool Function() imEinsatz = () => false;

/// Hinweis auf die Kontakte für Unterstützung (push.dart): Antippen führt zur Seite «Unterstützung».
bool istNachsorge(String? tag) => tag == 'nachsorge' || (tag?.startsWith('nachsorge:') ?? false);

/// Anfrage einer Partnerorganisation zur Nachsorge (push.dart): Antippen führt zu den eigenen Einsätzen.
bool istNachsorgeAnfrage(String? tag) => tag == 'nachsorge_anfrage' || (tag?.startsWith('nachsorge_anfrage:') ?? false);

/// Meldung, von der auf dem Gerät nichts bleiben soll: nicht unter den schon gezeigten merken
bool ohneSpur(String? tag) => istNachsorge(tag) || istNachsorgeAnfrage(tag);

/// Zählt hoch, wenn eine Meldung zur Nachsorge bei offener App kommt: Offene Ansichten laden neu.
final nachsorgeStand = ValueNotifier<int>(0);

/// Meldung zu den eigenen Notfallkontakten (abgerufen, jährliche Nachfrage; push.dart): Antippen führt zu den eigenen Kontakten.
bool istNotfallkontakte(String? tag) => tag == 'notfallkontakte' || (tag?.startsWith('notfallkontakte:') ?? false);

/// Zählt hoch, wenn sich die eigenen Notfallkontakte geändert haben oder jemand sie abgerufen hat: Offene Ansichten laden neu.
final notfallStand = ValueNotifier<int>(0);

/// Arten nicht dringender Hinweise, die an der Glocke stehen; «benachrichtigungen» ist die gesammelte Meldung vom Morgen.
const _glockenArten = {
  'massnahme', 'mitteilung', 'schicht', 'fahrzeug', 'reservation', 'material', 'dokument', 'ausbildung', 'budget', 'notfallkontakte', //
  'sicherheitsmeldung', 'bereitschaft', 'einrichtung', 'terminumfrage', 'termin_fest', 'stellvertretung', 'sitzung', 'benachrichtigungen',
};

/// Nicht dringender Hinweis (push.dart): Bei offener App ändert er nur die Zahl an der Glocke. Hat er keine eigene Seite, führt Antippen zur Liste.
bool istGlocke(String? tag) => _glockenArten.contains(tag?.split(':').first);

/// Konten, deren Server die Glocke kennt (inc/benachrichtigungen.dart); bei den übrigen erscheinen die Hinweise weiter als Meldung.
final glockenKonten = <String>{};

/// Zählt hoch, wenn ein Hinweis bei offener App kommt: Glocke und offene Liste laden neu.
final benachrichtigungStand = ValueNotifier<int>(0);

/// Rückzugsalarm über Push bei offener App (Konto, Kennung, Zeit): Die Einsatz-App fragt sofort ab und zeigt das Vollbild.
final rueckzugStand = ValueNotifier<(String, String, int)?>(null);

/// Rückzugsalarm mit Weckton zeigen, bei jeder Wiederholung von vorn, bis die Person geantwortet hat. false = das Gerät schweigt schon
/// oder die offene Einsatz-App klingelt selbst; ein Push erscheint trotzdem, falls ihre Abfrage scheitert.
Future<bool> rueckzugZeigen(Account a, NoteBezug b, String titel, String text, {bool push = false}) async {
  if (await RzMerker.schweigt(a.id, b.id)) {
    await noteAusgangSenden(a).catchError((_) => const <String>[]); // offenbar wieder Netz
    return false;
  }
  final id = Ids.zahl(b.id);
  if (id == null || (!push && await isForeground(a.id))) return false;
  if (push) rueckzugStand.value = (a.id, b.id, DateTime.now().millisecondsSinceEpoch);
  await showNote(a.id, rzTag(id), titel, text, 'crit', sub: a.label, bezug: b);
  return true;
}

/// «Zugestellt» zum Rückzugsalarm melden
Future<void> rueckzugEmpfang(Account a, NoteBezug b) async {
  try {
    await a.api.call('incident/rz/answer', body: {'id': b.id, 'inc': b.einsatz, 'answer': rzZugestellt});
  } catch (_) {} // die Wiederholung meldet es nochmals
}

/// Rückzugsalarm im eigenen Einsatz: jede Minute nochmals klingeln, bis die Person geantwortet hat (ohne Push gäbe es sonst nur einen Ton)
Future<void> _rueckzug(Account a, Map<String, dynamic> j, Map r, int? inc) async {
  final alt = j['rz'] is Map ? j['rz'] as Map : null, rz = inc != null && r['rz'] is Map ? Map<String, dynamic>.from(r['rz'] as Map) : null;
  final id = (rz?['id'] as num?)?.toInt(), me = rz?['me'];
  if (alt != null && alt['id'] != id) await cancelNote(a.id, rzTag(alt['id'] as int));
  if (id == null || me is! Map) {
    j.remove('rz');
    return;
  }
  final e = Ids.guid(inc), g = Ids.guid(id), jetzt = DateTime.now().millisecondsSinceEpoch;
  var um = alt?['id'] == id ? (alt?['um'] as num?)?.toInt() ?? 0 : 0;
  if (me['st'] != 'keine') {
    if (um > 0) await cancelNote(a.id, rzTag(id));
    um = 0;
  } else if (e != null && g != null && jetzt - um >= 55000) {
    final b = NoteBezug(e, rzArt, g);
    if (await rueckzugZeigen(a, b, rzArtName[rz!['art']] ?? 'Rückzugsalarm', rzText(rz))) {
      um = jetzt;
      if (me['dl'] != 1) await rueckzugEmpfang(a, b);
    }
  }
  j['rz'] = {'id': id, 'um': um};
}

/// Offene Postenkontrolle melden, je Frage einmal; beantwortet schliesst sich die Meldung
Future<void> _postenkontrolle(Account a, Map<String, dynamic> j, Object? dienst) async {
  final alt = j['pk'], f = pkOffen(dienst), g = dienst is Map ? dienst['g'] : null;
  if (alt is String && alt != f?.$1) await cancelNote(a.id, noteSchluessel(alt));
  if (f == null || g is! String) {
    j.remove('pk');
    return;
  }
  j['pk'] = f.$1;
  if (await markTag(a.id, f.$1) && !await isForeground(a.id)) {
    await showNote(a.id, noteSchluessel(f.$1), 'Postenkontrolle', f.$2, 'high', sub: a.label, bezug: NoteBezug(g, pkArt, g));
  }
}

/// Räumung «Teilnehmende ans Ufer» melden, je Räumung einmal mit der Glocke; danach ihr Ende
Future<void> _raeumungMelden(Account a, Map<String, dynamic> j, Object? dienst) async {
  final d = dienst is Map ? Map<String, dynamic>.from(dienst) : null, r = raeumungFuer(d);
  final alt = j['raeum'] is List && (j['raeum'] as List).length == 2 ? ((j['raeum'][0] as num).toInt(), '${j['raeum'][1]}') : null;
  if (alt != null && r != alt) {
    await cancelNote(a.id, raeumTag(alt.$1));
    if (d?['inc'] == alt.$1 && dRaeumung(d) == null && await markTag(a.id, '${raeumEndeTag(alt.$1)}:${alt.$2}') && !await isForeground(a.id)) {
      await showNote(a.id, raeumEndeTag(alt.$1), raeumEndeTitel, raeumEndeText, 'high', sub: a.label);
    }
  }
  if (r == null) {
    j.remove('raeum');
    return;
  }
  j['raeum'] = [r.$1, r.$2];
  if (await markTag(a.id, '${raeumTag(r.$1)}:${r.$2}') && !await isForeground(a.id)) await showNote(a.id, raeumTag(r.$1), raeumTitel, raeumText(d!), 'crit', sub: a.label);
}

/// Kanal am Funkgerät gewechselt: wie der Server nie leiser als «high». Die offene App meldet es selbst; zeigt sie einen anderen Einsatz,
/// holt die Überwachung es nach, sobald die App im Hintergrund ist.
Future<void> _kanalwechselMelden(Account a, int inc, Map voice, String lvl) async {
  // iOS: Die nächste Meldung des Einsatzes ersetzt dort den Push. Darum nichts abhaken: Die App zeigt den Wechsel beim Öffnen nochmals.
  if (await isForeground(a.id) || await zeigtPush(a.id, '$fwArt:')) return;
  for (final w in await kanalwechselPruefen(a.id, inc, voice)) {
    final tag = fwTag(inc, w.name);
    if (!await meldungSteht(tag, w.text)) await showNote(a.id, tag, w.titel, w.text, lvl == 'crit' ? 'crit' : 'high', sub: a.label);
  }
}

/// Push zum Kanalwechsel bei offener App: true, wenn sie diesen Einsatz zeigt und den Wechsel deshalb selbst meldet. Die Einsatz-App setzt es (IncPage).
bool Function(String acc, int? inc) kanalwechselInApp = (_, _) => false;

/// Rückfrage zu einem weiteren Alarm mit Weckton melden, auch bei offener App; je Frage nur einmal, gleich ob Push oder Abfrage schneller war
Future<void> alarmfrageMelden(Account a, int id) => report(a, afTag(id), afTitel, afMeldung, 'crit', hinweis: true);

/// Entschieden: nicht mehr melden (ein Push kann noch unterwegs sein) und die Meldung schliessen
Future<void> alarmfrageErledigt(Account a, int id) async {
  await markTag(a.id, afTag(id));
  await alarmfrageSchliessen(a.id, id);
}

/// Überwachung: offene Fragen melden, entschiedene oder verschwundene schliessen. Ohne Angabe (kein Einsatz, keine Leitung) sind alle erledigt.
Future<void> _alarmfragen(Account a, Map<String, dynamic> j, Object? af) async {
  final offen = [for (final f in (af is List ? af : const []).whereType<Map>()) if (f['done'] == null) (f['id'] as num).toInt()];
  for (final id in (j['af'] as List? ?? const []).whereType<num>().map((x) => x.toInt())) {
    if (!offen.contains(id)) await alarmfrageErledigt(a, id);
  }
  for (final id in offen) {
    await alarmfrageMelden(a, id);
  }
  j['af'] = offen;
}

/// Meldungen, die auch bei offener Einsatz-App erscheinen: Alarme (crit, high) und Hinweise, die nur über Push kommen (hinweis, push.dart).
bool trotzOffenerApp(String tag, String lvl, {bool hinweis = false}) => hinweis || (RegExp(r'^[itx]:').hasMatch(tag) && (lvl == 'crit' || lvl == 'high')); // t: persönlicher Testalarm (Issue #218), x: Notruf (Issue #240)

/// Meldung zeigen, ausser schon gemeldet oder die Web-App des Kontos ist offen (dann nur merken). Alarme der Stufen crit und high
/// zeigt die App immer: Nur ihre Meldung umgeht «Nicht stören» und klingelt sicher (sicherer als ein Ton in der Seite).
/// Quittiert man den Alarm in der App (inc/store.dart), schliesst sie die Meldung.
/// kind/ksnd: Einsatztyp und Vorgabe des Tons für kritische Alarme (sounds.dart).
Future<void> report(Account a, String tag, String title, String body, String lvl, {int? kind, String? ksnd, bool hinweis = false, NoteBezug? bezug}) async {
  if (lvl == 'none') return;
  if (!ohneSpur(tag) && !await markTag(a.id, tag)) return;
  if (!trotzOffenerApp(tag, lvl, hinweis: hinweis) && await isForeground(a.id)) return;
  await showNote(a.id, tag, title, body, lvl, sub: a.label, kind: kind, ksnd: ksnd, bezug: bezug);
}

bool _forMe(Map m, int uid) {
  final r = m['recipients'];
  if (r == null || r == '') return true;
  try {
    final l = (r is String ? jsonDecode(r) : r) as List?;
    return l == null || l.map((e) => (e as num).toInt()).contains(uid);
  } catch (_) {
    return true;
  }
}

String _up(String s) => s.toUpperCase();

/// Ein Konto abfragen und Neues melden. Gibt den neuen Stand zurück.
Future<AccState> pollOne(Account a) async {
  final st = await accState(a.id);
  final j = Map<String, dynamic>.from(st.j);
  try {
    for (final t in await noteAusgangSenden(a).catchError((_) => <String>[])) { // vorgemerkte Antworten aus Meldungen
      await showNote(a.id, 'antwort:${t.hashCode}', 'Antwort nicht angenommen', t, 'normal', sub: a.label);
    }
    final r = await a.api.call('incident/state', query: {'since': '${st.since}'});
    j.remove('err');
    j['at'] = DateTime.now().millisecondsSinceEpoch;
    final inc = r['incident'] as Map?;
    j['blocked'] = r['blocked'] == 1;
    final ta = r['test_alarm']; // persönlicher Testalarm (Issue #218)
    if (ta is Map) await report(a, '${ta['tag']}', '${ta['t'] ?? 'TESTALARM'}', '${ta['b'] ?? ''}', '${ta['lvl'] ?? 'crit'}');
    // Wasserzeit (Issue #241): Warnungen an die Person und die Einsatzleitung; wt_auto = automatische Erkennung an (track.dart meldet dann wd)
    for (final x in (r['alerts'] as List? ?? const [])) {
      if (x is Map) await report(a, '${x['tag']}', '${x['t'] ?? ''}', '${x['b'] ?? ''}', '${x['lvl'] ?? 'normal'}');
    }
    j['wt_auto'] = r['wtime'] is Map && (r['wtime'] as Map)['auto'] == 1;
    // Totmann (Issue #242): Bewegungssensor nur, solange man überwacht wird (track.dart meldet dann mv)
    final dm = r['dman'];
    j['dm_mv'] = dm is Map && (dm['watch'] == true || dm['watch'] == 1) && (dm['motion'] == true || dm['motion'] == 1);
    // Notruf (Issue #240): laufende Notrufe an mich, noch nicht quittiert, kritisch (markTag meldet jeden nur einmal)
    if (inc != null && r['sos'] is List) {
      for (final x in (r['sos'] as List).whereType<Map>()) {
        if (x['to_me'] == 1 && x['ack_by'] == null) await report(a, 'x:${x['id']}', 'SOS', '${x['name'] ?? 'Einsatzkraft'} braucht Hilfe (Notruf)', 'crit');
      }
    }
    await _rueckzug(a, j, r, (inc?['id'] as num?)?.toInt());
    await _alarmfragen(a, j, r['af']);
    await _postenkontrolle(a, j, r['dienst']);
    await _raeumungMelden(a, j, r['dienst']);
    final il = r['incidents'] is List ? (r['incidents'] as List).whereType<Map>().toList() : null;
    if (il != null) await _watchAll(a, st, j, il, r['kinds']);
    if (inc != null) {
      final id = (inc['id'] as num).toInt();
      final lvl = (r['level'] as String?) ?? 'crit';
      final me = r['me'] as Map?;
      final joined = me != null && me['left_at'] == null && me['mode'] != 'declined';
      final kind = (inc['kind_name'] as String?) ?? 'Einsatz';
      if (st.inc != id) {
        // neuer Einsatz: alarmieren, sofern aufgeboten (alarm) und noch nicht angenommen; früheren Stand vergessen
        j['alarmed'] = r['alarm'] != false;
        if (il == null && r['alarm'] != false && !joined) {
          await report(a, 'i:$id', _up(kind), '${inc['message'] ?? ''}', lvl, kind: (inc['kind_id'] as num?)?.toInt(), ksnd: (inc['kind'] as Map?)?['snd'] as String?);
        }
      }
      // Stufen je Meldungstyp und Einsatztyp (Issue #168); ältere Server ohne Angabe wie bisher
      final dl = lvl == 'none' || lvl == 'low' ? 'low' : 'normal';
      final ml = (r['msg_level'] as String?) ?? dl, el = (r['end_level'] as String?) ?? dl;
      var since = st.since;
      final eg = Ids.guid(id), zu = <ZuEintrag>[], jetzt = serverzeit(DateTime.now());
      for (final m in (r['messages'] as List? ?? [])) {
        final mid = (m['id'] as num).toInt();
        if (mid > since) since = mid;
        if (st.init && joined && ml != 'none' && (m['from_user'] as num?)?.toInt() != a.uid && _forMe(m as Map, a.uid)) {
          await report(a, 'm:$mid', 'Nachricht von ${m['from_name'] ?? '?'}', '${m['text'] ?? ''}', ml,
              bezug: eg != null && Ids.guid(mid) != null ? NoteBezug(eg, zuNachricht, Ids.guid(mid)!, text: '${m['text'] ?? ''}') : null);
        }
        if (joined && (m['from_user'] as num?)?.toInt() != a.uid && _forMe(m as Map, a.uid)) zu.add(ZuEintrag(zuNachricht, mid, zugestellt: jetzt));
      }
      // «Zugestellt» für die Einsatzleitung (Ansicht «Anfahrt»); Aufträge nur einmal, Nachrichten sind hier immer neu
      final zut = {if (st.inc == id) ...(st.j['zut'] as List? ?? const []).map((x) => '$x')};
      if (joined) {
        for (final t in (r['tasks'] as List? ?? const []).whereType<Map>()) {
          if (t['mine'] == 1 && (t['st'] == 'open' || t['st'] == 'taken') && !zut.contains('${t['id']}')) zu.add(ZuEintrag(zuAuftrag, t['id'] as int, zugestellt: jetzt));
        }
      }
      final an = r['anf'];
      if (an is Map && an['d'] == 1 && zu.isNotEmpty) {
        final ok = await zustellungMelden(a.api, zu.length > 50 ? zu.sublist(zu.length - 50) : zu, einsatz: eg);
        if (ok) zut.addAll([for (final z in zu) if (z.art == zuAuftrag) '${z.id}']);
      }
      j['zut'] = zut.toList();
      // Durchsagen im Funk (Issue #113): ohne Liste (die lädt erst die Einsatz-App), nur die neuste melden, nicht die eigene
      final vx = r['voice'] is Map ? r['voice'] as Map : null, v = (vx?['v'] as num?)?.toInt() ?? 0, vSeen = (st.j['vsee'] as num?)?.toInt() ?? 0;
      if (st.init && st.inc == id && st.j['vsee'] is num && joined && v > vSeen && ml != 'none' && (vx?['vu'] as num?)?.toInt() != a.uid) {
        await report(a, 'v:$v', 'Neue Durchsage im Funk', 'Zum Abspielen die App öffnen', ml);
      }
      if (vx != null) j['vsee'] = v;
      if (vx != null && joined) await _kanalwechselMelden(a, id, vx, ml);
      j.addAll({'inc': id, 'since': since, 'joined': joined, 'title': '${inc['message'] ?? ''}', 'kind': kind, 'color': inc['kind_color'], 'level': lvl, 'end_level': el});
    } else {
      // Issue #174: Alarm und übrige Meldungen des Einsatzes zurücknehmen; «beendet» erhalten nur Teilnehmende
      if (st.inc != null && (st.alarmed || st.joined)) await cancelIncNotes(a.id, st.inc);
      if (il == null && st.inc != null && (st.alarmed || st.joined)) {
        final k = st.kind.isEmpty ? 'Einsatz' : st.kind;
        final l = (st.j['level'] as String?) ?? 'normal';
        final el = (st.j['end_level'] as String?) ?? (l == 'none' || l == 'low' ? 'low' : 'normal');
        if (el != 'none' && st.joined) await report(a, 'e:${st.inc}', '${_up(k)} BEENDET', '$k beendet.', el);
      }
      for (final k in ['inc', 'joined', 'alarmed', 'title', 'kind', 'color', 'level', 'end_level', 'vsee']) {
        j.remove(k);
      }
    }
    j['init'] = true;
  } on ApiError catch (e) {
    j['err'] = e.message;
    if (e.unauth) {
      await kontoAbmelden(a.id, fotos: false);
      await report(a, 'out:${a.token.hashCode}', 'Abgemeldet', 'Bei ${a.label} bitte neu anmelden, sonst kommen keine Alarme.', 'normal');
    }
  } catch (e) {
    j['err'] = '$e';
  }
  j['tags'] = (await accState(a.id)).tags; // report() hat sie inzwischen ergänzt
  await _saveState(a.id, j);
  return AccState(j);
}

/// Alarme und Ende aller laufenden Einsätze (incidents, Issue #167) melden; Stand je Einsatz in incs (a = alarmiert oder teilgenommen).
Future<void> _watchAll(Account a, AccState st, Map<String, dynamic> j, List<Map> il, dynamic kinds) async {
  final ks = kinds is List ? kinds.whereType<Map>().toList() : const <Map>[];
  for (final x in il) {
    final id = (x['id'] as num?)?.toInt();
    if (id == null || x['alarm'] != 1 || x['joined'] == 1) continue;
    final kid = (x['kind_id'] as num?)?.toInt(), k = ks.where((y) => (y['id'] as num?)?.toInt() == kid).firstOrNull;
    await report(a, 'i:$id', _up('${x['kind_name'] ?? 'Einsatz'}'), '${x['message'] ?? ''}', (x['level'] as String?) ?? 'crit', kind: kid, ksnd: k?['snd'] as String?);
  }
  final prev = ((st.j['incs'] as List?) ?? []).whereType<Map>();
  if (st.init) {
    for (final p in prev) {
      if (p['a'] != true || il.any((x) => x['id'] == p['id'])) continue;
      await cancelIncNotes(a.id, (p['id'] as num?)?.toInt()); // Issue #174, nur die Meldungen dieses Einsatzes
      final k = '${p['k'] ?? 'Einsatz'}';
      await report(a, 'e:${p['id']}', '${_up(k)} BEENDET', '$k beendet.', (p['el'] as String?) ?? 'normal');
    }
  }
  j['incs'] = [
    for (final x in il)
      {
        'id': x['id'],
        'a': x['alarm'] == 1 || x['mine'] == 1 || prev.any((p) => p['id'] == x['id'] && p['a'] == true),
        'k': x['kind_name'],
        'el': x['end_level'],
      }
  ];
}

/// Alle aktiven, angemeldeten Konten parallel abfragen. Rückgabe: Anzahl überwachter Konten.
/// track: Standort danach teilen (nicht in der Oberfläche unter Android, dort teilt nur der Vordergrunddienst).
Future<int> pollAll({bool track = true}) async {
  final l = (await Accounts.load()).where((a) => a.active && !a.loggedOut).toList();
  final r = await Future.wait(l.map(pollOne));
  final st = {for (var i = 0; i < l.length; i++) l[i].id: r[i]};
  // Fahrten und Schäden aus dem Funkloch: nur die Oberfläche, der Dienst hätte einen eigenen Stand
  if (!track || Platform.isIOS) {
    for (final a in l.where((a) => a.api.neu)) {
      try {
        await Fahrtenpuffer.fuer(a.id).nachsenden(a.api);
      } catch (_) {}
    }
  }
  if (!track) {
    await Beacons.ueberwachen();
    return l.length;
  }
  try {
    await Tracker.sync(); // Standort im Einsatz teilen (track.dart)
  } catch (e) {
    debugPrint('Tracker.sync $e'); // nicht verschlucken (Issue #183): Stand je Konto für die Kontenliste
    for (final a in l.where((a) => (st[a.id]?.joined ?? false))) {
      await locResult(a, st[a.id]?.inc, err: 'Standort teilen fehlgeschlagen: $e');
    }
  }
  try {
    await Beacons.sync(); // Fahrzeuge ausserhalb von Einsätzen (beacon.dart, Issue #177)
  } catch (_) {}
  return l.length;
}

/// Teilnahme aus der Einsatz-App übernehmen (Android, Issue #179): Der Vordergrunddienst läuft mit Push nur im Einsatz und muss
/// deshalb gleich nach dem Annehmen davon wissen (serviceNeeded), nicht erst nach seiner nächsten Abfrage.
Future<void> setJoined(String id, int? inc, bool joined) async {
  final st = await accState(id);
  if (st.inc == inc && st.joined == joined) return;
  if (inc == null) return; // Einsatzende meldet weiterhin die Überwachung (pollOne)
  final j = Map<String, dynamic>.from(st.j);
  if (st.inc != inc) j['alarmed'] = true; // Einsatz zuerst in der Einsatz-App gesehen: das Ende meldet pollOne trotzdem
  j['inc'] = inc;
  j['joined'] = joined;
  await _saveState(id, j);
}
