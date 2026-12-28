// Zustand der Ansicht «Anfahrt»: öffnen und schliessen, Stufe «Ich fahre»/«Ich fahre mit», Sperre am Steuer, Gefahren, Vorlesen,
// Meldung von Gebrauch, Zustellung und «Gesehen». Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse).
// Regeln ohne Oberfläche: anfahrt_regeln.dart, Ansicht: anfahrt.dart.
part of 'store.dart';

/// Eine Gefahr im obersten Block: Notruf, Unwetter oder steigender Pegel
typedef Gefahr = ({String key, String zeichen, String titel, String text, int? sos});

extension IncAnfahrt on IncStore {
  /// Vorgaben der Organisation; null auf einem Server ohne «Anfahrt» oder ohne Einsatz
  J? get anf => inc != null && st?['anf'] is Map ? jm(st!['anf']) : null;

  String? get _anfSys => stOn(this) ? stSysU(this, uid) : null;

  /// Status auf dem Weg («Unterwegs», «Kein Standort», «Ziel unbekannt», am Stützpunkt)
  bool get anfAufWeg => anfUnterwegs.contains(_anfSys);

  /// Knopf und Ansicht möglich: dabei im angezeigten Einsatz und noch nicht am Ziel (ohne Statusmeldungen immer)
  bool get anfDa => anf != null && joined && !otherShown && (_anfSys == null || anfAufWeg);

  bool get anfInGebrauch => (anfOffen == true || auto) && anfDa;
  bool get anfZeigen => anfOffen == true && anfDa && !anfKarte;
  bool get anfSelbst => anfStufe != 'mitfahrt';

  // ---------- Regeln am Steuer ----------
  J? anfLandRegel(String? land) => land == null ? null : jl(anf?['laender']).where((l) => l['land'] == land).firstOrNull;

  /// Land, in dem gefahren wird; unbekannt: das der Organisation
  String get anfLandJetzt => anfLand ?? js(anf?['land']);

  /// Die Wahl der Organisation, im Ausland die strengere der beiden Regeln
  String get anfRegel {
    final org = js(anf?['regel']), l = anfLand != null && anfLand != anf?['land'] ? anfLandRegel(anfLand) : null;
    return l == null ? anfStrenger(org, 'halterung') : anfStrenger(org, js(l['regel']));
  }

  bool get anfNurNavi => jb(anfLandRegel(anfLandJetzt)?['nurnav']);
  bool get anfFaehrt => fahrt.faehrt(DateTime.now());
  /// Vorgaben zum Fahrzeugdisplay; null ohne das Modul oder auf einem älteren Server
  AutoVorgaben? get autoVorgaben => autoOn ? AutoVorgaben.aus(anf?['fahrzeugdisplay']) : null;

  /// Regel auf dem Fahrzeugdisplay: die strengste aus dessen Einstellung, der am Handy und der des Landes
  String get autoRegel => switch (autoVorgaben?.bedienung) { null || 'wie_handy' => anfRegel, final b => anfStrenger(anfRegel, b) };
  AnfSperre get autoGesperrt => anfSperre(selbst: anfSelbst, regel: autoRegel, nurNavigation: anfNurNavi, faehrt: anfFaehrt);

  /// Name einer Person auf dem Fahrzeugdisplay und beim Vorlesen im Auto; ohne Namen nur die Funktion
  String autoName(Object? name, [Object? person]) {
    if (!auto || (autoVorgaben?.namen ?? true)) return js(name);
    final p = ji(person) == null ? null : participants.where((p) => ji(p['user_id']) == ji(person)).firstOrNull;
    return tr(p == null || leadMode(js(p['mode'])) ? 'Einsatzleitung' : 'Einsatzkraft');
  }

