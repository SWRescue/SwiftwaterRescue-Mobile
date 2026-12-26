// Rangsystem (nur neuer Server mit eingeschaltetem Rangsystem): Ränge der Mitglieder und Mindestränge der Funktionen, gleiche Regeln
// wie die Web-App. Ist es aus, ist [Raenge.an] false und keine Ansicht zeigt etwas. Ein Rang gibt keine Rechte; der Server entscheidet.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../i18n.dart';
import '../neu/ids.dart';
import 'util.dart';

class Rang {
  const Rang(this.name, this.kuerzel, this.stufe);
  final String name, kuerzel;

  /// Höher = höherer Rang, gleiche Stufe = gleichwertig
  final int stufe;
}

/// Kennung als Zahl: Die Einsatz-App rechnet mit Zahlen, Fahrten und Reservationen mit GUIDs
int? kennungZahl(Object? id) => id is String && id.contains('-') ? Ids.zahl(id) : ji(id);

class Raenge {
  Raenge._(this.an, this._raenge, this._personen, this._mindest);

  static final aus = Raenge._(false, const {}, const {}, const {});

  /// Antwort von GET raenge; alles andere (älterer Server, nicht eingeschaltet) ergibt [aus]
  factory Raenge.ausJson(Object? j) {
    if (j is! Map || j['an'] != true) return aus;
    return Raenge._(
      true,
      {for (final r in jl(j['raenge'])) ?kennungZahl(r['id']): Rang(js(r['name']), js(r['kuerzel']), ji(r['stufe']) ?? 0)},
      {for (final p in jl(j['personen'])) ?kennungZahl(p['kontoId']): ?kennungZahl(p['rangId'])},
      {for (final x in jl(j['mindestraenge'])) _schluessel(js(x['art']), kennungZahl(x['id']), kennungZahl(x['einsatztypId'])): ?kennungZahl(x['rangId'])},
    );
  }

  final bool an;
  final Map<int, Rang> _raenge;
  final Map<int, int> _personen;
  final Map<String, int> _mindest;

  static String _schluessel(String art, int? id, int? typ) => '$art:$id:${typ ?? ''}';

  Rang? rang(Object? id) => _raenge[kennungZahl(id)];

  /// Heutiger Rang einer Person
  Rang? von(Object? person) => rang(_personen[kennungZahl(person)]);

  /// Ohne Rang gilt Stufe 0, also unter jedem Mindestrang
  int stufe(Object? person) => von(person)?.stufe ?? 0;

  /// art: fuehrung, uebung (id = Einsatztyp), spezialrolle, einrueckoption (dazu [typ] = Einsatztyp), fahrzeug, material
  Rang? mindestrang(String art, Object? id, [Object? typ]) => rang(_mindest[_schluessel(art, kennungZahl(id), kennungZahl(typ))]);

  /// Der nötige Rang, falls die Person ihn nicht erreicht, sonst null
  Rang? fehlt(Object? person, Rang? noetig) => noetig != null && stufe(person) < noetig.stufe ? noetig : null;

  Rang? fehltFuer(String art, Object? id, Object? person, [Object? typ]) => fehlt(person, mindestrang(art, id, typ));

  /// Nötiger Rang, wenn die Person die Funktion nicht selbst wählen kann. Mit Leitungsrechten ([leitung]) oder für eine Leitungsfunktion,
  /// solange niemand führt, fragt stattdessen der Server nach.
  Rang? gesperrt(String art, Object? id, Object? typ, {required Object? person, required bool leitung, required bool leitungsfunktion, required bool niemandFuehrt}) =>
      leitung || (niemandFuehrt && leitungsfunktion) ? null : fehltFuer(art, id, person, typ);
}

String _mit(String vorlage, String rang) => tr(vorlage).replaceAll('{0}', rang);

/// «ab Rang Offizier»
String rangAb(Rang r) => _mit('ab Rang {0}', r.name);

/// Hinweis vor einer Handlung, für die der Server eine Bestätigung verlangt
String rangNoetig(Rang r) => '⚠ ${_mit('Nötig ist mindestens «{0}». Es geht nur mit bestätigter Ausnahme.', r.name)}';

/// Hinweis beim Reservieren
String rangFreigabe(Rang r) => '⚠ ${_mit('erst ab Rang {0}, sonst nur mit Freigabe', r.name)}';

/// Text der Rückfrage; [rang] leer = der Server nannte ihn nicht
String rangFrageText(String rang) => rang.isEmpty
    ? tr('Der Rang genügt nicht. Als Ausnahme trotzdem? Die Ausnahme wird festgehalten.')
    : _mit('Der Rang genügt nicht, nötig ist mindestens «{0}». Als Ausnahme trotzdem? Die Ausnahme wird festgehalten.', rang);

/// Warum eigene Einträge gesperrt sind
String rangGesperrtText(Rang? meiner) => meiner == null
    ? tr('Für die gesperrten Einträge brauchst du einen Rang. Die Einsatzleitung kann dich trotzdem einsetzen.')
    : _mit('Für die gesperrten Einträge genügt dein Rang ({0}) nicht. Die Einsatzleitung kann dich trotzdem einsetzen.', meiner.name);

/// Zu tiefer Rang an einer Reservation oder Fahrt (Angaben des Servers); null ohne Lücke
String? rangLuecke(Object? l) {
  if (l is! Map) return null;
  final von = js(l['bestaetigtVon']);
  // in einem Durchgang ersetzen: Ein Name darf selbst wie ein Platzhalter aussehen
  final werte = [js(l['person']), js(l['rang']).isEmpty ? tr('ohne Rang') : js(l['rang']), js(l['noetig'])];
  final t = tr('{0}: {1}, nötig ist mindestens {2}.').replaceAllMapped(RegExp(r'\{(\d)\}'), (x) => werte[int.parse(x[1]!)]);
  return '⚠ $t${von.isEmpty ? '' : ' ${tr('Ausnahme von {0}.').replaceAll('{0}', von)}'}';
}

/// Hinweiszeile zu Rang oder Ausbildung; Rang-, Ausbildungs- und Personennamen werden nicht übersetzt
class RangHinweis extends StatelessWidget {
  const RangHinweis(this.text, {super.key, this.farbe});
  final String text;
  final Color? farbe;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.only(top: 3), child: m.Text(text, style: TextStyle(color: farbe ?? Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)));
}
