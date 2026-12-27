// Übergabe der Einsatzleitung (SWRescue/SwiftwaterRescue#217, Gegenstück zu uebergabe.ts der Web-App), Regeln ohne Oberfläche:
// welcher Hinweis gilt, Punkte der Zusammenfassung als Text und was nur das Gerät rechnet.
// Der Server liefert st.fue = {id, name, since, dep, dep_name, ext: {org, name}, ver, may, offer: {id, from, from_name, to, to_name, at},
// shift: {id, name, shift}}. Ein älterer Server liefert nichts, dann fehlt die Funktion ganz.
import '../i18n.dart';
import 'abfang_calc.dart' show AbfZeile;
import 'hochwasser_regeln.dart';
import 'stellen_regeln.dart';
import 'see.dart';
import 'swept.dart' show SwSeg;
import 'util.dart';

/// Teile der Zusammenfassung in der Reihenfolge der Anzeige: Schlüssel, Titel, Text ohne Punkte
const ueTeile = [
  ('lage', 'Lage', 'Keine Angaben'),
  ('offenes', 'Offen', 'Nichts offen'),
  ('risiken', 'Risiken', 'Keine bekannt'),
  ('kraefte', 'Kräfte und Mittel', 'Keine Angaben'),
];

/// So lange wartet die bisherige Leitung ohne Hinweis auf die Antwort, wie auf dem Server (s)
const ueAntwortNach = 180;

/// Was nur das Gerät rechnet: Suchgebiet (m), Absuche je Ufer (%) und Stand des Abfangplans
J ueGeraet(List<SwSeg> segs, List<AbfZeile>? plan, [List<Suchfeld> felder = const []]) {
  final see = felderstand(felder);
  double summe(Iterable<SwSeg> l) => l.fold(0, (a, x) => a + x.len);
  final m = summe(segs);
  int? anteil(String seite) => m <= 0 ? null : (summe(segs.where((x) => x.sides[seite]!.at != null)) / m * 100).round();
  return {
    'm': m <= 0 ? null : m.round(),
    'l': anteil('l'),
    'r': anteil('r'),
    // Ein Vorschlag des Plans besetzt noch nichts: Erst der Auftrag zählt
    'free': plan?.where((z) => z.task == null).length,
    'late': plan?.where((z) => z.task != null && z.ampel == 'zuspaet').length,
    if (see != null) ...{'sf': see.abgesucht, 'sfa': see.gesamt}, // Suche am See
  };
}

J uePunkt(String teil, String art, Map<String, String> werte, [bool warnung = false]) => {'part': teil, 'kind': art, 'v': werte, 'warn': warnung ? 1 : 0};

/// Gerätewerte als Punkte für die Vorschau; beim Anbieten setzt der Server dieselben
List<J> ueGeraetPunkte(J g) => [
      if ((jd(g['m']) ?? 0) > 0) uePunkt('lage', 'suchgebiet', {'km': (jd(g['m'])! / 1000).toStringAsFixed(1)}),
      if (g['l'] != null && g['r'] != null) uePunkt('lage', 'absuche', {'links': '${g['l']}', 'rechts': '${g['r']}'}),
      if ((ji(g['sfa']) ?? 0) > 0) uePunkt('lage', 'suchfelder', {'n': '${g['sf']}', 'von': '${g['sfa']}'}),
      if ((ji(g['free']) ?? 0) > 0) uePunkt('offenes', 'abfang_unbesetzt', {'n': '${g['free']}'}, true),
      if ((ji(g['late']) ?? 0) > 0) uePunkt('offenes', 'abfang_zu_spaet', {'n': '${g['late']}'}, true),
    ];

/// Uhrzeit eines ISO-Zeitpunkts, an einem anderen Tag mit Datum
String ueZeit(Object? iso, [DateTime? jetzt]) {
  final d = DateTime.tryParse(js(iso))?.toLocal();
  if (d == null) return js(iso);
  final j = jetzt ?? DateTime.now(), ts = d.millisecondsSinceEpoch / 1000;
  return d.year == j.year && d.month == j.month && d.day == j.day ? fmtHM(ts) : fmtDT(ts);
}

