// Gesprochene Antworten aus Android Auto: nur der ganze Satz ist ein Befehl, im Zweifel nie
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/auto/sprachbefehl.dart';

void main() {
  const a2 = BefehlAuftrag('g2', 'A2'), a3 = BefehlAuftrag('g3', 'A3'), mein = BefehlAuftrag('g5', 'A5', offen: false);
  const Verstanden text = (befehl: Befehl.text, auftrag: null, minuten: null);
  Verstanden de(String t, [List<BefehlAuftrag> l = const [a2], bool letzter = false]) => befehlAus(t, 'de', l, letzterIstAuftrag: letzter);

  test('Auftrag übernehmen und ablehnen bei genau einem offenen Auftrag', () {
    expect(de('Übernehmen'), (befehl: Befehl.uebernehmen, auftrag: 'g2', minuten: null));
    expect(de('Ja, übernehme ich.'), (befehl: Befehl.uebernehmen, auftrag: 'g2', minuten: null));
    expect(de('Kann nicht'), (befehl: Befehl.kannNicht, auftrag: 'g2', minuten: null));
    expect(de('Übernehmen', const []), text);
    expect(de('Übernehmen', const [mein]), text);
  });

  test('Mehrere offene Aufträge brauchen das Kürzel', () {
    expect(de('Übernehmen', const [a2, a3]), text);
    expect(de('A3 übernehmen', const [a2, a3]).auftrag, 'g3');
    expect(de('Auftrag A 2 übernehmen', const [a2, a3]).auftrag, 'g2');
    expect(de('Übernehmen A3', const [a2, a3]).auftrag, 'g3');
    expect(de('A9 übernehmen', const [a2, a3]), text);
  });

  test('Ein Satz, der nur ein Befehlswort enthält, ist kein Befehl', () {
    for (final t in ['Übernehmen kann ich erst um drei', 'Kann nicht vor zehn Uhr übernehmen', 'Ist A2 erledigt', 'Verstanden, aber ich habe kein Funkgerät', '']) {
      expect(de(t), text, reason: t);
    }
  });

  test('Ja und Nein zählen nur direkt auf einen Auftrag', () {
    expect(de('Ja'), text);
    expect(de('Nein'), text);
    expect(de('Ja', const [a2], true).befehl, Befehl.uebernehmen);
    expect(de('Nein', const [a2], true).befehl, Befehl.kannNicht);
  });

  test('Erledigt gilt einem übernommenen Auftrag', () {
    expect(de('Erledigt', const [a2, mein]), (befehl: Befehl.erledigt, auftrag: 'g5', minuten: null));
    expect(de('Erledigt', const [a2]), text);
  });

  test('Verspätung von 1 bis 120 Minuten', () {
    expect(de('Verspätet 10 Minuten').minuten, 10);
    expect(de('Ich bin verspätet um zwanzig Minuten').minuten, 20);
    expect(de('15 Minuten später').minuten, 15);
    expect(de('Verspätet 0 Minuten'), text);
    expect(de('Verspätet 200 Minuten'), text);
    expect(de('Verspätet ein paar Minuten'), text);
    expect(befehlAus('Delayed by 10 minutes', 'en', const []).minuten, 10);
    expect(befehlAus('Dix minutes de retard', 'fr', const []).minuten, 10);
    expect(befehlAus('Ritardo di dieci minuti', 'it', const []).minuten, 10);
  });

  test('Alle vier Sprachen', () {
    for (final (l, ja, nein, fertig, ok) in [
      ('de', 'Übernehmen', 'Ich kann nicht', 'Erledigt', 'Verstanden'),
      ('en', "I'll take it", 'I can’t', 'Done', 'Understood'),
      ('fr', "J'accepte", 'Je ne peux pas', 'Terminé', 'Bien reçu'),
      ('it', 'Accetto', 'Non posso', 'Fatto', 'Ho capito'),
    ]) {
      expect(befehlAus(ja, l, const [a2]).befehl, Befehl.uebernehmen, reason: l);
      expect(befehlAus(nein, l, const [a2]).befehl, Befehl.kannNicht, reason: l);
      expect(befehlAus(fertig, l, const [mein]).befehl, Befehl.erledigt, reason: l);
      expect(befehlAus(ok, l, const []).befehl, Befehl.verstanden, reason: l);
    }
  });
}