  AnfSperre get anfGesperrt => anfSperre(selbst: anfSelbst, regel: anfRegel, nurNavigation: anfNurNavi, faehrt: anfFaehrt);
  String get anfHinweisText => js(anf?['hinweis']).isEmpty ? anfHinweis : js(anf!['hinweis']);
  bool anfKnopf(String k) => anf?['knoepfe'] is! List || (anf!['knoepfe'] as List).contains(k);

  // ---------- Öffnen, schliessen, Stufe ----------
  Future<void> anfStart() async {
    anfTon = _sp?.getBool('anf_ton') ?? true;
    anfGeteilt = _sp?.getBool('anf_geteilt') ?? true;
    geteiltDa = await geteiltMoeglich();
    try {
      _laender = Laender.ausJson(await rootBundle.loadString('assets/laender.json'));
    } catch (e) {
      debugPrint('Länder: $e');
    }
  }

  String get _anfSchluessel => 'anf_${acc.id}';

  void _anfWechsel() {
    _anfInc = null;
    _zuOffen.clear();
    _zuD.clear();
    _zuS.clear();
  }

  /// Stand zum Einsatz laden: nach einem Neustart der App geht es weiter wie vorher
  void _anfLaden(int? id) {
    _anfInc = id;
    anfOffen = null;
    anfStufe = null;
    anfKarte = false;
    gefahrOk.clear();
    _gefahrBekannt = null;
    _anfMeldung = '';
    _anfGemeldet = 0;
    if (id == null || demo) return;
    try {
      final j = jm(jsonDecode(_sp?.getString(_anfSchluessel) ?? '{}'));
      if (ji(j['inc']) != id) return;
      anfOffen = j['offen'] is bool ? j['offen'] as bool : null;
      anfStufe = j['stufe'] as String?;
      gefahrOk.addAll((j['gefahr'] as List? ?? const []).map((x) => '$x'));
    } catch (_) {}
  }

  void _anfMerken() {
    if (_anfInc == null || demo) return;
    _sp?.setString(_anfSchluessel, jsonEncode({'inc': _anfInc, 'offen': anfOffen, 'stufe': anfStufe, 'gefahr': gefahrOk.toList()}));
  }

  /// Nach jedem Stand vom Server: von selbst öffnen, bei der Ankunft schliessen, Gebrauch und Zustellung melden
  void _anfPruefen() {
    unawaited(LiveAnzeige.pruefen(this));
    final id = ji(inc?['id']);
    if (id != _anfInc) {
      final war = anfOffen == true;
      _anfLaden(id);
      if (war && id == null) unawaited(Vorleser.i.stopp());
    }
    if (anf == null) {
      _anfVorgabe();
      return;
    }
    if (anfOffen == null && anfAufWeg && anfDa) {
      final p = js(me?['anfahrt']);
      if (p == 'ein' || (p != 'aus' && jb(anf!['auto']))) anfOeffnen();
    }
    if (anfOffen == true && !anfDa && !otherShown) {
      final da = joined;
      _anfSchliessen();
      if (da) toast('Du bist angekommen. Die Ansicht «Anfahrt» ist geschlossen.', 'info');
    }
    _gefahrNeu();
    _zuEmpfangen();
    _anfVorgabe();
    _autoAuftraege();
    unawaited(_anfPuls());
  }

  void anfOeffnen() {
    anfOffen = true;
    anfKarte = false;
    _gefahrBekannt = {for (final g in gefahren) g.key}; // was beim Öffnen dasteht, wird nicht vorgelesen
    _anfMerken();
    unawaited(_anfPuls());
    _changed();
  }

  void _anfSchliessen() {
    anfOffen = false;
    anfKarte = false;
    unawaited(Vorleser.i.stopp());
    _anfMerken();
  }

  /// Weggetippt: für diesen Einsatz ohne «Anfahrt», bis man sie über den Knopf wieder öffnet
  void anfSchliessen() {
    _anfSchliessen();
    unawaited(_anfPuls());
    _changed();
  }

