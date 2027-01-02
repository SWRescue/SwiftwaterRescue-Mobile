// Nativer Push über Firebase Cloud Messaging (optional). Die Firebase-Angaben kommen beim Bauen über --dart-define (siehe README);
// ohne sie läuft die App ohne Push (Android: Vordergrunddienst, iOS: nur bei offener App).
// Der Server sendet nur, wenn er ein Firebase-Dienstkonto hat (config.php, «fcm»; push/key liefert native=1).
// Android erhält reine Daten-Nachrichten und zeigt sie selbst an (Alarmstufe, Vollbild); iOS zeigt sie über das System (APNs).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DartPluginRegistrant;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'accounts.dart';
import 'api.dart';
import 'i18n.dart';
import 'monitor.dart';
import 'neu/ids.dart';
import 'neu/sitzung.dart';
import 'note_aktion.dart';
import 'notify.dart';
import 'reach.dart';
import 'inc/alarmfrage_regeln.dart';
import 'inc/dienst_regeln.dart';
import 'inc/funkplan_regeln.dart';
import 'inc/wasser_regeln.dart';
import 'rueckzug_merker.dart';
import 'sounds.dart';
import 'zustellung.dart';

const _apiKey = String.fromEnvironment('FCM_API_KEY');
const _project = String.fromEnvironment('FCM_PROJECT_ID');
const _sender = String.fromEnvironment('FCM_SENDER_ID');
const _appAndroid = String.fromEnvironment('FCM_APP_ID_ANDROID');
const _appIos = String.fromEnvironment('FCM_APP_ID_IOS');

bool get pushBuilt => _apiKey.isNotEmpty && _project.isNotEmpty && _sender.isNotEmpty && (Platform.isIOS ? _appIos : _appAndroid).isNotEmpty;

bool pushReady = false;

/// Letztes Hindernis bei der Anmeldung für Push (für die Anzeige auf der Startseite), null = keines.
String? pushIssue;

Future<bool> _initFirebase() async {
  if (!pushBuilt) return false;
  if (Firebase.apps.isNotEmpty) return true;
  try {
    await Firebase.initializeApp(
        options: FirebaseOptions(apiKey: _apiKey, appId: Platform.isIOS ? _appIos : _appAndroid, messagingSenderId: _sender, projectId: _project, iosBundleId: Platform.isIOS ? 'ch.swiftwaterrescue.app' : null));
    return true;
  } catch (e) {
    debugPrint('Firebase: $e');
    pushIssue = 'Firebase nicht startbar ($e)';
    return false;
  }
}

/// Titel der Meldungen zur eigenen Reservation eines Fahrzeugs in den vier Sprachen des Servers. Sie kommen mit derselben Art «fahrzeug» wie
/// Schäden und Termine; ein unbekannter Titel öffnet wie bisher die Einsatz-App.
const _reservationTitel = {
  'Fahrzeug: Reservation freigegeben', 'Vehicle: reservation approved', 'Véhicule : réservation approuvée', 'Veicolo: prenotazione approvata', //
  'Fahrzeug: Reservation abgelehnt', 'Vehicle: reservation declined', 'Véhicule : réservation refusée', 'Veicolo: prenotazione rifiutata', //
  'Jemand braucht dein reserviertes Fahrzeug', 'Someone needs the vehicle you reserved', "Quelqu'un a besoin du véhicule que tu as réservé", 'Qualcuno ha bisogno del veicolo che hai prenotato', //
};

