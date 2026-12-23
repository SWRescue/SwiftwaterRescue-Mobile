// Zustand der nativen Einsatz-App: Aufträge der Einsatzleitung (SWRescue/SwiftwaterRescue#117).
// Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse). Fenster und Hilfen: tasks.dart.
part of 'store.dart';

extension IncTask on IncStore {
  /// Der Server liefert Aufträge (neuer Server, Funktion «task» an, teilnehmend oder Einsatzleitung)
  bool get taskOn => inc != null && feat('task') && st?['tasks'] is List;

  List<J> get tasks => taskOn ? jl(st!['tasks']) : [];

  /// Fahrzeuge, denen die Einsatzleitung Aufträge zuweisen kann
  List<J> get taskVehs => jl(st?['task_vehs']);

  /// Die Einsatzleitung setzt die Frist gerade selbst: Dazu braucht sie keine Meldung.
  void taskReadyOwn(int id, num? ready) => _taskReadyOwn[id] = ready;

  /// Neue eigene Aufträge, Erinnerungen und geänderte Fristen melden, solange die Einsatz-App offen ist (Push zeigt sie dann nicht).
  /// Was beim Öffnen schon da ist, gilt als gesehen; wer den Auftrag selbst erteilt hat, erhält keine Meldung.
  void _taskNote(J nx, bool inNow, String lvl) {
    for (final a in nx['tasks'] is List ? jl(nx['tasks']) : const <J>[]) {
      final id = ji(a['id']);
      if (id == null || !jb(a['mine'])) continue;
      final rem = jn(a['reminded_at']) ?? 0, was = _taskSeen[id], run = a['st'] == 'open' || a['st'] == 'taken';
      if (_taskInit && inNow && run) {
        if (was == null && a['st'] == 'open' && ji(jm(a['by'])['id']) != uid) {
          notify('Neuer Auftrag ${js(a['code'])}', js(a['title']), 'a:$id', lvl);
        } else if (was != null && rem > was) {
          notify('Erinnerung: Auftrag ${js(a['code'])}', js(a['title']), 'a:$id:r$rem', lvl);
        }
        final ready = jn(a['ready']);
        if (was != null && ready != null && ready != _taskReady[id] && !(_taskReadyOwn.containsKey(id) && _taskReadyOwn[id] == ready)) {
          notify('Auftrag ${js(a['code'])}: neu bereit bis ${fmtHM(ready)}', js(a['title']), 'a:$id:b$ready', lvl);
        }
      }
      _taskReady[id] = jn(a['ready']);
      _taskSeen[id] = rem;
    }
    _taskInit = true;
  }
}