  /// Kurz auf die Karte: Die Ansicht bleibt in Gebrauch
  void anfZurKarte(bool karte) {
    anfKarte = karte;
    _changed();
  }

  void anfStufeSetzen(String s) {
    anfStufe = s;
    if (s == 'mitfahrt') unawaited(Vorleser.i.stopp());
    _anfMerken();
    unawaited(_anfPuls());
    _anfVorgabe();
    _changed();
  }

  void setAnfTon(bool v) {
    anfTon = v;
    _sp?.setBool('anf_ton', v);
    if (!v) unawaited(Vorleser.i.stopp());
    _changed();
  }

  void setAnfGeteilt(bool v) {
    anfGeteilt = v;
    _sp?.setBool('anf_geteilt', v);
    _changed();
  }

  /// Gebrauch und Stufe melden: bei jeder Änderung und solange in Gebrauch jede Minute, auch mit dem Navi im Vordergrund
  Future<void> _anfPuls() async {
    if (anf == null) return;
    final an = anfInGebrauch, m = an ? (anfSelbst ? 'selbst' : 'mitfahrt') : '', t = DateTime.now().millisecondsSinceEpoch;
    if (m == _anfMeldung && (!an || t - _anfGemeldet < 60000)) return;
    _anfMeldung = m;
    _anfGemeldet = t;
    try {
      // ack: Android bestätigt den Empfang immer, unter iOS weckt das System die App im Hintergrund nicht jedes Mal
      await api.call('incident/anfahrt', body: {'on': an ? 1 : 0, 'stufe': an ? m : null, 'ack': Platform.isAndroid ? 1 : 0});
    } catch (e) {
      if (voruebergehend(e) && _anfMeldung == m) _anfMeldung = '?'; // beim nächsten Stand nochmals
    }
  }

  /// Stand der eigenen Aufträge für gesprochene Antworten aus Android Auto (auto/unterhaltung.dart)
  void _autoAuftraege() {
    if (demo || !Platform.isAndroid || autoVorgaben == null || !joined) return;
    final m = {
      for (final a in tasks.where((a) => jb(a['mine'])))
        ?Ids.guid(a['id']): a['st'] == 'open' ? 'offen' : (a['st'] == 'taken' && ji(jm(a['taken_by'])['id']) == uid ? 'mein' : 'weg'),
    }, t = jsonEncode(m);
    if (t == _autoAuftraegeText) return;
    _autoAuftraegeText = t;
    unawaited(AutoAuftraege.merken(acc.id, m).catchError((_) {}));
  }

  /// Vorgaben für die Knöpfe in Meldungen und die Zustellung aus dem Hintergrund merken (note_aktion.dart)
  void _anfVorgabe() {
    if (demo) return;
    final a = anf;
    if (a == null && inc != null) return; // Server ohne «Anfahrt» oder noch nicht geladen
    // am Steuer unter einer strengeren Regel keine Knöpfe in Meldungen
    final zu = anfInGebrauch && anfSelbst && (anfRegel != 'halterung' || anfNurNavi), v = autoVorgaben;
    final k = a == null ? '' : NoteVorgabe(knoepfe: zu ? const [] : ['uebernehmen', ...(a['knoepfe'] as List? ?? const []).map((x) => '$x')], zugestellt: jb(a['d']), auto: v).text;
    if (k == _anfKnoepfe) return;
    _anfKnoepfe = k;
    unawaited(NoteVorgabe.merken(acc.id, k).then((_) => knoepfeAnmelden()).catchError((_) {}));
  }

  // ---------- Fahrt und Land ----------
  void _anfOrt(Position p) {
    final q = LatLng(p.latitude, p.longitude);
    fahrt.ort(q, p.speed, DateTime.now());
    if (!anfInGebrauch || _laender == null || (_anfLandBei != null && geoDist(_anfLandBei!, q) < 500)) return;
    _anfLandBei = q;
    final l = _laender!.an(q);
    if (l != null) anfLand = l; // knapp ausserhalb der Grenzen (See, vereinfachte Linie) gilt das zuletzt erkannte Land
  }

