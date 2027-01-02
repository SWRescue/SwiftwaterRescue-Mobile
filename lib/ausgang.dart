// Ausgang der Einsatz-App: Aktionen, die im Funkloch nicht durchgehen (Notruf, Annehmen, Status, Quittieren), bleiben vorgemerkt
// und gehen hinaus, sobald wieder Netz da ist. Der Notruf geht immer zuerst, dann die Antwort auf einen Rückzugsalarm. Stand je Konto in SharedPreferencesAsync, damit er
// einen Neustart der App übersteht.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'neu/rangfrage.dart';
import 'tresor.dart';

/// Wie lange ein Eintrag höchstens wartet: Danach ist er für den Einsatz wertlos (ein Status von gestern hilft niemandem).
const ausgangMaxAlter = Duration(hours: 24);

/// Ergebnisse eines Rundgangs (inc/rundgang_ablage.dart) gelten auch Tage später noch.
const ausgangRundgang = 'rundgang', ausgangRundgangAlter = Duration(days: 14);

/// Fehler, nach dem sich ein neuer Versuch lohnt: kein Netz, Zeitüberschreitung, Überlast, Störung des Servers.
/// 501 heisst «gibt es auf diesem Server nicht» und bleibt endgültig.
bool voruebergehend(Object e) => e is ApiError && (e.status == 0 || e.status == 408 || e.status == 429 || (e.status >= 500 && e.status != 501));

/// Ein vorgemerkter Aufruf. art: sos, join, status, ack (Schlüssel für das Ersetzen: ein neuerer Status ersetzt den älteren).
class AusgangEintrag {
  AusgangEintrag(this.art, this.route, this.body, this.erfasst, [this.schluessel]);

  factory AusgangEintrag.ausJson(Map<String, dynamic> j) => AusgangEintrag(
    '${j['art']}',
    '${j['route']}',
    Map<String, dynamic>.from(j['body'] as Map? ?? {}),
    (j['erfasst'] as num?)?.toInt() ?? 0,
    j['k'] as String?,
  );

  final String art, route;
  final Map<String, dynamic> body;

  /// Zeitpunkt der Aktion (ms seit 1970, Gerätezeit)
  final int erfasst;
  final String? schluessel;

  /// Wartet auf die Antwort der Person zu einer Ausnahme (Rang, Ausbildung). Nicht gespeichert: Nach einem Neustart fragt der Server erneut.
  bool frage = false;

  bool get notruf => art == 'sos';

  /// Notruf und Ernstfall gehen immer zuerst, dann die Antwort auf einen Rückzugsalarm
  int get rang => notruf || art == 'ernstfall' ? 0 : (art == 'rueckzug' ? 1 : 2);

  Map<String, dynamic> toJson() => {'art': art, 'route': route, 'body': body, 'erfasst': erfasst, 'k': ?schluessel};
}

/// Ergebnis eines Durchgangs: gesendete und abgelehnte Einträge (mit dem Text des Servers) und solche, zu denen der Server eine
/// Ausnahme bestätigt haben will. Diese bleiben vorgemerkt, bis der Aufrufer die Person gefragt und sie gestrichen hat.
class AusgangErgebnis {
  final gesendet = <AusgangEintrag>[];
  final abgelehnt = <(AusgangEintrag, String)>[];
  final rueckfragen = <AusgangEintrag>[];
}

/// Speicher der Warteschlange; im Test ersetzbar.
abstract class AusgangSpeicher {
  Future<String?> lesen(String k);
  Future<void> schreiben(String k, String? v);
}

/// Verschlüsselt (tresor.dart). Ist der Schlüssel nicht verfügbar, bleibt der Stand unverschlüsselt: Ein vorgemerkter Notruf
/// darf bei einem Neustart der App nicht verloren gehen.
/// Zwischenstände, die der Server jederzeit neu liefert, brauchen das nicht: klartextErlaubt false wirft dann TresorFehler.
class AusgangPrefs implements AusgangSpeicher {
  AusgangPrefs({this.klartextErlaubt = true});
  final bool klartextErlaubt;
  static final _p = SharedPreferencesAsync();
  @override
  Future<String?> lesen(String k) async => Tresor.textLesen(await _p.getString(k));
  @override
  Future<void> schreiben(String k, String? v) async {
    if (v == null) return _p.remove(k);
    String w;
    try {
      w = await Tresor.text(v);
    } on TresorFehler {
      if (!klartextErlaubt) rethrow;
      w = v;
    }
    await _p.setString(k, w);
  }
}

