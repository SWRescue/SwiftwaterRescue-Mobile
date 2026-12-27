// Zustand der nativen Einsatz-App: Sicherungsdienst. Teil von store.dart.
// Der Stand des Dienstes kommt mit jeder Abfrage (st.dienst), im Dienst und im verknüpften Ernstfall gleich. Ernstfall, Postenkontrolle,
// «Am Posten» und Hilfeleistungen warten im Funkloch in der Warteschlange.
part of 'store.dart';

extension IncDienst on IncStore {
  J? get dienst => inc != null && st?['dienst'] is Map ? jm(st!['dienst']) : null;
  J? get dienstMe => dienst?['me'] is Map ? jm(dienst!['me']) : null;

  /// Angezeigt wird ein Ernstfall dieses Dienstes, nicht der Dienst selbst
  bool get imErnstfall => dienst != null && jl(dienst!['ef']).any((e) => ji(e['inc']) == ji(inc!['id']));

  bool _dienstWartet(String art) => ausgang.eintraege.any((e) => e.art == art);
  bool get ernstfallWartet => _dienstWartet('ernstfall');

  /// Die Frage «Alles in Ordnung?» ist offen und auf diesem Gerät noch nicht beantwortet
  (String, String)? get pkFrage => _pkSendet || _dienstWartet(pkArt) ? null : pkOffen(dienst);

  /// Zwei Einsätze, an denen man gleichzeitig teilnehmen kann: der Dienst und sein Ernstfall
  bool dienstVerbund(J? a, J? b) => a != null && b != null && (a['dienst'] != null && ji(a['dienst']) == ji(b['id']) || b['dienst'] != null && ji(b['dienst']) == ji(a['id']));

  /// Nach jedem Stand: neue Frage der Postenkontrolle im Vollbild stellen, beantwortete schliessen
  void _dienstPruefen() {
    final f = pkFrage;
    bool weg(String k) => istPk(k) && k != f?.$1;
    alarmQ.removeWhere((q) => weg(q.key));
    final a = alarm;
    if (a != null && weg(a.key)) {
      _ack(a.key);
      alarm = null;
      unawaited(cancelNote(acc.id, noteSchluessel(a.key)).then((_) => _tonAus()));
      _showAlarm();
    }
    if (f != null) notify('Postenkontrolle', f.$2, f.$1, 'high');
    _raeumungPruefen();
  }

  /// Räumung im Vollbild melden, mit eigenem Ton und nie als Rückzugsalarm; beendet schliesst sie sich und meldet das Ende
  void _raeumungPruefen() {
    final r = raeumungFuer(dienst), alt = _raeumung;
    if (alt != null && r != alt) {
      final k = '${raeumTag(alt.$1)}:${alt.$2}';
      alarmQ.removeWhere((q) => q.key == k);
      if (alarm?.key == k) {
        _ack(k);
        alarm = null;
        unawaited(cancelNote(acc.id, raeumTag(alt.$1)).then((_) => _tonAus()));
        _showAlarm();
      } else {
        unawaited(cancelNote(acc.id, raeumTag(alt.$1)));
      }
      if (dRaeumung(dienst) == null && ji(dienst?['inc']) == alt.$1) notify(raeumEndeTitel, raeumEndeText, '${raeumEndeTag(alt.$1)}:${alt.$2}', 'high');
    }
    _raeumung = r;
    if (r != null) notify(raeumTitel, raeumText(dienst!), '${raeumTag(r.$1)}:${r.$2}', 'crit', ksnd: sndRaeumung);
  }

  /// Im Dienst am Fluss ohne die Funktion «Pegel und Abfluss» erscheinen auch die Messstationen nicht
  bool get _ohnePegel {
    final d = dienst;
    return d != null && ji(d['inc']) == ji(inc?['id']) && !dSee(d) && !dAn(d, 'pegel');
  }

  Future<bool> _dienstAct(String route, J body, [String? ok]) async => await act('incident/dienst/$route', {'inc': dienst?['g'], ...body}, ok) != null || vorgemerkt;

