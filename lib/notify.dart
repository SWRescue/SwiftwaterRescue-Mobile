// Benachrichtigungen des Geräts. Alarmstufen wie in der Web-App (Issue #90): crit Vollbild + Dauerton, high Vollbild + einmaliger Ton,
// normal Hinweis mit Ton, low still, none nichts. Der Schlüssel (tag) ist derselbe wie in der Web-App (i:, m:, e:), je Konto eindeutig,
// so ersetzt eine Push-Nachricht die Meldung aus dem Polling (und umgekehrt), statt doppelt zu erscheinen.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auto/auto_stand.dart';
import 'auto/unterhaltung.dart';
import 'neu/ids.dart';
import 'note_aktion.dart';
import 'inc/alarmfrage_regeln.dart';
import 'inc/wasser_regeln.dart';
import 'zustellung.dart';
import 'rueckzug_merker.dart';
import 'sounds.dart';
import 'sys.dart';
import 'i18n.dart';

final notes = FlutterLocalNotificationsPlugin();

const chCrit = 'alarm_crit', chCritDnd = 'alarm_crit_dnd', chHigh = 'alarm_high', chNormal = 'info', chLow = 'silent', chService = 'service';
/// Räumung «Teilnehmende ans Ufer»: eigene Kanäle, damit sie in den Einstellungen des Geräts nie mit dem Alarm zusammenfällt
const chRaeum = 'raeumung', chRaeumDnd = 'raeumung_dnd';
const serviceNoteId = 1;

bool _ready = false;
void Function(NotificationResponse)? _onTap;
bool _dnd = false; // Zugriff auf «Nicht stören» beim letzten Anlegen der Kanäle

/// Kennung je Konto und Schlüssel (positiv, 31 Bit), stabil über Isolate und Neustarts.
int noteId(String acc, String tag) {
  var h = 0x811c9dc5;
  for (final c in utf8.encode('$acc|$tag')) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h < 10 ? h + 10 : h;
}

/// force: Kanäle prüfen. Android übernimmt «Nicht stören umgehen» (bypassDnd) nur beim ersten Anlegen eines Kanals und nur mit Zugriff
/// auf «Nicht stören»; ein bestehender Kanal ändert sich nie mehr (auch nicht nach Löschen und Neuanlegen mit derselben ID). Deshalb
/// gibt es dafür den eigenen Kanal chCritDnd, angelegt, sobald der Zugriff besteht.
Future<void> initNotes({void Function(NotificationResponse)? onTap, bool force = false}) async {
  if (_ready && onTap == null && !force) return;
  if (!_ready || onTap != null) {
    _onTap = onTap ?? _onTap;
    final pushKnoepfe = !Platform.isIOS || !await NoteVorgabe.irgendwoGesperrt();
    // nicht ohne onTap neu initialisieren, sonst ginge das Öffnen beim Antippen verloren
    await notes.initialize(
        settings: InitializationSettings(
            android: const AndroidInitializationSettings('ic_stat_sw'),
            iOS: DarwinInitializationSettings(
                requestAlertPermission: false,
                requestBadgePermission: false,
                requestSoundPermission: false,
                requestCriticalPermission: false,
                notificationCategories: noteKategorien(push: pushKnoepfe))),
        onDidReceiveNotificationResponse: _onTap,
        onDidReceiveBackgroundNotificationResponse: noteAktionHintergrund);
    _ready = true;
  }
  final an = notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (an != null) {
    _dnd = await an.hasNotificationPolicyAccess() == true;
    if (_dnd) {
      await an.createNotificationChannel(AndroidNotificationChannel(chCritDnd, tr('Alarm (kritisch, auch bei «Nicht stören»)'),
          description: tr('Alarmierung mit Dauerton, umgeht «Nicht stören»'), importance: Importance.max, bypassDnd: true, audioAttributesUsage: AudioAttributesUsage.alarm,
          vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800])));
    }
    for (final k in [chRaeum, if (_dnd) chRaeumDnd]) {
      await an.createNotificationChannel(AndroidNotificationChannel(k, tr(k == chRaeum ? raeumTitel : 'Teilnehmende ans Ufer (auch bei «Nicht stören»)'),
          description: tr('Räumung im Sicherungsdienst, mit Glocke statt Alarmton'), importance: Importance.max, bypassDnd: true, audioAttributesUsage: AudioAttributesUsage.alarm,
          vibrationPattern: Int64List.fromList([0, 300, 200, 300, 200, 300])));
    }
    // Namen und Beschreibungen in der Sprache der App; Android übernimmt sie auch für bestehende Kanäle.
    // Kanäle: Ton und Wichtigkeit lassen sich nach dem Anlegen nur noch in den Systemeinstellungen ändern
    await an.createNotificationChannel(AndroidNotificationChannel(chCrit, tr('Alarm (kritisch)'),
        description: tr('Alarmierung mit Dauerton, auch bei «Nicht stören», sofern erlaubt'), importance: Importance.max, bypassDnd: true, audioAttributesUsage: AudioAttributesUsage.alarm,
        vibrationPattern: Int64List.fromList([0, 800, 400, 800, 400, 800])));
    await an.createNotificationChannel(AndroidNotificationChannel(chHigh, tr('Alarm'), description: tr('Alarmierung mit einmaligem Ton'), importance: Importance.max));
    await an.createNotificationChannel(AndroidNotificationChannel(chNormal, tr('Nachrichten und Hinweise'), description: tr('Nachrichten im Einsatz, Einsatzende'), importance: Importance.high));
    await an.createNotificationChannel(AndroidNotificationChannel(chLow, tr('Stille Hinweise'), description: tr('Alarmstufe «tief»: ohne Ton'), importance: Importance.low, playSound: false, enableVibration: false));
    await an.createNotificationChannel(AndroidNotificationChannel(chService, tr('Bereitschaft'), description: tr('Dauerhafte Anzeige, solange die App Alarme empfängt'), importance: Importance.min, playSound: false, enableVibration: false, showBadge: false));
  }
}

