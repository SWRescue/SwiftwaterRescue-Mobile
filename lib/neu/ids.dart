// Kennungen der neuen API (GUID v7) für die Oberfläche der App, die mit ganzen Zahlen arbeitet (Brücke, ADR 0043).
// Die Zahl ist eindeutig ableitbar: 48 Bit Zeitstempel plus die 12 Zufallsbits dahinter. So bleiben neuere
// Kennungen grösser als ältere (Nachrichten «seit», Sortierung), und die Zahl passt in 53 Bit (auch im Web).
// Andere GUIDs (nicht Version 7) nehmen die letzten 12 Hexziffern. Die Rückrichtung merkt sich jede umgerechnete Kennung.

class Ids {
  Ids._();

  static final Map<int, String> _guid = {};

  /// GUID → Zahl; null bleibt null.
  static int? zahl(String? guid) {
    if (guid == null || guid.isEmpty) return null;
    final h = guid.replaceAll('-', '').toLowerCase();
    if (h.length != 32) return null;
    final int z;
    if (h[12] == '7') {
      z = int.parse(h.substring(0, 12), radix: 16) * 4096 + int.parse(h.substring(13, 16), radix: 16);
    } else {
      z = int.parse(h.substring(20), radix: 16);
    }
    _guid[z] = guid;
    return z;
  }

  /// Zahl → GUID, sofern sie in dieser Sitzung schon einmal umgerechnet wurde; sonst null.
  static String? guid(Object? zahl) {
    if (zahl == null) return null;
    if (zahl is String) {
      if (zahl.contains('-')) return zahl;
      final z = int.tryParse(zahl);
      return z == null ? null : _guid[z];
    }
    if (zahl is num) return _guid[zahl.toInt()];
    return null;
  }

  /// Wie [guid], wirft aber, wenn die Kennung unbekannt ist.
  static String muss(Object? zahl) => guid(zahl) ?? (throw StateError('Unbekannte Kennung $zahl'));
}
