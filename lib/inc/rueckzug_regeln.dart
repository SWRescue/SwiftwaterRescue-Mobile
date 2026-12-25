// Rückzugsalarm: Bezeichnungen und Regeln ohne Oberfläche, gleich wie in der Web-App und im Server.
import '../i18n.dart' show tr;
import '../rueckzug_merker.dart';
import 'util.dart';

const rzArten = ['wasser', 'gebiet'];
const rzArtName = {'wasser': 'Alle aus dem Wasser', 'gebiet': 'Gebiet räumen'};
const rzArtHinweis = {
  'wasser': 'Der Alarm geht an alle. Wer am Ufer ist, bestätigt nur den Empfang.',
  'gebiet': 'Auch Personen am Ufer verlassen das Gebiet und melden sich in Sicherheit.',
};
const rzGrundName = {'pegel': 'Pegel steigt schnell', 'gewitter': 'Gewitter', 'schwall': 'Schwall', 'anderer': 'Anderer Grund'};
const rzAnfahrtHinweis = 'Du bist auf der Anfahrt: nicht ins Wasser gehen, Weisung der Einsatzleitung abwarten.';

/// So lange wird der Knopf zum Auslösen gehalten
const rzHaltenS = 2;

/// Eigener Stand mit der Antwort, die der Server noch nicht kennt: Das Gerät schweigt, sobald die Person geantwortet hat.
J rzMitAntwort(J ich, String art, String? antwort) {
  if (antwort == null || antwort == rzZugestellt || ich['st'] == 'sicher') return ich;
  if (antwort == rzSicher) return {...ich, 'st': 'sicher', 'ok': 1};
  final wasser = jb(ich['water']) || antwort == rzImWasser, sos = ich['st'] == 'sos';
  return {
    ...ich,
    'st': sos ? 'sos' : 'gesehen',
    'water': wasser ? 1 : 0,
    'ok': !sos && !wasser && (jb(ich['way']) || art == 'wasser') ? 1 : 0,
  };
}

/// Personen in der Reihenfolge des Servers: fehlend, auf der Anfahrt (zählen nicht als gefährdet), in Sicherheit
({List<J> fehlend, List<J> anfahrt, List<J> sicher}) rzGruppen(List<J> l) => (
      fehlend: [for (final p in l) if (!jb(p['way']) && !jb(p['ok'])) p],
      anfahrt: [for (final p in l) if (jb(p['way'])) p],
      sicher: [for (final p in l) if (!jb(p['way']) && jb(p['ok'])) p],
    );

int rzFehlen(J r) {
  final n = (ji(r['all']) ?? 0) - (ji(r['safe']) ?? 0);
  return n < 0 ? 0 : n;
}

String rzStandText(J p) => switch (p['st']) {
      'keine' when p['art'] != 'kraft' => 'per Funk bestätigen',
      'keine' when p['dl_at'] == null => 'kein Empfang gemeldet',
      'keine' => 'keine Antwort',
      'gesehen' => 'gesehen',
      'sicher' => 'sicher',
      _ => 'SOS',
    };

String rzPersonText(J p) => switch (p['art']) {
      'extern' => 'Externe Einsatzkraft',
      'frei' => 'Freie Person der Schicht',
      _ when jb(p['left']) => 'Ausgetreten',
      _ when jb(p['way']) => 'Auf der Anfahrt',
      _ => jb(p['water']) ? 'War im Wasser' : 'Am Ufer',
    };

/// Dauer «m:ss»
String rzDauer(num s) {
  final n = s < 0 ? 0 : s.floor();
  return '${n ~/ 60}:${(n % 60).toString().padLeft(2, '0')}';
}

/// Grund, Zusatz der Einsatzleitung und Signal der Organisation in einer Zeile, für Meldung und Vorlesen
String rzText(J r) => ['${tr(rzGrundName[r['grund']] ?? 'Anderer Grund')}.', js(r['text']), js(r['signal'])].where((x) => x.isNotEmpty).join(' ');
