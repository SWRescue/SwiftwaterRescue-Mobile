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
    }
    final v = js(jm(st!['swept'])['v']);
    if (v == _swV || _swBusy) return;
    _swBusy = true;
    try {
      final j = await api.call('incident/swept', body: {'since': _swMax});
      if (_swInc != id) return;
      for (final p in (j['pts'] as List? ?? const []).whereType<List>()) {
        swPts['${p[0]},${p[1]}'] = [jd(p[0]), jd(p[1]), jn(p[2]), jn(p[3])];
        _swMax = math.max(_swMax, jn(p[2]) ?? 0);
      }
      for (final x in (j['segs'] as List? ?? const []).whereType<List>()) {
        swMk['${x[0]}'] = [jn(x[1]), jn(x[2]), jn(x[3])];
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
    if (a == null || !swOn || a.lines.isEmpty) {
      swSegs = [];
      swRuns = {};
      return;
    }
    final c = jm(st!['swept']);
    // erledigte Aufträge, deren Abschnitt als abgesucht gilt, zählen für ihre Uferseiten (SWRescue/SwiftwaterRescue#117)
    final done = [
      for (final t in tasks)
        if (t['st'] == 'done' && jb(t['swept']) && t['place'] == 'abschnitt')
          SwTask([
            for (final p in (t['line'] as List? ?? const []))
              if (p is List && p.length > 1 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
          ], swSidesOf(t['side']), jn(t['closed_at']) ?? now, ji(jm(t['closed_by'])['id'])),
    ];
    swSegs = sweptCalc(sweptSegs(a.cov), _swInc == ji(inc!['id']) ? swPts.values : const [], _swInc == ji(inc!['id']) ? swMk : const {}, jd(c['m']) ?? 30, tasks: done);
    swRuns = sweptRuns(swSegs);
    final sum = sweptSum(swSegs, swRuns);
    if (sum != null) {
      final g = sum.gap, mid = g?.mid;
      a.info.add('Abgesucht: ${sum.pct} % von ${(sum.tot / 1000).toStringAsFixed(1)} km${g != null ? ', grösste Lücke ${swKm(g.len)}${mid != null && fc(mid.latitude, mid.longitude).isNotEmpty ? ' bei ${fc(mid.latitude, mid.longitude)}' : ''}' : ''}.');
    }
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
  Future<void> sweptMark(List<String> keys, int v, double len, [String? side]) async {
    try {
      await api.call('incident/swept/mark', body: {'keys': side == null ? keys : [for (final k in keys) '$k:$side'], 'v': v, 'len': len.round()});
      toast(v == 1 ? 'Als abgesucht markiert' : 'Zurückgesetzt');
      unawaited(poll());
    } on ApiError catch (e) {
      toast(e.message, 'err');
    }
  }
}
