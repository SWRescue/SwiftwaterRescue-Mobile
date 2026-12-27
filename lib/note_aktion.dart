// Knöpfe in Meldungen: den Alarm beantworten, einen Auftrag übernehmen oder ablehnen und eine Nachricht mit «Verstanden» beantworten, ohne die App zu öffnen.
// Die Knöpfe laufen in einem eigenen Isolate; ohne Netz wartet die Antwort in einer eigenen Warteschlange, welche die Einsatz-App
// (inc/store_alarm.dart) und die Überwachung (monitor.dart) abarbeiten. Welche Knöpfe es gibt, bestimmt die Organisation;
// wer unter einer strengeren Regel selbst fährt, erhält keine.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts.dart';
import 'api.dart';
import 'auto/auto_stand.dart';
import 'auto/sprachbefehl.dart';
import 'auto/unterhaltung.dart';
import 'ausgang.dart';
import 'i18n.dart';
import 'inc/dienst_regeln.dart';
import 'neu/ids.dart';
import 'notify.dart';
import 'rueckzug_merker.dart';
import 'zustellung.dart';

export 'rueckzug_merker.dart' show noteAusgangKonto;

const aktUebernehmen = 'uebernehmen', aktKannNicht = 'kann_nicht', aktVerstanden = 'verstanden', aktOk = 'ok';
const aktAnnehmen = 'annehmen', aktSpaeter = 'spaeter', aktAbsagen = 'absagen', aktAllesOk = 'alles_ok';

/// Arten der Meldung: Alarm eines Einsatzes (Kennung = Einsatz) und Rückfrage «Alles in Ordnung?» der Totmann-Funktion
const alArt = 'alarm', tmArt = 'totmann';
const aktName = {
  aktAnnehmen: 'Annehmen',
  aktSpaeter: 'Komme später',
  aktAbsagen: 'Komme nicht',
  aktAllesOk: 'Alles in Ordnung',
  aktUebernehmen: 'Auftrag übernehmen', aktKannNicht: 'Kann nicht', aktVerstanden: 'Verstanden', rzSicher: 'Ich bin sicher', rzGesehen: 'Gesehen', aktOk: 'Alles in Ordnung', //
  aktAntwort: 'Antwort senden', aktGelesen: 'Gelesen'};

/// Alarm, Auftrag, Nachricht, Rückzugsalarm, Totmann-Rückfrage oder Postenkontrolle zu einer Meldung (Kennungen des Servers); offen = der Auftrag lässt sich noch übernehmen
class NoteBezug {
  const NoteBezug(this.einsatz, this.art, this.id, {this.offen = true, this.text = '', this.von = ''});

  /// text: Nachricht, auf die sich «Verstanden» bezieht; von: Name der Absenderin oder des Absenders, für Android Auto
  final String einsatz, art, id, text, von;
  final bool offen;
}

/// «Verstanden» mit dem Anfang der Nachricht: So weiss die Einsatzleitung, was gemeint ist
String verstandenText(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.isEmpty ? tr('Verstanden') : '${tr('Verstanden')}: «${t.characters.length > 60 ? '${t.characters.take(60)}…' : t}»';
}

/// Inhalt zum Antippen: «Konto|Schlüssel», mit Bezug «Konto|Schlüssel|Einsatz|Art|Kennung|Text»
String notePayload(String acc, String tag, NoteBezug? b) =>
    b == null ? '$acc|$tag' : '$acc|$tag|${b.einsatz}|${b.art}|${b.id}|${b.text.replaceAll('|', '/').characters.take(80)}';

({String acc, String? tag, NoteBezug? bezug}) noteAus(String payload) {
  final t = payload.split('|');
  final n = t.length;
  if (n >= 6) return (acc: t[0], tag: t.sublist(1, n - 4).join('|'), bezug: NoteBezug(t[n - 4], t[n - 3], t[n - 2], text: t[n - 1]));
  return (acc: t[0], tag: t.length < 2 ? null : t.sublist(1).join('|'), bezug: null);
}

/// Knöpfe zum Bezug, in der Reihenfolge der Anzeige
List<String> noteKnoepfe(NoteBezug? b, List<String> erlaubt) => switch (b?.art) {
      zuAuftrag when b!.offen => [aktUebernehmen, aktKannNicht].where(erlaubt.contains).toList(),
      zuNachricht => [aktVerstanden].where(erlaubt.contains).toList(),
      // Antwort auf das Aufgebot und auf die eigene Rückfrage: nie gesperrt
      alArt => const [aktAnnehmen, aktSpaeter, aktAbsagen],
      tmArt => const [aktAllesOk],
      rzArt => const [rzSicher, rzGesehen], // nie gesperrt, weder durch die Organisation noch am Steuer
      pkArt => const [aktOk], // ebenso die Postenkontrolle: Ohne Antwort sucht die Leitung die Person
      _ => const [],
    };

