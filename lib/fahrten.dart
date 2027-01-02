// Fahrten und Schäden der Fahrzeuge (nur neuer Server): Rechenregeln des Formulars (Zählerstände, Rückfragen, Kennung aus dem QR-Code)
// und der Puffer für den Betrieb ohne Netz. Oberfläche: inc/fahrten.dart und inc/schaden.dart, Erkennung über Beacons: fahrtwache.dart.
//
// Ohne Netz bleiben Fahrten, Antworten und Schäden mit Fotos auf dem Gerät (verschlüsselt, tresor.dart) und gehen später hinaus. Ist ein
// Aufruf vielleicht doch angekommen (Zeitüberschreitung), sieht der Puffer vor dem nächsten Versuch auf dem Server nach, damit nichts
// doppelt entsteht. Lehnt der Server ab oder fragt er nach, bleibt der Eintrag mit dem Grund stehen, bis die Person entscheidet.
// Eine ohne Netz gestartete Fahrt bleibt auf dem Gerät und geht erst mit dem Abschluss als Nachtrag hinaus: Der Server setzt den Beginn
// beim Starten selbst, später gesendet wäre er falsch.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'ausgang.dart';
import 'inc/util.dart' show J;
import 'neu/ausbildungsmangel.dart';
import 'neu/rangfrage.dart';
import 'tresor.dart';

const fahrtZwecke = {'einsatz': 'Einsatz', 'uebung': 'Übung', 'werkstatt': 'Werkstatt', 'verschiebung': 'Verschiebung', 'anderes': 'Anderes'};
const schadenArten = {'mangel': 'Mangel', 'beschaedigung': 'Beschädigung', 'unfall': 'Unfall', 'vandalismus': 'Vandalismus'};
const schadenFahrbar = {'ja': 'Ja', 'eingeschraenkt': 'Eingeschränkt', 'nein': 'Nein'};
const schadenVerursacher = {'selbst': 'uns', 'dritte': 'Dritte'};

const codeAusbildung = 'fahrt.ausbildung';

/// Rückfragen des Servers, nach denen man trotzdem speichern darf. Jede gilt für sich.
const fahrtRueckfragen = {
  codeAusbildung: 'Einer Person fehlt die nötige Ausbildung für dieses Fahrzeug. Trotzdem speichern?',
  'fahrt.korrektur': 'Das Ende liegt unter dem Beginn. Als Korrekturbuchung speichern?',
  'fahrt.stand_kleiner': 'Der Zählerstand ist kleiner als der letzte bekannte Stand. Stimmt er trotzdem?',
  'fahrt.stand_sprung': 'Der Zähler springt ungewöhnlich weit. Stimmt der Stand trotzdem?',
};

double? zahlOderNull(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
List<J> _jliste(Object? v) => v is List ? [for (final x in v.whereType<Map>()) x.cast<String, dynamic>()] : <J>[];
DateTime? _zeit(Object? v) => v is String ? DateTime.tryParse(v) : null;
bool _gleicheZeit(Object? a, Object? b) {
  final x = _zeit(a), y = _zeit(b);
  return x != null && y != null && x.difference(y).inSeconds.abs() < 1;
}

/// Eingabe eines Feldes: Komma oder Punkt, Tausenderzeichen erlaubt; leer oder ungültig = null
double? zahlEingabe(String t) => double.tryParse(t.trim().replaceAll(RegExp("['’\\s]"), '').replaceAll(',', '.').replaceAll('−', '-'));

/// Zahl für ein Eingabefeld: ohne überflüssige Nachkommastelle
String zahlFeld(double? n) => n == null ? '' : (n == n.roundToDouble() ? n.toStringAsFixed(0) : '$n');

/// Zählerstand lesbar: Kilometer ganz (Zehntel nur, wenn vorhanden), alles andere mit einer Stelle
String standText(Object? w, String zaehler) {
  final n = zahlOderNull(w);
  if (n == null) return '–';
  final zehntel = zaehler != 'km' || (n * 10).round() % 10 != 0;
  final t = n.abs().toStringAsFixed(zehntel ? 1 : 0).split('.');
  final ganz = t.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '’');
  return '${n < 0 ? '-' : ''}$ganz${t.length > 1 ? '.${t[1]}' : ''}';
}