  /// «Alles in Ordnung»; [person] nur für die Leitung (per Funk bestätigt)
  Future<bool> pkOk([int? person]) async {
    if (person != null) return _dienstAct('kontrolle', {'user_id': person});
    _pkSendet = true;
    _changed();
    final ok = await _dienstAct('kontrolle', {}, 'Danke, alles in Ordnung.');
    _pkSendet = false;
    if (!closed) _changed();
    return ok;
  }

  Future<bool> dienstPosten(bool da, {Object? posten, int? person, Object? frei}) =>
      _dienstAct('posten', {'da': da ? 1 : 0, 'posten': ?posten, 'user_id': ?person, 'frei': ?frei});

  /// Ernstfall auslösen; ohne Netz bleibt er vorgemerkt und die App verlangt das Funkgerät
  Future<bool> ernstfall(String text) async {
    final d = dienst;
    if (d == null) return false;
    if (ernstfallWartet) {
      // schon ausgelöst: der erste gilt mit seiner Zeit und Kennung, nochmals drücken versucht ihn nur gleich nochmals zu senden
      await ausgangSenden();
      if (ernstfallWartet) _ernstfallWarnen();
      return !ernstfallWartet;
    }
    final t = text.trim(), r = await act('incident/dienst/ernstfall', {'inc': d['g'], 'id': geraeteId(), 'text': t.isEmpty ? null : t}, null, true);
    if (r != null) {
      final id = ji(r['id']);
      if (id != null) unawaited(setSel(id)); // die auslösende Person ist im Ernstfall dabei, ihr Posten bleibt über das Band erreichbar
      toast(jb(r['neu']) ? 'Ernstfall ausgelöst: Alle im Dienst sind alarmiert.' : 'Es läuft schon ein Ernstfall. Deine Meldung ist dort erfasst.');
    } else if (!vorgemerkt) {
      toast('Ernstfall NICHT ausgelöst, sofort funken: ${letzterFehler ?? 'Unerwarteter Fehler'}', 'err');
    }
    return r != null;
  }

  Future<bool> ernstfallText(J e, String text) => _dienstAct('text', {'inc': e['g'], 'text': text.trim()}, 'An alle im Dienst gesendet');
  Future<bool> ernstfallFehlalarm(J e) => _dienstAct('fehlalarm', {'inc': e['g']});
  Future<bool> ernstfallKraefte(J e, Set<int> hin, Set<int> zurueck) => _dienstAct('kraefte', {'inc': e['g'], 'hin': hin.toList(), 'zurueck': zurueck.toList()});

  /// Vom Ernstfall zurück an den eigenen Posten; danach zeigt die App wieder den Dienst
  Future<bool> dienstZurueck() async {
    final id = ji(dienst?['inc']);
    selfLeft = true; // keine Meldung «entfernt» zum Ernstfall
    final ok = await _dienstAct('zurueck', {});
    if (!ok) selfLeft = false;
    if (ok && id != null) await setSel(id);
    return ok;
  }

  Future<bool> dienstBetrieb(String zustand, String grund) => _dienstAct('betrieb', {'st': zustand, 'grund': grund.trim().isEmpty ? null : grund.trim()});

  Future<bool> dienstHilfe(String art, int n, int san, String bem) => _dienstAct('hilfe',
      {'id': geraeteId(), 'art': art.trim(), 'n': n.clamp(1, 999), 'san': san.clamp(0, n.clamp(1, 999)), 'bem': bem.trim().isEmpty ? null : bem.trim()}, 'Erfasst');
  Future<bool> dienstHilfeWeg(J h) => _dienstAct('hilfe/weg', {'id': h['id']});
  Future<bool> dienstZaehlung(J z, int start, int ziel, int ab, {bool geklaert = false}) =>
      _dienstAct('zaehlung', {'id': z['id'], 'start': start, 'ziel': ziel, 'ab': ab, 'ok': geklaert ? 1 : 0});

