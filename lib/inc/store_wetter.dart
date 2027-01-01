// Zustand der nativen Einsatz-App: welches Wetter die Karte zeigt (wetter_stand.dart). Teil von store.dart.
part of 'store.dart';

extension IncWetter on IncStore {
  /// Nach jedem Stand: Einsatz bzw. Übersicht übernehmen. Alte Server kennen das Wetter nicht, ohne die Funktion des Einsatztyps
  /// gibt es keines; ob es ohne Einsatz erlaubt ist, entscheidet der Server.
  void wetterSync() {
    final id = ji(inc?['id']), da = demo || api.neu && (id == null || feat('meteo'));
    wetter.quelleSetzen(da ? 'e${id ?? ''}' : null, einsatz: id, erwartet: demo || mtOn);
  }
}
