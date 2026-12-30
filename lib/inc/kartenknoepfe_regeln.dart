// Kartenknöpfe der Person: Vorgabe des Einsatztyps, eigene Abweichung je Gerätetyp und eigene Reihenfolge. Regeln ohne Oberfläche,
// gleich wie in der Web-App. Gespeichert wird nur, was von der Vorgabe abweicht; so wirkt eine geänderte Vorgabe weiterhin.
import 'util.dart';

/// Eigene Wahl für einen Gerätetyp. Codes, die diese App nicht kennt, bleiben beim Speichern stehen.
class Knopfwahl {
  const Knopfwahl({this.zusaetzlich = const [], this.entfernt = const [], this.reihenfolge = const []});

  factory Knopfwahl.aus(Object? j) {
    List<String> l(String k) => j is Map && j[k] is List ? [for (final x in j[k] as List) '$x'] : const [];
    return Knopfwahl(zusaetzlich: l('zusaetzlich'), entfernt: l('entfernt'), reihenfolge: l('reihenfolge'));
  }

  final List<String> zusaetzlich, entfernt;
  final List<String> reihenfolge; // leer = wie im Menü

  J alsJson() => {'zusaetzlich': zusaetzlich, 'entfernt': entfernt, 'reihenfolge': reihenfolge};

  /// Knöpfe auf der Karte: die Vorgabe ohne die entfernten, dazu die selbst angehefteten
  Set<String> wirksam(List<String> vorgabe) => {...vorgabe.where((c) => !entfernt.contains(c)), ...zusaetzlich};

  Knopfwahl umgeheftet(List<String> vorgabe, String code) {
    final an = wirksam(vorgabe).contains(code), inVorgabe = vorgabe.contains(code);
    return Knopfwahl(
      zusaetzlich: [...zusaetzlich.where((c) => c != code), if (!an && !inVorgabe) code],
      entfernt: [...entfernt.where((c) => c != code), if (an && inVorgabe) code],
      reihenfolge: reihenfolge,
    );
  }

  /// Eigene Reihenfolge; was sie nicht nennt, folgt am Schluss in der bisherigen
  List<T> geordnet<T>(Iterable<T> liste, String Function(T) code) {
    final l = liste.toList();
    int platz(T x) => switch (reihenfolge.indexOf(code(x))) { -1 => reihenfolge.length, final i => i };
    final n = l.indexed.toList()..sort((a, b) => platz(a.$2) != platz(b.$2) ? platz(a.$2).compareTo(platz(b.$2)) : a.$1.compareTo(b.$1));
    return [for (final x in n) x.$2];
  }

  /// [codes] in dieser Reihenfolge, die übrigen behalten ihren Platz dahinter
  Knopfwahl sortiert(List<String> codes) =>
      Knopfwahl(zusaetzlich: zusaetzlich, entfernt: entfernt, reihenfolge: [...codes, ...reihenfolge.where((c) => !codes.contains(c))]);
}
