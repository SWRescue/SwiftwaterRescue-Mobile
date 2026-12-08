// Zustand der nativen Einsatz-App: Pegel & Abfluss, Fliessgeschwindigkeit (Issue #125, #165, #254). Teil von store.dart (Extension auf IncStore; Felder und Overrides bleiben in der Klasse).
part of 'store.dart';

extension IncHydro on IncStore {
  // ---------- Pegel & Abfluss (Issue #125, nativ seit Issue #165) ----------
  // Messstationen des BAFU: die des Einsatzes (st.hydro, zu Beginn und am Ende erfasst) und die persönlichen (me.hydro, im Profil gewählt).
  // Aktuelle Werte über hydro (Server mit Cache), höchstens alle 5 Minuten und sofort, wenn sich die Stationen ändern (hyPoll).

  List<String> get hyMine => me?['hydro'] is List ? (me!['hydro'] as List).map((e) => '$e').toList() : <String>[];
  List<J> get hyInc => inc != null ? jl(st?['hydro']) : <J>[];
  List<String> get hyIds => {...hyInc.map((r) => js(r['station'])), ...hyMine}.where((x) => x.isNotEmpty).toList();
  J? hyStation(String id) => hyData[id] ?? hyInc.where((r) => js(r['station']) == id).firstOrNull ?? hyAll?.where((x) => js(x['id']) == id).firstOrNull;

  /// Kartenknopf «Messstationen» (hyBtn): im Einsatz bei eingeschalteter Funktion, ohne Einsatz, sobald man eigene Stationen hat
  bool get hyBtn => feat('hydro') && (inc != null || hyMine.isNotEmpty);

  Future<void> hyPoll({bool force = false}) async {
    if (!feat('hydro')) return;
    final ids = hyIds, k = ids.join(',');
    if (ids.isEmpty) {
      if (_hyKey.isNotEmpty) {
        _hyKey = '';
        hyData = {};
        _changed();
      }
      return;
    }
    if (_hyBusy || (!force && k == _hyKey && DateTime.now().millisecondsSinceEpoch - _hyAt < 300000)) return;
    _hyBusy = true;
    try {
      final d = await api.call('hydro', body: {'ids': ids});
      hyData = {for (final x in jl(d['stations'])) js(x['id']): x};
      hyErr = d['err'] == null ? null : js(d['err']);
      try {
        final f = await api.call('hydro/flow', body: {'ids': ids});
        hyFlow = {for (final e in jm(f['flow']).entries) e.key: jm(e.value)};
        hyFlowOk = true;
      } catch (_) {} // ältere Server ohne hydro/flow
    } on ApiError catch (e) {
      hyErr = e.offline ? 'Keine Verbindung zum Server' : e.message;
    } catch (e) {
      hyErr = '$e';
    } finally {
      _hyBusy = false;
      _hyKey = k;
      _hyAt = DateTime.now().millisecondsSinceEpoch;
      if (!closed) _changed();
    }
  }

  /// alle Stationen für die Suche im Profil
  Future<List<J>> hyLoadAll() async => hyAll ??= jl((await api.call('hydro', body: {}))['stations']);

  /// persönliche Messstationen speichern (me/settings mit hydro, höchstens 20)
  Future<void> hySave(List<String> l) async {
    final old = me?['hydro'];
    me?['hydro'] = l;
    _changed();
    try {
      await api.call('me/settings', body: {'hydro': l});
      await hyPoll(force: true);
    } catch (e) {
      me?['hydro'] = old;
      fail(e);
      _changed();
    }
  }

  /// «Ganzer Flusslauf» (Fenster «Ansicht» unter «Fliessgeschwindigkeit je Abschnitt», pro Gerät fl_all): alle Abschnitte der Verwaltung
  /// über hydro/reaches/map, neu geladen, wenn sich st.flow_map.v ändert; auch ohne Einsatz
  J? get flowMapInfo => st?['flow_map'] is Map ? jm(st!['flow_map']) : null;
  bool get flAllOn => flAll && feat('hydro') && vis('flow') && flowMapInfo != null;
  void setFlAll(bool on) {
    flAll = on;
    _sp?.setBool('fl_all', on);
    if (on && !vis('flow')) setVis(['flow'], true);
    _changed();
    unawaited(flMapSync());
  }

  Future<void> flMapSync() async {
    final m = flowMapInfo, v = js(m?['v']);
    if (!flAllOn || m == null || v == _flMapV || _flMapBusy) return;
    _flMapBusy = true;
    try {
      final j = await api.call('hydro/reaches/map');
      flMap = jl(j['reaches']);
      _flMapV = v;
      _changed();
    } catch (_) {
    } finally {
      _flMapBusy = false;
    }
  }

  /// Vorhersage der Fliessgeschwindigkeit beim PLS (st.flow_pred, Issue #254)
  J? get flowPred => inc != null && st?['flow_pred'] is Map ? jm(st!['flow_pred']) : null;

  /// Meldung «relevante Veränderung» in der offenen App (flowNote): gleicher Schlüssel wie der Push `h:<Meldung>`, nur an die Empfänger, nicht älter als 1 h
  void _flowNote() {
    final n = flowPred?['note'];
    if (n is! Map || !jb(n['me']) || DateTime.now().millisecondsSinceEpoch / 1000 - (jd(n['at']) ?? 0) > 3600) return;
    notify(js(n['title']).isNotEmpty ? js(n['title']) : 'Fliessgeschwindigkeit', js(n['text']), 'h:${n['id']}', js(n['lvl']).isNotEmpty ? js(n['lvl']) : 'normal');
  }

  int get unread => msgs.where((m) => (ji(m['id']) ?? 0) > msgSeen && ji(m['from_user']) != uid).length;
}
