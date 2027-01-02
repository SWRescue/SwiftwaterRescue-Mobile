// Zustand der nativen Einsatz-App: Alarme, Hinweise und Notruf (Issue #90, #226, #240). Teil von store.dart (Extension auf IncStore; Felder und Overrides bleiben in der Klasse).
part of 'store.dart';

extension IncAlarm on IncStore {
  // ---------- Alarme und Hinweise ----------
  /// Alarmstufe (Issue #90): crit Vollbild mit Dauerton, high Vollbild mit einmaligem Ton, normal Hinweis mit Ton, low still, none nichts.
  /// Issue #226: Alarm eines Einsatzes (i:) und Testalarm (t:) immer als Vollbild mit den Einrückoptionen, auch bei normal, low und none;
  /// Ton und Meldung des Geräts folgen weiter der Stufe (_showAlarm).
  /// Ansicht «Anfahrt»: Neues wird dort vorgelesen ([vor], sonst Titel und Text), [bezug] ist der Auftrag oder die Nachricht dazu.
  void notify(String t, String b, String key, String lvl, {int? kind, String? ksnd, String? vor, (String, int)? bezug}) {
    final rang = vorRang(key);
    final ia = RegExp(r'^[it]:').hasMatch(key);
    if (lvl == 'none' && !ia) return;
    if (_acked.contains(key)) return;
    if (ia || lvl == 'crit' || lvl == 'high') {
      if (alarm?.key == key || alarmQ.any((q) => q.key == key)) return;
      _einreihen(AlarmItem(t, b, key, lvl, kind, ksnd));
      _showAlarm();
      if (!ia) anfVorlesen(vor ?? '${tr(t)}. ${tr(b)}', bezug: bezug, rang: rang);
      return;
    }
    _ack(key);
    toasts.add(Toast(b, 'info', t));
    if (lvl != 'low') {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.mediumImpact();
    }
    if (!_visible) showNote(acc.id, key, demo ? 'DEMO – $t' : t, b, lvl, sub: acc.label, bezug: _noteBezug(key, bezug, b));
    anfVorlesen(vor ?? '${tr(t)}. ${tr(b)}', bezug: bezug, rang: rang);
  }

  /// Dringenderes vor weniger Dringendes, sonst nach Eintreffen. Was den offenen Alarm übertrifft, etwa ein Notruf, kommt sofort; der
  /// verdrängte erscheint danach wieder, vor den gleich dringenden.
  void _einreihen(AlarmItem n) {
    void vor(AlarmItem x, bool Function(AlarmItem) stelle) {
      final i = alarmQ.indexWhere(stelle);
      i < 0 ? alarmQ.add(x) : alarmQ.insert(i, x);
    }

    vor(n, (q) => q.rang < n.rang);
    final a = alarm;
    if (a == null || n.rang <= a.rang) return;
    vor(a, (q) => q.rang <= a.rang);
    alarm = null;
    alarmFehler = null;
  }

  /// Erledigte Meldungen aus der Warteschlange nehmen. Verdrängte stehen noch als Meldung des Geräts da und werden geschlossen.
  void _ausReihe(bool Function(String key) weg) {
    for (final q in alarmQ.where((q) => q.gezeigt && weg(q.key)).toList()) {
      _ack(q.key);
      unawaited(cancelNote(acc.id, noteSchluessel(q.key)).then((_) => _weiterklingeln()));
    }
    alarmQ.removeWhere((q) => weg(q.key));
  }

  /// Ein geschlossener Alarm nimmt den Weckton mit: Der kritische im Vollbild beginnt ihn von Neuem
  Future<void> _weiterklingeln() async {
    final a = alarm;
    if (a != null && a.lvl == 'crit' && !closed) await _geraetemeldung(a);
  }

  Future<void> _geraetemeldung(AlarmItem a) =>
      showNote(acc.id, noteSchluessel(a.key), demo ? 'DEMO – ${a.title}' : a.title, a.body, a.lvl, sub: acc.label, kind: a.kind, ksnd: a.ksnd, bezug: _alarmBezug(a.key));

