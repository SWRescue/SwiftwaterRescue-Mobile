// Rundgänge der Rekognoszierung auf dem Gerät (SWRescue/SwiftwaterRescue#403): letzter Stand und Vergleichsfotos, damit die Kontrolle
// auch ohne Netz geht, und die Ergebnisse, die noch nicht beim Server sind. Jedes Ergebnis kommt zuerst in die Warteschlange
// (ausgang.dart) und geht dann hinaus. Sie ist getrennt von jener der Einsatz-App, damit ein Notruf nie hinter grossen Fotos wartet.
// Der Standort der Person kommt hier nicht vor: Die Entfernung rechnet nur die Anzeige (rundgang.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart';
import '../ausgang.dart';
import '../fahrten.dart' show FotoAblage, FotoDateien;
import '../tresor.dart';
import '../zustellung.dart' show serverzeit;
import 'gefahrenkataster_fotos.dart';
import 'store.dart';
import 'util.dart';

/// Höchstens so viele Fotos je Kontrolle, wie auf dem Server
const kontrolleFotos = 3;

/// Bei diesen Ergebnissen verlangt der Server eine Bemerkung
const ergebnisMitBemerkung = {'Veraendert', 'NichtErreichbar'};

/// Kennung der Warteschlange und Schlüssel des letzten Stands (auch für aufraeumen.dart)
String rundgangAusgangKonto(String konto) => 'rundgang_$konto';
String rundgangStandSchluessel(String konto) => 'rundgaenge_$konto';

/// Fotos, die noch nicht gesendet sind, und Vergleichsfotos vom Server
String rundgangFotoOrdner(String wurzel, String konto) => '$wurzel/rgq_$konto';
String rundgangBilderOrdner(String wurzel, String konto) => '$wurzel/rgbild_$konto';

/// Ablage der wartenden Fotos; im Test ersetzbar
abstract class Kontrollfotos implements FotoAblage {
  Future<List<String>> namen();
}

class KontrollfotoDateien extends FotoDateien implements Kontrollfotos {
  KontrollfotoDateien(super.konto) : super(ordner: rundgangFotoOrdner);
}

/// Eingabe zu einer Stelle; sie bleibt im Arbeitsspeicher, auch wenn ein Alarm die Seite schliesst
class Kontrollentwurf {
  /// Vom Gerät vergeben: Mehrfach gesendet zählt die Kontrolle einmal
  final String id = neueKennung();
  String? ergebnis;
  String bemerkung = '';
  List<Katasterfoto> fotos = [];

  bool get bemerkungNoetig => ergebnisMitBemerkung.contains(ergebnis);
  bool get bereit => ergebnis != null && (!bemerkungNoetig || bemerkung.trim().isNotEmpty);
}

class Rundgangspeicher {
  Rundgangspeicher(this.konto, {AusgangSpeicher? speicher, Kontrollfotos? fotos, DateTime Function()? uhr})
      : _standSpeicher = speicher ?? AusgangPrefs(klartextErlaubt: false),
        _fotos = fotos ?? KontrollfotoDateien(konto),
        _uhr = uhr ?? DateTime.now,
        _ausgang = Ausgang(rundgangAusgangKonto(konto), speicher: speicher, uhr: uhr);

  static final _alle = <String, Rundgangspeicher>{};
  static Rundgangspeicher fuer(String konto) => _alle[konto] ??= Rundgangspeicher(konto);

  /// Konto abgemeldet: nichts mehr im Speicher halten
  static void vergessen(String konto) => _alle.remove(konto);

  /// Abstand zwischen zwei Versuchen von selbst
  static const _pause = Duration(seconds: 30);

  /// Drei Fotos über ein schwaches Netz
  static const _sendefrist = Duration(seconds: 90);

  final String konto;
  final AusgangSpeicher _standSpeicher;
  final Kontrollfotos _fotos;
  final DateTime Function() _uhr;
  final Ausgang _ausgang;

  /// Zählt hoch, wenn sich Stand oder Warteschlange ändern
  final stand = ValueNotifier<int>(0);

  /// Der Server hat ein nachgesendetes Ergebnis abgelehnt; die Seite zeigt es, bis es jemand gelesen hat
  bool abgelehnt = false;

  final entwuerfe = <String, Kontrollentwurf>{};
  Kontrollentwurf entwurf(String rundgang, String stelle) => entwuerfe['$rundgang:$stelle'] ??= Kontrollentwurf();

  List<J> _liste = const [];
  final _details = <String, (DateTime, J)>{};
  Future<void>? _geladen, _lauf;
  DateTime? _zuletzt;

  /// Was sich nicht auf das Gerät schreiben liess, lebt nur, solange die App offen ist
  final _fluechtig = <String, String>{};
  bool _schlangeUngesichert = false;
  bool get ungesichert => _ausgang.anzahl > 0 && (_schlangeUngesichert || _fluechtig.isNotEmpty);