/// iOS: Knöpfe der Push-Nachrichten nach den gemerkten Vorgaben neu anmelden (am Steuer unter einer strengeren Regel keine)
Future<void> knoepfeAnmelden() async {
  if (!Platform.isIOS || !_ready) return;
  _ready = false;
  await initNotes();
}

/// Berechtigungen anfragen (Benachrichtigungen, iOS kritische Hinweise; Android Vollbild-Alarm).
Future<bool> requestNotePerms() async {
  if (Platform.isIOS) {
    final i = notes.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();
    return await i?.requestPermissions(alert: true, badge: true, sound: true, critical: true, carPlay: true) ?? false;
  }
  final an = notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  final ok = await an?.requestNotificationsPermission() ?? true;
  await an?.requestFullScreenIntentPermission();
  return ok;
}

/// Android: Zugriff auf «Nicht stören» (Systemeinstellung), damit der kritische Kanal durchkommt.
Future<void> requestDndAccess() async {
  final an = notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  if (an == null) return;
  if (await an.hasNotificationPolicyAccess() != true) await an.requestNotificationPolicyAccess();
}

/// Kanäle auffrischen (nach dem Erteilen von «Nicht stören», bei jedem Zurückkehren in die App und im Dienst).
Future<void> refreshChannels() => initNotes(force: true);

Future<bool?> hasDndAccess() async => notes.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.hasNotificationPolicyAccess();

