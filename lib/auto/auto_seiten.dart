// Was das Fahrzeugdisplay zeigt und welche Aktionen es gibt: aus dem Stand der Einsatz-App (IncStore), ohne Oberfläche.
// Rangfolge: Gefahr, Alarm, Rückfrage und Hinweis, Anfahrt mit Unterseiten, Schicht, Bereitschaft. Nachrichten stehen nie als Text
// auf dem Display, sie werden vorgelesen. Regel am Steuer: Ist die Bedienung gesperrt, bleiben Navigation und das Quittieren einer Gefahr.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import '../inc/anfahrt_regeln.dart';
import '../inc/ctx.dart' show naviUrl, navApp;
import '../inc/dienst_regeln.dart' show istPk;
import '../inc/hochwasser_regeln.dart' show aufDemWeg;
import '../inc/hydro.dart' show hyName, hyNow;
import '../inc/material.dart' show matOn, matText;
import '../inc/rueckzug_regeln.dart';
import '../inc/schichten.dart' show eintreffenMoeglich;
import '../inc/sos.dart' show sosById, sosDist, sosPos;
import '../inc/sperren.dart' show sperrText;
import '../inc/status.dart' show stOf, stOn, stSum, stSysU, stTxt;
import '../inc/store.dart';
import '../inc/tasks.dart' show taskPlaceTxt, taskReadyTxt, taskResName, taskZiel;
import '../inc/util.dart';
import '../inc/voice.dart' show vxDur;
import '../note_aktion.dart' show verstandenText;
import '../rueckzug_merker.dart';
import '../sprache.dart';
import '../zustellung.dart';
import 'auto_modell.dart';
import 'auto_stand.dart';
import 'hinweise.dart';

typedef _Hinweis = ({String titel, String text, AutoTun? nochmals, DateTime? bis});

class AutoAnzeige extends ChangeNotifier {
  AutoAnzeige({this.navi, this.sprechen, DateTime Function()? uhr}) : _uhr = uhr ?? DateTime.now;

  /// Navigations-App aus der Szene von CarPlay öffnen; false = nicht möglich
  final Future<bool> Function(String url)? navi;

  /// Zuhören mit der Anzeige von CarPlay; null = auf diesem Gerät nicht möglich
  Future<String?> Function(String modus)? sprechen;
  final DateTime Function() _uhr;

  IncStore? _s;
  IncStore? get s => _s;

  /// Warum es keinen Stand gibt: nicht angemeldet oder das Gerät ist seit dem Neustart gesperrt
  String leerText = '';

  /// Unterseite: start, auftrag:ID, ergebnis:ID, auftraege, ziel, nachrichten, nachricht:ID, lage, kraefte, vorbereiten, einsaetze,
  /// option, spaeter, gesagt
  String _ansicht = 'start';
  _Hinweis? _hinweis;
  (String, Completer<bool>, String)? _frage;
  bool _busy = false;
  String _gesagt = '';
  String _alarmGelesen = '';
  int? _einsatz;
  List<J> _schichten = const [];
  List<String> _mitbringen = const [];
  int? _mitbringenFuer;

  DateTime get jetzt => _uhr();
  AutoEinstellungen get _e => AutoEinstellungen.i;

  void setStore(IncStore? s) {
    _s = s;
    _ansicht = 'start';
    _hinweis = null;
    _einsatz = null;
    _schichten = const [];
    _mitbringen = const [];
    _mitbringenFuer = null;
    notifyListeners();
  }

  void gehe(String ansicht) {
    _ansicht = ansicht;
    notifyListeners();
  }

  // ---------- Nach jedem Stand ----------
  /// Vorlesen, was die Einsatz-App nicht selbst vorliest, und Unterseiten schliessen, die es nicht mehr gibt
  void pruefen() {
    final s = _s;
    if (s == null) return;
    final id = ji(s.inc?['id']);
    if (id != _einsatz) {
      _einsatz = id;
      if (_ansicht != 'option' && _ansicht != 'spaeter') _ansicht = 'start';
    }
    if (_hinweis?.bis case final b? when !jetzt.isBefore(b)) _hinweis = null;
    final a = s.alarm;
    if (a == null) {
      _alarmGelesen = '';
      if (_ansicht == 'option' || _ansicht == 'spaeter') _ansicht = 'start';
    } else if (a.key != _alarmGelesen) {
      _alarmGelesen = a.key;
      if (a.key.startsWith('i:') && _e.vorlesen && s.auto) unawaited(vorlesenNachRang('${tr(a.title)}. ${tr(a.body)}', 1));
    }
    if (s.joined && s.anfStufe == null && s.anfDa && !_e.fragen) s.anfStufeSetzen('selbst');
  }