String zaehlerEinheit(J? fahrzeug, String schluessel) {
  if (schluessel == 'km' || schluessel == 'h') return schluessel;
  final z = _jliste(fahrzeug?['zaehler']).where((z) => z['schluessel'] == schluessel).firstOrNull;
  return '${z?['einheit'] ?? ''}';
}

String zaehlerName(J z) => '${z['name'] ?? const {'km': 'Kilometerstand', 'h': 'Betriebsstunden'}[z['schluessel']] ?? 'Eigener Zähler'}';

/// Beschriftung der Zunahme während der Fahrt
String zaehlerDazu(String schluessel) => const {'km': 'Gefahrene km', 'h': 'Gelaufen'}[schluessel] ?? 'Dazu';

double? letzterStand(J? fahrzeug, String schluessel) =>
    zahlOderNull(_jliste(fahrzeug?['staende']).where((s) => s['zaehler'] == schluessel).firstOrNull?['stand']);

double _runden(double n) => (n * 10).round() / 10;

enum ZaehlerFeld { beginn, dazu, ende }

/// Zählerstand einer Fahrt im Formular: Zwei Angaben genügen, die dritte rechnet [setzen].
class Zaehlereingabe {
  Zaehlereingabe(this.beginn, this.ende, {this.vorbelegt = false})
      : dazu = beginn != null && ende != null ? _runden(ende - beginn) : null,
        _fest = ende == null ? ZaehlerFeld.dazu : ZaehlerFeld.ende;

  double? beginn, dazu, ende;

  /// Der Beginn ist der letzte bekannte Stand, niemand hat ihn eingegeben
  bool vorbelegt;

  /// Was bei einer Änderung des Beginns stehen bleibt
  ZaehlerFeld _fest;

  /// Der Stand sinkt: Korrekturbuchung
  bool get korrektur => beginn != null && ende != null && ende! < beginn!;

  void setzen(ZaehlerFeld feld, double? wert) {
    switch (feld) {
      case ZaehlerFeld.beginn:
        beginn = wert;
        vorbelegt = false;
        if (wert != null && _fest == ZaehlerFeld.dazu && dazu != null) {
          ende = _runden(wert + dazu!);
        } else {
          dazu = wert != null && ende != null ? _runden(ende! - wert) : null;
        }
      case ZaehlerFeld.dazu:
        dazu = wert;
        _fest = feld;
        if (beginn != null) {
          ende = wert == null ? null : _runden(beginn! + wert);
        } else if (wert != null && ende != null) {
          beginn = _runden(ende! - wert);
        }
      case ZaehlerFeld.ende:
        ende = wert;
        _fest = feld;
        if (beginn != null) {
          dazu = wert == null ? null : _runden(wert - beginn!);
        } else if (wert != null && dazu != null) {
          beginn = _runden(wert - dazu!);
        }
    }
  }
}

/// Vorschlag für die Zunahme aus der gemessenen Strecke bzw. Zeit in Fahrt; null ohne Messung
double? dazuVorschlag(String zaehler, J? fahrt) {
  final feld = const {'km': 'streckeM', 'h': 'fahrzeitS'}[zaehler];
  final s = feld == null || fahrt == null ? null : zahlOderNull(fahrt[feld]);
  if (s == null) return null;
  final d = zaehler == 'km' ? (s / 1000).roundToDouble() : (s / 360).round() / 10;
  return d > 0 ? d : null;
}

/// Gefahrene Strecke oder Stunden je Zähler, z. B. «36 km · 1.2 h»
String gefahrenText(J fahrt, J? fahrzeug) => [
      for (final s in _jliste(fahrt['staende']))
        if (zahlOderNull(s['beginn']) case final b?)
          if (zahlOderNull(s['ende']) case final e?) '${standText(_runden(e - b), '${s['zaehler']}')} ${zaehlerEinheit(fahrzeug, '${s['zaehler']}')}'.trim(),
    ].join(' · ');