/// Kategorien für iOS: Dort stehen die Knöpfe vor der Meldung fest. Push-Nachrichten zeigt das System selbst; der Server nennt dafür die
/// Kategorie mit [pushVorsatz]. push: false = am Steuer unter einer strengeren Regel, dann bleiben auch sie ohne Knöpfe,
/// ausser beim Alarm, beim Rückzugsalarm und bei den Rückfragen zur Sicherheit. In CarPlay erscheint eine Meldung nur mit einer Kategorie
/// mit allowInCarPlay, darum hat auch eine ohne Knöpfe eine ([katInfo]).
const pushVorsatz = 'push_';
const katInfo = 'info';
String noteKategorie(List<String> k) => k.isEmpty ? katInfo : k.join('_');

List<DarwinNotificationCategory> noteKategorien({bool push = true}) => [
      for (final v in ['', if (push) pushVorsatz])
        for (final k in const [
          [aktUebernehmen, aktKannNicht],
          [aktUebernehmen],
          [aktVerstanden]
        ])
          _kategorie('$v${noteKategorie(k)}', k),
      for (final v in const ['', pushVorsatz])
        for (final k in const [
          [aktAnnehmen, aktSpaeter, aktAbsagen],
          [aktAllesOk],
          [rzSicher, rzGesehen],
          [aktOk],
          <String>[],
        ])
          _kategorie('$v${noteKategorie(k)}', k),
    ];

DarwinNotificationCategory _kategorie(String k, List<String> knoepfe) =>
    DarwinNotificationCategory(k, options: const {DarwinNotificationCategoryOption.allowInCarPlay}, actions: [for (final x in knoepfe) DarwinNotificationAction.plain(x, tr(aktName[x]!))]);

/// Vorgaben der Organisation für den Hintergrund, je Konto gemerkt
class NoteVorgabe {
  const NoteVorgabe({this.knoepfe = const [], this.zugestellt = false, this.auto});

  factory NoteVorgabe.aus(String? text) {
    try {
      final j = jsonDecode(text ?? '') as Map;
      return NoteVorgabe(knoepfe: [for (final x in j['k'] as List) '$x'], zugestellt: j['d'] == true, auto: AutoVorgaben.aus(j['a']));
    } catch (_) {
      return const NoteVorgabe();
    }
  }

  final List<String> knoepfe;
  final bool zugestellt;

  /// Fahrzeugdisplay; null ohne das Modul
  final AutoVorgaben? auto;

  /// Gemerkt, aber ohne Knöpfe: am Steuer unter einer strengeren Regel (inc/store_anfahrt.dart). Noch nichts gemerkt heisst nicht gesperrt.
  static bool gesperrt(String? text) => (text ?? '').isNotEmpty && NoteVorgabe.aus(text).knoepfe.isEmpty;

  /// Sperrt eines der Konten? Die Kategorien von iOS gelten für das ganze Gerät.
  static Future<bool> irgendwoGesperrt() async {
    try {
      for (final a in await Accounts.load()) {
        if (gesperrt(await SharedPreferencesAsync().getString(schluessel(a.id)))) return true;
      }
    } catch (_) {}
    return false;
  }

  String get text => jsonEncode({'k': knoepfe, 'd': zugestellt, 'a': ?auto?.toJson()});

  static String schluessel(String acc) => 'anf_vorgabe_$acc';
  static Future<void> merken(String acc, String text) =>
      text.isEmpty ? SharedPreferencesAsync().remove(schluessel(acc)) : SharedPreferencesAsync().setString(schluessel(acc), text);
  static Future<NoteVorgabe> laden(String acc) async {
    try {
      return NoteVorgabe.aus(await SharedPreferencesAsync().getString(schluessel(acc)));
    } catch (_) {
      return const NoteVorgabe();
    }
  }
}

