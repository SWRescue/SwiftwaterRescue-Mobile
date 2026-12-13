import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/neu/ids.dart';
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
}