  void _showAlarm() {
    if (alarm != null || alarmQ.isEmpty) return;
    alarm = alarmQ.removeAt(0);
    final a = alarm!..gezeigt = true;
    // Meldung des Geräts mit Weckton (kritisch) bzw. Alarmton; dieselbe Kennung wie die Überwachung, also nie doppelt.
    // Tiefere Stufen (Issue #226) wie bisher ihre Hinweise: normal sichtbar mit kurzem Ton, sonst Meldung; low nur still als Meldung; none nur das Vollbild
    final up = a.lvl == 'crit' || a.lvl == 'high';
    markTag(acc.id, a.key);
    if (!up && a.lvl == 'normal' && _visible) {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.mediumImpact();
    } else if (up || (a.lvl != 'none' && !_visible)) {
      _geraetemeldung(a);
    }
    if (a.lvl == 'crit' && Platform.isIOS) HapticFeedback.heavyImpact();
    _changed();
  }

  /// Bezug für die Knöpfe «Annehmen», «Komme später» und «Komme nicht» bzw. «Alles in Ordnung». Ein Ernstfall des Sicherungsdienstes
  /// erhält keine: Man nimmt dort zusätzlich teil, das verlangt den Blick in die App.
  NoteBezug? _alarmBezug(String key) {
    if (demo || !api.neu) return null;
    final id = int.tryParse(RegExp(r'^i:(\d+)$').firstMatch(key)?.group(1) ?? '');
    if (id != null) {
      final g = Ids.guid(id);
      return g == null || myInc != null || incOf(id)?['dienst'] != null ? null : NoteBezug(g, alArt, g);
    }
    final e = Ids.guid(inc?['id']);
    return RegExp(r'^d:\d+$').hasMatch(key) && e != null ? NoteBezug(e, tmArt, e) : null;
  }

  /// Alarm quittiert: Weckton aus, Meldung schliessen, nächsten zeigen
  Future<void> ackAlarm() async {
    final a = alarm;
    if (a == null) return;
    final sid = int.tryParse(RegExp(r'^x:(\d+)$').firstMatch(a.key)?.group(1) ?? '');
    if (sid != null) unawaited(act('incident/sos/ack', {'id': sid})); // Notruf (Issue #240) quittieren, im Funkloch vorgemerkt
    if (istPk(a.key)) unawaited(pkOk()); // Postenkontrolle: Quittieren = «Alles in Ordnung», im Funkloch vorgemerkt
    if (RegExp(r'^d:\d+$').hasMatch(a.key)) unawaited(dmOk()); // Totmann (Issue #242): Quittieren der Rückfrage = «Alles in Ordnung»
    _ack(a.key);
    alarm = null;
    alarmFehler = null;
    await cancelNote(acc.id, noteSchluessel(a.key));
    await _tonAus();
    await _weiterklingeln(); // inzwischen kam Neues, etwa ein Notruf
    _showAlarm();
    _changed();
  }

  /// Einen bestimmten Alarm quittieren, auch wenn er in der Warteschlange hinter einem anderen steht (Fahrzeugdisplay)
  Future<void> alarmQuittieren(AlarmItem a) async {
    final vorne = alarm;
    if (vorne?.key != a.key) {
      if (!alarmQ.any((q) => q.key == a.key)) return;
      alarmQ.removeWhere((q) => q.key == a.key);
      if (vorne != null) alarmQ.insert(0, vorne);
      alarm = a;
    }
    await ackAlarm();
  }

  /// Alarm eines Einsatzes im Vollbild oder dahinter, wenn ihn Dringenderes verdrängt hat
  AlarmItem? get _einsatzAlarm => [?alarm, ...alarmQ].where((q) => q.gezeigt && q.key.startsWith('i:')).firstOrNull;

  void _ack(String k) {
    _acked.add(k);
    markTag(acc.id, k);
    final l = _acked.toList();
    _sp?.setStringList('ack_${acc.id}', l.length > 300 ? l.sublist(l.length - 300) : l);
  }

  /// Fahrzeuge (Issue #177): im Einsatz mit Fahrzeugen einmal um Bluetooth bitten (Android 12+: «Geräte in der Nähe»), damit die App die Beacons sieht
  static bool _btAsked = false;
  void _askBt(J nx) {
    final v = nx['veh'];
    if (_btAsked || nx['incident'] is! Map || v is! Map || jl(v['list']).isEmpty) return;
    final m = nx['me'];
    if (m is! Map || m['left_at'] != null || m['mode'] == 'declined') return;
    _btAsked = true;
    requestBluetooth();
  }

