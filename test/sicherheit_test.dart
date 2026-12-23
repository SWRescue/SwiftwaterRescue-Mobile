import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/aufraeumen.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/push.dart';
import 'package:swiftwater_rescue/sperre.dart';

String _jwt(String sub) => 'k.${base64Url.encode(utf8.encode(jsonEncode({'sub': sub}))).replaceAll('=', '')}.s';

Account _konto(String id, String base, String mandant, String konto) => Account(
    id: id,
    base: base,
    username: 'u',
    token: '$neuPrefix${jsonEncode({
          'm': mandant,
          't': {'zugriffstoken': _jwt(konto), 'zugriffstokenGueltigBis': '2030-01-01T00:00:00Z', 'erneuerungstoken': 'e', 'sitzungId': 's$id'}
        })}');

void main() {
  const k1 = '0193F2A0-1234-7ABC-8DEF-0123456789AB', k2 = '0193f2a0-5678-7abc-8def-0123456789ab';

  test('Server-Adresse: http nur lokal', () {
    expect(baseErlaubt('https://example.ch/sw/'), isTrue);
    expect(baseErlaubt('http://example.ch/sw/'), isFalse);
    expect(baseErlaubt('http://192.168.1.10/'), isFalse);
    expect(baseErlaubt('http://localhost:8000/'), isTrue);
    expect(baseErlaubt('http://10.0.2.2:5080/'), isTrue);
    expect(baseErlaubt('ftp://example.ch/'), isFalse);
    expect(baseErlaubt(''), isFalse);
    expect(baseHost('https://example.ch/sw/'), 'example.ch');
    expect(baseHost('https://exa/'), isNull);
    expect(baseHost(''), isNull);
  });

  test('Konto-Kennung aus dem Zugriffstoken', () {
    expect(NeuToken.aus(_konto('a', 'https://a.example/', 'dev', k1).token)!.konto, k1.toLowerCase());
    final kaputt = Account(id: 'x', base: 'https://a.example/', username: 'u', token: '$neuPrefix${jsonEncode({
          'm': 'dev',
          't': {'zugriffstoken': 'kein-jwt', 'zugriffstokenGueltigBis': '2030-01-01T00:00:00Z', 'erneuerungstoken': 'e', 'sitzungId': 's'}
        })}');
    expect(NeuToken.aus(kaputt.token)!.konto, isNull);
  });

  test('Push: gleiche Organisation auf zwei Servern oder zwei Konten, das Konto entscheidet', () {
    final l = [_konto('a', 'https://a.example/', 'dev', k1), _konto('b', 'https://b.example/', 'dev', k2), _konto('c', 'https://a.example/', 'andere', k2)];
    expect(kontoZuPush(l, {'mandant': 'dev', 'konto': k2})!.id, 'b');
    expect(kontoZuPush(l, {'mandant': 'dev', 'konto': k1.toLowerCase()})!.id, 'a');
    // unbekanntes Konto: keinem zuordnen, auch wenn die Organisation passt
    expect(kontoZuPush(l, {'mandant': 'dev', 'konto': '0193f2a0-9999-7abc-8def-0123456789ab'}), isNull);
    // älterer Server ohne das Feld: wie bisher über die Organisation
    expect(kontoZuPush(l, {'mandant': 'dev'})!.id, 'a');
    expect(kontoZuPush(l, {'mandant': 'fremd', 'konto': k1}), isNull);
    expect(pushDaten({'art': 'alarm', 'mandant': 'dev', 'stufe': 'Hoch', 'konto': k2})['konto'], k2);
  });

  test('Abmelden und Entfernen löschen Stände und Dateien des Kontos', () async {
    SharedPreferences.setMockInitialValues({'boot_a': '{}', 'last_a': '{}', 'boot_b': '{}', 'view_open': <String>[]});
    final w = await Directory.systemTemp.createTemp('swr');
    try {
      for (final o in ['docs/a', 'phq_a', 'fpq_a', 'docs/b']) {
        await File('${w.path}/$o/x.bin').create(recursive: true);
      }
      // der Server hat abgemeldet: wartende Fotos bleiben
      await kontoDatenLoeschen('a', fotos: false, wurzel: w.path);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('boot_a'), isNull);
      expect(sp.getString('last_a'), isNull);
      expect(sp.getString('boot_b'), isNotNull);
      expect(Directory('${w.path}/docs/a').existsSync(), isFalse);
      expect(Directory('${w.path}/phq_a').existsSync(), isTrue);
      expect(Directory('${w.path}/fpq_a').existsSync(), isTrue);
      await kontoDatenLoeschen('a', wurzel: w.path);
      expect(Directory('${w.path}/phq_a').existsSync(), isFalse);
      expect(Directory('${w.path}/fpq_a').existsSync(), isFalse);
      expect(Directory('${w.path}/docs/b').existsSync(), isTrue);
    } finally {
      await w.delete(recursive: true);
    }
  });

  test('Sperre: verdeckt nur gesperrt und ohne Alarm', () {
    expect(sperreVerdeckt(gesperrt: true, alarme: 0), isTrue);
    expect(sperreVerdeckt(gesperrt: true, alarme: 1), isFalse);
    expect(sperreVerdeckt(gesperrt: false, alarme: 0), isFalse);
  });

  testWidgets('Sperrschutz: gesperrt ist der Inhalt verdeckt, mit Alarm und nach dem Entsperren sichtbar', (t) async {
    var gesperrt = true, gefragt = 0;
    await t.pumpWidget(MaterialApp(
        home: Sperrschutz(
            gesperrt: () async => gesperrt,
            entsperren: () async {
              gefragt++;
              gesperrt = false;
            },
            child: Scaffold(body: Column(children: [const Text('Inhalt'), ValueListenableBuilder<int>(valueListenable: _alarm, builder: (_, a, _) => a > 0 ? const AlarmMarke() : const SizedBox())])))));
    await t.pump();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    // Alarm im Vollbild: sichtbar, obwohl gesperrt
    _alarm.value = 1;
    await t.pump();
    await t.pump();
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    _alarm.value = 0;
    await t.pump();
    await t.pump();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    await t.tap(find.byType(FilledButton));
    await t.pump();
    await t.pump();
    expect(gefragt, 1);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });
}

final ValueNotifier<int> _alarm = ValueNotifier(0);