/// Geschätzte Strecke bzw. Dauer einer erkannten Fahrt
String schaetzungText(J fahrt, J? fahrzeug) {
  final h = _jliste(fahrzeug?['zaehler']).firstOrNull?['schluessel'] == 'h';
  final n = zahlOderNull(h ? fahrt['fahrzeitS'] : fahrt['streckeM']);
  if (n == null || n <= 0) return '';
  return h ? '${standText(n / 3600, 'h')} h' : '${standText(max(1, (n / 1000).round()), 'km')} km';
}

bool istKorrektur(J fahrt) => _jliste(fahrt['staende']).any((s) => Zaehlereingabe(zahlOderNull(s['beginn']), zahlOderNull(s['ende'])).korrektur);

/// Kennung aus dem QR-Code am Fahrzeug: ganzer Link `…/fahrten/q/<kennung>` oder nur die Kennung; leer = keine
String fahrzeugKennung(Object? text) {
  final t = '${text ?? ''}'.trim();
  final m = RegExp(r'/fahrten/q/([^/?#\s]+)').firstMatch(t);
  if (m == null) return t;
  try {
    return Uri.decodeComponent(m.group(1)!);
  } on ArgumentError {
    return '';
  }
}

/// Rückfragen, die die Person bestätigt hat, in die Anfrage eintragen
J mitBestaetigung(J body, Set<String> codes) => {
      ...body,
      'trotzdemSpeichern': body['trotzdemSpeichern'] == true || codes.any((c) => c != codeAusbildung && c != codeRangBestaetigen),
      'ohneAusbildung': body['ohneAusbildung'] == true || codes.contains(codeAusbildung),
      if (codes.contains(codeRangBestaetigen)) 'rangBestaetigt': true,
    };

/// Frage zu einem wartenden Eintrag, den der Server erst nach einer Bestätigung annimmt; null = keine Frage. Zum Rang fragt sonst die
/// Brücke gleich beim Senden, beim Nachsenden wartet der Eintrag auf die Person. [mangel]: fehlende Ausbildungen, falls der Server sie nennt.
String? wartendeFrage(String? code, [Ausbildungsmangel? mangel]) =>
    code == codeRangBestaetigen ? 'Der Rang genügt nicht. Als Ausnahme trotzdem? Die Ausnahme wird festgehalten.' : fahrtFrage(code, mangel);

/// Rückfrage zu einer Fahrt; fehlt auch der Rang, steht er in derselben Frage
String? fahrtFrage(String? code, Ausbildungsmangel? mangel) => code == codeAusbildung && mangel != null ? mangel.frage : fahrtRueckfragen[code];

/// Was ein Ja zu [code] bestätigt
Set<String> bestaetigteCodes(String code, Ausbildungsmangel? mangel) => {code, if (code == codeAusbildung && mangel?.rang != null) codeRangBestaetigen};

/// Eine Meldung, die hinaus soll. art: fahrt (neu oder zu [fahrtId]), antwort (zu [fahrtId]), schaden (mit [fotos]).
class PufferEintrag {
  PufferEintrag(this.art, this.body, this.erfasst, {this.fahrtId, String? id, this.titel = '', this.lokalId}) : id = id ?? '$erfasst-${Random().nextInt(1 << 32).toRadixString(16)}';

  factory PufferEintrag.ausJson(J j) => PufferEintrag('${j['art']}', (j['body'] as Map).cast<String, dynamic>(), (j['erfasst'] as num).toInt(),
      fahrtId: j['fahrtId'] as String?, id: '${j['id']}', titel: '${j['titel'] ?? ''}', lokalId: j['lokalId'] as String?)
    ..schadenId = j['schadenId'] as String?
    ..fotos = [for (final f in j['fotos'] as List? ?? const []) '$f']
    ..fehler = j['fehler'] as String?
    ..code = j['code'] as String?
    ..mangel = Ausbildungsmangel.ausJson(j['mangel']);

  final String id, art, titel;
  J body;
  final int erfasst;
  final String? fahrtId;