  /// «Fahrzeuge jetzt scannen»: sofort nach Beacons suchen und melden. Im Einsatz mit geteiltem Standort sofort mit einer Standortmeldung,
  /// sonst über beacon/report (manual, ohne Person; nur wenn die Verwaltung Meldungen ausserhalb von Einsätzen erlaubt).
  /// Ergebnis: gefundene Fahrzeuge ([{id, rssi, name}]) und Text zum Stand der Meldung.
  Future<({List<J> found, String msg, bool ok})> scanVehicles() async {
    if (demo) return (found: <J>[], msg: 'Im Demo-Modus gibt es keine Beacons.', ok: false);
    final bt = await requestBluetooth();
    if (bt != 2) {
      return (
        found: <J>[],
        msg: switch (bt) {
          3 => 'iOS findet Beacons nur mit dem genauen Standort (Einstellungen → Swiftwater Rescue → Standort → «Genauer Standort»).',
          1 => Platform.isIOS ? 'Die App darf den Standort nicht nutzen, ohne ihn sieht iOS keine Beacons.' : 'Die App darf Bluetooth nicht nutzen («Geräte in der Nähe» erlauben).',
          _ => 'Bluetooth ist aus.',
        },
        ok: false
      );
    }
    final found = await Beacons.scanNow(acc);
    if (!found.any((b) => b['id'] != null)) return (found: found, msg: 'Kein Fahrzeug in der Nähe gefunden.', ok: true);
    if (sharing && manualPos == null && _lastPos != null) {
      await _sendPos(_lastPos!);
      return (found: found, msg: 'Mit deinem Standort im Einsatz gemeldet.', ok: true);
    }
    try {
      final n = await Beacons.reportNow(acc, found);
      return (found: found, msg: n > 0 ? 'Standort gemeldet (ohne deinen Namen).' : 'Nicht gemeldet: Es gibt schon eine neuere Sichtung.', ok: true);
    } catch (e) {
      return (found: found, msg: 'Nicht gemeldet: ${e is ApiError ? e.message : '$e'.replaceFirst('Exception: ', '')}', ok: false);
    }
  }

  // ---------- Notruf (SOS, Issue #240) ----------

  /// laufende Notrufe: neue an mich als kritischer Alarm `x:<id>` (Vollbild), Kamera auf die Person, Ton in der Konferenz; beendete schliessen den Alarm
  void _sosPoll(J nx) {
    final l = nx['incident'] is Map && nx['sos'] is List ? jl(nx['sos']) : <J>[], ids = l.map((x) => ji(x['id'])!).toSet(), first = _sosKnown == null;
    final known = _sosKnown ?? <int>{};
    for (final x in l) {
      final id = ji(x['id'])!;
      if (!known.contains(id) && !jb(x['mine'])) {
        if (!first) {
          events.add('sos:$id');
          if (jb(jm(nx['sos_cfg'] ?? {})['conf'])) unawaited(vx.sosTone());
        }
      }
      if (jb(x['to_me']) && x['ack_by'] == null) {
        notify('SOS', '${js(x['name'])} braucht Hilfe (Notruf)', 'x:$id', 'crit', vor: 'SOS. ${tr('${autoName(x['name'], x['user_id'])} braucht Hilfe (Notruf)')}');
      }
    }
    for (final id in known.difference(ids)) {
      final k = 'x:$id';
      _ausReihe((q) => q == k);
      if (alarm?.key == k) {
        _ack(k);
        alarm = null;
        unawaited(cancelNote(acc.id, k).then((_) => _tonAus()));
        _showAlarm();
        toast('Notruf beendet', 'info');
      }
    }
    _sosKnown = ids;
  }

  Future<void> sosSend() async {
    final p = selfAt;
    final r = await act('incident/sos', {'on': 1, if (p != null) 'lat': p.latitude, if (p != null) 'lon': p.longitude});
    if (r != null) toast('Notruf gesendet', 'ok');
  }

  Future<void> sosEnd(int? id) async => act('incident/sos', {'on': 0, 'id': ?id}, 'Notruf beendet');

  Future<void> sosAck(int? id) async {
    final k = 'x:$id';
    if (alarm?.key == k) return ackAlarm();
    _ack(k);
    _ausReihe((q) => q == k);
    await act('incident/sos/ack', {'id': id});
  }

