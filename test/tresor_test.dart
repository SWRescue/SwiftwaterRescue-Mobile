import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:swiftwater_rescue/ausgang.dart';
import 'package:swiftwater_rescue/tresor.dart';

class _Ablage implements SchluesselAblage {
  String? wert;
  bool kaputt = false;
  int geschrieben = 0;
  @override
  Future<String?> lesen() async {
    if (kaputt) throw Exception('Keystore');
    return wert;
  }

  @override
  Future<void> schreiben(String w) async {
    geschrieben++;
    wert = w;
  }
}

void main() {
  late _Ablage ablage;
  // einmal: AusgangPrefs hält die Instanz fest
  setUpAll(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  setUp(() => Tresor.zuruecksetzen(ablage = _Ablage()));

  test('Text: verschlüsselt, ohne Klartext, und wieder lesbar', () async {
    const klar = '{"me":{"name":"Muster"},"messages":[{"text":"Person bei Brücke"}]}';
    final g = await Tresor.text(klar);
    expect(g, startsWith(Tresor.textKennung));
    expect(g, isNot(contains('Muster')));
    expect(g, isNot(equals(await Tresor.text(klar)))); // jedes Mal neue Nonce
    expect(await Tresor.textLesen(g), klar);
    expect(ablage.geschrieben, 1); // ein Schlüssel je Gerät
  });

  test('Ältere Stände ohne Verschlüsselung bleiben lesbar', () async {
    expect(await Tresor.textLesen('{"a":1}'), '{"a":1}');
    expect(await Tresor.textLesen(null), isNull);
    expect(await Tresor.bytesLesen(utf8.encode('alt')), utf8.encode('alt'));
  });

  test('Anderer Schlüssel (neues Gerät, Sicherung) oder verändert: nicht lesbar', () async {
    final g = await Tresor.text('geheim'), d = await Tresor.bytes([1, 2, 3]);
    Tresor.zuruecksetzen(_Ablage()); // Schlüssel fehlt: neuer wird erzeugt
    expect(await Tresor.textLesen(g), isNull);
    expect(await Tresor.bytesLesen(d), isNull);
    final v = await Tresor.text('x');
    expect(await Tresor.textLesen('${v.substring(0, v.length - 2)}AA'), isNull);
  });

  test('Speicher gestört: kein neuer Schlüssel, kein Klartext', () async {
    final g = await Tresor.text('geheim');
    ablage.kaputt = true;
    Tresor.zuruecksetzen();
    await expectLater(Tresor.text('x'), throwsA(isA<TresorFehler>()));
    expect(await Tresor.textLesen(g), isNull);
    ablage.kaputt = false; // wieder verfügbar: derselbe Schlüssel
    expect(await Tresor.textLesen(g), 'geheim');
    expect(ablage.geschrieben, 1);
  });

  test('Dateien: gross und klein, alte Dateien nachträglich verschlüsselt', () async {
    final w = await Directory.systemTemp.createTemp('swt');
    try {
      final gross = List<int>.generate(600 * 1024, (i) => i % 251), f = File('${w.path}/1_1.bin');
      await f.tresorSchreiben(gross);
      expect(Tresor.istVerschluesselt(await f.readAsBytes()), isTrue);
      expect(await f.tresorLesen(), gross);
      final alt = File('${w.path}/2_1.json')..writeAsStringSync('{"title":"Merkblatt"}');
      expect(await alt.tresorLesenText(), '{"title":"Merkblatt"}');
      await alt.tresorNachfuehren();
      expect(utf8.decode(alt.readAsBytesSync(), allowMalformed: true), isNot(contains('Merkblatt')));
      expect(await alt.tresorLesenText(), '{"title":"Merkblatt"}');
    } finally {
      await w.delete(recursive: true);
    }
  });

  test('Ohne Schlüssel: Dokumente nicht ablegen, eigene Fotos und Ausgang unverschlüsselt behalten', () async {
    ablage.kaputt = true;
    final w = await Directory.systemTemp.createTemp('swt');
    try {
      await expectLater(File('${w.path}/doc.json').tresorSchreibenText('{}'), throwsA(isA<TresorFehler>()));
      final foto = File('${w.path}/1.json');
      await foto.tresorSchreibenText('{"bild":"x"}', klartextErlaubt: true);
      expect(foto.readAsStringSync(), '{"bild":"x"}');
    } finally {
      await w.delete(recursive: true);
    }
    await AusgangPrefs().schreiben('ausgang_a', '[{"art":"notruf"}]');
    expect(await AusgangPrefs().lesen('ausgang_a'), '[{"art":"notruf"}]');
  });

  test('Ausgang: in SharedPreferences nur verschlüsselt', () async {
    await AusgangPrefs().schreiben('ausgang_a', '[{"art":"notruf","lat":46.9}]');
    final roh = await SharedPreferencesAsync().getString('ausgang_a');
    expect(roh, startsWith(Tresor.textKennung));
    expect(roh, isNot(contains('notruf')));
    expect(await AusgangPrefs().lesen('ausgang_a'), '[{"art":"notruf","lat":46.9}]');
  });
}
