// Zustand der nativen Einsatz-App: Abfangplan der Einsatzleitung (SWRescue/SwiftwaterRescue#212).
// Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse). Rechnung: abfang_calc.dart, Fenster: abfang.dart.
part of 'store.dart';

extension IncAbfang on IncStore {
  /// Vorgaben des Servers; er liefert sie nur der Einsatzleitung im laufenden Einsatz bei eingeschalteter Funktion
  J? get abf => inc != null && inc!['ended_at'] == null && feat('area') && !amSee && st?['abf'] is Map ? jm(st!['abf']) : null;

  num get _abfJetzt => DateTime.now().millisecondsSinceEpoch / 1000;

  /// Grundlagen der Rechnung; null, solange {LS} oder Fliessgeschwindigkeit fehlen (area.info nennt den Grund)
  AbfRechnung? abfRechnung() {
    final v = abf, a = area, f = jd(inc?['flow_ms']);
    if (v == null || a == null || a.parts.isEmpty || f == null || f <= 0) return null;
    final fa = jm(st?['flow_area']);
    return AbfRechnung(a, abfTempo(f, jd(fa['pct'])), jd(v['d0']) ?? abfDrift.tief, jd(v['d1']) ?? abfDrift.hoch, abfAbschnitte(jl(fa['reaches'])), abfStellen(pois, places, (p) => placeEff(this, p, 'stop')));
  }

  /// gewählte Person bzw. die erste
  AreaPart? get abfTeil {
    final l = area?.parts ?? const <AreaPart>[];
    return l.where((t) => abfPerson(t) == abfWahl).firstOrNull ?? l.firstOrNull;
  }

  List<J> get _abfKraefte => participants.where((p) => p['left_at'] == null && p['mode'] != 'declined').toList();

  /// Plan zur gewählten Person; null, solange das Gewässernetz fehlt
  ({List<AbfZeile> stellen, List<AbfStelle> vorbei})? abfPlan() {
    final r = abfRechnung(), t = abfTeil;
    if (r == null || t == null || !t.reachable) return null;
    final jetzt = _abfJetzt, w = abfWege(r, t, jetzt), ppl = _abfKraefte;
    final avail = {
      for (final x in jl(jm(st?['status'])['list']))
        if (jb(x['avail'])) js(x['code']),
    };
    return (
      stellen: abfTeams(w.wege,
          kraefte: ppl, frei: abfFrei(ppl, taskByUser(tasks, ppl).keys.toSet(), avail, jetzt), hand: abfHand, fahrzeiten: abfFahrt, tasks: tasks, v: AbfVorgaben.of(abf!), jetzt: jetzt),
      vorbei: w.vorbei,
    );
  }

  void abfSetTeam(int stelle, int? uid) {
    uid == null ? abfHand.remove(stelle) : abfHand[stelle] = uid;
    _changed();
  }

  void abfSetTeil(String person) {
    abfWahl = person;
    _changed();
  }

  /// Fahrzeiten vom Routingdienst, nur bei offenem Fenster: jede Minute und wenn andere Stellen oder Kräfte dazukommen.
  /// Ohne Antwort gilt lieber die Luftlinie als eine alte Fahrzeit.
  Future<void> abfFahrtLaden() async {
    final l = abfPlan()?.stellen ?? const <AbfZeile>[];
    if (l.isEmpty) return;
    final wer = [for (final k in _abfKraefte) if (llOf(k) != null) ji(k['user_id'])]..sort((a, b) => (a ?? 0) - (b ?? 0));
    final key = '${_abfJetzt ~/ 60}|$wer|${[for (final z in l) z.w.s.id]}';
    if (key == _abfFahrtKey) return;
    _abfFahrtKey = key;
    final neu = <String, num>{};
    try {
      final r = await api.call('incident/abfang/times', body: {
        'at': [for (final z in l) {'id': z.w.s.id, 'lat': z.w.s.p.latitude, 'lon': z.w.s.p.longitude}],
      });
      for (final x in jl(r['times'])) {
        if (ji(x['u']) != null && ji(x['s']) != null && jn(x['t']) != null) neu[abfFahrtKey(ji(x['u'])!, ji(x['s'])!)] = jn(x['t'])!;
      }
    } catch (_) {}
    if (closed || key != _abfFahrtKey) return;
    abfFahrt = neu;
    _changed();
  }

  /// Fristen, sobald alle Grundlagen geladen sind; mit Vorgaben statt der Einstellungen ergäbe sich kurz eine falsche Uhrzeit
  ({List<AbfFrist> neu, List<J> pruefen})? abfStand() {
    if (abf == null || !jb(abf!['ok']) || !feat('place') || !tasks.any((a) => a['abf'] is Map)) return null;
    final r = abfRechnung();
    return r == null ? null : abfFristen(r, tasks);
  }

  /// Aufträge ohne gültige Uhrzeit; kann die App nicht selbst rechnen (z. B. ohne {LS}), gilt die Warnung des Servers
  List<J> abfWarnungen() =>
      abfStand()?.pruefen ?? [for (final a in tasks) if (a['abf'] case final Map v when jb(v['prf']) && abfLaeuft(a)) a];

  /// Denselben Wechsel höchstens alle fünf Minuten: Zwei Geräte mit ungleichem Stand überschreiben sich sonst dauernd
  List<AbfFrist> _abfFaellig() => [
        for (final f in abfStand()?.neu ?? const <AbfFrist>[])
          if (_abfJetzt - (_abfGesendet['${f.id},${f.bisher},${f.basis}'] ?? 0) >= 300) f,
      ];

  /// Nach jedem Stand: geänderte Fristen kurz stehen lassen, dann senden; zufällig versetzt, damit nicht alle Geräte zugleich senden
  void _abfPruefen() {
    final l = _abfFaellig(), sig = l.map((f) => '${f.id},${f.basis}').join(';');
    if (sig == _abfSig && (_abfUhr != null || l.isEmpty)) return;
    _abfUhr?.cancel();
    _abfUhr = null;
    _abfSig = sig;
    if (l.isEmpty || closed) return;
    final warten = _abfFehler ? 30000 : 4000 + math.Random().nextInt(4000);
    _abfUhr = Timer(Duration(milliseconds: warten), () => unawaited(_abfSenden()));
  }

  Future<void> _abfSenden() async {
    _abfUhr = null;
    if (closed) return;
    final l = _abfFaellig();
    _abfFehler = false;
    for (final f in l) {
      try {
        await api.call('incident/task/ready', body: {'id': f.id, 'ready': f.bis, 'was': f.bisher, 'basis': f.basis});
        _abfGesendet['${f.id},${f.bisher},${f.basis}'] = _abfJetzt;
      } catch (_) {
        _abfFehler = true; // nächster Versuch nach einem späteren Stand
      }
    }
    _abfSig = '';
    if (l.isNotEmpty && !closed) unawaited(poll());
  }

  void _abfReset() {
    _abfUhr?.cancel();
    _abfUhr = null;
    _abfSig = _abfFahrtKey = '';
    _abfFehler = false;
    abfWahl = null;
    abfHand.clear();
    abfFahrt = {};
    _abfGesendet.clear();
  }
}