/// Ein Punkt der Zusammenfassung als Text in der Sprache der App; Tempo in der gewählten Einheit
String uePunktText(J p, String einheit) {
  final v = jm(p['v']), art = js(p['kind']);
  String w(String k) => js(v[k]);
  String zeit(String k) => ueZeit(v[k]);
  final nr = '#${w('nummer')}${w('name').isEmpty ? '' : ' ${w('name')}'}';
  String auftrag(String stand) => ['${w('kuerzel')}: ${w('titel')}', tr(stand), if (w('bis').isNotEmpty) tr('bereit bis ${zeit('bis')}')].join(', ');
  return switch (art) {
    'vermisst' || 'vermisst_unbekannt' => '${tr('Vermisst')}: $nr',
    'standort_bekannt' || 'standort_bekannt_unbekannt' => '${tr('Standort bekannt')}: $nr',
    'gerettet' => '${tr('Gerettet')}: ${w('n')}',
    'sichtung' => tr('Letzte Sichtung ${zeit('zeit')}'),
    'fliess' => '${tr('Fliessgeschwindigkeit')} ${fmtSpd(jd(v['ms']), einheit)}',
    'suchgebiet' => '${tr('Suchgebiet')} ${w('km')} km',
    'absuche' => tr('Abgesucht: linkes Ufer ${w('links')} %, rechtes Ufer ${w('rechts')} %'),
    'suchfelder' => tr('Suchfelder am See: ${w('n')} von ${w('von')} abgesucht'),
    'auftrag_offen' || 'auftrag_offen_bis' => auftrag('offen'),
    'auftrag_uebernommen' || 'auftrag_uebernommen_bis' => auftrag('übernommen'),
    'auftraege_weitere' => tr('${w('n')} weitere Aufträge'),
    'abfang_unbesetzt' => tr('Abfangplan: ${w('n')} Stellen ohne Auftrag'),
    'abfang_zu_spaet' => tr('Abfangplan: ${w('n')} Stellen zu spät besetzt'),
    'nachricht' => '${tr('Unbeantwortet')}, ${w('name')} ${zeit('zeit')}: «${w('text')}»',
    'nachrichten_weitere' => tr('${w('n')} weitere unbeantwortete Nachrichten'),
    'vor_ort' => '${w('n')} ${tr('vor Ort')}',
    'unterwegs' => tr('${w('n')} unterwegs, ${w('reagieren')} können reagieren'),
    'unvollstaendig' => tr('Ein Teil der Angaben fehlt. Bitte direkt prüfen.'),
    'notruf' => tr('Notruf ${w('name')}, ${zeit('zeit')}, nicht quittiert'),
    'notruf_quittiert' => tr('Notruf ${w('name')}, ${zeit('zeit')}, quittiert von ${w('von')}'),
    'totmann_stillstand' => tr('Totmann: ${w('name')} bewegt sich nicht seit ${zeit('zeit')}'),
    'totmann_verloren' => tr('Totmann: Verbindung zu ${w('name')} verloren seit ${zeit('zeit')}'),
    'wasserzeit' => tr('${w('name')} im Wasser seit ${zeit('seit')}'),
    'wasserzeit_lang' => tr('${w('name')} zu lange im Wasser, seit ${zeit('seit')}'),
    'abfluss' => '${w('name')}: ${w('wert')} m³/s',
    'pegel' => '${w('name')}: ${w('wert')} m',
    'pegelwarnung' => tr('Pegelwarnung ${w('name')}, ${zeit('zeit')}'),
    'unwetter' || 'unwetter_bis' => ['${tr('Unwetter')}: ${tr(w('typ'))}', tr('Stufe ${w('stufe')}'), if (w('bis').isNotEmpty) '${tr('bis')} ${zeit('bis')}'].join(', '),
    'fahrzeuge_bereit' => tr('${w('n')} Fahrzeuge einsatzbereit'),
    'fahrzeug_eingeschraenkt' => '${w('name')}: ${tr('eingeschränkt einsatzbereit')}',
    'fahrzeug_nicht_einsatzbereit' => '${w('name')}: ${tr('nicht einsatzbereit')}',
    'material_fehlt' => '${w('name')}: ${tr('${w('n')} Material fehlt')}',
    'material_ausgeliehen' => tr('${w('n')} Material ausgeliehen'),
    'rapport' => tr('Nächster Lagerapport ${zeit('zeit')}'),
    'notiz' => '${tr('Notiz')}: ${w('text')}',
    'notiz_bis' => '${tr('Notiz')}, ${zeit('zeit')}: ${w('text')}',
    'notizen_weitere' => tr('${w('n')} weitere Notizen'),
    'schicht' => tr('Nächste Schicht ${w('name')}, ${zeit('zeit')}: ${w('n')} eingeteilt'),
    // Hochwasser (SWRescue/SwiftwaterRescue#248)
    'bilanz' => tr('Personen: ${w('gemeldet')} gemeldet, ${w('offen')} offen, ${w('sicher')} in Sicherheit, ${w('bleiben')} wollen bleiben'),
    'bilanz_unbekannt' => tr('Stellen mit unbekannter Anzahl Personen: ${w('n')}'),
    'flaeche' => tr('Überflutete Fläche ${w('ha')} ha, Stand ${zeit('zeit')}'),
    'flaeche_leer' => tr('Kein Wasser mehr in der Fläche, Stand ${zeit('zeit')}'),
    'stelle' => tr('${w('kuerzel')}: ${tr(dringlichkeiten[w('dringlichkeit')] ?? '')}, ${tr(stellenStand[w('stand')] ?? '')}, gemeldet ${zeit('seit')}'),
    'stellen_weitere' => tr('${w('n')} weitere offene Einsatzstellen'),
    'nachfragen' => tr('${w('kuerzel')}: will bleiben, nochmals nachfragen ${zeit('zeit')}'),
    'kontrolle' => tr('${w('kuerzel')}: ${w('n')} von ${w('von')} Häusern kontrolliert'),
    'kontrolle_nochmals' => tr('${w('kuerzel')}: ${w('n')} von ${w('von')} Häusern kontrolliert, nochmals hin: ${w('nochmals')}'),
    'wegsperre' => tr('Sperre (${tr(sperrGruende[w('sperrgrund')] ?? '')}) seit ${zeit('seit')}, gesperrt für ${tr(sperrGeltung[w('geltung')] ?? '')}'),
    'gefahr' => tr('Gefahr: ${tr(gefahrenArten[w('gefahr')] ?? '')}, seit ${zeit('seit')}'),
    'schmutzwasser' => tr('Verschmutztes Wasser: Reinigung offen bei ${w('name')}, Kontakt ${zeit('zeit')}'),
    'pegelpunkt' => tr('Pegelpunkt ${w('kuerzel')} ${w('name')}: ${w('wert')}, abgelesen ${zeit('zeit')}'),
    'pegelpunkt_faellig' => tr('Pegelpunkt ${w('kuerzel')} ${w('name')}: ${w('wert')}, letzte Ablesung ${zeit('zeit')}, neue überfällig'),
    // Neuerer Server: nie verschweigen, dass es noch etwas gibt
    _ => tr('Weitere Angabe: bitte in der Web-App ansehen.'),
  };
}

