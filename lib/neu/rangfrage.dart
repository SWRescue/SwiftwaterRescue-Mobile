// Rückfrage zu einer Rangausnahme (Rangsystem, nur neuer Server): Genügt der Rang nicht, antwortet der Server mit 409 und dem Code
// rang.bestaetigen. Die Brücke fragt dann über [rangFrage] nach und wiederholt dieselbe Anfrage mit rangBestaetigt. Ohne Oberfläche
// (Hintergrunddienst) und beim Nachsenden vorgemerkter Aktionen gibt es keine Rückfrage: Der Fehler bleibt beim Aufrufer.
import 'dart:async';

const codeRangBestaetigen = 'rang.bestaetigen', codeRangZuTief = 'rang.zu_tief';

/// Texte zu den Codes; der Titel des Servers nennt nicht, wie es weitergeht
const rangFehler = {
  codeRangBestaetigen: 'Der Rang genügt nicht. Ohne Bestätigung wurde nichts geändert.',
  codeRangZuTief: 'Dein Rang genügt dafür nicht. Die Leitung kann dich trotzdem einsetzen.',
};

/// Fragt die Person, ob es als Ausnahme trotzdem gehen soll; [rang] = nötiger Rang, leer wenn unbekannt. Gesetzt in main.dart.
Future<bool> Function(String rang)? rangFrage;

const _ohne = #ohneRangfrage;

/// Alles in [f] läuft ohne Rückfrage; rang.bestaetigen kommt als Fehler zurück
Future<T> ohneRangfrage<T>(Future<T> Function() f) => runZoned(f, zoneValues: {_ohne: true});

/// Antwort der Person; ohne Oberfläche immer nein
Future<bool> rangausnahme(String? rang) async {
  final f = rangFrage;
  return f != null && Zone.current[_ohne] != true && await f(rang ?? '');
}
