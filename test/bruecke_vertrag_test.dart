import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Vertragstest der Brücke (ADR 0043): Jeder Pfad, den lib/neu gegen den neuen Server aufruft,
/// muss im API-Vertrag api/swiftwater.json stehen (gekürzte Kopie aus dem Server-Repo, ADR 0048). Ein umbenannter oder entfernter
/// Endpunkt fällt so schon im Build auf und nicht erst auf dem Gerät.
void main() {
  test('Felder der Verfügbarkeitsanfragen stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('VerfuegbarkeitsanfrageDto'), containsAll(['id', 'bezug', 'von', 'bis', 'antwort', 'zusageVon', 'zusageBis']));
    expect(felder('VerfuegbarkeitsantwortAnfrage'), unorderedEquals(['antwort', 'von', 'bis']));
  });

  test('Felder des Funkplans stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('FunkDto'), containsAll(['rufnamen', 'stand']));
    expect(felder('FunkKanalDto'), containsAll(['funkgeraet', 'nurFunkgeraet', 'gewechselt']));
    expect(felder('FunkgeraetDto'), unorderedEquals(['kanal', 'ausweichkanal', 'zone', 'sprechgruppe', 'hinweis']));
    expect(felder('RufnameDto'), containsAll(['kontoId', 'name', 'rufname', 'quelle', 'mehrfach']));
    expect(felder('FunkgeraetAnfrage'), ['funkgeraet']);
    expect(felder('RufnameAnfrage'), ['rufname']);
  });

  test('Felder der Kartenknöpfe stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('KartenknoepfeDto'), containsAll(['vorgaben', 'handy', 'computer']));
    expect(felder('KartenknopfVorgabeDto'), containsAll(['einsatztypId', 'knoepfe']));
    expect(felder('KartenknopfwahlDto'), containsAll(['zusaetzlich', 'entfernt', 'reihenfolge']));
  });

  test('Felder des Gefahrenkatasters stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    final schemas = (j['components'] as Map)['schemas'] as Map;
    Iterable<Object?> felder(String s) => ((schemas[s] as Map)['properties'] as Map).keys;
    expect(felder('StellenvorschlagDto'), containsAll(['id', 'name', 'gruppe', 'art', 'vorgeschlagen', 'zustand', 'grund']));
    expect(felder('StellenvorschlagAnfrage'), unorderedEquals(['name', 'beschreibung', 'breite', 'laenge', 'gruppe', 'art', 'ufer', 'fotos', 'einsatzfoto']));
    final stelle = schemas.values.whereType<Map>().map((s) => (s['properties'] as Map?)?.keys ?? const <Object?>[]).where((f) => f.contains('messgroesse') && f.contains('stufen') && f.contains('messwert'));
    expect(stelle.single, containsAll(['gruppe', 'art', 'abschnitt', 'ufer', 'beurteilung', 'stationId', 'kontrolliert', 'fotos']));
  });

  test('Felder der Rundgänge stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    final schemas = (j['components'] as Map)['schemas'] as Map;
    Iterable<Object?> felder(String s) => ((schemas[s] as Map)['properties'] as Map).keys;
    expect(felder('RundgangDto'), containsAll(['id', 'name', 'beginn', 'bemerkung', 'stand', 'stellen', 'erledigt', 'personen']));
    expect(felder('RundgangdetailDto'), containsAll(['rundgang', 'stellen', 'eingeteilt']));
    expect(felder('RundgangstelleDto'),
        containsAll(['id', 'name', 'beschreibung', 'gruppe', 'art', 'ufer', 'breite', 'laenge', 'abfluss', 'abflussZeit', 'ueberSchwelle', 'hochwasserOhneKontrolle', 'letztesFoto', 'kontrolle']));
    expect(felder('StellenkontrolleAnfrage'), unorderedEquals(['id', 'stelleId', 'ergebnis', 'bemerkung', 'zeit', 'fotos']));
    expect(felder('StellenfotoAnfrage'), unorderedEquals(['bild', 'vorschau', 'aufnahme']));
    expect((schemas['Rekoergebnis'] as Map)['enum'], ['Unveraendert', 'Veraendert', 'NichtMehrDa', 'NichtErreichbar']);
  });

  test('Felder der Vorwarnungen stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('LaufendeVorwarnungDto'), containsAll(['id', 'name', 'text', 'gemeldet', 'meineAntwort', 'bereit', 'nichtVerfuegbar', 'persoenlich']));
    expect(felder('VorwarnantwortAnfrage'), ['bereit']);
    expect(felder('MeineVorwarnungenDto'), ['erhalten']);
  });

  test('Felder der Mitteilungen stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('MeineMitteilungenDto'), contains('mitteilungen'));
    expect(felder('MitteilungDto'), containsAll(['id', 'titel', 'text', 'von', 'gesendet', 'sichtbarBis', 'bearbeitet', 'kenntnisnahme', 'namenSichtbar', 'gelesen', 'bestaetigt', 'dokument']));
    expect(felder('MitteilungsdokumentDto'), containsAll(['id', 'titel']));
    expect(felder('MitteilungenGelesenAnfrage'), ['ids']);
    expect(felder('MitteilungsmeldungAnfrage'), ['eingeschaltet']);
    expect(felder('MitteilungsmeldungDto'), containsAll(['eingeschaltet', 'abschaltenErlaubt']));
  });

  test('Felder der Nachsorge stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('EinsatzBeendenAnfrage'), ['belastend']);
    expect(felder('NachsorgeDto'), containsAll(['kennzeichenbar', 'moeglich', 'gekennzeichnet', 'kontakteVorhanden', 'schichten', 'leitung']));
    expect(felder('NachsorgeSchichtDto'), containsAll(['id', 'name', 'gekennzeichnet']));
    expect(felder('NachsorgeLeitungDto'), containsAll(['kennzeichnungen', 'anfrage']));
    expect(felder('NachsorgeKennzeichnungDto'), containsAll(['schichtId', 'schicht', 'tag', 'hinweise', 'persoenlichInformieren', 'nichtZugestellt']));
    expect(felder('NachsorgeHinweisDto'), containsAll(['nummer', 'termin', 'gesendet']));
    expect(felder('NachsorgeEinsatzDto'), containsAll(['einsatzId', 'typname', 'typfarbe', 'meldung', 'alarmzeit', 'nachsorge']));
    expect(felder('UnterstuetzungDto'), containsAll(['aktiv', 'einleitung', 'kontakte']));
    expect(felder('UnterstuetzungskontaktDto'), containsAll(['id', 'name', 'telefon', 'eMail', 'link', 'beschreibung', 'erreichbarkeit']));
  });

  test('Felder der Notfallkontakte stehen im Vertrag', () {
    final j = jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map;
    Iterable<Object?> felder(String s) => (((j['components'] as Map)['schemas'] as Map)[s]['properties'] as Map).keys;
    expect(felder('MeineNotfallkontakteDto'), containsAll(['kontakte', 'bestaetigt', 'nachfragen', 'unlesbar', 'zugriffe']));
    expect(felder('NotfallkontaktDto'), unorderedEquals(['name', 'beziehung', 'telefon']));
    expect(felder('NotfallkontakteSpeichernAnfrage'), unorderedEquals(['kontakte', 'einverstanden']));
    expect(felder('NotfallzugriffDto'), containsAll(['zeit', 'name', 'grund', 'organisation']));
    expect(felder('NotfallabrufAnfrage'), unorderedEquals(['grund', 'einsatzId']));
    expect(felder('NotfallabrufDto'), containsAll(['kontakte', 'nachEinsatz']));
    expect(felder('EinstellungenDto'), contains('notfallkontakteLeitung'));
  });

  test('Pfade der Brücke stehen in der OpenAPI-Beschreibung', () {
    final datei = File('api/swiftwater.json');
    if (!datei.existsSync()) {
      fail('api/swiftwater.json fehlt');
    }
    final api = [for (final p in (jsonDecode(datei.readAsStringSync())['paths'] as Map).keys) _segmente(p as String)];

    // Platzhalter im Dart-Quelltext: ${…} (auch mit geschachtelten Klammern) und $name
    const platz = r"\$\{(?:[^{}]|\{[^{}]*\})*\}|\$\w+";
    const inhalt = "((?:[^'\$\\\\]|$platz)*)";
    final aufrufe = RegExp("_(t|e)\\(\\s*'$inhalt'");
    final direkt = RegExp("'(api/konto/(?:[^'\$\\\\]|$platz)*)'");

    final gefunden = <String>{};
    for (final f in Directory('lib/neu').listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsStringSync();
      for (final m in aufrufe.allMatches(src)) {
        final p = _normal(m.group(2)!, platz);
        if (p == null) continue;
        gefunden.add(m.group(1) == 't' ? '/api/t/{}/$p' : '/api/t/{}/einsaetze/{}${p.isEmpty ? '' : '/$p'}');
      }
      for (final m in direkt.allMatches(src)) {
        final p = _normal(m.group(1)!, platz);
        if (p != null) gefunden.add('/$p');
      }
    }
    expect(gefunden.length, greaterThan(50), reason: 'Pfade der Brücke nicht erkannt');

    final fehlend = [
      for (final p in gefunden.toList()..sort())
        if (!api.any((a) => _passt(_segmente(p), a))) p,
    ];
    expect(fehlend, isEmpty, reason: 'Diese Pfade der Brücke fehlen in api/swiftwater.json. Neuer Endpunkt? '
        'Im Server-Repo in tools/vertrag/app-pfade.txt eintragen, dann kommt er mit dem nächsten Abgleich.');
  });
}

/// Platzhalter → {}, Abfrage und angehängte Platzhalter (z. B. «modi${… '?einsatz=…'}») weg.
String? _normal(String p, String platz) {
  var q = p.replaceAll(RegExp(platz), '{}').split('?').first;
  q = q.replaceAllMapped(RegExp(r'([^/{])\{\}'), (m) => m.group(1)!);
  if (q.contains('{}{}')) return null;
  return q.endsWith('/') ? q.substring(0, q.length - 1) : q;
}

List<String> _segmente(String p) => [for (final s in p.split('/')) s.startsWith('{') ? '{}' : s];

/// Brückenpfad passt, wenn er Segment für Segment übereinstimmt ({} passt auf alles) und höchstens kürzer ist
/// (Basispfad, an den die Brücke weitere Segmente anhängt).
bool _passt(List<String> b, List<String> a) {
  if (b.length > a.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (b[i] != '{}' && a[i] != '{}' && b[i] != a[i]) return false;
  }
  return true;
}
