// Rückfrage bei einem weiteren Alarm: Bezeichnungen und Regeln ohne Oberfläche, gleich wie in der Web-App.
import '../i18n.dart' show tr;
import 'util.dart';

/// Schlüssel der Meldung, gleich für Push, Überwachung und offene App: Eine Frage klingelt nur einmal.
const afArt = 'alarmfrage';
String afTag(Object? id) => '$afArt:$id';

const afTitel = 'Weiterer Alarm: selbes Ereignis?';
const afMeldung = 'Bitte in der App antworten. Ohne Antwort löst der Alarm von selbst aus.';

bool afOffen(J f) => f['done'] == null;

/// Restzeit in Sekunden bis zum Auslösen; nie negativ. «bis» ist die Uhr dieses Geräts, gerechnet aus der Restzeit des Servers.
int afRest(J f, int jetztMs) {
  final r = (((jn(f['bis']) ?? 0) - jetztMs) / 1000).ceil();
  return r < 0 ? 0 : r;
}

/// Was die App zeigt: offene Fragen ohne eigene Antwort und Entscheide anderer zu Fragen, die hier offen waren
List<J> afSichtbar(List<J> fragen, Set<int> gesehen, Set<int> weg) =>
    [for (final f in fragen) if (!weg.contains(ji(f['id'])) && (afOffen(f) || gesehen.contains(ji(f['id'])))) f];

String afEntscheid(J f) {
  final name = js(f['by']).isEmpty ? tr('Einsatzleitung') : js(f['by']);
  return switch (f['done']) {
    'eigenes' => '$name: ${tr('eigenes Ereignis, Alarm ausgelöst')}',
    'nachtrag' => '$name: ${tr('gehört zum laufenden Einsatz')}',
    _ => tr('Ohne Antwort: Alarm ausgelöst'),
  };
}

/// Laufender Einsatz in einer Zeile: Zeit, erste Zeile der Meldung und Adresse
String afEinsatzText(J e) => [
      if (jn(e['at']) != null) fmtT(jn(e['at'])).substring(0, 5),
      js(e['message']).split('\n').first,
      js(e['adr']),
    ].where((x) => x.isNotEmpty).join(' · ');
