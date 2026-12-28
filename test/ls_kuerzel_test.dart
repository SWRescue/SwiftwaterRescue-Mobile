// Punkt der letzten Sichtung (Issue #129): Platzhalter {LS}, Kürzel der Organisation in Deutsch, LKP/DPC/UPN sonst,
// Laden aus den Einstellungen und Rückfall auf «LS».
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/i18n.dart';
import 'package:swiftwater_rescue/neu/bruecke.dart';

Map<String, dynamic> _dict(String l) => jsonDecode(File('assets/i18n/$l.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  setUp(() {
    I18n.setDict({}, 'de');
    I18n.lsSetzen(null);
  });

  test('gültige Kürzel wie der Server: 1–8 Buchstaben oder Ziffern', () {
    expect(lsGueltig('LS'), 'LS');
    expect(lsGueltig(' PLS '), 'PLS');
    expect(lsGueltig('Ü1'), 'Ü1');
    expect(lsGueltig('ABCDEFGH'), 'ABCDEFGH');
    for (final x in [null, '', '  ', 'ABCDEFGHI', 'L S', 'L-S', 42]) {
      expect(lsGueltig(x), isNull, reason: '$x');
    }
  });

  test('Deutsch: Standard «LS», sonst das Kürzel der Organisation', () {
    expect(tr('Zur {LS}'), 'Zur LS');
    I18n.lsSetzen('PLS');
    expect(tr('Zur {LS}'), 'Zur PLS');
    expect(tr('Suchgebiet aus 2 {LS}: Aare'), 'Suchgebiet aus 2 PLS: Aare');
    I18n.lsSetzen('L S'); // ungültig
    expect(tr('Zur {LS}'), 'Zur LS');
  });

  test('Änderung des Kürzels baut die App neu auf', () {
    final v = I18n.changed.value;
    I18n.lsSetzen('LS');
    expect(I18n.changed.value, v);
    I18n.lsSetzen('SP');
    expect(I18n.changed.value, v + 1);
  });

  test('andere Sprachen: LKP, DPC, UPN, auch mit eigenem Kürzel der Organisation', () {
    I18n.lsSetzen('PLS');
    I18n.setDict(_dict('en'), 'en');
    expect(tr('Zur {LS}'), 'To the LKP');
    expect(tr('Unbekannter Text mit {LS}'), 'Unbekannter Text mit LKP'); // ohne Übersetzung
    I18n.setDict(_dict('fr'), 'fr');
    expect(tr('{LS} setzen'), contains('DPC'));
    I18n.setDict(_dict('it'), 'it');
    expect(tr('Zur {LS}'), 'All’UPN');
    expect(tr('{0} km von der {LS}'.replaceAll('{0}', '3.2')), 'a 3.2 km dall’UPN'); // Vorlage
  });

  test('Wörterbücher: kein «PLS» mehr, {LS} nur im Schlüssel', () {
    const begriff = {'en': 'LKP', 'fr': 'DPC', 'it': 'UPN'};
    for (final l in begriff.keys) {
      final d = _dict(l);
      for (final e in d.entries) {
        expect(RegExp(r'\bPLS\b').hasMatch(e.key) || RegExp(r'\bPLS\b').hasMatch(e.value as String), isFalse, reason: '$l: ${e.key}');
        expect((e.value as String).contains(lsPlatzhalter), isFalse, reason: '$l: ${e.key}');
        if (e.key.contains(lsPlatzhalter)) expect(e.value as String, contains(begriff[l]!), reason: '$l: ${e.key}');
      }
    }
  });

  group('Laden (lsAusMe)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('übernimmt das Kürzel aus me und merkt es je Konto', () async {
      await lsAusMe('a', {'ls_kuerzel': 'PS'});
      expect(I18n.lsKuerzel, 'PS');
      expect((await SharedPreferences.getInstance()).getString('ls_a'), 'PS');
    });

    test('fehlt das Kürzel (Aufruf fehlgeschlagen, offline): zuletzt bekanntes, sonst «LS»', () async {
      await lsAusMe('a', {'ls_kuerzel': 'PS'});
      await lsAusMe('b', {'ls_kuerzel': 'XY'});
      await lsAusMe('a', {});
      expect(I18n.lsKuerzel, 'PS');
      await lsAusMe('b', null);
      expect(I18n.lsKuerzel, 'XY');
      await lsAusMe('c', null); // nie geladen
      expect(I18n.lsKuerzel, 'LS');
    });

    test('leer oder ungültig: «LS», auch gemerkt', () async {
      await lsAusMe('a', {'ls_kuerzel': 'PS'});
      await lsAusMe('a', {'ls_kuerzel': ''});
      expect(I18n.lsKuerzel, 'LS');
      await lsAusMe('a', null);
      expect(I18n.lsKuerzel, 'LS');
      await lsAusMe('a', {'ls_kuerzel': 'zu langes Kürzel'});
      expect(I18n.lsKuerzel, 'LS');
    });
  });

  group('Brücke: GET einstellungen', () {
    test('liest lsKuerzel', () async {
      expect(await Bruecke.lsKuerzelAus(() async => {'vorgabesprache': 'de', 'lsKuerzel': 'PLS'}), {'ls_kuerzel': 'PLS'});
    });

    test('Notfallkontakte für die Einsatzleitung: nur, wenn der Server es nennt', () async {
      for (final (an, zahl) in [(true, 1), (false, 0)]) {
        expect(await Bruecke.lsKuerzelAus(() async => {'lsKuerzel': 'LS', 'notfallkontakteLeitung': an}), {'ls_kuerzel': 'LS', 'ice_lead': zahl});
      }
    });

    test('ohne Feld (älterer Server): leer, also «LS»', () async {
      expect(await Bruecke.lsKuerzelAus(() async => {'vorgabesprache': 'de'}), {'ls_kuerzel': ''});
    });

    test('Fehler oder unerwartete Antwort: nichts, also das zuletzt bekannte', () async {
      expect(await Bruecke.lsKuerzelAus(() async => throw ApiError('offline', 0)), isEmpty);
      expect(await Bruecke.lsKuerzelAus(() async => throw Exception('x')), isEmpty);
      expect(await Bruecke.lsKuerzelAus(() async => [1, 2]), isEmpty);
    });
  });
}
