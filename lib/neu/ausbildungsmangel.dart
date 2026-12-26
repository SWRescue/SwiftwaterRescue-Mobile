// Fehlende Ausbildungen, wie sie der neue Server nennt (Fehler ausbildung.bestaetigen, ausbildung.fehlt und fahrt.ausbildung, Katalog der
// Reservationen, Vermerk an einer Reservation oder Fahrt), und die Texte dazu.
import '../i18n.dart';

/// Texte mit {0}, {1} … in einem Durchgang füllen: Ein Name darf selbst wie ein Platzhalter aussehen
String trMit(String vorlage, List<String> werte) => tr(vorlage).replaceAllMapped(RegExp(r'\{(\d)\}'), (x) => werte[int.parse(x[1]!)]);

/// Heutiges Datum der Ortszeit als JJJJ-MM-TT
String heuteIso([DateTime? jetzt]) {
  final d = jetzt ?? DateTime.now();
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Eine fehlende Ausbildung; [bis] = letzter gültiger Tag (JJJJ-MM-TT), wenn sie abgelaufen ist oder im Zeitraum abläuft
typedef FehlendeAusbildung = ({String name, String? bis});

class Ausbildungsmangel {
  const Ausbildungsmangel(this.fehlend, {this.eineGenuegt = false, this.keineAusnahme = false, this.rang});

  /// Angaben eines Fehlers («ausbildungen») oder eines DTO («fehlend»); null, wenn keine Ausbildung genannt ist
  static Ausbildungsmangel? ausJson(Object? j) {
    if (j is! Map) return null;
    final l = j['ausbildungen'] ?? j['fehlend'];
    if (l is! List) return null;
    final fehlend = <FehlendeAusbildung>[
      for (final f in l.whereType<Map>())
        if (f['name'] is String) (name: f['name'] as String, bis: f['gueltigBis'] is String && '${f['gueltigBis']}'.length >= 10 ? '${f['gueltigBis']}'.substring(0, 10) : null),
    ];
    return fehlend.isEmpty
        ? null
        : Ausbildungsmangel(fehlend, eineGenuegt: j['eineGenuegt'] == true, keineAusnahme: j['keineAusnahme'] == true, rang: j['rang'] is String ? j['rang'] as String : null);
  }

  final List<FehlendeAusbildung> fehlend;

  /// Eine davon würde genügen, sonst braucht es alle
  final bool eineGenuegt;

  /// Bei Planung, Reservation und Ausleihe lässt sich keine Ausnahme bestätigen
  final bool keineAusnahme;

  /// Nötiger Rang, wenn auch er fehlt
  final String? rang;

  Map<String, dynamic> toJson() => {
        'ausbildungen': [for (final f in fehlend) {'name': f.name, 'gueltigBis': f.bis}],
        'eineGenuegt': eineGenuegt,
        'keineAusnahme': keineAusnahme,
        'rang': rang,
      };

  /// «Bootsführer abgelaufen am 31.08.2026, Erste Hilfe fehlt»
  String text([DateTime? jetzt]) {
    final heute = heuteIso(jetzt);
    final t = [
      for (final f in fehlend)
        if (f.bis case final b?)
          trMit(b.compareTo(heute) < 0 ? '{0} abgelaufen am {1}' : '{0} nur gültig bis {1}', [f.name, b.split('-').reversed.join('.')])
        else
          trMit('{0} fehlt', [f.name]),
    ].join(', ');
    return eineGenuegt && fehlend.length > 1 ? '$t (${tr('eine genügt')})' : t;
  }

  /// Rückfrage vor einer Ausnahme; fehlt auch der Rang, steht beides in einer Frage
  String get frage => rang == null
      ? trMit('Dafür braucht es eine Ausbildung: {0}. Als Ausnahme trotzdem? Die Ausnahme wird festgehalten.', [text()])
      : trMit('Der Rang genügt nicht, nötig ist mindestens «{0}». Zudem braucht es eine Ausbildung: {1}. Als Ausnahme trotzdem? Die Ausnahme wird festgehalten.', [rang!, text()]);
}
