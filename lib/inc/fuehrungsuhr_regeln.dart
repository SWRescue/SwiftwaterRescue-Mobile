// Führungsuhr, Lagerapport und Pendenzen der Einsatzleitung (SWRescue/SwiftwaterRescue#213, Gegenstück zu pendenzen.ts und lagerapport.ts der
// Web-App), Regeln ohne Oberfläche: Reihenfolge, Marken und Texte der Pendenzen, was nur das Gerät rechnet, Restzeit und Vorschlag für den Rapport.
// Der Server liefert st.cmd = {clock: {on, next, every, rest, n, last}, items: [{id, kind, lvl, since, due, ref, people, v}], fields: [{id, name}]}
// nur der Einsatzleitung bei eingeschalteter Funktion; ein älterer Server liefert nichts, dann fehlt das Fenster ganz.
import 'dart:math' as math;

import '../i18n.dart';
import 'abfang_calc.dart' show AbfZeile;
import 'dienst_regeln.dart' show dStandName, dWertName;
import 'suchstrecken.dart';
import 'swept.dart';
import 'tasks.dart' show taskLine, taskRuns;
import 'util.dart';

/// So viele Minuten schiebt «+ 5 min» den nächsten Rapport und «+ 10 min» eine eigene Pendenz hinaus
const fuhrPlusMin = 5, notizPlusMin = 10;
const rapportMinuten = [10, 20, 30];
const rapportFeldMax = 2000, notizMax = 500;

/// Feld mit der Wahl der nächsten Zeit statt eines Textes, wie auf dem Server
const feldNaechster = 'naechster';

/// Vorgaben des Servers; eigene Felder der Organisation tragen ihren Namen selbst
const _feldName = {'lage': 'Lage', 'absicht': 'Absicht', 'auftraege': 'Aufträge', 'mittel': 'Mittel', feldNaechster: 'Nächster Rapport'};
String rapportFeldName(J f) => js(f['name']).isNotEmpty ? js(f['name']) : tr(_feldName[f['id']] ?? 'Weiteres');

/// Kürzere Reste am Rand des Suchgebiets sind keine Pendenz (m)
const streckeMinM = 100;
const _namenMax = 3;
const _rang = {'dringend': 0, 'faellig': 1, 'hinweis': 2};

class Pendenz {
  const Pendenz({required this.id, required this.art, required this.stufe, this.seit, this.faellig, this.bezug, this.personen = const [], this.werte = const {}, this.strecke});
  factory Pendenz.vomServer(J p) => Pendenz(
      id: js(p['id']), art: js(p['kind']), stufe: js(p['lvl']), seit: jn(p['since']), faellig: jn(p['due']), bezug: ji(p['ref']), personen: jl(p['people']), werte: jm(p['v']));

  /// stufe: dringend, faellig oder hinweis
  final String id, art, stufe;

  /// Unix-Sekunden
  final num? seit, faellig;
  final int? bezug;
  final List<J> personen;
  final J werte;

  /// lohnendste Strecke für einen Auftrag; nur bei Pendenzen des Geräts
  final Suchstrecke? strecke;

  String w(String k) => js(werte[k]);
}

/// Das Dringendste zuoberst, innerhalb der Stufe das Älteste
List<Pendenz> pendGeordnet(Iterable<Pendenz> l) {
  num zeit(Pendenz p) => p.faellig ?? p.seit ?? 0;
  return l.toList()
    ..sort((a, b) {
      final r = (_rang[a.stufe] ?? 2) - (_rang[b.stufe] ?? 2), z = r != 0 ? r : zeit(a).compareTo(zeit(b));
      return z != 0 ? z : a.id.compareTo(b.id);
    });
}

/// Abschnitte und Seiten, auf denen ein laufender Auftrag liegt: «Schlüssel:Seite»
Set<String> beauftragt(List<SwSeg> segs, List<J> auftraege) {
  final l = [
    for (final a in auftraege)
      if (taskRuns(a) && a['place'] == 'abschnitt')
        if (taskLine(a) case final linie when linie.length > 1) (trifft: sweptTaskHit(linie), seiten: swSidesOf(a['side'])),
  ];
  return {
    if (l.isNotEmpty)
      for (final s in segs)
        for (final a in l)
          if (a.trifft(s))
            for (final u in a.seiten) '${s.k}:$u',
  };
}