  /// Vorgemerkten Notruf zurücknehmen, bevor er hinausging (die Person hat sich anders entschieden)
  Future<void> sosVerwerfen() async {
    await ausgang.streichen((e) => e.notruf);
    await _ausgangStand();
    toast('Notruf zurückgenommen', 'info');
  }

  // ---------- Totmann (Issue #242) ----------

  /// eigene Rückfrage beantworten («OK – alles in Ordnung»)
  Future<bool> dmOk() async {
    if (await act('incident/dman/ok', const {}, 'Danke, alles in Ordnung.', true) != null) return true;
    if (vorgemerkt) {
      // Bis das Netz zurück ist, sieht die Einsatzleitung die Antwort nicht
      toast('Kein Netz: Die Antwort wird gesendet, sobald die Verbindung zurück ist. Melde dich über Funk.', 'info');
      return true;
    }
    toast('Antwort fehlgeschlagen: ${letzterFehler ?? ''} – bitte über Funk melden!', 'err');
    return false;
  }

  /// Einsatzleitung: Kontakt hergestellt
  Future<void> dmEnd(int? id) async => act('incident/dman/end', {'id': id}, 'Totmann-Meldung beendet');

  /// erledigte eigene Rückfragen (bewegt, OK auf einem anderen Gerät, Notruf) schliessen das Alarm-Vollbild
  void _dmPoll(J nx) {
    final d = nx['dman'] is Map ? jm(nx['dman']) : null, open = jl(d?['list']).where((x) => jb(x['mine'])).map((x) => 'd:${ji(x['id'])}').toSet();
    bool gone(String k) => RegExp(r'^d:\d+$').hasMatch(k) && !open.contains(k);
    _ausReihe(gone);
    final a = alarm;
    if (a != null && gone(a.key)) {
      _ack(a.key);
      alarm = null;
      unawaited(cancelNote(acc.id, a.key).then((_) => _tonAus()));
      _showAlarm();
    }
    dmMotion = d != null && jb(d['watch']) && jb(d['motion']);
    Motion.want(dmMotion);
  }

  void toast(String text, [String kind = 'ok']) => toasts.add(Toast(text, kind));

  /// neu zeichnen (z. B. Einsatzkonzepte, Issue #260: Vorschau und Auswahl in cc.dart)
  void ping() => _changed();
  void fail(Object e) => toasts.add(Toast(e is ApiError ? e.message : 'Unerwarteter Fehler', 'err')); // keine rohen Fehlertexte (Pfade, Adressen)

  /// Aktion ausführen: Fehler als Hinweis, danach neu laden. Rückgabe: Antwort oder null bei Fehler.
  /// Funkloch: Annehmen, Status, Notruf und Quittieren werden bei einem vorübergehenden Fehler vorgemerkt und gehen
  /// hinaus, sobald wieder Netz da ist (ausgangSenden); [vorgemerkt] sagt dem Aufrufer, dass null hier «wartet» heisst.
  /// still: Fehler nicht als Hinweis zeigen (der Aufrufer zeigt ihn selbst, z. B. das Alarm-Vollbild), nur in [letzterFehler].
  Future<J?> act(String route, [J? body, String? ok, bool still = false]) async {
    vorgemerkt = false;
    letzterFehler = null;
    final t = DateTime.now();
    try {
      final r = await api.call(route, body: body ?? {});
      if (ok != null) toast(ok);
      await poll();
      return r;
    } catch (e) {
      final art = demo || !voruebergehend(e) ? null : ausgangArt(route, body);
      if (art == null) {
        letzterFehler = e is ApiError ? e.message : 'Unerwarteter Fehler';
        if (e is ApiError && voraussetzungFehlt(e.code)) unawaited(voraussetzungenLaden()); // die gezeigten Sperren sind veraltet
        if (!still) fail(e);
        await poll();
        return null;
      }
      await ausgang.vormerken(AusgangEintrag(art.$1, route, ausgangBody(route, _pinnen(art.$1, body ?? {}), t, wtSkew), t.millisecondsSinceEpoch, art.$2));
      vorgemerkt = true;
      await _ausgangStand();
      if (art.$1 == 'ernstfall') {
        _ernstfallWarnen();
      } else if (art.$1 == 'sos') {
        _sosWarnen();
      } else if (!still) {
        toast('Kein Netz: wird gesendet, sobald die Verbindung zurück ist.', 'info');
      }
      return null;
    }
  }

