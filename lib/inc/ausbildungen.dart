// Ausbildungen als Voraussetzung (nur neuer Server mit «Ausbildungen verwenden»): gültige Ausbildungen der Mitglieder, eigene Einträge und
// der Bedarf der Funktionen, gleiche Regeln wie die Web-App. Ausgeschaltet ist [Ausbildungen.an] false und keine Ansicht zeigt etwas.
// Der Server entscheidet; die eigene Karte «Ausbildung» im Profil steht in skills.dart.
import 'package:flutter/widgets.dart' show Widget;

import '../i18n.dart' show tr;
import '../neu/ausbildungsmangel.dart';
import 'ctx.dart' show accRed;
import 'raenge.dart' show RangHinweis, kennungZahl;
import 'util.dart';

typedef _Bedarf = ({List<int> noetig, bool eineGenuegt});
typedef _Eigene = ({bool gueltig, String? bis});

class Ausbildungen {
  Ausbildungen._(this.an, this._namen, this._personen, this._eigene, this._bedarfe);

  static final aus = Ausbildungen._(false, const {}, const {}, const {}, const {});

  /// Antwort von GET ausbildungen; alles andere (älterer Server, nicht eingeschaltet) ergibt [aus]
  factory Ausbildungen.ausJson(Object? j) {
    if (j is! Map || j['an'] != true) return aus;
    List<int> ids(Object? l) => [for (final x in l is List ? l : const []) ?kennungZahl(x)];
    // Eine gelöschte oder deaktivierte Ausbildung verlangt niemand mehr
    final namen = {for (final f in jl(j['ausbildungen'])) if (f['aktiv'] != false) ?kennungZahl(f['id']): js(f['name'])};
    final bedarfe = <String, _Bedarf>{};
    for (final x in jl(j['bedarfe'])) {
      final b = jm(x['bedarf']), noetig = ids(b['faehigkeiten']).where(namen.containsKey).toList();
      // Eine Vorgabe nur für die Vorschläge bei der Ablösung schränkt die Wahl nicht ein
      if (x['nurAbloesung'] != true && noetig.isNotEmpty) {
        bedarfe[_schluessel(js(x['art']), kennungZahl(x['id']), kennungZahl(x['einsatztypId']))] = (noetig: noetig, eineGenuegt: b['eineGenuegt'] == true);
      }
    }
    return Ausbildungen._(
      true,
      namen,
      {for (final p in jl(j['personen'])) ?kennungZahl(p['kontoId']): ids(p['faehigkeiten'])},
      {for (final e in jl(j['eigene'])) ?kennungZahl(e['faehigkeitId']): (gueltig: e['gueltig'] == true, bis: e['gueltigBis'] as String?)},
      bedarfe,
    );
  }

  final bool an;
  final Map<int, String> _namen;
  final Map<int, List<int>> _personen;
  final Map<int, _Eigene> _eigene;
  final Map<String, _Bedarf> _bedarfe;

  static String _schluessel(String art, int? id, int? typ) => '$art:$id:${typ ?? ''}';

  _Bedarf? _bedarf(String art, Object? id, Object? typ) => _bedarfe[_schluessel(art, kennungZahl(id), kennungZahl(typ))];

  /// Gültige Ausbildungen einer Person, soweit sie im Einsatz angezeigt werden
  List<String> von(Object? person) => [for (final f in _personen[kennungZahl(person)] ?? const <int>[]) ?_namen[f]];

  /// Nötige Ausbildungen einer Funktion: «A, B», bei «eine genügt» «A / B»; leer ohne Vorgabe. Arten wie bei den Mindesträngen.
  String text(String art, Object? id, [Object? typ]) {
    final b = _bedarf(art, id, typ);
    return b == null ? '' : b.noetig.map((f) => _namen[f]).join(b.eineGenuegt ? ' / ' : ', ');
  }