  /// Ohne Netz gestartete Fahrt, die dieser Eintrag abschliesst
  final String? lokalId;

  /// Schon angelegter Schaden: Es fehlen nur noch Fotos
  String? schadenId;

  /// Dateinamen der wartenden Fotos
  List<String> fotos = [];

  /// Schon angekommene Fotos (für einen zweiten Versuch aus dem Formular)
  final fotosDa = <String>{};

  /// Grund, warum der Server den Eintrag nicht annahm; dann wartet er auf die Person
  String? fehler, code;
  Ausbildungsmangel? mangel;

  /// Ein früherer Versuch ist vielleicht angekommen (nach einem Neustart gilt das immer)
  bool unsicher = true;

  J toJson() => {
        'id': id,
        'art': art,
        'titel': titel,
        'body': body,
        'erfasst': erfasst,
        'fahrtId': ?fahrtId,
        'lokalId': ?lokalId,
        'schadenId': ?schadenId,
        if (fotos.isNotEmpty) 'fotos': fotos,
        'fehler': ?fehler,
        'code': ?code,
        'mangel': ?mangel?.toJson(),
      };
}

/// Ablage der wartenden Fotos; im Test ersetzbar
abstract class FotoAblage {
  Future<void> schreiben(String name, String base64);
  Future<String?> lesen(String name);
  Future<void> loeschen(String name);
}

String fahrtenSchluessel(String konto) => 'fahrten_$konto';
String fahrtenStandSchluessel(String konto) => 'fahrtenstand_$konto';

/// Ordner der wartenden Fotos eines Kontos unter dem Datenordner der App
String fahrtenFotoOrdner(String wurzel, String konto) => '$wurzel/fpq_$konto';

class FotoDateien implements FotoAblage {
  FotoDateien(this.konto, {this.ordner = fahrtenFotoOrdner});
  final String konto;
  final String Function(String wurzel, String konto) ordner;
  Future<File> _datei(String name) async {
    final d = Directory(ordner((await getApplicationSupportDirectory()).path, konto));
    if (!d.existsSync()) d.createSync(recursive: true);
    return File('${d.path}/$name');
  }

  @override
  Future<void> schreiben(String name, String base64) async => (await _datei(name)).tresorSchreibenText(base64, klartextErlaubt: true);
  @override
  Future<String?> lesen(String name) async {
    final f = await _datei(name);
    return f.existsSync() ? f.tresorLesenText() : null;
  }

  Future<List<String>> namen() async {
    final d = Directory(ordner((await getApplicationSupportDirectory()).path, konto));
    return [if (d.existsSync()) for (final f in d.listSync().whereType<File>()) f.uri.pathSegments.last];
  }

  @override
  Future<void> loeschen(String name) async {
    final f = await _datei(name);
    if (f.existsSync()) f.deleteSync();
  }
}

/// Puffer eines Kontos. Nur die Oberfläche nutzt ihn (nicht der Hintergrunddienst), darum genügt eine Instanz je Konto.
class Fahrtenpuffer {
  Fahrtenpuffer(this.konto, {AusgangSpeicher? speicher, FotoAblage? fotos, DateTime Function()? uhr})
      : _speicher = speicher ?? AusgangPrefs(),
        _standSpeicher = speicher ?? AusgangPrefs(klartextErlaubt: false),
        _fotos = fotos ?? FotoDateien(konto),
        _uhr = uhr ?? DateTime.now;

  static final _alle = <String, Fahrtenpuffer>{};
  static Fahrtenpuffer fuer(String konto) => _alle[konto] ??= Fahrtenpuffer(konto);

  /// Konto abgemeldet: nichts mehr im Speicher halten
  static void vergessen(String konto) => _alle.remove(konto);

  static const _pause = Duration(seconds: 30);

  final String konto;
  final AusgangSpeicher _speicher, _standSpeicher;
  final FotoAblage _fotos;
  final DateTime Function() _uhr;
  Future<void>? _geladen;
  List<PufferEintrag> _liste = [];
  List<J> _lokal = [];
  DateTime? _zuletzt;
  bool _laeuft = false;

