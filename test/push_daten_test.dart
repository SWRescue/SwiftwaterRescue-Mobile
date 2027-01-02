import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/monitor.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
import 'package:swiftwater_rescue/notify.dart';
import 'package:swiftwater_rescue/push.dart';

void main() {
  const e = '0193f2a0-1234-7abc-8def-0123456789ab';
  final z = Ids.zahl(e);

  test('PHP-Push bleibt unverändert', () {
    final d = {'srv': 'x', 'tag': 'i:1', 't': 'A'};
    expect(pushDaten(d), same(d));
  });

  test('Alarm des neuen Servers', () {
    final d = pushDaten({'art': 'alarm', 'mandant': 'dev', 'stufe': 'Kritisch', 'titel': 'Einsatz', 'text': 'Person im Wasser', 'einsatzId': e, 'ton': 'sirene'});
    expect(d['tag'], 'i:$z');
    expect(d['crit'], '1');
    expect(d['t'], 'Einsatz');
    expect(d['b'], 'Person im Wasser');
    expect(d['ksnd'], 'sirene');
    expect(d['mandant'], 'dev');
  });

  test('Nachricht mit Bezug, Ende, Rücknahme und stiller Test', () {
    const n = '0193f2a0-5678-7abc-8def-0123456789ab';
    expect(pushDaten({'art': 'nachricht', 'mandant': 'dev', 'stufe': 'Leise', 'einsatzId': e, 'bezug': n})['tag'], 'm:${Ids.zahl(n)}');
    expect(pushDaten({'art': 'nachricht', 'mandant': 'dev', 'stufe': 'Leise'})['silent'], '1');
    final ende = pushDaten({'art': 'ende', 'mandant': 'dev', 'stufe': 'Hoch', 'einsatzId': e});
    expect(ende['end'], '$z');
    expect(ende['stay'], '1');
    expect(ende['rt'], isNull);
    final rt = pushDaten({'art': 'ruecknahme', 'mandant': 'dev', 'einsatzId': e});
    expect(rt['rt'], '1');
    expect(rt['tag'], 'i:$z');
    expect(pushDaten({'art': 'stilltest', 'mandant': 'dev', 'text': 'x'}), {'mandant': 'dev', 'ping': '1'});
  });

  test('Verfügbarkeitsanfrage: jede zählt als neue Meldung und führt zur Antwortseite', () {
    final d = pushDaten({'art': 'verfuegbarkeit', 'mandant': 'dev', 'stufe': 'Normal', 'titel': 'Bist du verfügbar?', 'text': 'Bootsführer: 26.12. 08:00–20:00'});
    expect(d['tag'], 'verfuegbarkeit'); // iOS öffnet mit diesem Schlüssel
    expect(d['t'], 'Bist du verfügbar?');
    final eins = pushSchluessel(d, 'm1'), zwei = pushSchluessel(d, 'm2');
    expect(eins, isNot(zwei));
    expect(pushSchluessel(d, 'm1'), eins); // dieselbe Nachricht nur einmal
    for (final k in ['verfuegbarkeit', eins, zwei]) {
      expect(istAnfrage(k), isTrue);
      expect(trotzOffenerApp(k, 'normal', hinweis: d['hinweis'] == '1'), isTrue);
    }
  });

  test('Hinweise nur über Push: jede Nachricht zählt einzeln, auch bei offener App', () {
    for (final art in ['material', 'fahrzeug', 'dokument', 'bereitschaft', 'feedback', 'ziel', 'unwetter', 'pa_warnung', 'test', 'probe']) {
      final d = pushDaten({'art': art, 'mandant': 'dev', 'stufe': 'Leise', 'titel': 'T'});
      expect(pushSchluessel(d, 'm1'), '$art:m1');
      expect(pushSchluessel(d, 'm2'), '$art:m2');
      expect(d['hinweis'], '1', reason: art);
      expect(istAnfrage(pushSchluessel(d, 'm1')), isFalse);
    }
    // zeigt die offene Einsatz-App selbst
    final f = pushDaten({'art': 'fliess_meldung', 'mandant': 'dev', 'stufe': 'Hoch', 'einsatzId': e});
    expect(pushSchluessel(f, 'm1'), 'fliess_meldung:m1');
    expect(f['hinweis'], isNull);
  });

  test('Was die Überwachung im Einsatz selbst meldet, kommt über Push nicht jedes Mal dazu', () {
    for (final art in ['wasserzeit', 'durchsage']) {
      final d = pushDaten({'art': art, 'mandant': 'dev', 'stufe': 'Hoch', 'einsatzId': e});
      expect(pushSchluessel(d, 'm2'), art);
      expect(d['hinweis'], isNull);
    }
    expect(pushDaten({'art': 'alarm', 'mandant': 'dev', 'einsatzId': e})['hinweis'], isNull);
  });

  test('Notruf und Totmann: jede Nachricht zeigen, quittieren schliesst beide Meldungen', () {
    for (final (art, eigen) in [('sos', 'x:1'), ('totmann', 'd:1')]) {
      final d = pushDaten({'art': art, 'mandant': 'dev', 'stufe': 'Kritisch', 'einsatzId': e});
      final eins = pushSchluessel(d, 'm1');
      expect(eins, '$art:m1');
      expect(pushSchluessel(d, 'm2'), isNot(eins));
      expect(d['crit'], '1');
      expect(d['hinweis'], isNull); // die offene Einsatz-App zeigt den Alarm selbst
      expect(eins, startsWith(pushDoppel(eigen)!));
    }
    expect(pushDoppel('i:1'), isNull);
    expect(pushDoppel('m:1'), isNull);
  });

  test('Vorwarnung: jede zählt einzeln, auch bei offener App, und führt zu den laufenden Vorwarnungen', () {
    final d = pushDaten({'art': 'vorwarnung', 'mandant': 'dev', 'stufe': 'Leise', 'titel': 'Vorwarnung Hochwasser', 'text': 'Reuss, Luzern'});
    final eins = pushSchluessel(d, 'm1');
    expect(eins, isNot(pushSchluessel(d, 'm2')));
    expect((d['silent'], d['hinweis']), ('1', '1'));
    for (final k in ['vorwarnung', eins]) {
      expect(istVorwarnung(k), isTrue);
      expect(istAnfrage(k), isFalse);
    }
    expect(istVorwarnung('verfuegbarkeit:m1'), isFalse);
    expect(istVorwarnung(null), isFalse);
  });

  test('Notfallkontakte: leise, jede Nachricht einzeln, führt zu den eigenen Kontakten', () {
    final d = pushDaten({'art': 'notfallkontakte', 'mandant': 'dev', 'stufe': 'Leise', 'titel': 'Notfallkontakte abgerufen', 'text': 'x'});
    expect((d['silent'], d['crit'], d['stay'], d['hinweis']), ('1', '0', '0', '1'));
    final eins = pushSchluessel(d, 'm1');
    expect(eins, isNot(pushSchluessel(d, 'm2')));
    for (final k in ['notfallkontakte', eins]) {
      expect(istNotfallkontakte(k), isTrue, reason: k);
      expect(istAnfrage(k) || ohneSpur(k), isFalse, reason: k);
    }
    expect(istNotfallkontakte(null), isFalse);
  });

  test('Nachsorge: immer leise, auch bei offener App, führt zur richtigen Seite und hinterlässt keine Spur', () {
    for (final art in ['nachsorge', 'nachsorge_anfrage']) {
      for (final stufe in ['Leise', 'Kritisch', 'Hoch']) {
        final d = pushDaten({'art': art, 'mandant': 'dev', 'stufe': stufe, 'titel': 'T', 'text': 'x'});
        expect((d['silent'], d['crit'], d['stay'], d['hinweis']), ('1', '0', '0', '1'));
        final eins = pushSchluessel(d, 'm1');
        expect(eins, isNot(pushSchluessel(d, 'm2')));
        for (final k in [art, eins]) {
          expect(istNachsorge(k), art == 'nachsorge', reason: k);
          expect(istNachsorgeAnfrage(k), art == 'nachsorge_anfrage', reason: k);
          expect(ohneSpur(k), isTrue);
          expect(istAnfrage(k), isFalse);
        }
      }
    }
    expect(ohneSpur('verfuegbarkeit:m1'), isFalse);
    expect(ohneSpur(null), isFalse);
  });

  test('Mitteilung: nie wie ein Alarm, jede Nachricht einzeln, führt zu «Mitteilungen»', () {
    for (final stufe in ['Leise', 'Kritisch', 'Hoch', 'Normal']) {
      final d = pushDaten({'art': 'mitteilung', 'mandant': 'dev', 'stufe': stufe, 'titel': 'Neue Mitteilung', 'text': 'x'});
      expect((d['silent'], d['crit'], d['stay'], d['hinweis']), ('1', '0', '0', '1'), reason: stufe);
      final eins = pushSchluessel(d, 'm1');
      expect(eins, isNot(pushSchluessel(d, 'm2')));
      for (final k in ['mitteilung', eins]) {
        expect(istMitteilung(k), isTrue, reason: k);
        expect(istAnfrage(k) || istNachsorge(k) || istReservation(k), isFalse, reason: k);
      }
    }
    expect(istMitteilung('mitteilungen'), isFalse);
    expect(istMitteilung(null), isFalse);
    expect(imEinsatz(), isFalse); // ohne offene Einsatz-App erscheint sie immer
  });

  test('Massnahme: nie wie ein Alarm, jeder Hinweis einzeln, führt zu «Meine Massnahmen»', () {
    for (final stufe in ['Leise', 'Kritisch', 'Hoch', 'Normal']) {
      final d = pushDaten({'art': 'massnahme', 'mandant': 'dev', 'stufe': stufe, 'titel': 'Neue Massnahme', 'text': 'x'});
      expect((d['silent'], d['crit'], d['stay'], d['hinweis']), ('1', '0', '0', '1'), reason: stufe);
      final eins = pushSchluessel(d, 'm1');
      expect(eins, isNot(pushSchluessel(d, 'm2')));
      for (final k in ['massnahme', eins]) {
        expect(istMassnahme(k), isTrue, reason: k);
        expect(istMitteilung(k) || istAnfrage(k), isFalse, reason: k);
      }
    }
    expect(istMassnahme('massnahmen'), isFalse);
    expect(istMassnahme(null), isFalse);
  });

  test('Terminumfrage: nie wie ein Alarm, jeder Hinweis einzeln, führt zu den Umfragen', () {
    for (final stufe in ['Leise', 'Kritisch']) {
      final d = pushDaten({'art': 'terminumfrage', 'mandant': 'dev', 'stufe': stufe, 'titel': 'Neue Terminumfrage', 'text': 'x'});
      expect((d['silent'], d['crit'], d['stay'], d['hinweis']), ('1', '0', '0', '1'), reason: stufe);
      expect(pushSchluessel(d, 'm1'), isNot(pushSchluessel(d, 'm2')));
      expect(istUmfrage(pushSchluessel(d, 'm1')), isTrue);
      expect(istMassnahme(pushSchluessel(d, 'm1')), isFalse);
    }
    String tag(String ziel) => pushSchluessel(pushDaten({'art': 'terminumfrage', 'mandant': 'dev', 'stufe': 'Leise', 'titel': 'T', 'text': 'x', 'ziel': ziel}), 'm1');
    expect(istUmfrage(tag('meine-terminumfragen/1')), isTrue);
    expect((istUmfrage(tag('uebersicht')), istTerminFest(tag('uebersicht')), istGlocke(tag('uebersicht'))), (false, true, true)); // Termin steht fest
    expect(istUmfrage('terminumfragen'), isFalse);
    expect(istUmfrage(null), isFalse);
  });

  test('Hinweis an Verantwortliche ist keine Anfrage', () {
    final d = pushDaten({'art': 'bereitschaft', 'mandant': 'dev', 'stufe': 'Normal', 'titel': 'Lücke'});
    expect(istAnfrage(d['tag'] as String), isFalse);
    expect(trotzOffenerApp('bereitschaft', 'normal'), isFalse);
    expect(istAnfrage(null), isFalse);
    expect(trotzOffenerApp('i:1', 'crit'), isTrue);
    expect(trotzOffenerApp('i:1', 'normal'), isFalse);
    expect(trotzOffenerApp('m:1', 'high'), isFalse);
  });
}