/// Push des neuen Servers ({art, mandant, stufe, titel, text, einsatzId, bezug, ton}) in die Form der PHP-Version
/// umsetzen (Brücke, ADR 0043); Nachrichten der PHP-Version bleiben unverändert.
Map<String, dynamic> pushDaten(Map<String, dynamic> d) {
  final art = d['art'], m = d['mandant'];
  if (art is! String || m is! String) return d;
  final e = Ids.zahl(d['einsatzId'] as String?), st = '${d['stufe'] ?? 'Normal'}';
  final r = <String, dynamic>{'mandant': m, 't': d['titel'], 'b': d['text'], 'crit': st == 'Kritisch' ? '1' : '0', 'stay': st == 'Hoch' ? '1' : '0', 'silent': st == 'Leise' || st == 'Keine' ? '1' : '0'};
  if (d['ton'] != null) r['ksnd'] = d['ton'];
  if (d['konto'] != null) r['konto'] = d['konto'];
  switch (art) {
    case 'stilltest':
      return {'mandant': m, 'ping': '1'};
    case 'alarm':
      r['tag'] = e == null ? 'sw' : 'i:$e';
    case 'nachricht':
      final b = Ids.zahl(d['bezug'] as String?);
      r['tag'] = b != null ? 'm:$b' : 'm:p${'${d['text']}'.hashCode}';
    case 'auftrag':
      // je Auftrag mehrere Meldungen (erteilt, erinnert, erledigt): rep = jede zeigen, nicht nur die erste mit diesem Schlüssel
      r['tag'] = 'a:${Ids.zahl(d['bezug'] as String?) ?? e ?? 0}';
      r['rep'] = '1';
    case 'ende':
      r['tag'] = 'e:${e ?? 0}';
      if (e != null) r['end'] = '$e';
    case 'ruecknahme':
      r['tag'] = e == null ? 'sw' : 'i:$e';
      r['rt'] = '1';
      if (e != null) r['end'] = '$e';
    case 'abloesung':
      // ruhiger Hinweis der Ablösungsplanung, kommt nur über Push. Der Server nennt als Titel den Einsatztyp; die Überschrift sagt, worum es geht
      r['tag'] = art;
      r['t'] = 'Ablösung';
      r['rep'] = '1';
      r['hinweis'] = '1';
    case 'sos' || 'totmann':
      // Auch die Überwachung meldet sie im Einsatz (x:, d:). Trotzdem jede Nachricht zeigen: Hält das System die Überwachung an, bleibt nur
      // Push, und hier ist doppelt besser als gar nicht. Bei offener Einsatz-App zeigt sie den Alarm selbst.
      r['tag'] = art;
      r['rep'] = '1';
    case rzArt:
      // Rückzugsalarm: derselbe Schlüssel wie in der App und der Überwachung; rz = 1 Alarm, 0 aufgehoben
      final b = Ids.zahl(d['bezug'] as String?) ?? e ?? 0, alarm = _rzAlarm(d);
      r['tag'] = alarm ? rzTag(b) : rzEndeTag(b);
      r['rz'] = alarm ? '1' : '0';
      r['rzid'] = '$b';
    case afArt:
      // Rückfrage zu einem weiteren Alarm: derselbe Schlüssel wie in der App und der Überwachung, damit sie nur einmal klingelt und nach
      // einer Antwort schweigt; auch bei offener App
      r['tag'] = afTag(Ids.zahl(d['bezug'] as String?) ?? e ?? 0);
      r['hinweis'] = '1';
    case pkArt:
      // Postenkontrolle «Alles in Ordnung?»: je Dienst eine Meldung, die jede Nachfrage neu zeigt; die offene App fragt selbst im Vollbild
      r['tag'] = pkTag(e ?? 0);
      r['rep'] = '1';
    case raeumArt:
      // Räumung «Teilnehmende ans Ufer»: je Dienst eine Meldung mit der Glocke, das Ende steht für sich. Nie der Rückzugsalarm
      r['tag'] = st == 'Kritisch' ? raeumTag(e ?? 0) : raeumEndeTag(e ?? 0);
      r['raeum'] = st == 'Kritisch' ? '1' : '0';
      r['rep'] = '1';
    case fwArt:
      // Kanal am Funkgerät gewechselt: je Kanal eine Meldung, dieselbe wie in der App und der Überwachung; der neuere Wechsel ersetzt sie
      r['tag'] = fwTag(e ?? 0, fwKanal('${d['titel'] ?? ''}'));
      r['fw'] = '1';
    case 'nachsorge' || 'nachsorge_anfrage':
      // Hinweis auf die Kontakte für Unterstützung bzw. Anfrage einer Partnerorganisation: immer leise, nur über Push, auch bei offener App
      r['tag'] = art;
      r['rep'] = '1';
      r['hinweis'] = '1';
      r['crit'] = r['stay'] = '0';
      r['silent'] = '1';
    case 'mitteilung' || 'massnahme' || 'terminumfrage':
      // Mitteilung der Organisation, Hinweis auf eine eigene Massnahme oder zu einer Terminumfrage: nie wie ein Alarm, was auch immer der Server als Stufe nennt.
      // Nennt der Server zur Terminumfrage eine andere Seite, steht der Termin fest: Unter den offenen gibt es sie dann nicht mehr.
      r['tag'] = art == 'terminumfrage' && d['ziel'] is String && !(d['ziel'] as String).startsWith('meine-terminumfragen') ? 'termin_fest' : art;
      r['rep'] = '1';
      r['hinweis'] = '1';
      r['crit'] = r['stay'] = '0';
      r['silent'] = '1';
    case 'wasserzeit' || 'durchsage':
      // meldet im Einsatz schon die Überwachung bzw. die offene App mit eigenen Schlüsseln: nicht jedes Mal doppelt
      r['tag'] = art;
    default:
      // Übrige Hinweise (Material, Fahrzeug, Dokument, Unwetter, Testalarm …) nennen keine Kennung und kommen nur über Push: jede Nachricht
      // zeigen, sonst gälte ab der zweiten jede als schon gemeldet
      r['tag'] = art == 'fahrzeug' && _reservationTitel.contains(d['titel']) ? 'reservation' : art;
      r['rep'] = '1';
      // bei offener Einsatz-App ebenso, ausser sie zeigt ihn selbst (Fliessgeschwindigkeit, h:)
      if (art != 'fliess_meldung') r['hinweis'] = '1';
  }
  return r;
}