/// Aufruf zu einem Knopf
AusgangEintrag? noteEintrag(String aktion, NoteBezug b, DateTime t) {
  final um = serverzeit(t), ms = t.millisecondsSinceEpoch;
  return switch (aktion) {
    aktAnnehmen when b.art == alArt => AusgangEintrag('join', 'incident/annehmen', {'inc': b.einsatz}, ms, 'antwort:${b.einsatz}'),
    // die letzte Antwort auf dasselbe Aufgebot gilt
    aktSpaeter when b.art == alArt => AusgangEintrag('reply', 'incident/later', {'inc': b.einsatz}, ms, 'antwort:${b.einsatz}'),
    aktAbsagen when b.art == alArt => AusgangEintrag('reply', 'incident/decline', {'inc': b.einsatz}, ms, 'antwort:${b.einsatz}'),
    aktAllesOk when b.art == tmArt => AusgangEintrag(tmArt, 'incident/dman/ok', {'inc': b.einsatz, 'erfasst_um': um}, ms, tmArt),
    rzSicher || rzGesehen when b.art == rzArt => rzEintrag(b.einsatz, b.id, aktion, um, ms),
    aktOk when b.art == pkArt => AusgangEintrag(pkArt, 'incident/dienst/kontrolle', {'inc': b.einsatz}, ms, '$pkArt:${b.einsatz}'),
    aktUebernehmen || aktKannNicht when b.art == zuAuftrag => AusgangEintrag('auftrag', 'incident/task/status',
        {'id': b.id, 'inc': b.einsatz, 'action': aktion == aktUebernehmen ? 'uebernehmen' : 'zurueck', 'erfasst_um': um}, ms, 'auftrag:${b.id}'),
    aktVerstanden => AusgangEintrag('nachricht', 'incident/message', {'text': verstandenText(b.text), 'to': const <int>[], 'lead': 1, 'inc': b.einsatz, 'erfasst_um': um}, ms),
    _ => null,
  };
}

@pragma('vm:entry-point')
Future<void> noteAktionHintergrund(NotificationResponse r) async {
  WidgetsFlutterBinding.ensureInitialized();
  await I18n.load();
  await noteAktion(r);
}

/// Knopf einer Meldung ausführen; false = kein Knopf, die Meldung wurde angetippt
Future<bool> noteAktion(NotificationResponse r) async {
  final akt = r.actionId ?? '';
  if (akt.isEmpty) return false;
  final p = noteAus(r.payload ?? ''), b = p.bezug;
  final a = (await Accounts.load()).where((x) => x.id == p.acc).firstOrNull;
  if (a != null && b != null && a.api.neu && (akt == aktAntwort || akt == aktGelesen || (p.tag == unterhaltungTag(b.einsatz)))) {
    await unterhaltungAntwort(a, b, akt, r.input ?? '');
    return true;
  }
  final e = b == null ? null : noteEintrag(akt, b, DateTime.now());
  if (a == null || e == null || !a.api.neu) return true;
  final rueckzug = b!.art == rzArt, dringend = rueckzug || const {pkArt, alArt, tmArt}.contains(b.art);
  if (rueckzug || b.art == alArt) await cancelNote(a.id, p.tag ?? ''); // der Ton hört sofort auf, das Senden darf dauern
  final m = await noteAntworten(a, b, e);
  if (m == null) {
    await cancelNote(a.id, p.tag ?? '');
  } else {
    await showNote(a.id, 'antwort:${b.id}', m.titel, m.text, dringend ? 'high' : 'low', sub: a.label);
  }
  return true;
}

/// Titel des Hinweises, dass die Antwort auf das Netz wartet
const _wartet = 'Antwort';

/// Antwort senden, ohne Netz vormerken. Rückgabe: Hinweis für die Person, null = angenommen
Future<({String titel, String text})?> noteAntworten(Account a, NoteBezug b, AusgangEintrag e) async {
  final jetzt = serverzeit(DateTime.now()), rueckzug = b.art == rzArt;
  if (rueckzug) await RzMerker.merken(a.id, b.id, '${e.body['answer']}');
  try {
    await a.api.call(e.route, body: e.body);
  } catch (f) {
    if (rueckzug && !voruebergehend(f)) await RzMerker.vergessen(a.id);
    if (!voruebergehend(f)) return (titel: 'Antwort nicht angenommen', text: f is ApiError ? f.message : 'Unerwarteter Fehler');
    await Ausgang(noteAusgangKonto(a.id)).vormerken(e);
    return (titel: _wartet, text: 'Kein Netz: wird gesendet, sobald die Verbindung zurück ist.');
  }
  if (const {pkArt, alArt, tmArt}.contains(b.art)) return null;
  if (rueckzug) {
    await RzMerker.erledigt(a.id, b.id, '${e.body['answer']}');
    return null;
  }
  try {
    if (b.id.isEmpty) return null;
    // Wer antwortet, hat es gesehen
    await zustellungMelden(a.api, [ZuEintrag(b.art, b.id, zugestellt: jetzt, gesehen: jetzt)], einsatz: b.einsatz).timeout(const Duration(seconds: 5));
  } catch (_) {} // die Antwort selbst ist angekommen
  return null;
}

