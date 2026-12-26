// Zustand der nativen Einsatz-App: Rückfrage an die Einsatzleitung bei einem weiteren Alarm. Teil von store.dart.
// Die Fragen kommen mit jedem Stand (st.af), nur für Personen mit Leitungsrechten. Nur eine Antwort hält die Frist an; eine Antwort
// wird deshalb nie für später vorgemerkt: Ohne Netz löst der Server nach der Frist aus.
part of 'store.dart';

extension IncAlarmfrage on IncStore {
  List<J> get _af => jl(st?['af']);

  /// Fragen für die Karte: offene und Entscheide anderer
  List<J> get alarmfragen => afSichtbar(_af, _afGesehen, _afWeg);

  /// Nach jedem Stand: Neue Fragen klingeln, entschiedene schweigen
  void _afPruefen() {
    final offen = {for (final f in _af) if (afOffen(f)) ji(f['id'])!};
    for (final id in offen.difference(_afGesehen).difference(_afWeg)) {
      _afGesehen.add(id);
      final f = _af.firstWhere((x) => ji(x['id']) == id);
      if (!demo) unawaited(alarmfrageMelden(acc, id).catchError((Object e) => debugPrint('Alarmfrage: $e')));
      anfVorlesen('${tr(afTitel)} ${js(f['subject'])}. ${tr('Ohne Antwort löst der Alarm von selbst aus.')}');
    }
    for (final id in _afKlingelt.difference(offen)) {
      _afRuhe(id);
    }
    _afKlingelt
      ..clear()
      ..addAll(offen.difference(_afWeg));
  }

  void _afRuhe(int id) {
    if (!demo) unawaited(alarmfrageErledigt(acc, id).catchError((Object e) => debugPrint('Alarmfrage: $e')));
  }

  /// Ton aus, die Frage bleibt offen
  Future<void> afTonAus() => demo ? Future.value() : alarmStop();

  void afSchliessen(J f) {
    _afWeg.add(ji(f['id'])!);
    _changed();
  }

  /// [einsatz] leer = eigenes Ereignis, jetzt auslösen; sonst gehört der Alarm zu diesem Einsatz. Rückgabe: angenommen
  Future<bool> afAntwort(J f, {int? einsatz}) async {
    final id = ji(f['id'])!;
    HapticFeedback.mediumImpact();
    if (!demo) unawaited(alarmStop());
    if (await act('incident/af/answer', {'id': id, 'own': einsatz == null ? 1 : 0, 'inc': einsatz}) == null) return false; // Grund als Hinweis, die Frage bleibt
    _afWeg.add(id);
    _afKlingelt.remove(id);
    _afRuhe(id);
    if (!closed) _changed();
    return true;
  }
}