  /// Fotos eines Ergebnisses, das gerade erst in die Warteschlange kommt
  final _imAufbau = <String>{};

  /// Auf die Antwort dazu wartet die Seite selbst; Text einer Ablehnung
  final _direkt = <String, String?>{};

  // ---------- Stand ----------

  List<J> get rundgaenge => _liste;
  J? detail(String id) => _details[id]?.$2;
  DateTime? detailZeit(String id) => _details[id]?.$1;

  Future<void> laden() => _geladen ??= () async {
        await _ausgang.laden();
        try {
          final s = await _standSpeicher.lesen(rundgangStandSchluessel(konto));
          if (s != null) {
            final j = jm(jsonDecode(s));
            _liste = jl(j['liste']);
            for (final x in jl(j['details'])) {
              final at = DateTime.fromMillisecondsSinceEpoch(ji(x['at']) ?? 0);
              if (_uhr().difference(at) < ausgangRundgangAlter) _details[js(jm(jm(x['d'])['rundgang'])['id'])] = (at, jm(x['d']));
            }
          }
        } catch (_) {} // nicht lesbar: wie leer
      }();

  Future<void> _merken() async {
    stand.value++;
    try {
      await _standSpeicher.schreiben(
          rundgangStandSchluessel(konto),
          jsonEncode({
            'liste': _liste,
            'details': [for (final (at, d) in _details.values) {'at': at.millisecondsSinceEpoch, 'd': d}],
          }));
    } catch (_) {} // ohne Ablage geht es nur mit Netz
  }

  /// Eigene Rundgänge vom Server; ein älterer Server kennt keine
  Future<void> listeHolen(Api api) async {
    await laden();
    try {
      _liste = jl((await api.call('rundgaenge'))['data']);
    } on ApiError catch (e) {
      if (e.status != 404 && e.status != 501) rethrow;
      _liste = const [];
    }
    await _merken();
  }

  Future<void> detailHolen(Api api, String id) async {
    await laden();
    try {
      _details[id] = (_uhr(), await api.call('rundgang', query: {'id': id}));
    } on ApiError catch (e) {
      // gelöscht oder nicht mehr eingeteilt: Der alte Stand gilt nicht mehr
      if ((e.status == 403 || e.status == 404) && _details.remove(id) != null) await _merken();
      rethrow;
    }
    await _merken();
  }

  // ---------- Warteschlange ----------

  /// Wartende Ergebnisse eines Rundgangs je Stelle
  Map<String, J> wartend(String rundgang) => {
        for (final e in _ausgang.eintraege)
          if (e.body['rundgang'] == rundgang) js(e.body['stelleId']): e.body,
      };

  Iterable<String> _namen(AusgangEintrag e) => jl(e.body['fotos']).expand((f) => [js(f['bild']), js(f['vorschau'])]);

  Future<String> _fotoAblegen(String name, Uint8List b) async {
    final text = base64Encode(b);
    _imAufbau.add(name);
    try {
      await _fotos.schreiben(name, text);
    } catch (_) {
      _fluechtig[name] = text;
    }
    return name;
  }

  /// Ergebnis vormerken und gleich senden. true = beim Server, false = wartet auf das Netz. Lehnt der Server ab, wirft es den [ApiError],
  /// und der Entwurf bleibt. Nach [hoechstens] geht es im Hintergrund weiter. [skew]: Serverzeit minus Gerätezeit in Sekunden.
  Future<bool> erfassen(Api api, String rundgang, String stelle, Kontrollentwurf x, {double skew = 0, Duration hoechstens = const Duration(seconds: 10)}) async {
    await laden();
    final jetzt = _uhr(), text = x.bemerkung.trim();
    final fotos = [
      for (final (n, f) in x.fotos.indexed)
        {
          'bild': await _fotoAblegen('${x.id}-$n', f.bild),
          'vorschau': await _fotoAblegen('${x.id}-${n}v', f.vorschau),
          'aufnahme': serverzeit(f.aufnahme ?? jetzt, skew),
        },
    ];
    final e = AusgangEintrag(
        ausgangRundgang,
        'rundgang/kontrolle',
        {'rundgang': rundgang, 'id': x.id, 'stelleId': stelle, 'ergebnis': x.ergebnis, 'bemerkung': text.isEmpty ? null : text, 'zeit': serverzeit(jetzt, skew), 'fotos': fotos},
        jetzt.millisecondsSinceEpoch,
        '$rundgang:$stelle');
    try {
      await _ausgang.vormerken(e);
      _schlangeUngesichert = false;
    } catch (_) {
      _schlangeUngesichert = true; // Speicher voll: Es bleibt in der Liste, solange die App offen ist
    }
    _imAufbau.removeAll(_namen(e));
    stand.value++;
    _direkt[x.id] = null;
    await nachsenden(api, sofort: true).timeout(hoechstens, onTimeout: AusgangErgebnis.new);
    final grund = _direkt.remove(x.id);
    if (grund != null) throw ApiError(grund, 400);
    entwuerfe.remove('$rundgang:$stelle');
    return !_ausgang.eintraege.any((y) => y.body['id'] == x.id);
  }