/// Schlüssel der Meldung: wiederholbare Meldungen (rep, z. B. Aufträge) erhalten die Kennung der Nachricht dazu,
/// damit die zweite zum selben Bezug nicht als schon gemeldet gilt.
String pushSchluessel(Map<String, dynamic> d, String nachricht) {
  final tag = '${d['tag'] ?? 'sw'}';
  return d['rep'] == '1' && nachricht.isNotEmpty ? '$tag:$nachricht' : tag;
}

/// Konto zur Nachricht finden: srv = Host und Pfad des Backends, uid = Empfänger; beim neuen Server die Organisation (mandant).
Future<Account?> accountFor(Map<String, dynamic> d) async {
  if (d['mandant'] is String) return kontoZuPush(await Accounts.load(), d);
  final srv = '${d['srv'] ?? ''}'.toLowerCase(), uid = int.tryParse('${d['uid'] ?? ''}');
  final l = await Accounts.load();
  bool same(Account a) => hostPath(a.base).toLowerCase() == srv || hostPath(a.base).toLowerCase().replaceAll(RegExp(r'/$'), '') == srv.replaceAll(RegExp(r'/$'), '');
  final m = l.where((a) => same(a) && (uid == null || a.uid == uid)).toList();
  if (m.isNotEmpty) return m.first;
  final h = l.where(same).toList();
  return h.isEmpty ? null : h.first;
}

/// Konto zur Nachricht eines neuen Servers: Organisation (mandant) und, sofern genannt, das Konto. Die Organisation
/// allein genügt nicht: Zwei Server können dieselbe Kennung führen, und ein Gerät kann zwei Konten derselben haben.
Account? kontoZuPush(List<Account> l, Map<String, dynamic> d) {
  final im = l.where((a) => NeuToken.aus(a.token)?.mandant == d['mandant']).toList();
  final konto = d['konto'];
  if (konto is! String || konto.isEmpty) return im.firstOrNull; // älterer Server ohne das Feld
  final k = konto.toLowerCase();
  return im.where((a) => NeuToken.aus(a.token)?.konto == k).firstOrNull;
}

