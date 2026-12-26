// Standorte aus dem Funkloch: Geht eine Standortmeldung nicht durch, merkt sich die App den Punkt mit Zeitstempel und
// trägt ihn nach, sobald wieder Netz da ist (Route incident/location/batch, neuer Server: standort/nachtrag). So hat die Spur der
// Person keine Lücke, und die Absuche kennt den Weg. Nur für Konten auf dem neuen Server; die PHP-Version kennt keinen Nachtrag.
// Stand je Konto in SharedPreferencesAsync: Einsatz-App und Standortdienst (eigenes Isolate) sehen dasselbe.
import 'dart:convert';

import 'api.dart';
import 'ausgang.dart';

/// Höchstens so viele Punkte je Konto (so viele nimmt der Server je Aufruf an)
const pufferMax = 500;

/// Abstand der gemerkten Punkte: dichter braucht die Spur nicht, und 500 Punkte reichen so für über eine Stunde
const pufferAbstand = Duration(seconds: 10);

/// Punkte, die älter sind, nimmt der Server nicht mehr an
const pufferMaxAlter = Duration(hours: 24);

String pufferSchluessel(String konto) => 'pospuffer_$konto';

class StandortPuffer {
  StandortPuffer(this.konto, {AusgangSpeicher? speicher, DateTime Function()? uhr}) : _speicher = speicher ?? AusgangPrefs(), _uhr = uhr ?? DateTime.now;

  final String konto;
  final AusgangSpeicher _speicher;
  final DateTime Function() _uhr;
  static final _laeuft = <String>{};

  Future<List<Map<String, dynamic>>> _lesen() async {
    try {
      final s = await _speicher.lesen(pufferSchluessel(konto));
      if (s == null) return [];
      return [for (final x in jsonDecode(s) as List) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return [];
    }
  }

  Future<void> _schreiben(List<Map<String, dynamic>> l) => _speicher.schreiben(pufferSchluessel(konto), l.isEmpty ? null : jsonEncode(l));

  Future<int> anzahl() async => (await _lesen()).length;

  /// Gemerkte Punkte, die der Server noch nicht kennt (t = Gerätezeit in ms), z. B. für das Tempo aus der eigenen Spur im Funkloch
  Future<List<Map<String, dynamic>>> punkte() => _lesen();

  /// Punkt merken (Zeit = jetzt, sonst die der Ortung); zu dichte Punkte und solche über dem Höchstwert fallen weg (die ältesten zuerst).
  Future<void> merken(double lat, double lon, double? genauigkeit, [DateTime? zeit]) async {
    final t = (zeit ?? _uhr()).millisecondsSinceEpoch, grenze = _uhr().subtract(pufferMaxAlter).millisecondsSinceEpoch;
    final l = (await _lesen()).where((p) => (p['t'] as num) >= grenze).toList();
    if (l.isNotEmpty && t - (l.last['t'] as num) < pufferAbstand.inMilliseconds) return;
    l.add({'t': t, 'lat': lat, 'lon': lon, 'acc': ?genauigkeit});
    await _schreiben(l.length > pufferMax ? l.sublist(l.length - pufferMax) : l);
  }

  /// Gemerkte Punkte senden; senden = Aufruf der Route (api.call). Bei einem vorübergehenden Fehler bleiben sie, lehnt der Server ab
  /// (z. B. nicht mehr im Einsatz), werden sie verworfen. Rückgabe: Anzahl gesendeter Punkte.
  Future<int> nachliefern(Future<Map<String, dynamic>> Function(String route, Map<String, dynamic> body) senden) async {
    if (!_laeuft.add(konto)) return 0;
    try {
      final l = await _lesen();
      if (l.isEmpty) return 0;
      try {
        await senden('incident/location/batch', {'points': l});
      } catch (e) {
        if (voruebergehend(e)) return 0;
      }
      // während des Sendens neu gemerkte Punkte behalten
      final rest = (await _lesen()).where((p) => (p['t'] as num) > (l.last['t'] as num)).toList();
      await _schreiben(rest);
      return l.length;
    } finally {
      _laeuft.remove(konto);
    }
  }
}

/// Puffer eines Kontos nur auf dem neuen Server
StandortPuffer? pufferFuer(String konto, Api api) => api.neu ? StandortPuffer(konto) : null;