/// Antwort aus Android Auto oder Knopf einer Unterhaltung: Befehl ausführen oder als Nachricht senden, danach die Meldung nachführen
/// (Android wartet nach einer Antwort darauf).
Future<void> unterhaltungAntwort(Account a, NoteBezug b, String akt, String input) async {
  final v = (await NoteVorgabe.laden(a.id)).auto ?? const AutoVorgaben(), jetzt = DateTime.now();
  if (b.art == rzArt) {
    // Rückzug: Nur «Verstanden» und «Gelesen» gelten, und sie heissen «Gesehen», nie «Ich bin sicher»
    final ok = akt == aktGelesen || befehlAus(input, I18n.lang, const []).befehl == Befehl.verstanden;
    if (ok) {
      await cancelNote(a.id, rzTag(Ids.zahl(b.id) ?? 0));
      final m = await noteAntworten(a, b, noteEintrag(rzGesehen, b, jetzt)!);
      if (m != null) await showNote(a.id, 'antwort:${b.id}', m.titel, m.text, 'high', sub: a.label);
    } else {
      await _freierText(a, b, v, input, jetzt, null);
      await showNote(a.id, 'antwort:${b.id}', 'Rückzug noch nicht bestätigt', 'Sag «Verstanden» oder antworte am Handy.', 'high', sub: a.label);
    }
    return;
  }
  final u = await Unterhaltung.laden(a.id, b.einsatz), auftraege = u.auftraege(await AutoAuftraege.laden(a.id));
  if (akt == aktGelesen) {
    final um = serverzeit(jetzt);
    final l = [for (final z in u.zeilen) if (z.von != null && z.id.isNotEmpty) ZuEintrag(z.art, z.id, zugestellt: um, gesehen: um)];
    try {
      await zustellungMelden(a.api, l, einsatz: b.einsatz).timeout(const Duration(seconds: 10));
    } catch (_) {}
    await cancelNote(a.id, unterhaltungTag(b.einsatz));
    return;
  }
  final Verstanden was = switch (akt) {
    aktAntwort => befehlAus(input, I18n.lang, auftraege, letzterIstAuftrag: u.letzte?.art == zuAuftrag),
    aktUebernehmen => (befehl: Befehl.uebernehmen, auftrag: b.id, minuten: null),
    aktKannNicht => (befehl: Befehl.kannNicht, auftrag: b.id, minuten: null),
    _ => (befehl: Befehl.verstanden, auftrag: null, minuten: null),
  };
  if (was.befehl == Befehl.text) return _freierText(a, b, v, input, jetzt, u);
  final e = befehlEintrag(was, b, u.letzte, jetzt);
  final z = NoteBezug(b.einsatz, was.auftrag == null ? zuNachricht : zuAuftrag, was.auftrag ?? (u.letzte?.art == zuNachricht ? u.letzte!.id : ''));
  final m = await noteAntworten(a, z, e);
  final kuerzel = auftraege.where((x) => x.id == was.auftrag).firstOrNull?.kuerzel ?? '';
  if (m == null || m.titel == _wartet) {
    if (was.auftrag != null) u.standSetzen(was.auftrag!, was.befehl == Befehl.uebernehmen ? 'mein' : 'weg');
  }
  u.dazu(UZeile(
      switch (was.befehl) {
        Befehl.uebernehmen => '${tr('Auftrag übernommen.')} $kuerzel',
        Befehl.kannNicht => '${tr('«Kann nicht» gemeldet.')} $kuerzel',
        Befehl.erledigt => '${tr('«Erledigt» gemeldet.')} $kuerzel',
        Befehl.verspaetet => tr('Verspätung gemeldet: +${was.minuten} min'),
        _ => tr('Verstanden'),
      }.trim(),
      jetzt.millisecondsSinceEpoch));
  await _unterhaltungNachfuehren(a, b, u, m);
}