String _lvl(Map<String, dynamic> d) => d['crit'] == '1' ? 'crit' : (d['stay'] == '1' ? 'high' : (d['silent'] == '1' ? 'low' : 'normal'));

Future<void> _show(RemoteMessage m) async {
  final d = pushDaten(m.data);
  if (await reachPing(d)) return; // stiller Test der Erreichbarkeit (Issue #308)
  unawaited(reachPushSeen());
  final a = await accountFor(d);
  if (a == null || !a.active) return;
  final tag = pushSchluessel(d, m.messageId ?? '${m.sentTime?.millisecondsSinceEpoch ?? ''}');
  // Einsatzende (Issue #174): zuerst die Meldungen des Einsatzes zurücknehmen; rt = nur zurücknehmen, nichts Neues zeigen
  if (d['end'] != null) {
    await cancelIncNotes(a.id, int.tryParse('${d['end']}'));
    if (d['rt'] == '1') {
      await markTag(a.id, tag); // die Überwachung meldet das Ende dann nicht noch einmal
      return;
    }
  }
  final rz = pushBezug(m.data);
  if (rz != null && rz.art == rzArt) {
    await rueckzugZeigen(a, rz, '${d['t'] ?? ''}', '${d['b'] ?? ''}', push: true);
    return _zugestellt(a, m.data);
  }
  if (rz != null && rz.art == pkArt) {
    if (!await isForeground(a.id)) await showNote(a.id, pkTag(Ids.zahl(rz.einsatz) ?? 0), '${d['t'] ?? ''}', '${d['b'] ?? ''}', 'high', sub: a.label, bezug: rz);
    return;
  }
  if (d['raeum'] != null) {
    // Eigener Schlüssel statt je Nachricht einer: So ersetzt sie die Meldung der Überwachung. Die offene App zeigt sie im Vollbild.
    final e = Ids.zahl(m.data['einsatzId'] as String?) ?? 0;
    if (d['raeum'] == '0') await cancelNote(a.id, raeumTag(e));
    if (!await isForeground(a.id)) await showNote(a.id, '${d['tag']}', '${d['t'] ?? ''}', '${d['b'] ?? ''}', _lvl(d), sub: a.label);
    return;
  }
  if (d['fw'] == '1') {
    if (await isForeground(a.id) && kanalwechselInApp(a.id, Ids.zahl(m.data['einsatzId'] as String?))) return;
    await showNote(a.id, tag, '${d['t'] ?? ''}', '${d['b'] ?? ''}', _lvl(d), sub: a.label);
    return;
  }
  if (d['rz'] == '0') await cancelNote(a.id, rzTag(int.parse('${d['rzid']}'))); // aufgehoben: Alarm schliessen, dann die Nachricht zeigen
  if (istGlocke(tag) && glockenKonten.contains(a.id) && await isForeground(a.id)) return; // die offene App zeigt nur die Zahl an der Glocke
  if ((istMitteilung(tag) || istMassnahme(tag) || istUmfrage(tag) || istTerminFest(tag)) && imEinsatz()) return; // im Einsatz nie über der Karte; sie wartet im Menü
  await report(a, tag, '${d['t'] ?? m.notification?.title ?? 'Swiftwater Rescue'}', '${d['b'] ?? m.notification?.body ?? ''}', _lvl(d),
      kind: int.tryParse('${d['kind'] ?? ''}'), ksnd: d['ksnd'] as String?, hinweis: d['hinweis'] == '1', bezug: pushBezug(m.data));
  await _zugestellt(a, m.data);
}