  /// Ob eine Person die Vorgabe sicher erfüllt; bekannt sind nur Ausbildungen, die im Einsatz angezeigt werden
  bool erfuellt(Object? person, String art, Object? id, [Object? typ]) {
    final b = _bedarf(art, id, typ), hat = _personen[kennungZahl(person)] ?? const <int>[];
    return b == null || (b.eineGenuegt ? b.noetig.any(hat.contains) : b.noetig.every(hat.contains));
  }

  /// Was mir für die Funktion heute fehlt, sonst null. Ohne Netz zählt der zuletzt geladene Stand.
  Ausbildungsmangel? fehltMir(String art, Object? id, [Object? typ, DateTime? jetzt]) {
    final b = _bedarf(art, id, typ);
    if (b == null) return null;
    final heute = heuteIso(jetzt);
    bool gilt(int f) => switch (_eigene[f]) { final e? => e.gueltig && (e.bis == null || e.bis!.compareTo(heute) >= 0), _ => false };
    final fehlt = b.noetig.where((f) => !gilt(f)).toList();
    if (fehlt.isEmpty || (b.eineGenuegt && fehlt.length < b.noetig.length)) return null;
    return Ausbildungsmangel([for (final f in fehlt) (name: _namen[f]!, bis: _eigene[f]?.bis)], eineGenuegt: b.eineGenuegt);
  }

  /// Hinweis, bevor eine Person die Funktion übernimmt; null, wenn nichts fehlt. [ich]: Bei mir ist bekannt, was fehlt.
  String? hinweis(String art, Object? id, Object? person, {Object? typ, required bool ich}) {
    if (person == null) return null;
    if (ich) {
      final m = fehltMir(art, id, typ);
      return m == null ? null : '⚠ ${trMit('Dafür braucht es eine Ausbildung: {0}. Es geht nur mit bestätigter Ausnahme.', [m.text()])}';
    }
    return erfuellt(person, art, id, typ) ? null : '⚠ ${trMit('Nötige Ausbildung: {0}. Fehlt sie, geht es nur mit bestätigter Ausnahme.', [text(art, id, typ)])}';
  }
}

/// Zeilen bei einer Einsatzkraft: gültige Ausbildungen und, nur für die Einsatzleitung, was für ihre Funktion fehlt
List<Widget> ausbildungZeilen(J p) => [
      if (p['quals'] case final List l when l.isNotEmpty) RangHinweis('🎓 ${l.join(', ')}'),
      if (p['qual_miss'] case final String t) RangHinweis('⚠ ${trMit('Ausbildung fehlt: {0}', [t])}', farbe: accRed),
    ];

/// «Ausbildung: Bootsführer»
String ausbildungNoetig(String namen) => trMit('Ausbildung: {0}', [namen]);

/// Warum eigene Einträge gesperrt sind
String ausbildungGesperrtText() => tr('Für die gesperrten Einträge fehlt dir eine Ausbildung. Die Einsatzleitung kann dich trotzdem einsetzen.');

/// Hinweis beim Reservieren und Ausleihen
String ausbildungReservation(Ausbildungsmangel m) => '⚠ ${m.text()}. ${tr(m.keineAusnahme ? 'Eine Ausnahme ist nicht möglich.' : 'Es braucht eine Freigabe.')}';

/// Fehlende Ausbildung an einer Reservation oder Fahrt (Angaben des Servers); null ohne Lücke
String? ausbildungLuecke(Object? l) {
  if (l is! Map) return null;
  final von = js(l['bestaetigtVon']), was = Ausbildungsmangel.ausJson(l)?.text() ?? js(l['fehlt']);
  return [
    '⚠ ${js(l['person'])}: $was.',
    if (von.isNotEmpty) trMit('Ausnahme von {0}.', [von]),
    if (l['bestaetigungNoetig'] == true) tr(l['keineAusnahme'] == true ? 'Zählt erst wieder, wenn die Ausbildung erneuert ist.' : 'Die Ausnahme ist nochmals zu bestätigen.'),
  ].join(' ');
}