  /// Wartende Ergebnisse senden, von selbst höchstens alle 30 s
  Future<AusgangErgebnis> nachsenden(Api api, {bool sofort = false}) async {
    await laden();
    while (_lauf != null) {
      if (!sofort) return AusgangErgebnis();
      await _lauf;
    }
    final jetzt = _uhr();
    if (_ausgang.anzahl == 0 || (!sofort && _zuletzt != null && jetzt.difference(_zuletzt!) < _pause)) return AusgangErgebnis();
    _zuletzt = jetzt;
    final fertig = Completer<void>();
    _lauf = fertig.future;
    var r = AusgangErgebnis();
    try {
      r = await _ausgang.abarbeiten((e) => _senden(api, e));
      _schlangeUngesichert = false;
    } catch (_) {
      _schlangeUngesichert = true; // Die Liste liess sich nicht schreiben; doppelt Gesendetes zählt einmal
    } finally {
      _lauf = null;
      fertig.complete();
    }
    for (final (e, grund) in r.abgelehnt) {
      final id = js(e.body['id']);
      _direkt.containsKey(id) ? _direkt[id] = grund : abgelehnt = true;
    }
    await _fotosAufraeumen();
    r.gesendet.isEmpty ? stand.value++ : await _merken();
    return r;
  }

  Future<void> _senden(Api api, AusgangEintrag e) async {
    Future<String?> foto(Object? name) async => _fluechtig[name] ?? await _fotos.lesen(js(name));
    final fotos = <J>[];
    for (final f in jl(e.body['fotos'])) {
      final bild = await foto(f['bild']), vorschau = await foto(f['vorschau']);
      // nicht mehr lesbar (Schlüssel weg): Das Ergebnis zählt auch ohne Foto
      if (bild != null && vorschau != null) fotos.add({'bild': bild, 'vorschau': vorschau, 'aufnahme': f['aufnahme']});
    }
    final J k;
    try {
      k = await api.call(e.route, body: {...e.body, 'fotos': fotos}, timeout: _sendefrist);
    } on ApiError catch (f) {
      // abgemeldet: nach der neuen Anmeldung weiter; zugleich gesendet: nochmals versuchen
      if (f.unauth || f.code == 'rekognoszierung.nicht_gespeichert') throw ApiError(f.message);
      rethrow;
    }
    // Ohne Netz zum Neuladen steht das Ergebnis trotzdem bei der Stelle
    for (final s in jl(detail(js(e.body['rundgang']))?['stellen'])) {
      if (s['id'] == e.body['stelleId']) s['kontrolle'] = k;
    }
  }

  /// Fotos entfernen, zu denen kein Ergebnis mehr wartet (gesendet, ersetzt, abgelehnt oder zu alt)
  Future<void> _fotosAufraeumen() async {
    final noetig = {..._ausgang.eintraege.expand(_namen), ..._imAufbau};
    _fluechtig.removeWhere((n, _) => !noetig.contains(n));
    try {
      for (final n in await _fotos.namen()) {
        if (!noetig.contains(n)) await _fotos.loeschen(n);
      }
    } catch (_) {}
  }

  // ---------- Vergleichsfotos ----------

  static final _kennung = RegExp(r'^[0-9a-fA-F-]{36}$');

  Future<Directory> _bilder() async => Directory(rundgangBilderOrdner((await getApplicationSupportDirectory()).path, konto));

  /// Letztes Foto einer Stelle, zuerst vom Gerät; ohne Netz genügt das Vorschaubild des Gefahrenkatasters
  Future<Uint8List> bild(IncStore s, String stelle, String foto) async {
    File? f;
    try {
      if (_kennung.hasMatch(foto)) {
        final d = await _bilder();
        if (!await d.exists()) await d.create(recursive: true);
        f = File('${d.path}/$foto.bin');
        if (await f.exists()) {
          final b = await f.tresorLesen();
          if (b != null) return b;
        }
      }
    } catch (_) {} // ohne Ablage vom Server
    final Uint8List b;
    try {
      b = await katasterBild(s, stelle, foto);
    } catch (_) {
      return katasterBild(s, stelle, foto, klein: true);
    }
    try {
      await f?.tresorSchreiben(b); // nur verschlüsselt
    } catch (_) {}
    return b;
  }

  /// Vergleichsfotos entfernen, die zu keinem gemerkten Rundgang mehr gehören
  Future<void> bilderAufraeumen() async {
    try {
      final d = await _bilder();
      if (!await d.exists()) return;
      final noetig = {for (final (_, x) in _details.values) for (final s in jl(x['stellen'])) '${jm(s['letztesFoto'])['id']}.bin'};
      for (final f in d.listSync().whereType<File>()) {
        if (!noetig.contains(f.uri.pathSegments.last)) await f.delete();
      }
    } catch (_) {}
  }
}
