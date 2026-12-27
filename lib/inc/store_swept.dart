// Zustand der nativen Einsatz-App: abgesuchte Strecken im Suchgebiet (Issue #243, Gegenstück zu web/einsatz/abgesucht.js).
// Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse). Abschnitte und Abdeckung rechnet swept.dart.
part of 'store.dart';

extension IncSwept on IncStore {
  /// Funktion an (swept und area) und vom Server geliefert (incident/state: swept = {v, m, h})
  bool get swOn => inc != null && feat('swept') && feat('area') && st?['swept'] is Map;

  /// Daten nachführen, wenn sich der Stand (st.swept.v) ändert; since = jüngster bekannter Zeitpunkt
  Future<void> sweptSync() async {
    final i = inc;
    if (i == null || !swOn) return;
    final id = ji(i['id']);
    if (_swInc != id) {
      _swInc = id;
      _swV = null;
      _swMax = 0;
      swPts.clear();
      swMk.clear();
      _swPtsFr.clear();
      _swMkX.clear();
    }
    // Mit Bewertung immer alles laden: Nachgelieferte Standorte ändern nur die früheren Zeiten einer Zelle, «since» fände sie nicht
    final voll = _bewertungNeu() != null, v = '${js(jm(st!['swept'])['v'])}${voll ? ':q' : ''}';
    if (v == _swV || _swBusy) return;
    _swBusy = true;
    try {
      final j = await api.call('incident/swept', body: {'since': voll ? 0 : _swMax});
      if (_swInc != id) return;
      for (final p in (j['pts'] as List? ?? const []).whereType<List>()) {
        final k = '${p[0]},${p[1]}';
        swPts[k] = [jd(p[0]), jd(p[1]), jn(p[2]), jn(p[3])];
        _swPtsFr[k] = [if (p.length > 4) for (final z in p[4] as List? ?? const []) ?jn(z)];
        _swMax = math.max(_swMax, jn(p[2]) ?? 0);
      }
      for (final x in (j['segs'] as List? ?? const []).whereType<List>()) {
        swMk['${x[0]}'] = [jn(x[1]), jn(x[2]), jn(x[3])];
        _swMkX['${x[0]}'] = x.length > 4 ? jm(x[4]) : const {};
        _swMax = math.max(_swMax, jn(x[1]) ?? 0);
      }
      _swV = v;
      if (!closed) {
        _calcArea();
        _changed();
      }
    } catch (_) {
      // nächster Versuch mit dem nächsten Polling
    } finally {
      _swBusy = false;
    }
  }

  /// aus _calcArea: Abschnitte rechnen und die Zeile für den Hinweis zum Suchgebiet anhängen
  void _calcSwept() {
    final a = area;
    swBewertung = null;
    if (a == null || !swOn || a.lines.isEmpty) {
      swSegs = [];
      swRuns = {};
      swQual = null;
      _calcFelder();
      return;
    }
    final c = jm(st!['swept']);
    // erledigte Aufträge, deren Abschnitt als abgesucht gilt, zählen für ihre Uferseiten (SWRescue/SwiftwaterRescue#117)
    final done = [
      for (final t in tasks)
        if (t['st'] == 'done' && jb(t['swept']) && t['place'] == 'abschnitt')
          SwTask(taskLine(t), swSidesOf(t['side']), jn(t['closed_at']) ?? now, ji(jm(t['closed_by'])['id'])),
    ];
    swSegs = sweptCalc(sweptSegs(a.cov), _swInc == ji(inc!['id']) ? swPts.values : const [], _swInc == ji(inc!['id']) ? swMk : const {}, jd(c['m']) ?? 30, tasks: done);
    swRuns = sweptRuns(swSegs);
    _calcQual(jd(c['m']) ?? 30);
    _calcFelder();
    final sum = sweptSum(swSegs, swRuns);
    if (sum != null) {
      final g = sum.gap, mid = g?.mid;
      a.info.add('Abgesucht: ${sum.pct} % von ${(sum.tot / 1000).toStringAsFixed(1)} km${g != null ? ', grösste Lücke ${swKm(g.len)}${mid != null && fc(mid.latitude, mid.longitude).isNotEmpty ? ' bei ${fc(mid.latitude, mid.longitude)}' : ''}' : ''}.');
    }
  }

  /// Bewertung aus dem Stand des Servers; null, solange er keine freigibt
  Suchbewertung? _bewertungNeu() => swOn ? Suchbewertung.ausJson(jm(st?['suche'])['bewertung']) : null;

  /// Suchqualität je Abschnitt und Seite, gleich wie in der Web-App; ohne Bewertung des Servers keine
  void _calcQual(double sicht) {
    final b = swBewertung = _bewertungNeu();
    if (b == null) {
      swQual = null;
      return;
    }
    swQual = sqRechnen(swSegs, _sqPunkte(), _sqMarken(), _sqDurchgaenge(), sicht, b);
  }