/// iOS (Issue #184): Eine Push-Nachricht zeigt dort das System (APNs) selbst, eine Meldung der App mit demselben Schlüssel ersetzt sie
/// nicht, sondern steht daneben. Läuft die App im Hintergrund weiter (z. B. beim Teilen des Standorts im Einsatz), meldete sie Alarm,
/// Nachrichten und Einsatzende deshalb doppelt. Ist das Konto für Push angemeldet, meldet im Hintergrund nur noch Push, was der Server
/// auch pusht (i:, m:, e:); andere Meldungen (z. B. «aus dem Einsatz entfernt») und alles im Vordergrund zeigt weiterhin die App.
Future<bool> _pushShows(String acc, String tag) async {
  if (!Platform.isIOS || !RegExp(r'^([imevtwxy]|pk|rueckzug|rueckzug_ende|raeumung|raeumung_ende|alarmfrage|funk_kanalwechsel):').hasMatch(tag)) return false; // v: Durchsage im Funk (Issue #113), t: Testalarm (Issue #218), w: Wasserzeit (Issue #241), x/y: Notruf und Quittung (Issue #240)
  // Mit CarPlay gilt die App für iOS als offen, dann zeigt das System eine Push-Nachricht unter Umständen nicht: lieber doppelt als gar nicht
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed || autoVerbunden.value) return false;
  try {
    final t = await SharedPreferencesAsync().getString('push_$acc'); // gesetzt von syncPush (push.dart): Token = angemeldet
    return t != null && t != 'none';
  } catch (_) {
    return false;
  }
}

/// Inhalt der Meldungen auf dem Sperrbildschirm, Einstellung der Organisation (me.lock_screen, Verwaltung «Erreichbarkeit»):
/// alarme = Alarme mit Inhalt, übrige nach der Einstellung des Geräts (Standard); alle = alle mit Inhalt; keine = alle nach dem Gerät.
/// Je Konto gemerkt, damit auch der Standortdienst und Push im Hintergrund sie kennen. Unter iOS entscheidet immer das Gerät.
const sperreStandard = 'alarme';
String _sperreSchluessel(String acc) => 'sperre_$acc';

Future<void> sperreMerken(String acc, Map<String, dynamic>? me) async {
  final v = me?['lock_screen'];
  try {
    if (v is String && const {'alarme', 'alle', 'keine'}.contains(v)) await SharedPreferencesAsync().setString(_sperreSchluessel(acc), v);
  } catch (_) {}
}

Future<String> sperreVon(String acc) async {
  try {
    return await SharedPreferencesAsync().getString(_sperreSchluessel(acc)) ?? sperreStandard;
  } catch (_) {
    return sperreStandard;
  }
}

/// Sichtbarkeit auf dem Sperrbildschirm (Android): public zeigt den Inhalt, private nur, wenn das Gerät es erlaubt
NotificationVisibility sperreSichtbarkeit(String sperre, {required bool alarm}) => switch (sperre) {
      'alle' => NotificationVisibility.public,
      'keine' => NotificationVisibility.private,
      _ => alarm ? NotificationVisibility.public : NotificationVisibility.private,
    };

