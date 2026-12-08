// Zustand der nativen Einsatz-App: Unwetterwarnungen von MeteoSchweiz (Issue #247, Gegenstück zu meteoPoll in web/einsatz/meteo.js).
// Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse).
part of 'store.dart';

extension IncMeteo on IncStore {
  /// Kartenebene möglich: im Einsatz mit der Funktion, ohne Einsatz nur mit «Auch ohne Einsatz» (meteo_home)
  bool get mtOn => inc != null ? feat('meteo') : jb(st?['meteo_home']);

  /// Warnungen, die den Einsatz betreffen (incident/state: meteo.warn)
  List<J> get mtInc => inc != null && feat('meteo') && st?['meteo'] is Map ? jl(jm(st!['meteo'])['warn']) : <J>[];

  /// alle aktuellen Warnungen mit Gebieten über die Route meteo, höchstens alle 10 min und nur, wenn die Kategorie eingeblendet ist
  Future<void> meteoPoll() async {
    final md = inc != null ? 'inc' : 'home';
    if (md != _mtMode) {
      _mtMode = md;
      _mtAt = 0;
    }
    if (!mtOn || !vis('meteo')) {
      _mtAt = 0; // beim Wiedereinblenden sofort neu laden
      if (mtData != null) {
        mtData = null;
        _changed();
      }
      return;
    }
    if (_mtBusy || DateTime.now().millisecondsSinceEpoch - _mtAt < 600000) return;
    _mtBusy = true;
    _mtAt = DateTime.now().millisecondsSinceEpoch;
    try {
      mtData = await api.call('meteo');
    } on ApiError catch (e) {
      mtData = {'warn': [], 'areas': {}, 'err': e.offline ? 'Keine Verbindung zum Server' : e.message};
    } catch (e) {
      mtData = {'warn': [], 'areas': {}, 'err': '$e'};
    } finally {
      _mtBusy = false;
      if (!closed) _changed();
    }
  }
}