/// Stand je Person eines Auftrags aus «Name|stand;…»
String uePersonen(J p) => js(jm(p['v'])['personen'])
    .split(';')
    .where((x) => x.isNotEmpty)
    .map((x) {
      final t = x.split('|');
      return '${t[0]}: ${tr(switch (t.length > 1 ? t[1] : '') {
        'gesehen' => 'gesehen',
        'zugestellt' => 'zugestellt',
        'offen' => 'noch nicht zugestellt',
        'uebernommen' => 'übernommen',
        _ => 'unbekannt',
      })}';
    })
    .join(' · ');

typedef FueHinweis = ({String art, String name, String schicht});

/// Wichtigster Hinweis zur Führung für die lesende Person: angebot, wartet, niemand oder schicht; null = keiner
FueHinweis? fueHinweis(J? f, int ich, num jetzt) {
  if (f == null) return null;
  if (f['offer'] is Map) {
    final a = jm(f['offer']);
    if (ji(a['to']) == ich) return (art: 'angebot', name: js(a['from_name']), schicht: '');
    if (ji(a['from']) == ich) return jetzt - (jn(a['at']) ?? jetzt) >= ueAntwortNach ? (art: 'wartet', name: js(a['to_name']), schicht: '') : null;
  }
  if (f['id'] == null) return jb(f['may']) ? (art: 'niemand', name: '', schicht: '') : null;
  if (ji(f['id']) != ich || f['shift'] is! Map || f['offer'] is Map) return null;
  final v = jm(f['shift']);
  return (art: 'schicht', name: js(v['name']), schicht: js(v['shift']));
}