/// Meldung zeigen. lvl: crit|high|normal|low; payload = «Konto-ID|Schlüssel» (Antippen öffnet das Konto, bei `i:<Einsatz>` diesen Einsatz, Issue #167).
/// bezug: Auftrag oder Nachricht dazu, für die Knöpfe der Meldung (note_aktion.dart).
/// kind/ksnd: Einsatztyp und dessen Vorgabe für den Ton (kritisch, Issue #171); snd: Ton fest vorgeben (Probe im Profil).
Future<void> showNote(String acc, String tag, String title, String body, String lvl, {String? sub, int? kind, String? ksnd, String? snd, NoteBezug? bezug}) async {
  await initNotes();
  if (await _pushShows(acc, tag)) return;
  title = trUp(title); // Mehrsprachigkeit (Issue #66)
  body = tr(body);
  final vorgabe = bezug == null ? const NoteVorgabe() : await NoteVorgabe.laden(acc);
  final auto = Platform.isAndroid && await unterhaltungFuer(bezug, vorgabe);
  if (auto && bezug!.art != rzArt) {
    final u = await Unterhaltung.laden(acc, bezug.einsatz), auftrag = bezug.art == zuAuftrag;
    u.dazu(UZeile(uKurz(auftrag ? '$title: $body' : body), DateTime.now().millisecondsSinceEpoch,
        von: absenderName(bezug, vorgabe), art: bezug.art, id: bezug.id, kuerzel: auftrag ? kuerzelAus(title) : '', stand: auftrag ? (bezug.offen ? 'offen' : 'weg') : ''));
    await u.sichern();
    return showUnterhaltung(acc, u, bezug, lvl, sub: sub);
  }
  final crit = lvl == 'crit', high = lvl == 'high', low = lvl == 'low' || lvl == 'none';
  final raeumung = tag.startsWith('$raeumArt:');
  final tone = crit ? (snd ?? (tag.startsWith('$rzArt:') ? sndRueckzug : (raeumung ? sndRaeumung : await alarmSnd(acc, kind, ksnd)))) : sndSystem;
  final ch = crit ? (raeumung ? (_dnd ? chRaeumDnd : chRaeum) : (_dnd ? chCritDnd : chCrit)) : (high ? chHigh : (low ? chLow : chNormal));
  // kritisch: Weckton über den Wecker (sys.dart), klingelt auch lautlos und bei «Nicht stören»; die Meldung selbst wiederholt
  // ihren Ton nur, wenn der Weckton nicht startet
  // Räumung während eines Rückzugsalarms: Beide Meldungen stehen da, aber dessen Ton klingelt weiter
  final ring = crit && Platform.isAndroid && (raeumung && await _steht(rzArt) || await alarmStart(path: await sndPath(tone)));
  final sperre = await sperreVon(acc);
  final knoepfe = bezug == null ? const <String>[] : noteKnoepfe(bezug, vorgabe.knoepfe);
  final android = AndroidNotificationDetails(ch, ch,
      importance: low ? Importance.low : Importance.max,
      priority: low ? Priority.low : Priority.max,
      category: crit || high ? AndroidNotificationCategory.alarm : AndroidNotificationCategory.message,
      fullScreenIntent: crit || high,
      audioAttributesUsage: crit ? AudioAttributesUsage.alarm : AudioAttributesUsage.notification,
      additionalFlags: crit && !ring ? Int32List.fromList([4]) : null, // FLAG_INSISTENT: Ton wiederholen, bis man die Meldung antippt
      autoCancel: true,
      ongoing: crit,
      silent: low,
      subText: sub,
      // Sperrbildschirm nach der Einstellung der Organisation (Standard: nur Alarme mit Inhalt, Nachrichten nach dem Gerät)
      visibility: sperreSichtbarkeit(sperre, alarm: crit || high),
      // Rückzug: dieselbe laute Meldung, für Android Auto in Form einer Unterhaltung
      styleInformation: auto ? unterhaltungStil([Message('$title. $body', DateTime.now(), Person(name: absenderName(bezug!, vorgabe)))]) : BigTextStyleInformation(body),
      actions: [for (final k in knoepfe) AndroidNotificationAction(k, tr(aktName[k]!)), if (auto) ...unterhaltungAktionen()],
      tag: tag);
  final ios = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: !low,
      presentBanner: true,
      presentList: true,
      threadIdentifier: tag,
      categoryIdentifier: noteKategorie(knoepfe),
      subtitle: sub,
      interruptionLevel: crit ? InterruptionLevel.critical : (high ? InterruptionLevel.timeSensitive : (low ? InterruptionLevel.passive : InterruptionLevel.active)),
      sound: crit && sndKnown(tone) ? sndFile(tone) : null, // aus Library/Sounds (sounds.dart)
      criticalSoundVolume: crit ? 1.0 : null);
  await notes.show(id: noteId(acc, tag), title: title, body: body, notificationDetails: NotificationDetails(android: android, iOS: ios), payload: notePayload(acc, tag, bezug));
}

/// Erscheint die Meldung als Unterhaltung, damit Android Auto sie zeigt? Alarm, Notruf und Totmann-Rückfrage bleiben, wie sie sind.
Future<bool> unterhaltungFuer(NoteBezug? b, NoteVorgabe v) async {
  final a = v.auto;
  if (b == null || a == null) return false;
  final an = switch (b.art) { zuNachricht => true, zuAuftrag => a.auftraege, rzArt => a.rueckzug, _ => false };
  return an && (await AutoEinstellungen.laden()).nutzen;
}