  /// Vorgemerkte Aktionen senden (bei jedem Polling, auch ohne Stand). Ein noch nicht gesendeter Notruf meldet sich mit Ton und Vibration.
  Future<void> ausgangSenden() async {
    if (demo) return;
    if (api.neu) unawaited(noteAusgangSenden(acc).then((l) => [for (final m in l) toast(m, 'err')], onError: (_) => const <void>[])); // Antworten über Knöpfe in Meldungen
    await ausgang.laden();
    if (ausgang.anzahl == 0) {
      if (sosWartet || ausgangN != 0) await _ausgangStand();
      return;
    }
    if ((ausgang.notrufWartet || ernstfallWartet) && _visible) _sosWarnen(still: true);
    final r = await ausgang.abarbeiten((e) => api.call(e.route, body: e.body).then((_) {}));
    for (final e in r.gesendet) {
      if (e.notruf && e.body['on'] == 1) toast('Notruf gesendet', 'ok');
      if (e.art == 'ernstfall') toast('Ernstfall gesendet', 'ok');
      if (e.art == rzArt) unawaited(RzMerker.erledigt(acc.id, '${e.body['id']}', '${e.body['answer']}'));
      if (e.art == 'join') {
        alarmFehler = null;
        final a = _einsatzAlarm;
        if (a != null) unawaited(alarmQuittieren(a)); // Annahme ist durch: Alarm schliessen
      }
    }
    for (final (e, m) in r.abgelehnt) {
      if (e.art == 'join' && alarm != null) {
        alarmFehler = m; // im Alarm-Vollbild zeigen statt als vergänglicher Hinweis
      } else if (e.art == rzArt) {
        await _rzAbgelehnt(m);
      } else if (e.art == 'auftrag') {
        // meist inzwischen abgebrochen oder abgeschlossen
        toast('Deine Antwort zum Auftrag gilt nicht mehr: $m', 'err');
        anfVorlesen('${tr('Deine Antwort zum Auftrag gilt nicht mehr.')} ${tr(m)}');
      } else {
        toast(e.art == 'ernstfall' ? 'Ernstfall NICHT ausgelöst, sofort funken: $m' : '${e.notruf ? 'Notruf' : 'Vorgemerkte Meldung'} abgelehnt: $m', 'err');
      }
    }
    for (final e in r.rueckfragen) {
      unawaited(_ausnahmeNachfragen(e));
    }
    await _ausgangStand();
    if (r.gesendet.isNotEmpty) unawaited(poll());
  }

  /// Vorgemerkte Aktion, für die Rang oder Ausbildung fehlt: jetzt mit Rückfrage senden. Bis zur Antwort bleibt sie vorgemerkt und hält
  /// die übrigen nicht auf; bestätigt wird nie von selbst.
  Future<void> _ausnahmeNachfragen(AusgangEintrag e) async {
    Object? fehler;
    try {
      await api.call(e.route, body: e.body);
    } catch (f) {
      fehler = f;
    }
    if (fehler != null && voruebergehend(fehler)) {
      e.frage = false; // wieder kein Netz: beim nächsten Durchgang erneut
      return;
    }
    await ausgang.streichen((x) => identical(x, e));
    await _ausgangStand();
    final a = _einsatzAlarm, imAlarm = e.art == 'join' && a != null;
    if (fehler == null) {
      if (imAlarm) {
        alarmFehler = null;
        unawaited(alarmQuittieren(a));
      }
    } else {
      final m = fehler is ApiError ? fehler.message : 'Unerwarteter Fehler';
      if (imAlarm) {
        alarmFehler = m;
        _changed();
      } else {
        toast('Vorgemerkte Meldung abgelehnt: $m', 'err');
      }
    }
    unawaited(poll());
  }

  Future<void> _ausgangStand() async {
    await ausgang.laden();
    final n = ausgang.anzahl, w = ausgang.notrufWartet;
    if (n == ausgangN && w == sosWartet) return;
    ausgangN = n;
    sosWartet = w;
    _changed();
  }