/// Was nur das Gerät rechnet, weil nur es Gewässernetz, Ampel und Suchqualität kennt. Je Art eine Pendenz mit Anzahl: Einzeln füllte ein
/// grosses Suchgebiet die ganze Liste.
List<Pendenz> geraetependenzen({List<AbfZeile>? plan, List<Suchstrecke> strecken = const [], List<SwSeg> segs = const [], List<J> auftraege = const []}) {
  Pendenz neu(String art, String stufe, J werte, [Suchstrecke? s]) => Pendenz(id: art, art: art, stufe: stufe, werte: werte, strecke: s);
  J abf(List<AbfZeile> l) => {'n': '${l.length}', 'namen': '${l.take(_namenMax).map((z) => z.w.s.name).join(', ')}${l.length > _namenMax ? ' …' : ''}'};
  J str(List<Suchstrecke> l) => {'n': '${l.length}', 'm': '${l.fold(0.0, (n, s) => n + s.meter).round()}'};
  // Ein Vorschlag des Plans besetzt noch nichts: Erst der Auftrag zählt
  final zuSpaet = [for (final z in plan ?? const <AbfZeile>[]) if (z.task != null && z.ampel == 'zuspaet') z];
  final ohne = [for (final z in plan ?? const <AbfZeile>[]) if (z.task == null) z];
  final belegt = beauftragt(segs, auftraege), frei = <Suchstrecke>[];
  for (final s in strecken) {
    // Eine teilweise beauftragte Strecke zählt nur mit dem Rest
    final rest = [for (final x in s.segs) if (!belegt.contains('${x.k}:${s.seite}')) x], m = rest.fold(0.0, (n, x) => n + x.len);
    if (m < streckeMinM) continue;
    frei.add(Suchstrecke(seite: s.seite, stufe: s.stufe, prozent: s.prozent, meter: m, segs: rest, mitte: s.mitte, gewicht: s.gewicht));
  }
  final ufer = [for (final s in frei) if (s.stufe == null && s.seite != 'w') s], gering = [for (final s in frei) if (s.stufe == 0) s];
  return [
    if (zuSpaet.isNotEmpty) neu('abfang_zu_spaet', 'dringend', abf(zuSpaet)),
    if (ohne.isNotEmpty) neu('abfang_offen', 'faellig', abf(ohne)),
    if (ufer.isNotEmpty) neu('ufer_ohne_auftrag', 'faellig', str(ufer), ufer.first),
    if (gering.isNotEmpty) neu('suche_gering', 'hinweis', str(gering), gering.first),
  ];
}

/// Titel der Pendenz; eine gewünschte Ablösung ist noch keine fällige
String pendTitel(Pendenz p) {
  final name = p.w('name'), n = p.w('n');
  return switch (p.art) {
    'auftrag_offen' => 'Auftrag nicht übernommen',
    'bereit_bis' => '«Bereit bis» gefährdet',
    'antwort' => 'Noch keine Antwort auf deine Nachricht',
    'an_leitung' => '$name wartet auf eine Antwort',
    'lebenszeichen' => 'Kein Lebenszeichen von $name',
    'verbindung' => '$name auf Anfahrt: keine Verbindung',
    'eintreffen' => '$name noch nicht eingetroffen',
    'schicht_fehlt' => 'Schicht «$name»: $n nicht eingetroffen',
    'schicht_uebergabe' => 'Schicht «$name»: Übergabe fällig',
    'fahrzeug' => '$name ist gesperrt',
    'abloesung' => p.stufe == 'dringend' ? '$name: Ablösung fällig' : '$name bittet um Ablösung',
    'uebergabe' => '$name hat die Übergabe noch nicht bestätigt',
    'niemand_fuehrt' => 'Niemand führt den Einsatz',
    'posten' => 'Posten $name',
    'kursschiff' => 'Kursschiff kreuzt die Strecke',
    'messung' => 'Nächste Messung',
    'zaehlkontrolle' => 'Zählkontrolle',
    'zaehlung_offen' => 'Zählung geht nicht auf: Differenz $n',
    'abfang_offen' => 'Abfangstellen ohne Auftrag: $n',
    'abfang_zu_spaet' => 'Abfangstellen, Team zu spät: $n',
    'ufer_ohne_auftrag' => 'Uferabschnitte ohne Auftrag: $n',
    'suche_gering' => 'Suche nochmals prüfen: $n Abschnitte',
    'notiz' => p.w('text'),
    // Hochwasser (SWRescue/SwiftwaterRescue#248)
    'stelle_sofort' => 'Einsatzstelle ${p.w('kuerzel')}: sofort, ohne Auftrag',
    'nachfragen' => 'Einsatzstelle ${p.w('kuerzel')}: Nachfragen bei «will bleiben» fällig',
    'kontrolle_nochmals' => 'Kontrollgebiet ${p.w('kuerzel')}, nochmals hin: $n',
    'pegel_ablesung' => 'Pegelpunkt ${p.w('kuerzel')}: Ablesung überfällig',
    // Neuerer Server: nie verschweigen, dass etwas offen ist
    _ => 'Weitere Pendenz: bitte in der Web-App ansehen.',
  };
}