/// Name der Absenderin oder des Absenders; ohne Namen auf dem Display nur die Funktion
String absenderName(NoteBezug b, NoteVorgabe v) {
  final namen = v.auto?.namen ?? true;
  if (namen && b.von.isNotEmpty) return b.von;
  return tr(b.art == zuNachricht && !namen ? 'Einsatz' : 'Einsatzleitung');
}

/// Unterhaltung eines Einsatzes zeigen oder nachführen (Android)
Future<void> showUnterhaltung(String acc, Unterhaltung u, NoteBezug b, String lvl, {String? sub}) async {
  await initNotes();
  final high = lvl == 'high' || lvl == 'crit', low = lvl == 'low' || lvl == 'none', tag = unterhaltungTag(u.einsatz);
  final v = await NoteVorgabe.laden(acc), offen = b.art != zuAuftrag || u.auftraege().any((x) => x.id == b.id && x.offen), l = u.letzte;
  final knoepfe = noteKnoepfe(NoteBezug(b.einsatz, b.art, b.id, offen: b.offen && offen), v.knoepfe), ch = high ? chHigh : (low ? chLow : chNormal);
  await notes.show(
      id: noteId(acc, tag),
      title: tr('Einsatz'),
      body: l?.text ?? '',
      notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(ch, ch,
              importance: low ? Importance.low : Importance.max,
              priority: low ? Priority.low : Priority.max,
              category: AndroidNotificationCategory.message,
              silent: low,
              subText: sub,
              visibility: sperreSichtbarkeit(await sperreVon(acc), alarm: high),
              styleInformation: u.stil(),
              actions: [for (final k in knoepfe) AndroidNotificationAction(k, tr(aktName[k]!)), ...unterhaltungAktionen()],
              tag: tag)),
      payload: notePayload(acc, tag, b));
}

/// Einsatzende (Issue #174): alle Meldungen des Kontos zum Einsatz schliessen (Alarm i:, Nachrichten m:, Durchsagen v:, Fliessgeschwindigkeit h: (Issue #254), Entfernen k:;
/// es läuft nur ein Einsatz gleichzeitig) und den Weckton beenden. Meldungen, die iOS selbst über APNs zeigt, ersetzt dort der Server (collapse-id).
/// Meldungen eines beendeten Einsatzes zurücknehmen (Issue #174). Mit inc (parallele Einsätze, Issue #167) nur Alarm `i:<inc>` und «entfernt» `k:<inc>:…`
/// dieses Einsatzes; Nachrichten (m:) und Durchsagen (v:) tragen keinen Einsatz und gehen mit. Der Weckton endet nur, wenn dessen Alarm dabei war.
Future<void> cancelIncNotes(String acc, [int? inc]) async {
  await initNotes();
  // Hinweise zum Einsatz, die nur über Push kommen (push.dart)
  const push = 'abloesung|fuehrung|ziel|unwetter|pa_warnung|fliess_meldung|sos|totmann|rueckzug_ende|mail_nachtrag|lagerapport|pendenz|gefahr|pegelpunkt_warnung|pegelpunkt_faellig|funk_kanalwechsel';
  const raeum = '$raeumArt|$raeumEndeArt';
  final re = inc == null ? RegExp('^([imkvxha]|pk|$raeum|$push):') : RegExp('^(i:$inc\$|(pk|$raeum):$inc\$|k:$inc:|([mvxha]|$push):)'); // x: Notrufe (Issue #240) enden mit dem Einsatz
  var stop = inc == null;
  final u = inc == null ? null : Ids.guid(inc), uTag = u == null ? 'u:' : unterhaltungTag(u);
  if (inc == null || u != null) await Unterhaltung.loeschen(acc, u);
  try {
    for (final n in await notes.getActiveNotifications()) {
      final t = n.tag ?? '', rz = t.startsWith('$rzArt:');
      // Rückzugsalarm: nur mit seinem eigenen Einsatz schliessen, das Ende eines anderen darf ihn nicht zum Schweigen bringen
      if ((rz ? inc == null || Ids.zahl(noteAus(n.payload ?? '').bezug?.einsatz) == inc : re.hasMatch(t) || (inc == null ? t.startsWith(uTag) : t == uTag)) && n.id == noteId(acc, t)) {
        if (t == 'i:$inc' || t == raeumTag(inc ?? 0) || rz) stop = true;
        await notes.cancel(id: n.id!, tag: t);
      }
    }
  } catch (_) {
    stop = true;
  }
  if (stop) await alarmStop();
}

