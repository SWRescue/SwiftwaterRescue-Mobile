// Rückzugsalarm «Alle aus dem Wasser» bzw. «Gebiet räumen»: eigene Antwort, solange der Server sie noch nicht kennt. App, Überwachung und
// Knöpfe der Meldungen laufen in verschiedenen Isolaten; über diesen Merker schweigt das Gerät sofort nach der Antwort, auch im Funkloch.
// Im Zweifel klingelt es wieder: Der Merker gilt nur, solange die Antwort wirklich unterwegs ist.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'ausgang.dart';

/// Art der Meldung, des Bezugs und des Eintrags in der Warteschlange
const rzArt = 'rueckzug';

/// Antworten an den Server; «zugestellt» meldet das Gerät selbst, sobald es den Alarm zeigt
const rzZugestellt = 'zugestellt', rzGesehen = 'gesehen', rzImWasser = 'im_wasser', rzSicher = 'sicher';

/// Schlüssel der Meldung des Geräts zu einem Rückzugsalarm und zu dessen Ende
String rzTag(int id) => '$rzArt:$id';
String rzEndeTag(int id) => 'rueckzug_ende:$id';

/// Zweite Warteschlange eines Kontos: Antworten aus den Knöpfen der Meldungen (note_aktion.dart)
String noteAusgangKonto(String acc) => '${acc}_note';

class RzMerker {
  const RzMerker(this.id, this.antwort, this.um, {this.fertig});

  /// Rückzugsalarm (Kennung des Servers)
  final String id;
  final String antwort;

  /// Zeit der Antwort und des erfolgreichen Sendens (ms, Gerätezeit); fertig null = noch unterwegs
  final int um;
  final int? fertig;

  static String schluessel(String acc) => 'rueckzug_$acc';
  static int _jetzt() => DateTime.now().millisecondsSinceEpoch;

  static Future<RzMerker?> laden(String acc) async {
    try {
      final j = jsonDecode(await SharedPreferencesAsync().getString(schluessel(acc)) ?? 'null');
      return j is Map ? RzMerker('${j['id']}', '${j['a']}', (j['um'] as num).toInt(), fertig: (j['f'] as num?)?.toInt()) : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _schreiben(String acc, RzMerker m) =>
      SharedPreferencesAsync().setString(schluessel(acc), jsonEncode({'id': m.id, 'a': m.antwort, 'um': m.um, 'f': ?m.fertig}));

  static Future<void> merken(String acc, String id, String antwort) async {
    try {
      await _schreiben(acc, RzMerker(id, antwort, _jetzt()));
    } catch (_) {}
  }

  /// Der Server hat die Antwort; eine inzwischen neuere bleibt unterwegs
  static Future<void> erledigt(String acc, String id, String antwort) async {
    try {
      final m = await laden(acc);
      if (m != null && m.id == id && m.antwort == antwort) await _schreiben(acc, RzMerker(id, antwort, m.um, fertig: _jetzt()));
    } catch (_) {}
  }

  static Future<void> vergessen(String acc) async {
    try {
      await SharedPreferencesAsync().remove(schluessel(acc));
    } catch (_) {}
  }

  /// Wartet eine Antwort in einer der beiden Warteschlangen auf das Netz?
  static Future<bool> wartet(String acc, String id) async {
    for (final k in [acc, noteAusgangKonto(acc)]) {
      final a = Ausgang(k);
      await a.laden();
      if (a.eintraege.any((e) => e.art == rzArt && e.body['id'] == id)) return true;
    }
    return false;
  }

  /// Ist die Antwort noch unterwegs? Kurz nach dem Tippen immer, danach nur, solange sie in einer Warteschlange steht.
  Future<bool> unterwegs(String acc) async => fertig == null && (_jetzt() - um < 30000 || await wartet(acc, id));

  /// Soll das Gerät zu diesem Alarm schweigen? Auch kurz nach dem Senden: Ein Alarm kann noch auf dem Weg sein.
  static Future<bool> schweigt(String acc, String id) async {
    final m = await laden(acc);
    if (m == null || m.id != id) return false;
    final f = m.fertig;
    return f == null ? m.unterwegs(acc) : _jetzt() - f < 10000;
  }
}

/// Eintrag der Warteschlange zu einer Antwort (Kennungen des Servers); die letzte Antwort gilt
AusgangEintrag rzEintrag(String einsatz, String id, String antwort, String erfasstUm, int ms) =>
    AusgangEintrag(rzArt, 'incident/rz/answer', {'id': id, 'inc': einsatz, 'answer': antwort, 'erfasst_um': erfasstUm}, ms, '$rzArt:$id');
