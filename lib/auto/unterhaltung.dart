// Android Auto: Nachrichten, Aufträge und Rückzug eines Einsatzes als Unterhaltung. Android Auto zeigt nur Meldungen dieser Form, liest sie
// vor und nimmt eine gesprochene Antwort entgegen. Der Verlauf liegt verschlüsselt auf dem Gerät und endet mit dem Einsatz.
import 'dart:convert';

import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ausgang.dart' show AusgangPrefs, AusgangSpeicher;
import '../i18n.dart';
import '../zustellung.dart';
import 'sprachbefehl.dart';

const aktAntwort = 'antwort', aktGelesen = 'gelesen';

/// Schlüssel der Meldung zur Unterhaltung eines Einsatzes (Kennung des Servers)
String unterhaltungTag(String einsatz) => 'u:$einsatz';

/// Eine Zeile: von einer Person, von mir (von null) oder ein Hinweis der App
class UZeile {
  UZeile(this.text, this.um, {this.von, this.art = '', this.id = '', this.kuerzel = '', this.stand = ''});

  final String text;
  final int um; // ms
  final String? von;

  /// Bezug: Auftrag (stand offen | mein | weg) oder Nachricht
  final String art, id, kuerzel;
  String stand;

  static UZeile ausJson(Map j) =>
      UZeile('${j['t']}', (j['u'] as num).toInt(), von: j['v'] as String?, art: '${j['a'] ?? ''}', id: '${j['i'] ?? ''}', kuerzel: '${j['k'] ?? ''}', stand: '${j['s'] ?? ''}');
  Map<String, dynamic> toJson() => {'t': text, 'u': um, 'v': ?von, if (art.isNotEmpty) 'a': art, if (id.isNotEmpty) 'i': id, if (kuerzel.isNotEmpty) 'k': kuerzel, if (stand.isNotEmpty) 's': stand};
}

/// Kürzel eines Auftrags aus dem Titel der Meldung («Neuer Auftrag A2»)
String kuerzelAus(String titel) => RegExp(r'\b[A-ZÄÖÜ]{1,3}\d{1,3}\b').firstMatch(titel)?[0] ?? '';

class Unterhaltung {
  Unterhaltung(this.konto, this.einsatz, [List<UZeile>? zeilen]) : zeilen = zeilen ?? [];

  static const _max = 10;

  /// Im Test ersetzbar; ohne Schlüssel des Geräts wird nichts gespeichert, statt Inhalte im Klartext abzulegen
  static AusgangSpeicher speicher = AusgangPrefs(klartextErlaubt: false);

  final String konto, einsatz;
  final List<UZeile> zeilen;

  static String schluessel(String konto, String einsatz) => 'unterhaltung_${konto}_$einsatz';

  static Future<Unterhaltung> laden(String konto, String einsatz) async {
    try {
      final j = jsonDecode(await speicher.lesen(schluessel(konto, einsatz)) ?? '[]') as List;
      return Unterhaltung(konto, einsatz, [for (final x in j) UZeile.ausJson(x as Map)]);
    } catch (_) {
      return Unterhaltung(konto, einsatz);
    }
  }

  Future<void> sichern() async {
    try {
      await speicher.schreiben(schluessel(konto, einsatz), jsonEncode(zeilen));
    } catch (_) {}
  }

  /// Verlauf der Einsätze eines Kontos löschen, mit [einsatz] nur diesen
  static Future<void> loeschen(String konto, [String? einsatz]) async {
    try {
      final p = SharedPreferencesAsync(), k = schluessel(konto, einsatz ?? '');
      for (final x in await p.getKeys()) {
        if (einsatz == null ? x.startsWith(k) : x == k) await p.remove(x);
      }
    } catch (_) {}
  }

  void dazu(UZeile z) {
    // Dieselbe Nachricht kommt über Push und aus der App; ein Auftrag meldet sich mehrmals, es gilt der letzte Stand
    if (z.id.isNotEmpty) zeilen.removeWhere((x) => x.id == z.id && x.art == z.art && (z.art == zuNachricht || x.text == z.text));
    if (z.art == zuAuftrag) {
      for (final x in zeilen.where((x) => x.art == zuAuftrag && x.id == z.id)) {
        x.stand = z.stand;
      }
    }
    zeilen.add(z);
    if (zeilen.length > _max) zeilen.removeRange(0, zeilen.length - _max);
  }

  void standSetzen(String auftrag, String stand) {
    for (final x in zeilen.where((x) => x.art == zuAuftrag && x.id == auftrag)) {
      x.stand = stand;
    }
  }

  /// Eigene laufende Aufträge der Unterhaltung, ergänzt um den Stand der App ([bekannt]: Kennung → offen | mein | weg)
  List<BefehlAuftrag> auftraege([Map<String, String> bekannt = const {}]) {
    final r = <String, BefehlAuftrag>{};
    for (final z in zeilen.where((z) => z.art == zuAuftrag)) {
      final st = bekannt[z.id] == 'mein' || bekannt[z.id] == 'weg' ? bekannt[z.id]! : z.stand;
      if (st == 'offen' || st == 'mein') {
        r[z.id] = BefehlAuftrag(z.id, z.kuerzel, offen: st == 'offen');
      } else {
        r.remove(z.id);
      }
    }
    return r.values.toList();
  }

  /// Die letzte Zeile einer anderen Person
  UZeile? get letzte => zeilen.where((z) => z.von != null).lastOrNull;

  MessagingStyleInformation stil() => unterhaltungStil([for (final z in zeilen) Message(z.text, DateTime.fromMillisecondsSinceEpoch(z.um), z.von == null ? null : Person(key: z.von, name: z.von))]);
}

MessagingStyleInformation unterhaltungStil(List<Message> l) =>
    MessagingStyleInformation(Person(key: 'ich', name: tr('Ich')), conversationTitle: tr('Einsatz'), groupConversation: true, messages: l);

/// Aktionen für Android Auto; am Handy bleiben sie unsichtbar, dort gibt es die Knöpfe. gelesen: eigene Kennung, z. B. «Gesehen» beim Rückzug
List<AndroidNotificationAction> unterhaltungAktionen({String gelesen = aktGelesen}) => [
      AndroidNotificationAction(aktAntwort, tr('Antwort senden'),
          inputs: [AndroidNotificationActionInput(label: tr('Antwort senden'))], semanticAction: SemanticAction.reply, invisible: true, showsUserInterface: false, cancelNotification: false),
      AndroidNotificationAction(gelesen, tr('Gelesen'), semanticAction: SemanticAction.markAsRead, invisible: true, showsUserInterface: false, cancelNotification: false),
    ];

/// Stand der eigenen Aufträge aus der offenen App für den Hintergrund (Kennung → offen | mein | weg)
class AutoAuftraege {
  static String _k(String konto) => 'auto_auftraege_$konto';
  static Future<void> merken(String konto, Map<String, String> m) => SharedPreferencesAsync().setString(_k(konto), jsonEncode(m));
  static Future<void> vergessen(String konto) => SharedPreferencesAsync().remove(_k(konto));
  static Future<Map<String, String>> laden(String konto) async {
    try {
      return Map<String, String>.from(jsonDecode(await SharedPreferencesAsync().getString(_k(konto)) ?? '{}') as Map);
    } catch (_) {
      return const {};
    }
  }
}

/// Eine gekürzte Zeile für die Anzeige
String uKurz(String t) => t.characters.length > 400 ? '${t.characters.take(400)}…' : t;