/// Rückfrage zu einem weiteren Alarm entschieden: Meldung schliessen. Der Weckton endet nur, wenn kein anderer Alarm ansteht: Mit dem
/// Entscheid kann gerade der neue Einsatz klingeln, den darf das Schliessen nicht zum Schweigen bringen.
Future<void> alarmfrageSchliessen(String acc, Object id) async {
  final tag = afTag(id);
  await notes.cancel(id: noteId(acc, tag), tag: tag);
  try {
    if (!andererAlarm([for (final n in await notes.getActiveNotifications()) n.tag ?? ''], tag)) await alarmStop();
  } catch (_) {} // im Zweifel klingelt es weiter
}

/// Steht unter den Meldungen ausser [tag] noch ein Alarm (Einsatz, Testalarm, Notruf, Rückzugsalarm, Räumung, weitere Rückfrage)?
bool andererAlarm(Iterable<String> tags, String tag) => tags.any((t) => t != tag && RegExp('^(i|t|x|sos|$rzArt|$raeumArt|$afArt):').hasMatch(t));

/// Notruf (x:) und Totmann (d:) kommen auch über Push (push.dart): Anfang des Schlüssels dieser zweiten Meldung, sonst null
String? pushDoppel(String tag) => tag.startsWith('x:') ? 'sos:' : (tag.startsWith('d:') ? 'totmann:' : null);

/// Steht eine Meldung dieser Art? Ohne Auskunft des Systems nein.
Future<bool> _steht(String art) async {
  try {
    return (await notes.getActiveNotifications()).any((n) => (n.tag ?? '').startsWith('$art:'));
  } catch (_) {
    return false;
  }
}

/// Zeigt das System sie über Push selbst (iOS im Hintergrund)?
Future<bool> zeigtPush(String acc, String tag) => _pushShows(acc, tag);

/// Steht genau diese Meldung schon auf dem Gerät, z. B. weil der Push schneller war als die Überwachung? Ohne Auskunft des Systems nein.
Future<bool> meldungSteht(String tag, String text) async {
  try {
    return (await notes.getActiveNotifications()).any((n) => n.tag == tag && n.body == tr(text));
  } catch (_) {
    return false;
  }
}

Future<void> cancelNote(String acc, String tag) async {
  if (tag.startsWith('$raeumArt:') && Platform.isAndroid && await _steht(rzArt)) {
    await notes.cancel(id: noteId(acc, tag), tag: tag); // der Rückzugsalarm klingelt weiter
    return;
  }
  if (tag.startsWith('$raeumArt:')) await alarmStop();
  if (tag.startsWith('i:') || tag.startsWith('t:') || tag.startsWith('x:') || tag.startsWith('$rzArt:')) await alarmStop(); // Alarm (bzw. Testalarm, Notruf, Rückzugsalarm) quittiert: Weckton aus
  await notes.cancel(id: noteId(acc, tag), tag: tag);
  // Rückzugsalarm beantwortet, die Räumung steht noch: Sie klingelt jetzt mit ihrem eigenen Ton
  if (tag.startsWith('$rzArt:') && Platform.isAndroid && await _steht(raeumArt)) await alarmStart(path: await sndPath(sndRaeumung));
  // quittiert: die zweite Meldung über Push ebenfalls schliessen
  final doppel = pushDoppel(tag);
  if (doppel == null || !Platform.isAndroid) return;
  try {
    for (final n in await notes.getActiveNotifications()) {
      final t = n.tag ?? '';
      if (t.startsWith(doppel) && n.id == noteId(acc, t)) await notes.cancel(id: n.id!, tag: t);
    }
  } catch (_) {}
}
