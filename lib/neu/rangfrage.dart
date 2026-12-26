// Rückfrage zu einer Rangausnahme (Rangsystem, nur neuer Server): Genügt der Rang nicht, antwortet der Server mit 409 und dem Code
// rang.bestaetigen. Die Brücke fragt dann über [rangFrage] nach und wiederholt dieselbe Anfrage mit rangBestaetigt. Ohne Oberfläche
// (Hintergrunddienst) und beim Nachsenden vorgemerkter Aktionen gibt es keine Rückfrage: Der Fehler bleibt beim Aufrufer.
// Ebenso für fehlende Ausbildungen: Code ausbildung.bestaetigen, [ausbildungFrage] und ausbildungBestaetigt. Fehlt beides, kommt nur
// dieser Code mit dem nötigen Rang; eine Antwort gilt dann für beides.
import 'dart:async';

import 'ausbildungsmangel.dart';

const codeRangBestaetigen = 'rang.bestaetigen', codeRangZuTief = 'rang.zu_tief';
const codeAusbildungBestaetigen = 'ausbildung.bestaetigen', codeAusbildungFehlt = 'ausbildung.fehlt';

/// Der Server nimmt die Anfrage erst mit einer bestätigten Ausnahme an
bool ausnahmeNoetig(String? code) => code == codeRangBestaetigen || code == codeAusbildungBestaetigen;

/// Fehlen Rang oder Ausbildung, sind die gezeigten Sperren veraltet
bool voraussetzungFehlt(String? code) => (code ?? '').startsWith('rang.') || (code ?? '').startsWith('ausbildung.');

/// Texte zu den Codes; der Titel des Servers nennt nicht, wie es weitergeht
const rangFehler = {
  codeRangBestaetigen: 'Der Rang genügt nicht. Ohne Bestätigung wurde nichts geändert.',
  codeRangZuTief: 'Dein Rang genügt dafür nicht. Die Leitung kann dich trotzdem einsetzen.',
};

/// Fragt die Person, ob es als Ausnahme trotzdem gehen soll; [rang] = nötiger Rang, leer wenn unbekannt. Gesetzt in main.dart.
Future<bool> Function(String rang)? rangFrage;

/// Wie [rangFrage] für fehlende Ausbildungen, dazu der Rang, wenn auch er fehlt. Gesetzt in main.dart.
Future<bool> Function(Ausbildungsmangel m)? ausbildungFrage;

const _ohne = #ohneRangfrage;

/// Alles in [f] läuft ohne Rückfrage zu Rang und Ausbildung; der Code kommt als Fehler zurück
Future<T> ohneRangfrage<T>(Future<T> Function() f) => runZoned(f, zoneValues: {_ohne: true});

/// Antwort der Person; ohne Oberfläche immer nein
Future<bool> rangausnahme(String? rang) async {
  final f = rangFrage;
  return f != null && Zone.current[_ohne] != true && await f(rang ?? '');
}

/// Texte zu den Codes der Ausbildungen; ohne Angaben des Servers allgemein
String? ausbildungFehlerText(String code, Ausbildungsmangel? m) => switch (code) {
      codeAusbildungBestaetigen when m == null => 'Es fehlt eine nötige Ausbildung. Ohne Bestätigung wurde nichts geändert.',
      codeAusbildungBestaetigen => trMit('Es fehlt eine nötige Ausbildung: {0}. Ohne Bestätigung wurde nichts geändert.', [m!.text()]),
      codeAusbildungFehlt when m == null => 'Dafür fehlt die nötige Ausbildung.',
      codeAusbildungFehlt => trMit('Dafür fehlt die nötige Ausbildung: {0}.', [m!.text()]),
      _ => null,
    };

Future<bool> ausbildungsausnahme(Ausbildungsmangel? m) async {
  final f = ausbildungFrage;
  return f != null && m != null && Zone.current[_ohne] != true && await f(m);
}