  // ---------- Am Wasser ----------
  /// Messung von Hand, Werte in SI; ohne [posten] zählt sie für den eigenen
  Future<bool> dienstMessung(Map<String, num> werte, {Object? posten}) => _dienstAct('messung', {'id': geraeteId(), 'werte': werte, 'posten': ?posten}, 'Erfasst');

  /// Zählung: [n] kommen dazu oder (negativ) weg. Jede Zeile hat ihre Kennung, damit die Warteschlange nichts verdoppelt.
  Future<bool> dienstZaehlen(String art, int n, {Object? posten}) => n == 0 ? Future.value(true) : _dienstAct('zahl', {'id': geraeteId(), 'art': art, 'n': n, 'posten': ?posten});

  /// Eigene Zahl des Postens samt den Zeilen, die noch auf das Netz warten
  int eigeneZahl(String art) {
    final d = dienst, p = jl(d?['posten']).where((x) => x['id'] == dienstMe?['posten']).firstOrNull;
    return (ji(jm(p?['zahlen'] ?? const {})[zaehlArten[art]?.$1]) ?? 0) +
        ausgang.eintraege.where((e) => e.route == 'incident/dienst/zahl' && e.body['inc'] == d?['g'] && e.body['art'] == art && e.body['posten'] == null).fold(0, (n, e) => n + (ji(e.body['n']) ?? 0));
  }

  /// Leitung: Die Zahl im Wasser ist geklärt, so wie sie steht
  Future<bool> dienstZahlKlaeren(int imWasser) => _dienstAct('zahl/klaeren', {'wasser': imWasser}, 'Geklärt');

  /// «Teilnehmende ans Ufer» auslösen. Das eigene Gerät klingelt nicht: Wer auslöst, weiss es.
  Future<bool> raeumungStart(String grund) async {
    final d = dienst, id = geraeteId();
    if (d == null || grund.trim().isEmpty) return false;
    _ack('${raeumTag(ji(d['inc']) ?? 0)}:$id');
    return await act('incident/dienst/raeumung', {'inc': d['g'], 'id': id, 'grund': grund.trim()}, 'Alle im Dienst sind gemeldet.') != null;
  }

  /// Eigene Zone leer gemeldet? Auch, solange die Meldung noch auf das Netz wartet
  bool get meineLeer {
    final w = ausgang.eintraege.where((e) => e.route == 'incident/dienst/raeumung/leer' && e.body['inc'] == dienst?['g'] && e.body['posten'] == null).lastOrNull;
    return w != null ? w.body['leer'] == 1 : meineRaeumung(dienst)?['leer'] != null;
  }

  Future<bool> raeumungLeer(bool leer, {Object? posten}) => _dienstAct('raeumung/leer', {'leer': leer ? 1 : 0, 'posten': ?posten});

  /// Beenden, nur durch die Leitung; [trotzdem], wenn noch jemand im Wasser oder eine Zone offen ist
  Future<bool> raeumungEnde({bool trotzdem = false}) async {
    final r = raeumungFuer(dienst);
    if (r != null) _ack('${raeumEndeTag(r.$1)}:${r.$2}'); // wer beendet, weiss es
    return await act('incident/dienst/raeumung/ende', {'inc': dienst?['g'], 'ok': trotzdem ? 1 : 0}) != null;
  }

  /// Einstellungen der Leitung; nur die genannten ändern sich
  Future<bool> dienstEinstellungen({List<String>? fkt, J? station, String? einheit, List<List<double>>? gebiet}) =>
      _dienstAct('einstellungen', {'fkt': ?fkt, 'station': ?station, 'einheit': ?einheit, 'gebiet': ?gebiet}, 'Gespeichert');

  Future<List<J>> windstationen(LatLng p) async => jl((await api.call('incident/dienst/windstationen', body: {'lat': p.latitude, 'lon': p.longitude}))['list']);
}