  void _ernstfallWarnen() {
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.alert);
    toast('Ernstfall NICHT gesendet, kein Netz: Sofort funken! Er wird wiederholt, bis er durch ist.', 'err');
  }

  /// Notruf noch nicht beim Server: deutlich spürbar und hörbar, die Anzeige macht sos.dart
  void _sosWarnen({bool still = false}) {
    HapticFeedback.heavyImpact();
    SystemSound.play(SystemSoundType.alert);
    if (!still) toast('Notruf NICHT gesendet – kein Netz. Er wird wiederholt, bis er durch ist.', 'err');
  }
}

/// Welche Aktionen im Funkloch warten dürfen, mit Schlüssel: ein neuerer Eintrag ersetzt den älteren.
/// Antworten auf Aufträge: je Auftrag gilt die letzte. Nachrichten gehen alle hinaus.
/// Alles andere (Ziele, Wasserzeit, Erteilen und Abbrechen von Aufträgen …) zeigt den Fehler.
(String, String?)? ausgangArt(String route, J? body) => switch (route) {
      'incident/sos' => ('sos', 'sos'),
      // Antwort auf den Rückzugsalarm: die letzte gilt. «Zugestellt» wartet nicht, der nächste Stand meldet es nochmals
      'incident/rz/answer' when body?['answer'] != rzZugestellt => (rzArt, '$rzArt:${body?['id']}'),
      'incident/join' => ('join', 'join'),
      // Rückmeldung auf das Aufgebot (Issue #180): die letzte gilt
      'incident/decline' || 'incident/later' => ('reply', 'reply'),
      // «Ich verspäte mich» ersetzt keinen gewählten Status und umgekehrt
      'incident/status' => ('status', 'status:${body?['user_id'] ?? ''}${body?['delay_min'] != null ? ':spaet' : ''}'),
      'incident/task/status' when const {'uebernehmen', 'erledigen', 'zurueck'}.contains(body?['action']) => ('auftrag', 'auftrag:${body?['id']}'),
      'incident/message' => ('nachricht', null),
      // Totmann: Es zählt der Zeitpunkt der Antwort. «Ich bin da» zur Schicht ebenso, zurücknehmen lässt es sich nur mit Netz
      'incident/dman/ok' => (tmArt, tmArt),
      'shift/arrived' when jb(body?['da']) => ('eintreffen', 'eintreffen:${body?['schichtId']}'),
      'incident/sos/ack' => ('ack', 'ack:${body?['id']}'),
      // Sicherungsdienst: Mehrfach ausgelöst bleibt es ein Ernstfall, die eigene Kontrolle und der eigene Posten haben nur einen Stand.
      // Was die Leitung für andere meldet, zeigt den Fehler.
      'incident/dienst/ernstfall' => ('ernstfall', 'ernstfall:${body?['inc']}'),
      'incident/dienst/kontrolle' when body?['user_id'] == null => (pkArt, '$pkArt:${body?['inc']}'),
      'incident/dienst/posten' when body?['user_id'] == null && body?['frei'] == null => ('posten', 'posten:${body?['inc']}'),
      'incident/dienst/hilfe' => ('hilfe', null),
      // Zählen und Messen: jede Zeile zählt; von der eigenen Zone gilt der letzte Stand. Räumung auslösen und beenden wartet nie
      'incident/dienst/zahl' => ('zahl', null),
      'incident/dienst/messung' => ('messung', null),
      'incident/dienst/raeumung/leer' when body?['posten'] == null => ('leer', 'leer:${body?['inc']}'),
      'incident/peilung' => ('peilung', null),
      _ when hwAusgang.contains(route) => ('hw', null), // Hochwasser: nichts ersetzt etwas Älteres
      _ => null,
    };

/// Inhalt eines vorgemerkten Aufrufs: Status, Antwort und Nachricht tragen den Zeitpunkt der Erfassung (in Serverzeit, skew = Server minus Gerät in s),
/// damit er beim Nachsenden keine neuere Änderung der Einsatzleitung überschreibt.
J ausgangBody(String route, J body, DateTime t, double skew) => {
      ...body,
      if (const {'incident/status', 'incident/task/status', 'incident/message', 'incident/rz/answer', 'incident/dienst/ernstfall', 'incident/dienst/hilfe', //
            'incident/dienst/zahl', 'incident/dienst/messung', 'incident/dienst/raeumung/leer', 'incident/peilung', 'incident/dman/ok', 'shift/arrived'}
          .contains(route) || hwAusgang.contains(route)) 'erfasst_um': serverzeit(t, skew),
    };
