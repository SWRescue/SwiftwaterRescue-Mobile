// Material im Einsatz (SWRescue/SwiftwaterRescue#200): Routen der Brücke und Fenster «Material»
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/inc/material.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';

void main() {
  const helm = '0193f2a0-1111-7abc-8def-0123456789ab', wurfsack = '0193f2a0-2222-7abc-8def-0123456789ab';
  const boot = '0193f2a0-3333-7abc-8def-0123456789ab', ausleihe = '0193f2a0-4444-7abc-8def-0123456789ab', art = '0193f2a0-5555-7abc-8def-0123456789ab';

  group('Brücke', () {
    test('Kennung aus dem QR-Code: Link, Kennung oder Inventar-Nr.', () {
      expect(materialKennung('https://example.ch/o/sw/material/q/AbC123?x=1'), 'AbC123');
      expect(materialKennung('https://example.ch/o/sw/material/q/H%2007'), 'H 07');
      expect(materialKennung('  H-07 '), 'H-07');
      expect(() => materialKennung(' '), throwsStateError);
    });

    test('Kennungen in Pfaden nur als GUID', () {
      expect(materialGuid(ausleihe), ausleihe);
      expect(() => materialGuid('../konto'), throwsStateError);
      expect(() => materialGuid(42), throwsStateError);
    });

    test('Meldung: Einzelstück ohne Menge, Menge mit Artikel und Lagerort', () {
      expect(materialMeldung({'art': 'verlust', 'gegenstandId': helm, 'artikelId': art, 'lagerortId': boot, 'menge': 1, 'text': ' '}),
          {'art': 'verlust', 'gegenstandId': helm, 'artikelId': null, 'lagerortId': null, 'menge': 0, 'text': null});
      expect(materialMeldung({'art': 'verbrauch', 'gegenstandId': null, 'artikelId': art, 'lagerortId': boot, 'menge': '3', 'text': ' Kälte '}),
          {'art': 'verbrauch', 'gegenstandId': null, 'artikelId': art, 'lagerortId': boot, 'menge': 3, 'text': 'Kälte'});
      expect(() => materialMeldung({'art': 'verbrauch', 'artikelId': 'x', 'lagerortId': boot, 'menge': 1}), throwsStateError);
    });
  });

  group('Fenster im Einsatz', () {
    final daten = <String, dynamic>{
      'leitung': false,
      'fahrzeuge': [],
      'mitbringen': [
        {'id': ausleihe, 'artikelId': art, 'artikel': 'Helm', 'gegenstandId': helm, 'nummer': 'H-07', 'menge': 1},
        {'id': ausleihe, 'artikelId': art, 'artikel': 'Karabiner', 'gegenstandId': null, 'nummer': null, 'menge': 4},
      ],
      'meldbar': [
        {'artikelId': art, 'gegenstandId': wurfsack, 'name': 'Wurfsack W-3', 'lagerortId': boot, 'ort': 'Boot 1', 'menge': 1},
        {'artikelId': art, 'gegenstandId': null, 'name': 'Rettungsdecke', 'lagerortId': boot, 'ort': 'Boot 1', 'menge': 10},
      ],
    };

    test('Auswahl: Fahrzeuge und eigene Einzelstücke, Verbrauch nur Mengen', () {
      expect(matAuswahl(daten, 'verlust').map((m) => m['name']), ['Wurfsack W-3', 'Rettungsdecke', 'Helm H-07']);
      expect(matAuswahl(daten, 'verbrauch').map((m) => m['name']), ['Rettungsdecke']);
    });

    test('Bereit und Anfrage', () {
      final decke = matAuswahl(daten, 'verbrauch').single, sack = matAuswahl(daten, 'schaden').first;
      expect(matBereit(null, 'verlust', 1, ''), isFalse);
      expect(matBereit(decke, 'verbrauch', 0, ''), isFalse);
      expect(matBereit(decke, 'verbrauch', 2, ''), isTrue);
      expect(matBereit(sack, 'schaden', 0, ' '), isFalse);
      expect(matBereit(sack, 'schaden', 0, 'Riss'), isTrue);
      expect(materialMeldung(matMeldung(decke, 'verbrauch', 2, '')), {'art': 'verbrauch', 'gegenstandId': null, 'artikelId': art, 'lagerortId': boot, 'menge': 2, 'text': null});
    });

    test('Texte: Ausleihe und Grund', () {
      expect(matText({'artikel': 'Karabiner', 'menge': 4, 'groesse': null}), '4× Karabiner');
      expect(matText({'artikel': 'Trockenanzug', 'nummer': 'TA-2', 'menge': 1, 'groesse': 'L'}), 'Trockenanzug TA-2 (L)');
      expect(matGrund({'nummer': 'H-07', 'menge': 1, 'arten': ['ausgeliehen'], 'bei': 'Anna'}), 'H-07: ausgeliehen an Anna');
      expect(matGrund({'nummer': null, 'menge': 2, 'arten': ['pruefung', 'gesperrt']}), '2 Stück: Prüfung fällig, gesperrt');
    });
  });
}
