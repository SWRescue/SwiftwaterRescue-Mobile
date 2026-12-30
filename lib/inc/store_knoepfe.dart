// Kartenknöpfe im Zustand des Kontos: Sie kommen mit «me», gelten ohne Netz weiter und lassen sich nur mit Netz ändern.
// Teil von store.dart, Regeln: kartenknoepfe_regeln.dart.
part of 'store.dart';

extension IncKnoepfe on IncStore {
  /// false auf einem Server, der die Kartenknöpfe nicht kennt: Dann stehen alle Funktionen auf der Karte
  bool get knoepfeDa => me?['knoepfe'] is Map;

  /// Vorgabe des laufenden Einsatztyps
  List<String> get knopfVorgabe {
    final v = jm(jm(me?['knoepfe'])['vorgaben'])['${ji(inc?['kind_id']) ?? ji(jm(inc?['kind'])['id'])}'];
    return v is List ? [for (final x in v) '$x'] : const [];
  }

  Knopfwahl knopfwahl(String geraet) => Knopfwahl.aus(jm(me?['knoepfe'])[geraet]);

  /// Fehlt die Wahl wegen einer Störung, gilt die zuletzt gemerkte
  Future<void> _knoepfeBehalten() async {
    if (me == null || knoepfeDa) return;
    try {
      final b = await Tresor.textLesen(_sp?.getString('boot_${acc.id}'));
      final alt = b == null ? null : jm(jm(jsonDecode(b))['me'])['knoepfe'];
      if (alt is Map) me!['knoepfe'] = alt;
    } catch (_) {}
  }

  void _knoepfeSetzen(J k) {
    me = {...?me, 'knoepfe': k};
    _bootMerken();
    _changed();
  }

  /// Vor dem Anpassen: Die Wahl kann auf einem anderen Gerät geändert worden sein
  Future<bool> knoepfeLaden() async {
    try {
      _knoepfeSetzen(jm((await api.call('me/knoepfe'))['knoepfe']));
      return true;
    } on ApiError catch (e) {
      toast(e.message, 'err');
      return false;
    }
  }

  Future<bool> knoepfeSpeichern(String geraet, Knopfwahl w) async {
    try {
      final r = await api.call('me/knoepfe/set', body: {'geraet': geraet, ...w.alsJson()});
      _knoepfeSetzen({...jm(me?['knoepfe']), geraet: r['wahl'] is Map ? r['wahl'] : w.alsJson()});
      return true;
    } on ApiError catch (e) {
      toast(e.message, 'err');
      return false;
    }
  }
}
