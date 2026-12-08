// Mehrsprachigkeit (Issue #66): Wörterbücher der App, Übersetzung von Texten und Vorlagen
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/i18n.dart';

void main() {
  // Im neuen Repo gibt es web/i18n der alten Web-App nicht mehr; die Wörterbücher der App
  // stehen bis zur Umstellung auf die neue Oberfläche für sich (siehe mobile/README.md).
  for (final l in ['en', 'fr', 'it']) {
    test('assets/i18n/$l.json ist ein gültiges Wörterbuch', () {
      final d = jsonDecode(File('assets/i18n/$l.json').readAsStringSync());
      expect(d, isA<Map>());
      expect((d as Map).values.every((v) => v is String), isTrue);
    });
  }

  test('Texte, Vorlagen und Doppelpunkt', () {
    I18n.setDict(
      jsonDecode(File('assets/i18n/fr.json').readAsStringSync())
          as Map<String, dynamic>,
      'fr',
    );
    expect(tr('Abbrechen'), 'Annuler');
    expect(tr('  Speichern '), '  Enregistrer ');
    expect(
      tr('Einsatz starten'),
      'Démarrer Intervention',
    ); // Vorlage «{0} starten», Teil übersetzt
    expect(tr('Mein Standort:'), 'Ma position :');
    expect(tr('Anna Muster'), 'Anna Muster'); // unbekannt bleibt
    expect(trUp('EINSATZ'), 'INTERVENTION');
    I18n.setDict({}, 'de');
    expect(tr('Abbrechen'), 'Abbrechen');
  });
}