/// Zeile unter dem Titel, schon übersetzt; leer, wenn der Titel alles sagt
String pendDetail(Pendenz p) {
  final auftrag = [p.w('kuerzel'), p.w('titel')].where((x) => x.isNotEmpty).join(' ');
  return switch (p.art) {
    'auftrag_offen' => auftrag,
    'bereit_bis' => [auftrag, if (p.faellig != null) '${tr('Bereit bis')} ${fmtHM(p.faellig)}', if (p.w('offen').isNotEmpty) tr('noch nicht übernommen')].join(' · '),
    'antwort' || 'an_leitung' => '«${p.w('text')}»',
    'fahrzeug' => p.w('text'),
    'posten' => tr(dStandName[p.w('stand')] ?? ''),
    'kursschiff' || 'zaehlkontrolle' => [if (p.faellig != null) fmtHM(p.faellig), p.w('text'), p.w('name')].where((x) => x.isNotEmpty).join(' · '),
    'zaehlung_offen' => p.w('text'),
    // Werte, die bald niemand mehr kennt; als Grenzwert heisst die Wassertemperatur «… unter»
    'messung' => [for (final a in p.w('arten').split(',')) if (a.isNotEmpty) tr(a == 'wassertemperatur' ? 'Wassertemperatur' : dWertName[a] ?? a)].join(' · '),
    'notiz' => [if (p.faellig != null) fmtHM(p.faellig), p.w('name')].where((x) => x.isNotEmpty).join(' · '),
    'pegel_ablesung' => p.w('name'),
    'abfang_offen' || 'abfang_zu_spaet' => p.w('namen'),
    'ufer_ohne_auftrag' || 'suche_gering' => tr('zusammen ${p.w('m')} m'),
    _ => '',
  };
}

const _stand = {'gesehen': 'gesehen', 'zugestellt': 'zugestellt', 'offen': 'noch nicht zugestellt', 'unbekannt': 'Zustellung unbekannt', 'zurueck': 'Kann nicht', 'uebernommen': 'übernommen'};

/// Personen mit Stand der Zustellung, schon übersetzt. Bei Pendenzen zu einer einzelnen Person steht der Name schon im Titel.
String pendPersonen(Pendenz p) => const {'auftrag_offen', 'bereit_bis', 'antwort', 'schicht_fehlt', 'posten', 'pegel_ablesung'}.contains(p.art)
    ? p.personen.map((x) => _stand[x['st']] == null ? js(x['name']) : '${js(x['name'])} (${tr(_stand[x['st']]!)})').join(' · ')
    : '';

/// Marke rechts oben: «6 min» seit dem Beginn, «fällig» beim Termin, sonst «Hinweis»
String pendMarke(Pendenz p, num jetzt) {
  if (p.stufe == 'hinweis') return 'Hinweis';
  if (p.faellig != null) {
    final min = ((p.faellig! - jetzt) / 60).ceil();
    if (min > 0) return 'in $min min';
    // Ist der Termin zugleich der Beginn (z. B. Eintreffzeit), zählt, wie lange er schon vorbei ist
    if (p.seit != p.faellig) return 'fällig';
  }
  final min = p.seit == null ? 0 : ((jetzt - p.seit!) / 60).floor();
  return min > 0 ? '$min min' : 'fällig';
}