/// Auftrag oder Nachricht zu einem Push des neuen Servers. Übernehmen lässt sich nur ein neuer oder erinnerter Auftrag; dieselbe Art
/// kommt auch zu «erledigt», «abgebrochen» oder einer neuen Frist. Der Server nennt sie im Feld «schluessel»; bei einem älteren Server
/// unterscheidet sie nur der Titel (vier Sprachen), ein unbekannter Titel bleibt ohne Knöpfe.
const _offeneAuftraege = {'auftrag_neu', 'auftrag_erinnerung'};
final _neuerAuftrag = RegExp(r'^(Neuer Auftrag|New task|Nouvelle mission|Nuovo incarico|Erinnerung|Reminder|Rappel|Promemoria)\b');

/// Alarm oder dessen Ende? Beide tragen die Art «rueckzug»; aufgehoben kommt nie als kritisch
bool _rzAlarm(Map<String, dynamic> d) => d['schluessel'] != 'rueckzug_aufgehoben' && d['stufe'] == 'Kritisch';

NoteBezug? pushBezug(Map<String, dynamic> d) {
  final e = d['einsatzId'], b = d['bezug'], art = d['art'], von = '${d['absender'] ?? ''}';
  // Alarm und Totmann-Rückfrage: nur, wenn der Server die Knöpfe nennt. Ein Ernstfall oder die Meldung an die Leitung hat keine
  final kn = '${d['knoepfe'] ?? ''}'.split(',');
  if (e is String && art == alArt) return kn.contains(aktAnnehmen) ? NoteBezug(e, alArt, e) : null;
  if (e is String && art == tmArt) return kn.contains(aktAllesOk) ? NoteBezug(e, tmArt, e) : null;
  if (e is! String || b is! String || b.isEmpty || !const {zuAuftrag, zuNachricht, rzArt, pkArt}.contains(art)) return null;
  if (art == pkArt) return NoteBezug(e, pkArt, b);
  if (art == rzArt) return _rzAlarm(d) ? NoteBezug(e, rzArt, b, von: von) : null;
  final s = d['schluessel'];
  return art == zuNachricht ? NoteBezug(e, zuNachricht, b, text: '${d['text'] ?? ''}', von: von) : NoteBezug(e, zuAuftrag, b, von: von, offen: s is String ? _offeneAuftraege.contains(s) : _neuerAuftrag.hasMatch('${d['titel'] ?? ''}'));
}

/// iOS: Knopf einer Push-Nachricht. Das System zeigt sie selbst, deshalb nimmt AppDelegate.swift die Antwort entgegen und startet dafür
/// diese Funktion in einer eigenen Flutter-Engine, auch bei geschlossener App. Ein Hinweis (kein Netz, abgelehnt) geht zurück und
/// erscheint dort als Meldung: Die Engine kennt nur die Plugins für Einstellungen und sicheren Speicher.
@pragma('vm:entry-point')
Future<void> pushAktionStart() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  const kanal = MethodChannel('ch.swiftwaterrescue/push_aktion');
  ({String titel, String text})? m;
  try {
    await I18n.load();
    // Text für den Fall, dass die Zeit des Systems abläuft, bevor der Server geantwortet hat
    final j = await kanal.invokeMapMethod<String, dynamic>('bereit', _hinweis(_ungewiss));
    m = await pushAktion('${j?['aktion']}', Map<String, dynamic>.from(j?['daten'] as Map? ?? {}));
  } catch (_) {
    m = _ungewiss;
  }
  await kanal.invokeMethod<void>('fertig', m == null ? null : _hinweis(m));
}

const _ungewiss = (titel: 'Antwort nicht bestätigt', text: 'Bitte in der App nachsehen.');
Map<String, String> _hinweis(({String titel, String text}) m) => {'titel': tr(m.titel), 'text': tr(m.text)};

/// Antwort zu einem Knopf einer Push-Nachricht senden; Rückgabe: Hinweis für die Person, null = angenommen
Future<({String titel, String text})?> pushAktion(String aktion, Map<String, dynamic> daten) async {
  final b = pushBezug(daten), a = await accountFor(pushDaten(daten));
  final e = b == null ? null : noteEintrag(aktion, b, DateTime.now());
  if (a == null || e == null || !a.api.neu) return _ungewiss;
  return noteAntworten(a, b!, e);
}