/// Schlüssel der Warteschlange eines Kontos (auch für aufraeumen.dart)
String ausgangSchluessel(String konto) => 'ausgang_$konto';

class Ausgang {
  Ausgang(this.konto, {AusgangSpeicher? speicher, DateTime Function()? uhr}) : _speicher = speicher ?? AusgangPrefs(), _uhr = uhr ?? DateTime.now;

  final String konto;
  final AusgangSpeicher _speicher;
  final DateTime Function() _uhr;
  List<AusgangEintrag> _liste = [];
  bool _geladen = false, _laeuft = false;

  List<AusgangEintrag> get eintraege => List.unmodifiable(_liste);
  int get anzahl => _liste.length;
  bool get notrufWartet => _liste.any((e) => e.notruf);

  Future<void> laden() async {
    if (_geladen) return;
    _geladen = true;
    try {
      final s = await _speicher.lesen(ausgangSchluessel(konto));
      final l = s == null ? const [] : jsonDecode(s) as List;
      _liste = [for (final x in l) AusgangEintrag.ausJson(Map<String, dynamic>.from(x as Map))];
    } catch (_) {
      _liste = [];
    }
    _abgelaufeneEntfernen();
  }

  Future<void> _speichern() => _speicher.schreiben(ausgangSchluessel(konto), _liste.isEmpty ? null : jsonEncode(_liste));

  void _abgelaufeneEntfernen() {
    final jetzt = _uhr();
    _liste.removeWhere((e) => e.erfasst < jetzt.subtract(e.art == ausgangRundgang ? ausgangRundgangAlter : ausgangMaxAlter).millisecondsSinceEpoch);
  }

  /// Vormerken; ein Eintrag mit demselben Schlüssel ersetzt den älteren (neuster Status gilt). Ein Notruf rückt nach vorne, danach die Antwort auf einen Rückzugsalarm.
  Future<void> vormerken(AusgangEintrag e) async {
    await laden();
    if (e.schluessel != null) _liste.removeWhere((x) => x.schluessel == e.schluessel);
    _liste.add(e);
    _liste.sort((a, b) => a.rang == b.rang ? a.erfasst.compareTo(b.erfasst) : a.rang - b.rang);
    await _speichern();
  }

  /// Einen Eintrag (z. B. den Notruf) streichen, etwa weil die Person ihn beendet hat, bevor er hinausging.
  Future<void> streichen(bool Function(AusgangEintrag) wo) async {
    await laden();
    final n = _liste.length;
    _liste.removeWhere(wo);
    if (_liste.length != n) await _speichern();
  }

  /// Alle Einträge der Reihe nach senden. Bei einem vorübergehenden Fehler bricht der Durchgang ab (später erneut),
  /// eine Ablehnung des Servers streicht den Eintrag und meldet ihn im Ergebnis.
  Future<AusgangErgebnis> abarbeiten(Future<void> Function(AusgangEintrag e) senden) async {
    final r = AusgangErgebnis();
    await laden();
    if (_laeuft || _liste.isEmpty) return r;
    _laeuft = true;
    try {
      _abgelaufeneEntfernen();
      while (true) {
        final e = _liste.where((x) => !x.frage).firstOrNull;
        if (e == null) break;
        try {
          await ohneRangfrage(() => senden(e));
          r.gesendet.add(e);
        } catch (f) {
          if (voruebergehend(f)) break;
          if (f is ApiError && ausnahmeNoetig(f.code)) {
            e.frage = true;
            r.rueckfragen.add(e);
            continue;
          }
          r.abgelehnt.add((e, f is ApiError ? f.message : 'Unerwarteter Fehler'));
        }
        _liste.remove(e);
      }
      await _speichern();
    } finally {
      _laeuft = false;
    }
    return r;
  }
}