  // ---------- Auftrag und Ziel ----------
  /// Eigene laufende Aufträge: übernommene voran, dann offene; was jemand anders übernommen hat, zuletzt
  List<J> get anfAuftraege {
    int r(J a) => a['st'] == 'open' ? 1 : (ji(jm(a['taken_by'])['id']) == uid ? 0 : 2);
    return tasks.where((a) => jb(a['mine']) && taskRuns(a)).toList()
      ..sort((a, b) => r(a) != r(b) ? r(a) - r(b) : (ji(a['nr']) ?? 0) - (ji(b['nr']) ?? 0));
  }

  ({LatLng? p, String name, num? eta})? get anfZiel {
    final x = stOf(this, uid), t = x?['tgt'] is Map ? jm(x!['tgt']) : null;
    if (t != null) return (p: llOf(t), name: js(t['name']), eta: jn(x!['eta']));
    final a = anfAuftraege.where((a) => a['st'] == 'taken').firstOrNull, z = a == null ? null : taskZiel(this, a);
    if (z != null) return (p: z.p, name: z.name, eta: jn(x?['eta']));
    if (llOf(ort) case final o?) return (p: o, name: 'Einsatzort', eta: jn(x?['eta']));
    final i = llOf(inc);
    return i == null ? null : (p: i, name: '{LS}', eta: jn(x?['eta']));
  }

  // ---------- Gefahr ----------
  List<Gefahr> get gefahren => [
        // Rückzugsalarm zuoberst; wer unterwegs ist, bestätigt nur den Empfang
        if (rzOffen && jb(rzIch!['way']))
          (key: rzTag(ji(rz!['id'])!), zeichen: '⚠', titel: tr(rzArtName[rz!['art']] ?? ''), text: '${rzText(rz!)} ${tr(rzAnfahrtHinweis)}', sos: null),
        for (final x in sosList(this))
          if (!jb(x['mine']))
            (key: 'x:${ji(x['id'])}', zeichen: '🆘', titel: tr('Notruf von ${js(x['name'])}'), text: sosDist(this, x).isEmpty ? '' : tr('${sosDist(this, x)} entfernt'), sos: ji(x['id'])),
        for (final w in mtInc)
          (
            key: 'mt:${js(w['id']).isNotEmpty ? js(w['id']) : '${js(w['type'])}:${js(w['area'])}'}:${js(w['lvl'])}',
            zeichen: '⚠',
            titel: tr('${mtName(this, w)} Stufe ${ji(w['lvl']) ?? 2}'),
            text: [mtWhen(w), js(w['area'])].where((x) => x.isNotEmpty).join(' · '),
            sos: null
          ),
        for (final w in jl(hyRise(this)?['warn'])) (key: 'hy:${js(w['t'])}:${js(w['at'])}', zeichen: '🌊', titel: tr(js(w['t'])), text: tr(js(w['b'])), sos: null),
      ];

  bool gefahrQuittiert(Gefahr g) => g.sos != null ? _acked.contains(g.key) : gefahrOk.contains(g.key);
  List<Gefahr> get gefahrenOffen => gefahren.where((g) => !gefahrQuittiert(g)).toList();

  /// «Verstanden»: Ein Notruf wird beim Server quittiert, die übrigen auf dem Gerät
  Future<void> gefahrVerstanden(Gefahr g) async {
    HapticFeedback.mediumImpact();
    if (g.key.startsWith('$rzArt:')) {
      await rzAntwort(rzGesehen);
    } else if (g.sos != null) {
      await sosAck(g.sos);
    } else {
      gefahrOk.add(g.key);
      _anfMerken();
    }
    _changed();
  }

