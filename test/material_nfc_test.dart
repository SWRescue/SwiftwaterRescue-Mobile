// Material mit NFC-Tags (SWRescue/SwiftwaterRescue#297): Adresse, Konto, Inhalt des Tags, Beschreiben und Sperren
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nfc_manager/ndef_record.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/inc/material_ort.dart';
import 'package:swiftwater_rescue/inc/materialverwaltung.dart';
import 'package:swiftwater_rescue/materiallink.dart';
import 'package:swiftwater_rescue/neu/api.dart' show Tokens;
import 'package:swiftwater_rescue/neu/bruecke.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';
import 'package:swiftwater_rescue/nfc.dart';

import 'gemeinsam/nfc_attrappe.dart';

String _token(String org) => NeuToken(org, Tokens.ausJson({'zugriffstoken': 'z', 'zugriffstokenGueltigBis': '2030-01-01T00:00:00Z', 'erneuerungstoken': 'e', 'sitzungId': 's'})).text;

void main() {
  const a1 = 'https://example.ch/o/wehr/material/q/AbC123', a2 = 'https://example.ch/o/wehr/material/q/XyZ789';
  MaterialLink link(String a) => materialLinkAus(a)!;

  group('Adresse', () {
    test('Gegenstand und Lagerort, auch in einem Unterpfad', () {
      expect(link(a1).ziel, MatZiel.stueck);
      expect(link(a1).adresse, a1);
      final o = link('https://example.ch:8443/app/o/wehr/material/ort/f_-1');
      expect([o.base, o.organisation, o.ziel, o.kennung], ['https://example.ch:8443/app/', 'wehr', MatZiel.ort, 'f_-1']);
    });

    test('Alles andere abgelehnt', () {
      for (final x in [
        null,
        '',
        'H-07',
        'https://example.ch/',
        'https://example.ch/o/wehr/material/x/AbC',
        'https://example.ch/o/wehr/material/q/a%2Fb',
        'https://example.ch/o/wehr/material/q/..',
        'https://example.ch/o/wehr/material/q/%zz',
        'https://a:b@example.ch/o/wehr/material/q/AbC',
        'http://example.ch/o/wehr/material/q/AbC',
        'javascript:alert(1)',
        'https://example.ch/o/wehr/material/q/${'a' * 65}',
      ]) {
        expect(materialLinkAus(x), isNull, reason: '$x');
      }
    });

    test('Link aus dem Browser', () {
      expect(materialLinkAusApp('swiftwaterrescue://material?adresse=${Uri.encodeQueryComponent(a1)}')?.adresse, a1);
      expect(materialLinkAusApp(a1)?.adresse, a1);
      expect(materialLinkAusApp('swiftwaterrescue://anderes?adresse=${Uri.encodeQueryComponent(a1)}'), isNull);
      expect(materialLinkAusApp('swiftwaterrescue://material'), isNull);
      expect(materialLinkAusApp('swiftwaterrescue://material?adresse=%zz'), isNull);
    });
  });

  test('Konten: nur gleicher Server und gleiche Organisation, abgemeldete zur Anmeldung', () {
    Account k(String id, String base, String token) => Account(id: id, base: base, username: id, token: token, loggedOut: token.isEmpty);
    final wehr = k('a', 'https://EXAMPLE.ch/', _token('wehr')), andere = k('b', 'https://example.ch/', _token('andere'));
    final ab = k('c', 'https://example.ch/', ''), fremd = k('d', 'https://example.org/', _token('wehr'));
    final r = kontenZu(link(a1), [wehr, andere, ab, fremd]);
    expect(r.angemeldet.map((x) => x.id), ['a']);
    expect(r.abgemeldet.map((x) => x.id), ['c']);
  });

  group('Inhalt des Tags', () {
    test('Eigener Typ zuerst und leer, dann die Adresse', () {
      final m = tagNachricht(a1);
      expect(m.records.length, 2);
      expect(m.records[0].typeNameFormat, TypeNameFormat.external);
      expect(utf8.decode(m.records[0].type), 'ch.swiftwaterrescue:material');
      expect(m.records[0].payload, isEmpty);
      expect(m.records[1].payload.first, 4); // https:// abgekürzt
      expect(tagAdresse(m), a1);
      expect(tagLeer(m), isFalse);
    });

    test('Passt mit einer langen Adresse auf den kleinsten empfohlenen Tag', () {
      expect(tagNachricht('https://einsatz.wasserrettung-beispiel.ch/o/wasserrettung/material/ort/0193f2a011117abc8def').byteLength, lessThan(137));
    });

    test('Kaputte und fremde Einträge', () {
      expect(tagAdresse(null), isNull);
      expect(tagLeer(null), isTrue);
      expect(tagAdresse(tagNachricht('tel:117')), isNull);
    });
  });

  group('Beschreiben', () {
    test('Leerer Tag: schreiben und zurücklesen', () async {
      final a = TagAuftrag(link(a1)), t = TestTag();
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect(tagAdresse(t.inhalt), a1);
      expect([a.beschrieben, a.ersetzt, a.gesperrt, t.gesperrt], [true, null, null, 0]);
    });

    test('Richtiger Inhalt: nicht nochmals schreiben, auch bei gesperrtem Tag', () async {
      final a = TagAuftrag(link(a1)), t = TestTag(inhalt: tagNachricht(a1), beschreibbar: false);
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect(t.geschrieben, 0);
    });

    test('Fabrikneu: erst nach dem zweiten Antippen kontrolliert', () async {
      final a = TagAuftrag(link(a1)), t = TestTag(ndef: false, formatierbar: true, platz: null);
      expect(await a.antippen(t), TagSchritt.nochmals);
      expect(a.beschrieben, isFalse);
      t.neuAuflegen();
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect(t.geschrieben, 1);
    });

    test('Ungeeignet, gesperrt, zu klein, Fehler, falsche Kontrolle', () async {
      Future<TagSchritt> mit(TestTag t) => TagAuftrag(link(a1)).antippen(t);
      expect(await mit(TestTag(ndef: false)), TagSchritt.ungeeignet);
      expect(await mit(TestTag(beschreibbar: false)), TagSchritt.schreibgeschuetzt);
      expect(await mit(TestTag(platz: 40)), TagSchritt.zuKlein);
      expect(await mit(TestTag(wirft: true)), TagSchritt.fehler);
      expect(await mit(TestTag(verfaelscht: true)), TagSchritt.kontrolleFalsch);
    });

    test('Anderes Material: nachfragen, erst danach überschreiben und melden, was ersetzt wurde', () async {
      final a = TagAuftrag(link(a1)), t = TestTag(inhalt: tagNachricht(a2));
      expect(await a.antippen(t), TagSchritt.anderesMaterial);
      expect(a.anderes?.kennung, 'XyZ789');
      expect(t.geschrieben, 0);
      a.ueberschreiben();
      // Die Zustimmung gilt nur für den gezeigten Tag
      expect(await a.antippen(TestTag(inhalt: tagNachricht('https://example.ch/o/wehr/material/q/Drittes'))), TagSchritt.anderesMaterial);
      a.ueberschreiben();
      expect(await a.antippen(t), TagSchritt.anderesMaterial);
      a.ueberschreiben();
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect(a.ersetzt, 'XyZ789');
    });

    test('Ersetzt bleibt gemerkt, wenn die Kontrolle erst im zweiten Anlauf gelingt', () async {
      final a = TagAuftrag(link(a1)), t = TestTag(inhalt: tagNachricht(a2));
      await a.antippen(t);
      a.ueberschreiben();
      t.verfaelscht = true;
      expect(await a.antippen(t), TagSchritt.kontrolleFalsch);
      t.inhalt = tagNachricht(a1); // stand doch richtig da
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect(a.ersetzt, 'XyZ789');
    });

    test('Fremder Inhalt und andere Organisation: nachfragen, ohne sie zu nennen', () async {
      for (final x in ['https://example.org/', 'https://example.ch/o/andere/material/q/AbC']) {
        final a = TagAuftrag(link(a1));
        expect(await a.antippen(TestTag(inhalt: tagNachricht(x))), TagSchritt.fremderInhalt);
        expect(a.anderes, isNull);
      }
    });
  });

  group('Sperren', () {
    test('Vorgabe aus; «gesperrt» erst nach der Kontrolle', () async {
      expect(TagAuftrag(link(a1)).sperren, isFalse);
      final a = TagAuftrag(link(a1), sperren: true), t = TestTag();
      expect(await a.antippen(t), TagSchritt.beschrieben);
      expect([t.gesperrt, a.sperreOffen, a.gesperrt], [1, true, null]);
      expect(await a.antippen(TestTag(inhalt: tagNachricht(a2))), TagSchritt.andererTag);
      expect(await a.antippen(t), TagSchritt.gesperrt);
      expect(a.gesperrt, isTrue);
    });

    test('Sperre wirkungslos oder nicht möglich', () async {
      final a = TagAuftrag(link(a1), sperren: true), t = TestTag(sperreWirkt: false);
      await a.antippen(t);
      expect(await a.antippen(t), TagSchritt.nichtGesperrt);
      final b = TagAuftrag(link(a1), sperren: true), u = TestTag(sperrbar: false);
      expect(await b.antippen(u), TagSchritt.beschrieben);
      expect([u.gesperrt, b.gesperrt, b.nichtSperrbar], [0, false, true]);
    });
  });

  group('Leser', () {
    setUp(() => NfcRunde.nachlauf = Duration.zero);
    tearDown(() => NfcRunde.nachlauf = const Duration(seconds: 2));

    test('Die oberste Seite erhält die Tags, danach wieder die darunter', () async {
      final n = Nfc.i = TestNfc(), wer = <String>[];
      final unten = NfcHoerer('', (_) async => wer.add('unten')), oben = NfcHoerer('', (_) async => wer.add('oben'));
      await NfcRunde.an(unten);
      await NfcRunde.an(oben);
      await n.antippen(TestTag());
      await NfcRunde.aus(oben);
      await n.antippen(TestTag());
      await NfcRunde.aus(unten);
      expect(wer, ['oben', 'unten']);
      expect([n.starts, n.liest, NfcRunde.laeuft], [1, false, false]);
    });

    test('iOS: Zeit abgelaufen meldet sich, selbst beendet nicht', () async {
      final n = Nfc.i = TestNfc(fenster: true);
      var ende = 0;
      final h = NfcHoerer('', (_) async {}, beendet: () => ende++);
      await NfcRunde.an(h);
      n.ablaufen();
      expect([ende, NfcRunde.laeuft], [1, false]);
      await NfcRunde.an(h);
      await NfcRunde.aus(h);
      expect([ende, n.starts, n.liest], [1, 2, false]);
    });

    test('Eben selbst gelesener Tag öffnet nicht nochmals', () async {
      final n = Nfc.i = TestNfc();
      final h = NfcHoerer('', (_) async {});
      await NfcRunde.an(h);
      await n.antippen(TestTag(inhalt: tagNachricht(a1)));
      await NfcRunde.aus(h);
      expect(NfcRunde.eben(a1), isTrue);
      expect(NfcRunde.eben(a2), isFalse);
    });
  });

  test('Buchung: Richtung kommt aus der Art, Ziel nur beim Umlagern', () {
    const x = '0193f2a0-1111-7abc-8def-0123456789ab', y = '0193f2a0-2222-7abc-8def-0123456789ab';
    expect(materialBuchung({'artikelId': x, 'lagerortId': y, 'anzahl': 3, 'art': 'verbrauch', 'nach': x, 'text': ' '}),
        {'artikelId': x, 'lagerortId': y, 'delta': 3, 'nachLagerortId': null, 'art': 'verbrauch', 'text': null, 'einsatzId': null});
    expect(materialBuchung({'artikelId': x, 'lagerortId': y, 'anzahl': 3, 'art': 'umbuchen', 'nach': x})['nachLagerortId'], x);
    expect(() => materialBuchung({'artikelId': x, 'lagerortId': y, 'anzahl': 3, 'art': 'umbuchen'}), throwsStateError);
    expect(matDanach(5, 5, auffuellen: false), 0);
    expect(matDanach(5, 6, auffuellen: false), isNull);
    expect(matDanach(5, 0, auffuellen: true), isNull);
    expect(matDanach(5, 6, auffuellen: true), 11);
  });

  test('Ausgabe: reihum je Artikel, von Hand gewählte Person bleibt', () {
    final p = [
      for (final a in ['Weste', 'Weste', 'Helm', 'Weste']) MatPosten({'artikel': a}),
    ];
    List<String?> alle(List<String> wer) => [for (var i = 0; i < p.length; i++) matEmpfaenger(wer, p, i)];
    expect(alle([]), everyElement(isNull));
    expect(alle(['a', 'b']), ['a', 'b', 'a', 'a']);
    p[2].konto = 'b';
    expect(alle(['a', 'b'])[2], 'b');
    expect(alle(['a'])[2], 'a'); // Person wieder entfernt
  });
}