  List<PufferEintrag> get eintraege => List.unmodifiable(_liste);

  /// Ohne Netz gestartete Fahrten in der Form der API (status laufend, lokal true)
  List<J> get lokale => List.unmodifiable(_lokal);

  Future<void> laden() => _geladen ??= () async {
        try {
          final s = await _speicher.lesen(fahrtenSchluessel(konto));
          if (s == null) return;
          final j = jsonDecode(s) as Map;
          _liste = [for (final x in _jliste(j['eintraege'])) PufferEintrag.ausJson(x)];
          _lokal = _jliste(j['lokal']);
        } catch (_) {
          // nicht lesbar (anderes Gerät, Schlüssel weg): wie leer
        }
      }();

  Future<void> _speichern() =>
      _speicher.schreiben(fahrtenSchluessel(konto), _liste.isEmpty && _lokal.isEmpty ? null : jsonEncode({'eintraege': _liste, 'lokal': _lokal}));

  /// Letzter Stand der Seite «Fahrten», damit sie auch ohne Netz Fahrzeuge und Personen kennt
  Future<void> standMerken(J meine) async {
    try {
      await _standSpeicher.schreiben(fahrtenStandSchluessel(konto), jsonEncode(meine));
    } catch (_) {}
  }

  Future<J?> stand() async {
    try {
      final s = await _standSpeicher.lesen(fahrtenStandSchluessel(konto));
      return s == null ? null : (jsonDecode(s) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  /// Fahrt ohne Netz starten
  Future<J> lokalStarten(J fahrzeug, String ich) async {
    await laden();
    final jetzt = _uhr();
    final f = <String, dynamic>{
      'id': 'lokal-${jetzt.millisecondsSinceEpoch}',
      'lokal': true,
      'fahrzeugId': fahrzeug['id'],
      'status': 'laufend',
      'beginn': jetzt.toUtc().toIso8601String(),
      'fahrerIds': [ich],
      'staende': [
        for (final s in _jliste(fahrzeug['staende'])) {'zaehler': s['zaehler'], 'beginn': s['stand'], 'ende': null},
      ],
    };
    _lokal.add(f);
    await _speichern();
    return f;
  }

  Future<void> lokalVerwerfen(String id) async {
    await laden();
    _lokal.removeWhere((f) => f['id'] == id);
    await _speichern();
  }

  /// Hat der Server die Fahrt doch schon (der Start kam an, nur die Antwort nicht), genügt die des Servers.
  Future<void> abgleichen(J meine) async {
    await laden();
    final n = _lokal.length;
    _lokal.removeWhere((l) => _jliste(meine['offen']).any((f) =>
        f['status'] == 'laufend' &&
        f['fahrzeugId'] == l['fahrzeugId'] &&
        (f['fahrerIds'] as List? ?? const []).contains(meine['ich']) &&
        (_zeit(f['beginn'])?.difference(_zeit(l['beginn'])!).inMinutes.abs() ?? 99) < 3));
    if (_lokal.length != n) await _speichern();
  }

  /// Sofort senden, sonst vormerken. true = beim Server, false = wartet auf Netz. Lehnt der Server ab oder fragt er nach, wirft es den
  /// [ApiError]; der Eintrag ist dann nicht vorgemerkt und lässt sich mit denselben Fotos nochmals übergeben.
  Future<bool> absenden(Api api, PufferEintrag e, {List<String> fotos = const []}) async {
    await laden();
    for (final f in fotos) {
      final name = '${e.id}-${f.hashCode.toRadixString(16)}';
      if (e.fotos.contains(name) || e.fotosDa.contains(name)) continue;
      await _fotos.schreiben(name, f);
      e.fotos.add(name);
    }
    e.unsicher = false;
    var gesendet = true;
    try {
      await _senden(api, e);
    } on ApiError catch (f) {
      if (!voruebergehend(f)) {
        for (final n in e.fotos) {
          await _fotos.loeschen(n);
        }
        e.fotos = [];
        rethrow;
      }
      e.unsicher = true;
      _liste.add(e);
      gesendet = false;
    }
    if (e.lokalId != null) _lokal.removeWhere((f) => f['id'] == e.lokalId);
    await _speichern();
    return gesendet;
  }

  /// Wartende Einträge senden, höchstens alle 30 s ([sofort] ohne Pause). Rückgabe: Anzahl gesendeter.
  Future<int> nachsenden(Api api, {bool sofort = false}) async {
    await laden();
    final jetzt = _uhr();
    if (_laeuft || !_liste.any((e) => e.fehler == null) || (!sofort && _zuletzt != null && jetzt.difference(_zuletzt!) < _pause)) return 0;
    _laeuft = true;
    _zuletzt = jetzt;
    var n = 0;
    try {
      for (final e in [..._liste]) {
        if (e.fehler != null || !_liste.contains(e)) continue;
        try {
          await ohneRangfrage(() => _senden(api, e));
          _liste.remove(e);
          n++;
        } on ApiError catch (f) {
          // abgemeldet: nach der neuen Anmeldung weiter
          if (voruebergehend(f) || f.unauth) break;
          e.fehler = f.message;
          e.code = f.code;
          e.mangel = f.mangel;
        } finally {
          await _speichern();
        }
      }
    } finally {
      _laeuft = false;
    }
    return n;
  }

  /// Eintrag nach der Rückfrage oder einer Ablehnung nochmals freigeben
  Future<void> bestaetigen(PufferEintrag e) async {
    if (wartendeFrage(e.code) != null) e.body = mitBestaetigung(e.body, bestaetigteCodes(e.code!, e.mangel));
    e.fehler = null;
    e.code = null;
    e.mangel = null;
    await _speichern();
  }

  Future<void> streichen(PufferEintrag e) async {
    _liste.remove(e);
    await _speichern();
    for (final n in e.fotos) {
      await _fotos.loeschen(n);
    }
  }

  Future<void> _senden(Api api, PufferEintrag e) async {
    switch (e.art) {
      case 'fahrt':
        if (e.unsicher && await _fahrtDa(api, e)) return;
        e.unsicher = true;
        await api.call('trips/save', body: {'id': ?e.fahrtId, 'fahrt': e.body});
      case 'antwort':
        if (e.unsicher && !_jliste((await api.call('trips/mine'))['offen']).any((f) => f['id'] == e.fahrtId)) return;
        e.unsicher = true;
        await api.call('trips/answer', body: {'id': e.fahrtId, ...e.body});
      case 'schaden':
        if (e.schadenId == null && e.unsicher) e.schadenId = await _schadenDa(api, e);
        e.unsicher = true;
        e.schadenId ??= '${(await api.call('damage/report', body: e.body))['id']}';
        while (e.fotos.isNotEmpty) {
          final daten = await _fotos.lesen(e.fotos.first);
          if (daten != null) await api.call('damage/photo', body: {'id': e.schadenId, 'name': 'Foto.jpg', 'typ': 'image/jpeg', 'daten': daten});
          final name = e.fotos.removeAt(0);
          e.fotosDa.add(name);
          await _fotos.loeschen(name);
        }
    }
  }

  Future<bool> _fahrtDa(Api api, PufferEintrag e) async {
    final m = await api.call('trips/mine');
    return [..._jliste(m['offen']), ..._jliste(m['letzte'])].any((f) =>
        f['status'] == 'bestaetigt' &&
        (e.fahrtId == null ? f['fahrzeugId'] == e.body['fahrzeugId'] : f['id'] == e.fahrtId) &&
        _gleicheZeit(f['beginn'], e.body['beginn']) &&
        _gleicheZeit(f['ende'], e.body['ende']));
  }

  Future<String?> _schadenDa(Api api, PufferEintrag e) async {
    final s = await api.call('damage/list');
    return _jliste(s['schaeden'])
        .where((x) =>
            x['text'] == e.body['text'] &&
            x['fahrzeugId'] == e.body['fahrzeugId'] &&
            (_zeit(x['erfasst'])?.millisecondsSinceEpoch ?? 0) >= e.erfasst - const Duration(minutes: 5).inMilliseconds)
        .firstOrNull?['id'] as String?;
  }
}