/// Aufruf zu einem verstandenen Befehl
AusgangEintrag befehlEintrag(Verstanden was, NoteBezug b, UZeile? letzte, DateTime t) {
  final um = serverzeit(t), ms = t.millisecondsSinceEpoch;
  if (was.auftrag != null) {
    final erledigt = was.befehl == Befehl.erledigt;
    return AusgangEintrag(
        'auftrag',
        'incident/task/status',
        {'id': was.auftrag, 'inc': b.einsatz, 'action': erledigt ? 'erledigen' : (was.befehl == Befehl.uebernehmen ? 'uebernehmen' : 'zurueck'), if (erledigt) ...{'result': 'keins', 'sweep': 0}, 'erfasst_um': um},
        ms,
        'auftrag:${was.auftrag}');
  }
  if (was.befehl == Befehl.verspaetet) return AusgangEintrag('status', 'incident/status', {'delay_min': was.minuten, 'inc': b.einsatz, 'erfasst_um': um}, ms, 'status::spaet');
  return AusgangEintrag('nachricht', 'incident/message', {'text': verstandenText(letzte?.art == zuNachricht ? letzte!.text : ''), 'to': const <int>[], 'lead': 1, 'inc': b.einsatz, 'erfasst_um': um}, ms);
}

/// Alles andere geht als gesprochene Nachricht an die Einsatzleitung, sofern die Organisation freie Antworten erlaubt; sonst nie
Future<void> _freierText(Account a, NoteBezug b, AutoVorgaben v, String input, DateTime t, Unterhaltung? u) async {
  final text = input.trim();
  ({String titel, String text})? m;
  if (!v.freieAntworten || text.isEmpty) {
    m = (titel: 'Antwort nicht gesendet', text: 'Möglich sind nur: Übernehmen, Kann nicht, Erledigt, Verspätet 10 Minuten, Verstanden.');
  } else {
    final kurz = text.characters.take(500).toString();
    m = await noteAntworten(
        a,
        NoteBezug(b.einsatz, zuNachricht, u?.letzte?.art == zuNachricht ? u!.letzte!.id : ''),
        AusgangEintrag('nachricht', 'incident/message', {'text': kurz, 'to': const <int>[], 'lead': 1, 'spoken': 1, 'inc': b.einsatz, 'erfasst_um': serverzeit(t)}, t.millisecondsSinceEpoch));
    u?.dazu(UZeile(uKurz(kurz), t.millisecondsSinceEpoch));
  }
  if (u != null) return _unterhaltungNachfuehren(a, b, u, m);
  if (m != null) await showNote(a.id, 'antwort:${b.id}', m.titel, m.text, 'high', sub: a.label);
}

Future<void> _unterhaltungNachfuehren(Account a, NoteBezug b, Unterhaltung u, ({String titel, String text})? m) async {
  // Ein Hinweis kommt als Zeile der App: Android Auto liest ihn vor
  if (m != null) u.dazu(UZeile('${tr(m.titel)}. ${tr(m.text)}', DateTime.now().millisecondsSinceEpoch, von: 'Swiftwater Rescue'));
  await u.sichern();
  await showUnterhaltung(a.id, u, b, m == null ? 'low' : 'normal', sub: a.label);
}

final _laeuft = <String>{};

/// Vorgemerkte Antworten aus Meldungen senden; Rückgabe: Texte zu abgelehnten Antworten
Future<List<String>> noteAusgangSenden(Account a) async {
  if (!a.api.neu || !_laeuft.add(a.id)) return const [];
  try {
    // jedes Mal frisch lesen: Der Knopf schreibt aus einem anderen Isolate
    final r = await Ausgang(noteAusgangKonto(a.id)).abarbeiten((e) => a.api.call(e.route, body: e.body).then((_) {}));
    for (final e in r.gesendet.where((e) => e.art == rzArt)) {
      await RzMerker.erledigt(a.id, '${e.body['id']}', '${e.body['answer']}');
    }
    if (r.abgelehnt.any((x) => x.$1.art == rzArt)) await RzMerker.vergessen(a.id);
    // Eine Ausnahme zu Rang oder Ausbildung braucht den Blick in die App
    if (r.rueckfragen.isNotEmpty) await Ausgang(noteAusgangKonto(a.id)).streichen((e) => e.frage);
    return [
      for (final _ in r.rueckfragen) 'Annehmen braucht eine Bestätigung. Bitte in der App annehmen.',
      for (final (e, m) in r.abgelehnt)
        switch (e.art) {
          'auftrag' => 'Deine Antwort zum Auftrag gilt nicht mehr: $m',
          rzArt => 'Antwort nicht angenommen: $m',
          _ => 'Vorgemerkte Meldung abgelehnt: $m',
        },
    ];
  } finally {
    _laeuft.remove(a.id);
  }
}