/// Push erhalten: «zugestellt» melden, sofern die Organisation das nutzt. Der Server übernimmt nur, was an die Person geht.
Future<void> _zugestellt(Account a, Map<String, dynamic> d) async {
  final b = pushBezug(d);
  if (b == null || const {pkArt, alArt, tmArt}.contains(b.art) || !a.api.neu) return;
  if (b.art == rzArt) return rueckzugEmpfang(a, b); // immer, die Einsatzleitung muss wissen, wer keinen Empfang hat
  if (!(await NoteVorgabe.laden(a.id)).zugestellt) return;
  await zustellungMelden(a.api, [ZuEintrag(b.art, b.id, zugestellt: serverzeit(DateTime.now()))], einsatz: b.einsatz);
}

@pragma('vm:entry-point')
Future<void> pushBackground(RemoteMessage m) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!await _initFirebase()) return;
  if (await reachPing(pushDaten(m.data))) return; // stiller Test (Issue #308), iOS als Hintergrund-Push
  if (Platform.isIOS) return; // iOS zeigt die Meldung selbst (aps.alert)
  await _show(m);
}

/// Beim Start: Firebase einrichten, Nachrichten im Vordergrund selbst anzeigen, Antippen öffnet das Konto (onOpen).
/// Token dieses Geräts für den Server; null ohne Push
Future<String?> geraetToken() async {
  try {
    // ignore: deprecated_member_use
    return await FirebaseMessaging.instance.getToken();
  } catch (_) {
    return null;
  }
}

Future<void> initPush(void Function(String accId, String tag) onOpen) async {
  if (!await _initFirebase()) return;
  FirebaseMessaging.onBackgroundMessage(pushBackground);
  FirebaseMessaging.onMessage.listen((m) {
    final tag = pushDaten(m.data)['tag'] as String?; // offene Ansicht gleich nachführen
    if (istAnfrage(tag)) anfragenStand.value++;
    if (istVorwarnung(tag)) vorwarnStand.value++;
    if (istSchicht(tag)) schichtStand.value++;
    if (istReservation(tag)) reservationStand.value++;
    if (istMitteilung(tag)) mitteilungStand.value++;
    if (istMassnahme(tag)) massnahmeStand.value++;
    if (istUmfrage(tag) || istTerminFest(tag)) umfrageStand.value++;
    if (istStellvertretung(tag)) stellvertretungStand.value++;
    if (ohneSpur(tag)) nachsorgeStand.value++;
    if (istNotfallkontakte(tag)) notfallStand.value++;
    if (istGlocke(tag) || istAnfrage(tag) || istVorwarnung(tag)) benachrichtigungStand.value++; // stehen alle in der Liste
    _show(m);
  });
  Future<void> open(RemoteMessage m) async {
    if (aktName.containsKey(m.actionIdentifier)) return; // iOS: Knopf statt Antippen, den erledigt pushAktionStart
    final d = pushDaten(m.data), a = await accountFor(d);
    if (a != null) {
      if (d['rz'] == '1') {
        rueckzugStand.value = (a.id, '${m.data['bezug']}', DateTime.now().millisecondsSinceEpoch);
      } else if (!ohneSpur('${d['tag'] ?? ''}')) {
        await markTag(a.id, '${d['tag'] ?? ''}');
      }
      onOpen(a.id, '${d['tag'] ?? ''}');
    }
  }

  FirebaseMessaging.onMessageOpenedApp.listen(open);
  final first = await FirebaseMessaging.instance.getInitialMessage();
  if (first != null) await open(first);
  // ignore: deprecated_member_use
  FirebaseMessaging.instance.onTokenRefresh.listen((_) => syncPush(force: true));
  pushReady = true;
  await syncPush();
}