  bool get _swEigene => _swInc == ji(inc?['id']);

  List<SqPunkt> _sqPunkte() => [
        if (_swEigene)
          for (final e in swPts.entries) (p: LatLng(e.value[0]!.toDouble(), e.value[1]!.toDouble()), zeit: e.value[2] ?? 0, frueher: _swPtsFr[e.key] ?? const []),
      ];

  Map<String, SqMarke> _sqMarken() => {
        if (_swEigene)
          for (final e in swMk.entries)
            e.key: () {
              final x = _swMkX[e.key] ?? const {};
              return SqMarke(
                  zeit: e.value[0] ?? 0,
                  abgesucht: e.value[1] == 1,
                  frueher: [for (final z in x['frueher'] as List? ?? const []) ?jn(z)],
                  zurueckgesetzt: jn(x['rst']),
                  angaben: [for (final m in jl(x['angaben'])) if (jn(m['at']) != null) Durchgang.marke(jn(m['at'])!, Suchangaben.ausJson(m['suche']))]);
            }(),
      };

  /// Durchgänge aus dem früheren Einsatz einer Nachsuche und die als abgesucht erledigten Aufträge
  List<Durchgang> _sqDurchgaenge() => [
        for (final d in jl(jm(st?['suche'])['durchgaenge']))
          Durchgang(linie: taskLine(d), seiten: swSidesOf(d['side']), von: jn(d['von']) ?? 0, zeit: jn(d['at']) ?? 0, suche: Suchangaben.ausJson(d['suche'])),
        for (final t in tasks)
          if (t['st'] == 'done' && jb(t['swept']) && t['place'] == 'abschnitt')
            Durchgang(linie: taskLine(t), seiten: swSidesOf(t['side']), von: jn(t['taken_at']) ?? jn(t['at']) ?? 0, zeit: jn(t['closed_at']) ?? now, suche: Suchangaben.ausJson(t['suche'])),
      ];

  /// Stufe einer Seite; null = noch nicht abgesucht oder ohne Bewertung
  Suchstufe? swStufe(String k, String u) {
    final i = swQual?[k]?[u]?.stufe;
    return i == null ? null : swBewertung!.stufen[i];
  }

  /// Fragt die App beim Erledigen nach Angaben zur Suche? Nur mit der Funktion «Suche» und einem Server, der sie kennt
  bool get sucheAngaben => st?['suche'] is Map;

  /// Tempo der eigenen Spur entlang des Abschnitts seit der Übernahme (m/s), auch mit Punkten, die im Funkloch noch auf Netz warten. Nur für
  /// die Person, die übernommen hat: Die Einsatzleitung erledigt nicht mit ihrer eigenen Spur.
  Future<double?> sucheTempo(J a) async {
    if (ji(jm(a['taken_by'])['id']) != uid) return null;
    final warten = await _puffer?.punkte() ?? const <J>[];
    return tempoAusSpur(
        taskLine(a),
        [
          for (final p in swPts.values)
            if (p[3] == uid && _swInc == ji(inc?['id'])) (p: LatLng(p[0]!.toDouble(), p[1]!.toDouble()), zeit: p[2] ?? 0),
          for (final p in warten) (p: LatLng(jd(p['lat'])!, jd(p['lon'])!), zeit: jn(p['t'])! / 1000 + wtSkew),
        ],
        jn(a['taken_at']) ?? jn(a['at']) ?? 0,
        sweptReach(jd(jm(st?['swept'])['m']) ?? 0).eigenes);
  }

  /// Zeit bis zum Verblassen (Sekunden)
  double get swFade => math.max(1.0, jd(jm(st?['swept'])['h']) ?? 2) * 3600;

  /// Name der Person, die zuletzt dort war bzw. markiert hat
  String swWho(int? u) {
    if (u == null) return '';
    final p = participants.where((x) => ji(x['user_id']) == u).firstOrNull;
    return p != null ? js(p['name']) : 'Einsatzkraft';
  }

  /// Einsatzleitung: Abschnitte als abgesucht (v = 1) bzw. nicht abgesucht (0) markieren; side = nur diese Uferseite (l, r, w)
  /// oder Suchfelder am See; suche = Angaben zur Suche. false = nicht angenommen
  Future<bool> sweptMark(List<String> keys, int v, double len, [String? side, Suchangaben? suche]) async {
    try {
      await api.call('incident/swept/mark',
          body: {'keys': side == null ? keys : [for (final k in keys) '$k:$side'], 'v': v, 'len': len.round(), if (suche != null && !suche.leer) 'suche': suche.toJson()});
      toast(v == 1 ? 'Als abgesucht markiert' : 'Zurückgesetzt');
      unawaited(poll());
      return true;
    } on ApiError catch (e) {
      toast(e.message, 'err');
      return false;
    }
  }
}
