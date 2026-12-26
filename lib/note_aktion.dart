// Knöpfe in Meldungen: einen Auftrag übernehmen oder ablehnen und eine Nachricht mit «Verstanden» beantworten, ohne die App zu öffnen.
// Die Knöpfe laufen in einem eigenen Isolate; ohne Netz wartet die Antwort in einer eigenen Warteschlange, welche die Einsatz-App
// (inc/store_alarm.dart) und die Überwachung (monitor.dart) abarbeiten. Welche Knöpfe es gibt, bestimmt die Organisation;
// wer unter einer strengeren Regel selbst fährt, erhält keine.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accounts.dart';
import 'api.dart';
import 'ausgang.dart';
import 'i18n.dart';
import 'inc/dienst_regeln.dart';
import 'notify.dart';
import 'rueckzug_merker.dart';
import 'zustellung.dart';

export 'rueckzug_merker.dart' show noteAusgangKonto;

const aktUebernehmen = 'uebernehmen', aktKannNicht = 'kann_nicht', aktVerstanden = 'verstanden', aktOk = 'ok';
const aktName = {aktUebernehmen: 'Auftrag übernehmen', aktKannNicht: 'Kann nicht', aktVerstanden: 'Verstanden', rzSicher: 'Ich bin sicher', rzGesehen: 'Gesehen', aktOk: 'Alles in Ordnung'};

/// Auftrag, Nachricht, Rückzugsalarm oder Postenkontrolle zu einer Meldung (Kennungen des Servers); offen = der Auftrag lässt sich noch übernehmen
class NoteBezug {
  const NoteBezug(this.einsatz, this.art, this.id, {this.offen = true, this.text = ''});

  /// text: Nachricht, auf die sich «Verstanden» bezieht
  final String einsatz, art, id, text;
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
      rzArt => const [rzSicher, rzGesehen], // nie gesperrt, weder durch die Organisation noch am Steuer
      pkArt => const [aktOk], // ebenso die Postenkontrolle: Ohne Antwort sucht die Leitung die Person
      _ => const [],
    };

/// Kategorien für iOS: Dort stehen die Knöpfe vor der Meldung fest. Push-Nachrichten zeigt das System selbst; der Server nennt dafür die
/// Kategorie mit [pushVorsatz]. push: false = am Steuer unter einer strengeren Regel, dann bleiben auch sie ohne Knöpfe,
/// ausser beim Rückzugsalarm und bei der Postenkontrolle.
const pushVorsatz = 'push_';
String noteKategorie(List<String> k) => k.join('_');

List<DarwinNotificationCategory> noteKategorien({bool push = true}) => [
      for (final v in ['', if (push) pushVorsatz])
        for (final k in const [
          [aktUebernehmen, aktKannNicht],
          [aktUebernehmen],
          [aktVerstanden]
        ])
          _kategorie('$v${noteKategorie(k)}', k),
      for (final v in const ['', pushVorsatz]) _kategorie('$v${noteKategorie(const [rzSicher, rzGesehen])}', const [rzSicher, rzGesehen]),
      for (final v in const ['', pushVorsatz]) _kategorie('$v${noteKategorie(const [aktOk])}', const [aktOk]),
    ];

DarwinNotificationCategory _kategorie(String k, List<String> knoepfe) =>
    DarwinNotificationCategory(k, actions: [for (final x in knoepfe) DarwinNotificationAction.plain(x, tr(aktName[x]!))]);

/// Vorgaben der Organisation für den Hintergrund, je Konto gemerkt
class NoteVorgabe {
  const NoteVorgabe({this.knoepfe = const [], this.zugestellt = false});

  factory NoteVorgabe.aus(String? text) {
    try {
      final j = jsonDecode(text ?? '') as Map;
      return NoteVorgabe(knoepfe: [for (final x in j['k'] as List) '$x'], zugestellt: j['d'] == true);
    } catch (_) {
      return const NoteVorgabe();
    }
  }

  final List<String> knoepfe;
  final bool zugestellt;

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

  String get text => jsonEncode({'k': knoepfe, 'd': zugestellt});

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
    rzSicher || rzGesehen when b.art == rzArt => rzEintrag(b.einsatz, b.id, aktion, um, ms),
    aktOk when b.art == pkArt => AusgangEintrag(pkArt, 'incident/dienst/kontrolle', {'inc': b.einsatz}, ms, '$pkArt:${b.einsatz}'),
    aktUebernehmen || aktKannNicht => AusgangEintrag('auftrag', 'incident/task/status',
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
  final a = (await Accounts.load()).where((x) => x.id == p.acc).firstOrNull, e = b == null ? null : noteEintrag(akt, b, DateTime.now());
  if (a == null || e == null || !a.api.neu) return true;
  final rueckzug = b!.art == rzArt;
  if (rueckzug) await cancelNote(a.id, p.tag ?? ''); // der Ton hört sofort auf, das Senden darf dauern
  final m = await noteAntworten(a, b, e);
  if (m == null) {
    await cancelNote(a.id, p.tag ?? '');
  } else {
    await showNote(a.id, 'antwort:${b.id}', m.titel, m.text, rueckzug || b.art == pkArt ? 'high' : 'low', sub: a.label);
  }
  return true;
}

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
    return (titel: 'Antwort', text: 'Kein Netz: wird gesendet, sobald die Verbindung zurück ist.');
  }
  if (b.art == pkArt) return null;
  if (rueckzug) {
    await RzMerker.erledigt(a.id, b.id, '${e.body['answer']}');
    return null;
  }
  try {
    // Wer antwortet, hat es gesehen
    await zustellungMelden(a.api, [ZuEintrag(b.art, b.id, zugestellt: jetzt, gesehen: jetzt)], einsatz: b.einsatz).timeout(const Duration(seconds: 5));
  } catch (_) {} // die Antwort selbst ist angekommen
  return null;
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
    return [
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