  /// Schichten und Mitzubringendes nachladen; fehlen Modul oder Netz, bleibt es beim Alten
  Future<void> nachladen() async {
    final s = _s;
    if (s == null || s.demo) return;
    if (s.inc == null && s.modul('planungen')) {
      try {
        _schichten = jl((await s.api.call('shift/mine'))['data']);
        notifyListeners();
      } catch (_) {}
    }
    if (s.joined && matOn(s)) await _mitbringenLaden(s);
  }

  Future<void> _mitbringenLaden(IncStore s) async {
    try {
      final d = await s.api.call('material/incident');
      _mitbringen = [for (final x in jl(d['mitbringen'])) matText(x)];
      _mitbringenFuer = ji(s.inc?['id']);
      notifyListeners();
    } catch (_) {}
  }

  // ---------- Aktionen ----------
  /// Ausführen mit Rückmeldung auf dem Display: [ok] bei Erfolg, sonst der Fehler mit «Nochmals»; im Funkloch der Hinweis, dass es wartet
  AutoTun _tun(Future<bool> Function() f, {String? ok, String? danach}) => () => _ausfuehren(f, ok, danach);

  Future<void> _ausfuehren(Future<bool> Function() f, String? ok, String? danach) async {
    final s = _s;
    if (s == null || _busy) return;
    _busy = true;
    try {
      s.vorgemerkt = false;
      final gut = await f(), wartet = s.vorgemerkt;
      if (!identical(s, _s)) return;
      if (wartet) {
        _zeige('Kein Netz', 'Die Antwort wird gesendet, sobald die Verbindung zurück ist.', kurz: true);
      } else if (!gut) {
        _zeige('Nicht gesendet', s.letzterFehler ?? 'Unerwarteter Fehler', nochmals: _tun(f, ok: ok, danach: danach));
      } else if (ok != null) {
        _zeige(ok, '', kurz: true);
      }
      if ((gut || wartet) && danach != null) _ansicht = danach;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  void _zeige(String titel, String text, {AutoTun? nochmals, bool kurz = false}) =>
      _hinweis = (titel: titel, text: text, nochmals: nochmals, bis: kurz ? jetzt.add(const Duration(seconds: 6)) : null);

  /// Rückfrage im Auto (Wechsel des Einsatzes, Ausnahme zu Rang oder Ausbildung)
  Future<bool> frage(String text, {String ja = 'Trotzdem annehmen'}) {
    _frage?.$2.complete(false);
    final c = Completer<bool>();
    _frage = (text, c, ja);
    notifyListeners();
    if (_e.vorlesen) unawaited(vorlesenNachRang(tr(text), 1));
    return c.future;
  }

  void _antwort(bool ja) {
    final f = _frage;
    _frage = null;
    f?.$2.complete(ja);
    notifyListeners();
  }

  /// Getrennt: Eine offene Rückfrage gilt als «Nein»
  void trennen() => _antwort(false);

  Future<bool> _annehmen(IncStore s, String code) async {
    final o = s.myInc, i = s.inc, a = s.alarm;
    if (o != null && i != null && ji(o['id']) != ji(i['id']) && !s.dienstVerbund(s.incOf(ji(o['id'])), i)) {
      if (!await frage('Du nimmst an einem anderen Einsatz teil. Diesen Einsatz annehmen und den anderen verlassen?')) return true;
    }
    if (await s.act('incident/join', {'mode': code}, null, true) == null) return false;
    if (a != null && s.alarm?.key == a.key) await s.ackAlarm();
    if (_e.mitbringen && matOn(s)) {
      await _mitbringenLaden(s);
      if (_mitbringen.isNotEmpty) unawaited(vorlesenNachRang('${tr('Bitte mitbringen')}: ${_mitbringen.join(', ')}'));
    }
    return true;
  }

  Future<bool> _rueckmelden(IncStore s, String route, [J? body]) async {
    final a = s.alarm, ok = await s.act(route, body, null, true) != null;
    if ((ok || s.vorgemerkt) && a != null && s.alarm?.key == a.key) await s.ackAlarm();
    return ok;
  }

  Future<void> _navigieren(double lat, double lon, String name) async {
    final s = _s, n = navi;
    if (s == null || n == null) return;
    // Die Navigations-App kennt die Sperren des Einsatzes nicht; Treffpunkte ausserhalb bietet nur das Handy an
    final zu = aufDemWeg([...s.sperren, ...s.sperrenWartend], s.selfAt, LatLng(lat, lon)).firstOrNull;
    if (zu != null && !await frage('${tr('⛔ Sperre auf dem Weg').replaceFirst('⛔ ', '')}: ${sperrText(zu)}', ja: 'Trotzdem navigieren')) return;
    var app = navApp(s);
    if (app == 'geo') app = 'apple';
    // Eine App, die das Auto nicht kennt, öffnet sich nicht; Apple Karten gibt es immer
    if (await n(naviUrl(app, lat, lon, I18n.ls(name))) || (app != 'apple' && await n(naviUrl('apple', lat, lon, I18n.ls(name))))) return;
    _zeige('Navigation nicht möglich', 'Öffne die Navigation am Handy.', kurz: true);
    notifyListeners();
  }

  Future<void> _hoeren(IncStore s, J m) async {
    gehe('nachricht:${ji(m['id'])}');
    await Vorleser.i.stopp();
    final ok = await s.anfLies('${tr('Nachricht von ${s.autoName(m['from_name'], m['from_user'])}')}. ${js(m['text'])}', bezug: (zuNachricht, ji(m['id'])!));
    if (!ok && _ansicht == 'nachricht:${ji(m['id'])}' && !await Vorleser.i.bereit()) {
      _zeige('Vorlesen nicht möglich', 'Auf dem Handy fehlt eine Stimme in deiner Sprache.');
      notifyListeners();
    }
  }

  Future<void> _sprechen(IncStore s) async {
    final f = sprechen;
    if (f == null || _busy) return;
    _busy = true;
    try {
      await Vorleser.i.stopp();
      final t = await f(js(s.anf?['sprache']));
      if (t == null) {
        _zeige('Nichts verstanden', 'Nochmals sprechen oder über Funk melden.', kurz: true);
      } else {
        _gesagt = t;
        _ansicht = 'gesagt';
        unawaited(vorlesenNachRang('${tr('Verstanden wurde:')} $t'));
      }
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // ---------- Seiten ----------
  AutoSeite seite() {
    final s = _s;
    if (s == null) return AutoSeite.info('leer', 'Swiftwater Rescue', [(tr(leerText.isEmpty ? 'Verbindung wird aufgebaut …' : leerText), '')]);
    if (s.me == null) return AutoSeite.info('laden', 'Swiftwater Rescue', [(tr('Verbindung wird aufgebaut …'), '')]);
    if (!s.autoOn || !_e.nutzen) {
      return AutoSeite.info('aus', 'Swiftwater Rescue', [
        (tr(_e.nutzen ? 'Deine Organisation nutzt das Fahrzeugdisplay nicht.' : 'Das Fahrzeugdisplay ist im Profil am Handy ausgeschaltet.'), ''),
      ]);
    }
    if (_gefahr(s) case final g?) return g;
    if (_frage case final f?) {
      return AutoSeite.info('frage', tr('Frage'), [(tr(f.$1), '')], [
        AutoKnopf('ja', tr(f.$3), () async => _antwort(true), art: AutoArt.bestaetigen),
        AutoKnopf('nein', tr('Abbrechen'), () async => _antwort(false), art: AutoArt.abbrechen),
      ]);
    }
    if (_hinweis case final h? when h.bis == null || jetzt.isBefore(h.bis!)) {
      return AutoSeite.info('hinweis', tr(h.titel), [(tr(h.text), '')], [
        if (h.nochmals case final n?)
          AutoKnopf('nochmals', tr('Nochmals'), () async {
            _hinweis = null;
            await n();
          }),
        AutoKnopf('ok', tr('OK'), () async {
          _hinweis = null;
          notifyListeners();
        }),
      ]);
    }
    if (s.alarm case final a?) return _alarm(s, a);
    if (s.inc != null) return s.joined ? _einsatzSeite(s) : _nichtDabei(s);
    return _bereit(s);
  }

  bool _frei(IncStore s) => s.autoGesperrt == AnfSperre.keine;

  AutoSeite? _gefahr(IncStore s) {
    AutoKnopf ok(AutoTun f, [String t = 'Verstanden']) => AutoKnopf('ok', tr(t), f, art: AutoArt.bestaetigen);
    if (s.rzOffen) {
      final weg = jb(s.rzIch!['way']);
      return AutoSeite.info('gefahr', '⚠ ${tr(rzArtName[s.rz!['art']] ?? '')}', [(rzText(s.rz!), ''), if (weg) (tr(rzAnfahrtHinweis), '')], [
        if (!weg) AutoKnopf('sicher', tr('Ich bin sicher'), _tun(() => s.rzAntwort(rzSicher)), art: AutoArt.bestaetigen),
        ok(_tun(() => s.rzAntwort(rzGesehen)), weg ? 'Verstanden' : 'Gesehen'),
      ]);
    }
    final l = [?s.alarm, ...s.alarmQ].where((a) => !RegExp(r'^[itam]:').hasMatch(a.key)).toList()..sort((a, b) => vorRang(b.key) - vorRang(a.key));
    if (l.firstOrNull case final a?) {
      final x = a.key.startsWith('x:') ? sosById(s, int.tryParse(a.key.substring(2))) : null, p = x == null ? null : sosPos(x);
      final rueck = a.key.startsWith('d:') || istPk(a.key);
      Future<void> quittieren() async {
        // Der oberste Alarm der App kann ein anderer sein, etwa ein neuer Einsatz
        await s.alarmQuittieren(a);
        notifyListeners();
      }

      return AutoSeite.info('gefahr:${a.key}', x == null ? tr(a.title) : tr('Notruf von ${s.autoName(x['name'], x['user_id'])}'), [
        if (x == null) (tr(a.body), '') else (sosDist(s, x).isEmpty ? tr('ohne Standort') : tr('${sosDist(s, x)} entfernt'), ''),
      ], [
        ok(quittieren, rueck ? 'Alles in Ordnung' : 'Verstanden'),
        if (p != null)
          AutoKnopf('navi', tr('Navigieren'), () async {
            await quittieren();
            await _navigieren(p.latitude, p.longitude, 'SOS');
          }),
      ]);
    }
    if (!s.joined) return null;
    if (s.gefahrenOffen.firstOrNull case final g?) {
      final x = g.sos == null ? null : sosById(s, g.sos);
      return AutoSeite.info('gefahr:${g.key}', '${g.zeichen} ${x == null ? g.titel : tr('Notruf von ${s.autoName(x['name'], x['user_id'])}')}', [if (g.text.isNotEmpty) (g.text, '')], [
        ok(() => s.gefahrVerstanden(g)),
      ]);
    }
    return null;
  }

  List<J> _optionen(IncStore s) {
    if (s.inc == null || s.joined || s.exLead || jb(s.st?['blocked'])) return const [];
    final l = s.iModes.where((x) => jb(x['active']) && !s.wahlGesperrt('einrueckoption', x)).toList(), v = js(s.st?['suggest']);
    return [...l.where((x) => x['code'] == v), ...l.where((x) => x['code'] != v)];
  }

  AutoSeite _alarm(IncStore s, AlarmItem a) {
    final id = int.tryParse(RegExp(r'^i:(\d+)$').firstMatch(a.key)?.group(1) ?? '');
    final m = RegExp(r'^m:(\d+)$').firstMatch(a.key), t = RegExp(r'^a:(\d+)$').firstMatch(a.key);
    Future<void> weg() async {
      await s.ackAlarm();
      notifyListeners();
    }

    if (m != null) {
      final x = s.msgs.where((x) => '${ji(x['id'])}' == m[1]).firstOrNull;
      return AutoSeite.info('nachricht:${m[1]}', tr('Neue Nachricht'), [(x == null ? '' : s.autoName(x['from_name'], x['from_user']), '')], [
        if (x != null && _frei(s))
          AutoKnopf('hoeren', tr('Anhören'), () async {
            await weg();
            await _hoeren(s, x);
          }),
        AutoKnopf('ok', tr('Schliessen'), weg),
      ]);
    }
    if (t != null) {
      final x = s.tasks.where((x) => '${ji(x['id'])}' == t[1]).firstOrNull;
      if (x != null) return _auftrag(s, x, vorher: weg);
    }
    final hier = id != null && ji(s.inc?['id']) == id, l = hier ? _optionen(s) : const <J>[];
    if (l.isNotEmpty && _frei(s)) {
      if (_ansicht == 'option') return _optionSeite(s, l);
      if (_ansicht == 'spaeter') return _spaeterSeite(s);
    }
    return AutoSeite.info('alarm:${a.key}', tr(a.title), [(tr(a.body), ''), if (l.isNotEmpty && !_frei(s)) _sperreText(s)], [
      if (l.isNotEmpty && _frei(s)) ...[
        AutoKnopf('annehmen', tr('Annehmen'), l.length == 1 ? _tun(() => _annehmen(s, js(l.first['code'])), danach: 'start') : () async => gehe('option'), art: AutoArt.bestaetigen),
        if (s.canReply) ...[
          AutoKnopf('spaeter', tr('Komme später'), () async => gehe('spaeter')),
          AutoKnopf('nicht', tr('Komme nicht'), _tun(() => _rueckmelden(s, 'incident/decline'), ok: 'Du hast abgesagt.', danach: 'start'), art: AutoArt.abbrechen),
        ],
      ] else
        AutoKnopf('ok', tr('Verstanden'), weg),
    ]);
  }

  (String, String) _sperreText(IncStore s) => (tr(s.autoRegel == 'vorlesen' ? 'Am Steuer nur Vorlesen' : 'Zum Bedienen anhalten und parkieren.'), '');

  AutoZeile get _zurueck => AutoZeile('zurueck', '‹ ${tr('Zurück')}', tun: () async => gehe('start'));

  AutoSeite _optionSeite(IncStore s, List<J> l) => AutoSeite.liste('option', tr('Wie rückst du ein?'), [
        for (final x in l.take(8)) AutoZeile('o:${x['code']}', js(x['name']), tun: _tun(() => _annehmen(s, js(x['code'])), danach: 'start')),
        _zurueck,
      ]);

  AutoSeite _spaeterSeite(IncStore s) => AutoSeite.liste('spaeter', tr('Komme später'), [
        for (final n in [for (final x in (s.st?['later_steps'] as List? ?? const [15, 30, 60])) ji(x) ?? 0].where((x) => x > 0).take(6))
          AutoZeile('s:$n', '$n min', tun: _tun(() => _rueckmelden(s, 'incident/later', {'minutes': n}), ok: 'Rückmeldung gesendet', danach: 'start')),
        _zurueck,
      ]);

  /// Einsatz läuft, aber ich nehme nicht (mehr) teil: Annehmen geht weiterhin
  AutoSeite _nichtDabei(IncStore s) {
    final l = _optionen(s);
    if (_frei(s)) {
      if (_ansicht == 'option' && l.isNotEmpty) return _optionSeite(s, l);
      if (_ansicht == 'spaeter' && s.canReply) return _spaeterSeite(s);
      if (_ansicht == 'einsaetze' || s.incidents.length > 1 && _ansicht == 'start') return _einsaetze(s);
    }
    final i = s.inc!;
    return AutoSeite.info('einsatz', tr(s.kindOf(i).name), [
      (js(i['message']), ''),
      if (s.replyKind == 'no') (tr('Du hast abgesagt.'), ''),
      if (s.replyKind == 'later') (tr('Du kommst später (ca. ${fmtHM(jn(s.reply['comes_at']))}).'), ''),
      if (!_frei(s)) _sperreText(s),
    ], [
      if (l.isNotEmpty && _frei(s)) ...[
        AutoKnopf('annehmen', tr('Annehmen'), () async => gehe('option'), art: AutoArt.bestaetigen),
        if (s.canReply && s.replyKind == null) AutoKnopf('spaeter', tr('Komme später'), () async => gehe('spaeter')),
      ],
      if (s.incidents.length > 1 && _frei(s)) AutoKnopf('einsaetze', tr('Einsätze'), () async => gehe('einsaetze')),
    ]);
  }

  AutoSeite _einsaetze(IncStore s) => AutoSeite.liste('einsaetze', tr('Einsätze'), [
        for (final x in s.incidents.take(8))
          AutoZeile('e:${ji(x['id'])}', '${js(x['kind_name'])}: ${js(x['message'])}', detail: ji(x['id']) == s.myIncId ? tr('Du nimmst teil') : '', tun: () async {
            _ansicht = 'einsatz';
            await s.setSel(ji(x['id'])!);
            _einsatz = ji(s.inc?['id']);
            _ansicht = 'einsatz';
            notifyListeners();
          }),
        if (s.joined) _zurueck,
      ]);

  // ---------- Im Einsatz ----------
  AutoSeite _einsatzSeite(IncStore s) {
    final frei = _frei(s);
    if (_e.fragen && s.anfDa && s.anfStufe == null) {
      return AutoSeite.info('selbst', tr('Fährst du selbst?'), [(tr('Ohne Antwort gilt «Ich fahre».'), '')], [
        AutoKnopf('selbst', tr('Ich fahre'), () async => s.anfStufeSetzen('selbst'), art: AutoArt.bestaetigen),
        AutoKnopf('mit', tr('Ich fahre mit'), () async => s.anfStufeSetzen('mitfahrt')),
      ]);
    }
    final t = _ansicht.split(':');
    if (frei) {
      final a = t.length < 2 ? null : s.anfAuftraege.where((a) => '${ji(a['id'])}' == t[1]).firstOrNull;
      switch (t[0]) {
        case 'auftrag' when a != null:
          return _auftrag(s, a);
        case 'ergebnis' when a != null:
          return _ergebnis(s, a);
        case 'auftraege':
          return AutoSeite.liste('auftraege', tr('Aufträge'), [for (final a in s.anfAuftraege.take(10)) _auftragZeile(s, a), _zurueck]);
        case 'verspaetet':
          return AutoSeite.liste('verspaetet', tr('Ich verspäte mich'), [
            for (final m in _minuten(s)) AutoZeile('v:$m', '+$m min', tun: _tun(() => s.anfVerspaetung(m), ok: 'Verspätung gemeldet: +$m min', danach: 'start')),
            _zurueck,
          ]);
        case 'nachrichten':
          return _nachrichten(s);
        case 'nachricht':
          if (s.msgs.where((m) => t.length > 1 && '${ji(m['id'])}' == t[1]).firstOrNull case final m?) return _nachricht(s, m);
        case 'gesagt':
          return _gesagtSeite(s);
        case 'lage':
          return _lage(s);
        case 'kraefte':
          return _kraefte(s);
        case 'vorbereiten':
          return _vorbereiten(s);
        case 'einsaetze':
          return _einsaetze(s);
      }
    }
    return _start(s, frei);
  }

  List<int> _minuten(IncStore s) => [for (final m in (s.anf?['minuten'] as List? ?? const [5, 10, 20])) ?ji(m)].take(6).toList();

  AutoZeile _auftragZeile(IncStore s, J a) {
    final bis = jn(a['ready']);
    return AutoZeile('a:${ji(a['id'])}', '${js(a['code'])} ${js(a['title'])}'.trim(),
        detail: [tr(a['st'] == 'open' ? 'Offen' : 'Übernommen'), if (bis != null) tr('Bereit bis ${taskReadyTxt(bis, jetzt)}')].join(' · '), tun: () async => gehe('auftrag:${ji(a['id'])}'));
  }

  AutoSeite _start(IncStore s, bool frei) {
    final weg = s.anfDa, z = s.anfZiel, l = s.anfAuftraege, nurNavi = s.autoGesperrt == AnfSperre.navigation;
    final navigieren = z?.p == null || !s.feat('nav')
        ? null
        : AutoZeile('navi', '🧭 ${tr('Navigieren')}', detail: [I18n.ls(tr(z!.name)), if (z.eta != null) '${tr('Ankunft')} ${fmtHM(z.eta)}'].join(' · '), tun: () => _navigieren(z.p!.latitude, z.p!.longitude, z.name));
    // Gesperrt: Die Zeilen bleiben zum Lesen, antippen lässt sich nur die Navigation
    AutoZeile zeile(AutoZeile x) => frei ? x : AutoZeile(x.id, x.text, detail: x.detail);
    AutoZeile seite(String k, String titel, [String detail = '']) => zeile(AutoZeile(k, tr(titel), detail: detail, tun: () async => gehe(k)));
    final msgs = _msgs(s), letzte = msgs.firstOrNull;
    final bloecke = <String, List<AutoZeile> Function()>{
      'auftrag': () => [
            if (l.isEmpty) AutoZeile('ohne', tr('Noch kein Auftrag.')) else zeile(_auftragZeile(s, l.first)),
            if (l.length > 1) seite('auftraege', 'Weitere Aufträge: ${l.length - 1}'),
          ],
      'ziel': () => [
            ?navigieren,
            if (weg && stOn(s) && s.anfKnopf('verspaetet') && _minuten(s).isNotEmpty) seite('verspaetet', 'Ich verspäte mich'),
          ],
      'nachrichten': () => [
            seite('nachrichten', 'Nachrichten und Funk', letzte == null ? tr('Noch keine Nachrichten.') : '${s.autoName(letzte['from_name'], letzte['from_user'])} · ${fmtHM(jn(letzte['created']))}'),
            if (_stimmeDa(s)) zeile(AutoZeile('sprechen', '🎤 ${tr('Antwort sprechen')}', tun: () => _sprechen(s))),
          ],
      if (weg) ...{
        'lage': () => [seite('lage', 'Lage in Kürze', tr(s.kindOf(s.inc!).name))],
        'kraefte': () => [seite('kraefte', 'Kräfte', stOn(s) ? stSum(s) : '')],
        'vorbereiten': () => [if (_vorbereitenInfos(s).isNotEmpty) seite('vorbereiten', 'Vorbereiten')],
      },
    };
    final reihe = weg ? anfOrdnung(s.anf?['bloecke']) : const ['auftrag', 'nachrichten'];
    return AutoSeite.liste('start', tr(weg ? 'Anfahrt' : 'Du bist angekommen'), [
      if (nurNavi) ...[
        ?navigieren,
        AutoZeile('sperre', tr('Während der Fahrt zeigt das Display nur die Navigation. Neues wird vorgelesen.')),
      ] else ...[
        if (!frei) AutoZeile('sperre', _sperreText(s).$1),
        for (final b in reihe) ...?bloecke[b]?.call(),
        if (s.incidents.length > 1) seite('einsaetze', 'Einsätze', '${s.incidents.length}'),
      ],
    ]);
  }

  AutoSeite _auftrag(IncStore s, J a, {AutoTun? vorher}) {
    s.gesehen(zuAuftrag, ji(a['id']), vorgelesen: true);
    final offen = a['st'] == 'open', meiner = ji(jm(a['taken_by'])['id']) == s.uid, z = taskZiel(s, a), bis = jn(a['ready']), id = ji(a['id']);
    final ort = a['meet'] is Map && js(jm(a['meet'])['name']).isNotEmpty ? js(jm(a['meet'])['name']) : tr(taskPlaceTxt(s, a));
    AutoTun mit(AutoTun f) => () async {
          await vorher?.call();
          await f();
        };
    return AutoSeite.info('auftrag:$id', tr('Auftrag ${js(a['code'])}'), [
      (js(a['title']), ''),
      if (bis != null) (tr('Bereit bis ${taskReadyTxt(bis, jetzt)}'), ''),
      if (ort.isNotEmpty) (tr('Ort'), ort),
      if (js(a['note']).isNotEmpty) (tr('Bemerkung'), js(a['note'])),
      if (!offen && !meiner) (tr('übernommen von'), s.autoName(jm(a['taken_by'])['name'], jm(a['taken_by'])['id'])),
      if (!_frei(s)) _sperreText(s),
    ], [
      if (_frei(s)) ...[
        if (offen)
          AutoKnopf('uebernehmen', tr('Auftrag übernehmen'), mit(_tun(() => s.anfUebernehmen(a), ok: 'Auftrag übernommen.', danach: 'start')), art: AutoArt.bestaetigen)
        else if (meiner && s.anfKnopf('erledigt'))
          AutoKnopf('erledigt', tr('Erledigt'), () async => gehe('ergebnis:$id'), art: AutoArt.bestaetigen),
        if ((offen || meiner) && s.anfKnopf('kann_nicht'))
          AutoKnopf('kann_nicht', tr('Kann nicht'), mit(_tun(() => s.anfKannNicht(a), ok: '«Kann nicht» gemeldet.', danach: 'start')), art: AutoArt.abbrechen)
        else if (z != null)
          AutoKnopf('navi', tr('Navigieren'), () => _navigieren(z.p.latitude, z.p.longitude, z.name)),
        AutoKnopf('zurueck', tr('Zurück'), mit(() async => gehe('start'))),
      ] else if (vorher != null)
        AutoKnopf('ok', tr('Schliessen'), vorher),
    ]);
  }

  AutoSeite _ergebnis(IncStore s, J a) => AutoSeite.liste('ergebnis', tr('Ergebnis'), [
        for (final MapEntry(key: k, value: v) in taskResName.entries)
          AutoZeile('r:$k', tr(v), tun: _tun(() => s.anfErledigt(a, ergebnis: k), ok: '«Erledigt» gemeldet.', danach: 'start')),
        _zurueck,
      ]);

  List<J> _msgs(IncStore s) =>
      s.msgs.where((m) => ji(m['from_user']) != s.uid && s.msgForMe(m)).toList()..sort((a, b) => (jn(b['created']) ?? 0).compareTo(jn(a['created']) ?? 0));

  bool _stimmeDa(IncStore s) => sprechen != null && s.anfDarfSchreiben && js(s.anf?['sprache']) != 'aus';

  AutoSeite _nachrichten(IncStore s) {
    final funk = s.vx.on ? s.vx.list(null).reversed.take(3) : const <J>[];
    return AutoSeite.liste('nachrichten', tr('Nachrichten und Funk'), [
      _zurueck,
      if (_stimmeDa(s)) AutoZeile('sprechen', '🎤 ${tr('Antwort sprechen')}', tun: () => _sprechen(s)),
      for (final m in _msgs(s).take(5))
        AutoZeile('m:${ji(m['id'])}', s.autoName(m['from_name'], m['from_user']), detail: '${fmtHM(jn(m['created']))} · ${tr('Antippen zum Anhören')}', tun: () => _hoeren(s, m)),
      for (final f in funk)
        AutoZeile('v:${ji(f['id'])}', '📻 ${s.vx.chName(ji(f['ch']))}', detail: '${s.autoName(f['name'], f['user_id'])} · ${vxDur(jn(f['dur']))}', tun: () => s.vx.play(ji(f['id'])!)),
      if (s.vx.on)
        AutoZeile('mithoeren', tr('Funk mithören'), detail: tr(_e.funk ? 'Ein' : 'Aus'), tun: () async {
          await AutoEinstellungen.setzen(AutoEinstellungen.kFunk, !_e.funk);
          notifyListeners();
        }),
    ]);
  }

  /// Der Text steht bewusst nicht auf dem Display
  AutoSeite _nachricht(IncStore s, J m) => AutoSeite.info('nachricht:${ji(m['id'])}', tr('Nachricht'), [
        (s.autoName(m['from_name'], m['from_user']), fmtHM(jn(m['created']))),
      ], [
        if (s.anfDarfSchreiben && s.anfKnopf('verstanden'))
          AutoKnopf('verstanden', tr('Verstanden'), _tun(() => s.anfNachricht(verstandenText(js(m['text']))), ok: 'Nachricht gesendet.', danach: 'start'), art: AutoArt.bestaetigen),
        AutoKnopf('hoeren', tr('Nochmals hören'), () => _hoeren(s, m)),
        AutoKnopf('zurueck', tr('Zurück'), () async {
          await Vorleser.i.stopp();
          gehe('nachrichten');
        }),
      ]);

  AutoSeite _gesagtSeite(IncStore s) => AutoSeite.info('gesagt', tr('Verstanden wurde:'), [('«$_gesagt»', '')], [
        AutoKnopf('senden', tr('Senden'), _tun(() => s.anfNachricht(_gesagt, auftrag: ji(s.anfAuftraege.firstOrNull?['id']), gesprochen: true), ok: 'Nachricht gesendet.', danach: 'start'), art: AutoArt.bestaetigen),
        AutoKnopf('nochmals', tr('Nochmals sprechen'), () => _sprechen(s)),
        AutoKnopf('abbrechen', tr('Abbrechen'), () async {
          await Vorleser.i.stopp();
          gehe('start');
        }, art: AutoArt.abbrechen),
      ]);

  AutoKnopf get _zurueckKnopf => AutoKnopf('zurueck', tr('Zurück'), () async => gehe('start'));

  AutoSeite _lage(IncStore s) {
    final i = s.inc!, vermisst = s.rescuees.where((r) => s.resSt(r) == 'miss').length;
    final pls = s.plsList().where((p) => p.at != null).toList()..sort((a, b) => b.at!.compareTo(a.at!));
    final wasser = {for (final h in s.hyInc) js(h['water'])}.where((x) => x.isNotEmpty).join(', ');
    // Vermisste nur als Zahl: Das Display sehen auch Mitfahrende
    return AutoSeite.info('lage', tr('Lage in Kürze'), [
      (tr('Meldung'), js(i['message'])),
      if (wasser.isNotEmpty) (tr('Gewässer'), wasser),
      if (vermisst > 0) (tr('Vermisst'), '$vermisst'),
      if (pls.isNotEmpty) (tr('Letzte Sichtung'), fmtHM(pls.first.at)),
      for (final id in s.feat('hydro') ? s.hyIds.take(2) : const <String>[]) (hyName(s.hyStation(id) ?? {'name': id}), hyNow(s, id)),
    ], [
      _zurueckKnopf,
    ]);
  }

  AutoSeite _kraefte(IncStore s) {
    final l = s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList();
    final weg = l.where((p) => ji(p['user_id']) != s.uid && anfUnterwegs.contains(stSysU(s, p['user_id']))).toList()
      ..sort((a, b) => (jn(stOf(s, a['user_id'])?['eta']) ?? double.infinity).compareTo(jn(stOf(s, b['user_id'])?['eta']) ?? double.infinity));
    return AutoSeite.info('kraefte', tr('Kräfte'), [
      (stOn(s) ? stSum(s) : tr('Dabei: ${l.length}'), ''),
      for (final p in weg.take(4)) (s.autoName(p['name'], p['user_id']), stTxt(s, stOf(s, p['user_id']))),
    ], [
      _zurueckKnopf,
    ]);
  }

  List<(String, String)> _vorbereitenInfos(IncStore s) => [
        if (_mitbringen.isNotEmpty && _mitbringenFuer == ji(s.inc?['id'])) (tr('Bitte mitbringen'), _mitbringen.join(', ')),
        for (final a in s.anfAuftraege)
          if (a['meet'] is Map && js(jm(a['meet'])['name']).isNotEmpty) (tr('Treffpunkt'), js(jm(a['meet'])['name'])),
      ];

  AutoSeite _vorbereiten(IncStore s) => AutoSeite.info('vorbereiten', tr('Vorbereiten'), _vorbereitenInfos(s).take(6).toList(), [_zurueckKnopf]);

  // ---------- Ohne Einsatz ----------
  AutoSeite _bereit(IncStore s) {
    DateTime? dt(Object? v) => v is String ? DateTime.tryParse(v)?.toLocal() : null;
    final d = _schichten.where((d) => d['stand'] == 'fest' && (dt(d['bis'])?.isAfter(jetzt) ?? false) && (dt(d['von'])?.difference(jetzt).inHours ?? 99) < 12).toList()
      ..sort((a, b) => dt(a['von'])!.compareTo(dt(b['von'])!));
    if (d.firstOrNull case final x?) {
      String hm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
      final treff = js(x['treffpunkt']);
      return AutoSeite.info('schicht', tr('Meine Schicht'), [
        ([js(x['posten']), js(x['titel'])].where((t) => t.isNotEmpty).join(', '), '${hm(dt(x['von'])!)}–${hm(dt(x['bis'])!)}'),
        if (treff.isNotEmpty) (tr('Treffpunkt'), treff),
        if (x['eingetroffen'] != null) ('✓ ${tr('eingetroffen')}', ''),
      ], [
        if (eintreffenMoeglich(x, jetzt))
          AutoKnopf(
              'da',
              tr('Ich bin da'),
              _tun(() async {
                final ok = await s.act('shift/arrived', {'id': x['planungId'], 'schichtId': x['schichtId'], 'da': true}, null, true) != null;
                if (ok || s.vorgemerkt) x['eingetroffen'] = jetzt.toUtc().toIso8601String();
                return ok;
              }, ok: 'Als eingetroffen gemeldet.'),
              art: AutoArt.bestaetigen),
      ]);
    }
    return AutoSeite.info('bereit', 'Swiftwater Rescue', [(tr('Kein Einsatz'), ''), (tr('Alarme und Aufträge erscheinen hier.'), '')]);
  }
}