/// Gerät bei allen aktiven Konten anmelden (und bei inaktiven abmelden). Merkt sich den gemeldeten Stand je Konto.
/// Bei jedem Aufruf fragt die App den Server (push/key mit Token), ob das Gerät dort angemeldet ist, und meldet es sonst neu an:
/// Der Server kann FCM erst später erhalten ('none' gilt nur bis zur nächsten Prüfung) oder das Abo löschen (Sitzung entfernt, Passwort zurückgesetzt, Token abgelehnt).
Future<void> syncPush({bool force = false}) async {
  await _syncPush(force);
  await reachAll(); // Zustand des Geräts für die Erreichbarkeit (Issue #308)
}

Future<void> _syncPush(bool force) async {
  if (!pushReady) return;
  String? tok;
  try {
    if (Platform.isIOS) {
      final ns = await FirebaseMessaging.instance.requestPermission(alert: true, sound: true, badge: true, criticalAlert: true);
      if (ns.authorizationStatus == AuthorizationStatus.denied) {
        pushIssue = 'Mitteilungen sind in den iOS-Einstellungen für die App ausgeschaltet';
        return;
      }
      if (await FirebaseMessaging.instance.getAPNSToken() == null) {
        pushIssue = 'noch kein Geräte-Token von Apple (APNs) erhalten';
        return; // später erneut
      }
    }
    // ignore: deprecated_member_use
    tok = await FirebaseMessaging.instance.getToken();
  } catch (e) {
    debugPrint('FCM-Token: $e');
    pushIssue = 'kein Firebase-Token ($e)';
  }
  if (tok == null) return;
  pushIssue = null;
  for (final a in await Accounts.load()) {
    final k = 'push_${a.id}', had = await prefs.getString(k);
    final want = a.active && !a.loggedOut;
    try {
      if (want) {
        // Server ohne FCM höchstens alle 6 h erneut fragen (er schreibt dazu jeweils eine Warnung ins Applikationslog)
        final ck = 'pushchk_${a.id}', last = int.tryParse(await prefs.getString(ck) ?? '') ?? 0, now = DateTime.now().millisecondsSinceEpoch;
        if (!force && had == 'none' && now - last < 6 * 3600 * 1000) continue;
        final key = await a.api.call('push/key', body: {'token': tok});
        if (key['native'] != 1) {
          await prefs.setString(k, 'none');
          await prefs.setString(ck, '$now');
          continue;
        }
        // Ältere Server liefern registered nicht: dann wie bisher nur bei neuem Token
        final reg = key['registered'];
        // gewählte Töne je Einsatztyp (Issue #171): iOS spielt über APNs den Ton, den der Server nennt; geänderte Wahl neu melden
        final snd = await sndChoice(a.id), sk = 'pushsnd_${a.id}', sj = jsonEncode(snd);
        if (!force && had == tok && (reg == null || reg == 1) && (await prefs.getString(sk) ?? '{}') == sj) continue;
        await a.api.call('push/native/subscribe', body: {'token': tok, 'platform': Platform.isIOS ? 'ios' : 'android', 'snd': snd});
        await prefs.setString(k, tok);
        await prefs.setString(sk, sj);
      } else if (!want && had != null && had != 'none') {
        await a.api.call('push/native/unsubscribe', body: {'token': had});
        await prefs.remove(k);
      }
    } catch (e) {
      debugPrint('Push ${a.label}: $e');
      pushIssue = 'Anmeldung beim Server fehlgeschlagen ($e)';
    }
  }
}

/// Vor dem Entfernen bzw. Abmelden eines Kontos: Gerät dort abmelden.
Future<void> pushForget(Account a) async {
  final k = 'push_${a.id}', had = await prefs.getString(k);
  if (had != null && had != 'none') {
    try {
      await a.api.call('push/native/unsubscribe', body: {'token': had});
    } catch (_) {}
  }
  await prefs.remove(k);
}

/// Für die Anzeige: Push auf diesem Konto eingerichtet?
Future<String> pushStatus(Account a) async {
  if (!pushBuilt) return 'off';
  final had = await prefs.getString('push_${a.id}');
  return had == null ? 'pending' : (had == 'none' ? 'server' : 'on');
}