  /// Neue Unwetterwarnungen vorlesen; Notruf und Pegel melden sich über notify
  void _gefahrNeu() {
    if (!anfInGebrauch) return;
    final l = gefahren, bekannt = _gefahrBekannt;
    if (bekannt != null) {
      for (final g in l.where((g) => g.key.startsWith('mt:') && !bekannt.contains(g.key))) {
        anfVorlesen('${g.titel}. ${g.text}', rang: vorUnwetter);
      }
    }
    _gefahrBekannt = {for (final g in l) g.key};
  }

  // ---------- Vorlesen ----------
  /// Neues vorlesen, solange man selbst fährt; vorgelesen gilt als gesehen
  /// rang: Eine Gefahr unterbricht, alles andere wartet (auto/hinweise.dart)
  void anfVorlesen(String text, {(String, int)? bezug, int rang = 0}) {
    if (!anfInGebrauch || !anfSelbst || !(auto ? AutoEinstellungen.i.vorlesen || rang > 0 : anfTon)) return;
    if (bezug?.$1 == zuAuftrag && anfKarte) anfKarte = false; // neuer Auftrag: zurück zur Ansicht
    unawaited(anfLies(text, bezug: bezug, rang: rang));
  }

  Future<bool> anfLies(String text, {(String, int)? bezug, int rang = 0}) async {
    final ok = await vorlesenNachRang(text, rang);
    if (ok && bezug != null) gesehen(bezug.$1, bezug.$2, vorgelesen: true);
    return ok;
  }

  /// Auftrag als Text zum Vorlesen: Titel, Ort und Frist, über den Knopf auch die Bemerkung
  String anfAuftragText(J a, {bool neu = false}) {
    final ort = a['meet'] is Map && js(jm(a['meet'])['name']).isNotEmpty ? js(jm(a['meet'])['name']) : taskPlaceTxt(this, a), bis = jn(a['ready']);
    return [
      tr('${neu ? 'Neuer Auftrag' : 'Auftrag'} ${js(a['code'])}'),
      js(a['title']),
      if (!neu) js(a['note']),
      tr(ort).replaceAll('·', ','),
      if (bis != null) tr('Bereit bis ${fmtHM(bis)}'),
    ].where((x) => x.trim().isNotEmpty).join('. ');
  }

  // ---------- Zugestellt und gesehen ----------
  /// Eigene laufende Aufträge und Nachrichten an mich gelten beim Empfang als zugestellt
  void _zuEmpfangen() {
    if (!joined || otherShown) return;
    if (jb(anf?['d'])) {
      for (final m in msgs.skip(msgs.length > 50 ? msgs.length - 50 : 0)) {
        if (ji(m['from_user']) != uid && msgForMe(m)) _zu(zuNachricht, ji(m['id']));
      }
      for (final a in tasks) {
        if (jb(a['mine']) && taskRuns(a)) _zu(zuAuftrag, ji(a['id']));
      }
    }
    if (_zuOffen.isNotEmpty) _zuPlanen(const Duration(milliseconds: 200));
  }

  void _zu(String art, int? id) {
    if (id == null || !_zuD.add('$art:$id')) return;
    (_zuOffen['$art:$id'] ??= ZuEintrag(art, id)).zugestellt = serverzeit(DateTime.now(), wtSkew);
  }

  /// Ein Auftrag oder eine Nachricht stand auf dem Bildschirm oder wurde vorgelesen
  void gesehen(String art, int? id, {bool vorgelesen = false}) {
    if (id == null || !jb(anf?['s']) || !joined || otherShown || !(_visible || vorgelesen) || !_zuS.add('$art:$id')) return;
    (_zuOffen['$art:$id'] ??= ZuEintrag(art, id)).gesehen = serverzeit(DateTime.now(), wtSkew);
    _zuPlanen(const Duration(seconds: 1));
  }

  void _zuPlanen(Duration d) {
    if (_zuUhr?.isActive != true) _zuUhr = Timer(d, _zuSenden);
  }

