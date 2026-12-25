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
import 'notify.dart';
import 'zustellung.dart';

const aktUebernehmen = 'uebernehmen', aktKannNicht = 'kann_nicht', aktVerstanden = 'verstanden';
const aktName = {aktUebernehmen: 'Auftrag übernehmen', aktKannNicht: 'Kann nicht', aktVerstanden: 'Verstanden'};

/// Auftrag oder Nachricht zu einer Meldung (Kennungen des Servers); offen = der Auftrag lässt sich noch übernehmen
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
      _ => const [],
    };

/// Kategorien für iOS: Dort stehen die Knöpfe vor der Meldung fest
String noteKategorie(List<String> k) => k.join('_');

List<DarwinNotificationCategory> noteKategorien() => [
      for (final k in const [
        [aktUebernehmen, aktKannNicht],
        [aktUebernehmen],
        [aktVerstanden]
      ])
        DarwinNotificationCategory(noteKategorie(k), actions: [for (final x in k) DarwinNotificationAction.plain(x, tr(aktName[x]!))]),
    ];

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
    aktUebernehmen || aktKannNicht => AusgangEintrag('auftrag', 'incident/task/status',
        {'id': b.id, 'inc': b.einsatz, 'action': aktion == aktUebernehmen ? 'uebernehmen' : 'zurueck', 'erfasst_um': um}, ms, 'auftrag:${b.id}'),
    aktVerstanden => AusgangEintrag('nachricht', 'incident/message', {'text': verstandenText(b.text), 'to': const <int>[], 'lead': 1, 'inc': b.einsatz, 'erfasst_um': um}, ms),
    _ => null,
  };
}

String noteAusgangKonto(String acc) => '${acc}_note';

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
  // Wer antwortet, hat es gesehen
  final jetzt = serverzeit(DateTime.now());
  Future<void> melde(String text, [String titel = 'Antwort']) => showNote(a.id, 'antwort:${b!.id}', titel, text, 'low', sub: a.label);
  try {
    await a.api.call(e.route, body: e.body);
    await zustellungMelden(a.api, [ZuEintrag(b!.art, b.id, zugestellt: jetzt, gesehen: jetzt)], einsatz: b.einsatz);
    await cancelNote(a.id, p.tag ?? '');
  } catch (f) {
    if (voruebergehend(f)) {
      await Ausgang(noteAusgangKonto(a.id)).vormerken(e);
      await melde('Kein Netz: wird gesendet, sobald die Verbindung zurück ist.');
    } else {
      await melde(f is ApiError ? f.message : 'Unerwarteter Fehler', 'Antwort nicht angenommen');
    }
  }
  return true;
}

final _laeuft = <String>{};

/// Vorgemerkte Antworten aus Meldungen senden; Rückgabe: Texte zu abgelehnten Antworten
Future<List<String>> noteAusgangSenden(Account a) async {
  if (!a.api.neu || !_laeuft.add(a.id)) return const [];
  try {
    // jedes Mal frisch lesen: Der Knopf schreibt aus einem anderen Isolate
    final r = await Ausgang(noteAusgangKonto(a.id)).abarbeiten((e) => a.api.call(e.route, body: e.body).then((_) {}));
    return [for (final (e, m) in r.abgelehnt) e.art == 'auftrag' ? 'Deine Antwort zum Auftrag gilt nicht mehr: $m' : 'Vorgemerkte Meldung abgelehnt: $m'];
  } finally {
    _laeuft.remove(a.id);
  }
}