/// Fenster, in dem sich die Pendenz erledigen lässt: (Fenster, Text des Knopfs)
(String, String)? pendFenster(Pendenz p) => switch (p.art) {
      'abfang_offen' || 'abfang_zu_spaet' => ('abf', 'Abfangplan'),
      'abloesung' => ('abl', 'Ablösungen'),
      'uebergabe' || 'schicht_uebergabe' || 'niemand_fuehrt' => ('fue', 'Einsatzleitung'),
      'stelle_sofort' || 'nachfragen' => ('stellen', 'Einsatzstelle'),
      'kontrolle_nochmals' => ('stellen', 'Kontrolle'),
      'pegel_ablesung' => ('hw', 'Pegel'),
      'posten' || 'kursschiff' || 'messung' || 'zaehlkontrolle' || 'zaehlung_offen' => ('dienst', 'Posten'),
      _ => null,
    };

/// Restzeit als «04:35»; überfällig mit Minus, ab einer Stunde «1:04:35»
String restzeit(num bis, num jetzt) {
  final s = (bis - jetzt).round(), b = s.abs(), h = b ~/ 3600;
  String zwei(int n) => '$n'.padLeft(2, '0');
  return '${s < 0 ? '−' : ''}${h > 0 ? '$h:' : ''}${zwei(b % 3600 ~/ 60)}:${zwei(b % 60)}';
}

/// Wahl des Takts; der Takt der Organisation ist immer dabei
List<int> rapportTakte(int takt) => {...rapportMinuten, takt}.toList()..sort();

/// Verschoben wird ab dem Termin; ist er schon da oder fehlt er, ab jetzt
num notizVerschoben(num? faellig, num jetzt) => math.max(faellig ?? 0, jetzt) + notizPlusMin * 60;

/// Nächster Zeitpunkt mit dieser Uhrzeit: Erinnern lässt sich nur in der Zukunft
DateTime notizTermin(int h, int min, DateTime jetzt) {
  final d = DateTime(jetzt.year, jetzt.month, jetzt.day, h, min);
  return d.isAfter(jetzt) ? d : DateTime(jetzt.year, jetzt.month, jetzt.day + 1, h, min);
}

/// Vorschlag je Feld, schon übersetzt; für «Absicht» und eigene Felder der Organisation gibt es keinen.
/// [geraet] = Gerätewerte wie bei der Übergabe (ueGeraet), [an] = Empfänger eines Auftrags
Map<String, String> rapportVorschlag({
  required String meldung,
  List<J> rettlinge = const [],
  J geraet = const {},
  List<J> auftraege = const [],
  required String Function(J) an,
  List<J> kraefte = const [],
  int externe = 0,
  List<String> fahrzeuge = const [],
}) {
  final gerettet = rettlinge.where((r) => r['rescued_at'] != null).length, da = kraefte.where((p) => p['left_at'] == null && p['mode'] != 'declined');
  final weg = da.where((p) => p['anf'] is Map).length;
  final lage = [
    meldung.trim().replaceFirst(RegExp(r'[.\s]+$'), ''),
    if (rettlinge.isNotEmpty) tr('${rettlinge.length - gerettet} vermisst, $gerettet gerettet'),
    if ((jd(geraet['m']) ?? 0) > 0) '${tr('Suchgebiet')} ${(jd(geraet['m'])! / 1000).toStringAsFixed(1)} km',
    if (geraet['l'] != null && geraet['r'] != null) tr('Abgesucht: linkes Ufer ${geraet['l']} %, rechtes Ufer ${geraet['r']} %'),
  ].where((x) => x.isNotEmpty);
  final laufend = auftraege.where(taskRuns).toList()..sort((a, b) => (ji(a['nr']) ?? 0) - (ji(b['nr']) ?? 0));
  String auftrag(J a) => '${js(a['code'])} ${js(a['title'])}${an(a).isEmpty ? '' : ': ${an(a)}'}${a['st'] == 'open' ? ' (${tr('noch nicht übernommen')})' : ''}';
  final mittel = [
    tr('${da.length - weg} im Einsatz'),
    if (weg > 0) tr('$weg unterwegs'),
    if (externe > 0) tr('$externe Externe'),
    if (fahrzeuge.isNotEmpty) '${tr('Fahrzeuge')}: ${fahrzeuge.join(', ')}',
  ];
  String kurz(String x) => x.length > rapportFeldMax ? '${x.substring(0, rapportFeldMax - 1)}…' : x;
  return {
    'lage': lage.isEmpty ? '' : kurz('${lage.join('. ')}.'),
    'auftraege': kurz(laufend.isEmpty ? tr('Keine laufenden Aufträge') : laufend.map(auftrag).join('; ')),
    'mittel': kurz(mittel.join(', ')),
  };
}