  Future<void> _zuSenden() async {
    if (_zuLaeuft || _zuOffen.isEmpty || closed) return;
    _zuLaeuft = true;
    final l = Map.of(_zuOffen), e = Ids.guid(inc?['id']), i = _anfInc;
    _zuOffen.clear();
    final ok = await zustellungMelden(api, l.values.toList(), einsatz: e);
    _zuLaeuft = false;
    if (closed || ok || i != _anfInc) return;
    // kein Netz: beim nächsten Stand nochmals
    l.forEach((k, v) {
      final n = _zuOffen[k];
      if (n == null) {
        _zuOffen[k] = v;
      } else {
        n.zugestellt ??= v.zugestellt;
        n.gesehen ??= v.gesehen;
      }
    });
  }

  // ---------- Antworten ----------
  Future<bool> _anfAct(String route, J body, [String? ok]) async => await act(route, body, ok) != null || vorgemerkt;

  Future<bool> anfUebernehmen(J a) => _anfAct('incident/task/status', {'id': a['id'], 'action': 'uebernehmen'}, 'Auftrag übernommen.');
  Future<bool> anfKannNicht(J a) => _anfAct('incident/task/status', {'id': a['id'], 'action': 'zurueck'}, '«Kann nicht» gemeldet.');

  /// «Erledigt» mit einem Tipp: ohne Ergebnis, ein Abschnitt gilt dadurch nie als abgesucht
  /// ergebnis: wählbar auf dem Fahrzeugdisplay (taskResName in tasks.dart)
  Future<bool> anfErledigt(J a, {String ergebnis = 'keins'}) =>
      _anfAct('incident/task/status', {'id': a['id'], 'action': 'erledigen', 'result': ergebnis, if (a['place'] == 'abschnitt') 'sweep': 0}, '«Erledigt» gemeldet.');

  bool get anfDarfSchreiben => joined && jb(st?['can_message']);

  /// Nachricht an die Einsatzleitung, mit Bezug zum Auftrag; gesprochen kennzeichnet erkannten Text
  Future<bool> anfNachricht(String text, {int? auftrag, bool gesprochen = false}) =>
      _anfAct('incident/message', {'text': text, 'to': const <int>[], 'lead': 1, 'task_id': ?auftrag, if (gesprochen) 'spoken': 1}, 'Nachricht gesendet.');

  Future<bool> anfVerspaetung(int minuten) => _anfAct('incident/status', {'delay_min': minuten}, 'Verspätung gemeldet: +$minuten min');

  /// Vorgemerkte Antworten und Nachrichten tragen die Kennungen des Servers: Nach einem Neustart sind die Zahlen der App nicht mehr
  /// auflösbar, und der angezeigte Einsatz kann ein anderer sein.
  J _pinnen(String art, J body) {
    if (!api.neu || (art != 'auftrag' && art != 'nachricht' && art != rzArt && art != tmArt)) return body;
    return {
      ...body,
      if (art == 'auftrag' || art == rzArt) 'id': Ids.guid(body['id']) ?? body['id'],
      if (body['task_id'] != null) 'task_id': Ids.guid(body['task_id']),
      if (body['to'] is List) 'to': [for (final x in body['to'] as List) Ids.guid(x) ?? x],
      'inc': ?Ids.guid(inc?['id']),
    };
  }

  /// Bezug einer Meldung des Geräts für ihre Knöpfe
  NoteBezug? _noteBezug(String key, (String, int)? b, String text) {
    final e = Ids.guid(inc?['id']), id = Ids.guid(b?.$2);
    return demo || b == null || e == null || id == null ? null : NoteBezug(e, b.$1, id, offen: key == 'a:${b.$2}', text: b.$1 == zuNachricht ? text : '', von: b.$1 == zuNachricht ? js(msgs.where((m) => ji(m['id']) == b.$2).firstOrNull?['from_name']) : '');
  }
}
