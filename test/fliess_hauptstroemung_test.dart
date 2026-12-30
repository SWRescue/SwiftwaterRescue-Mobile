// Fliessgeschwindigkeit der Hauptströmung: Brücke, Anzeige, Wert zum Übernehmen und Vorgabe des Abfangplans
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/demo.dart';
import 'package:swiftwater_rescue/inc/abfang_calc.dart';
import 'package:swiftwater_rescue/inc/flow.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/api.dart';
import 'package:swiftwater_rescue/neu/sitzung.dart';

void main() {
  const neu = {'v': 1.0, 'd0': .94, 'd1': 1.62, 'dm': 1.35, 'hm': 1.5, 'h12': [1.04, 1.8], 'src': 'prof'};
  const alt = {'v': 1.0, 'd0': .9, 'd1': 1.5, 'h12': [1.0, 1.6], 'src': 'prof'};

  IncStore laden({bool haupt = true}) => IncStore(demoAccount())
    ..hyFlow = {'2016': {...haupt ? neu : alt}}
    ..st = {
      'can_flow': true,
      'incident': {'id': 1, 'flow_ms': 1.0},
      'flow_pred': {
        'station': '2016', 'name': 'Brugg', 'water': 'Aare', 'dist': 1200, 'rel': 'unterhalb', 'a': 1, 'm': 1, 'surf': 1, 'f_lo': 1, 'f_hi': 1, 'mg': 0, 'q': 300, 'at': 1000, //
        if (haupt) 'haupt': 1,
        'ser': [[1000, 1.35, .94, 1.62], [11800, 1.5, 1.04, 1.8]],
        'reaches': [{'name': 'Abschnitt', 'kind': 'frei', 'len_m': 1000, 'v0': .94, 'v1': 1.62, if (haupt) 'vm': 1.35, 't0': 10, 't1': 18}],
        'warn': {'h': 3, 'd0': 1.04, 'd1': 1.8, if (haupt) 'dm': 1.5, 'q0': 300, 'q': 340, 'fc': 1, 'up': 1},
      },
    };

  test('Station: Hauptströmung in Zeile und Wert, beim alten Server die Spanne', () {
    final s = laden(), a = laden(haupt: false);
    expect(hyFqLine(s, '2016'), allOf(contains('Hauptströmung: ${s.spd(1.35)}'), contains('in 12 h ${s.spd(1.5)}')));
    expect(hyVorschlag({...neu}), 1.35);
    expect(hyFqLine(a, '2016'), contains('Fliessgeschwindigkeit: ${fpR([.9, 1.5])}'));
    expect(hyVorschlag({...alt}), closeTo(1.2, 1e-9));
  });

  testWidgets('Fenster nennt die Hauptströmung und übernimmt sie', (t) async {
    t.view.physicalSize = const Size(390 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    double? wert;
    Future<void> zeigen(IncStore s) => t.pumpWidget(MaterialApp(
        key: UniqueKey(), home: Scaffold(body: Builder(builder: (c) => ListView(children: flowPredWidgets(c, s, (v, _) => wert = v))))));
    final s = laden();
    await zeigen(s);
    expect(t.takeException(), isNull);
    expect(find.text('Vorschlag jetzt (Hauptströmung)'), findsOneWidget);
    expect(find.text(s.spd(1.35)), findsNWidgets(2)); // Vorschlag und Abschnitt
    expect(find.textContaining('${s.spd(1.5)} statt eingestellt', findRichText: true), findsOneWidget);
    expect(find.textContaining('grösste Ausdehnung'), findsOneWidget);
    await t.tap(find.byType(FilledButton));
    expect(wert, closeTo(1.35, .051));

    await zeigen(laden(haupt: false));
    expect(find.text('Vorschlag jetzt'), findsOneWidget);
    expect(find.text(fpR([.94, 1.62])), findsNWidgets(2));
  });

  test('Brücke liefert die Hauptströmung der Stationen', () async {
    J drift(double tief, double mitte, double hoch) => {'tief': tief, 'mitte': mitte, 'hoch': hoch};
    final client = MockClient((r) async => http.Response.bytes(
        utf8.encode(jsonEncode(r.url.path.endsWith('/umwelt/fliessgeschwindigkeiten')
            ? [
                {'stationId': '2016', 'geschwindigkeit': 1.0, 'drift': drift(.94, 1.35, 1.62), 'in12h': drift(1.04, 1.5, 1.8), 'quelle': 'prof'},
                {'stationId': '2030', 'geschwindigkeit': 1.0, 'drift': drift(.94, 1.35, 1.62), 'in12h': null, 'quelle': 'prof'},
              ]
            : const <String, Object>{})),
        200));
    await http.runWithClient(() async {
      final token = NeuToken('dev', Tokens(zugriff: 'z', gueltigBis: DateTime.now().add(const Duration(hours: 1)), erneuerung: 'e', sitzung: 'fliess-test')).text;
      final r = await Api('https://example.invalid/', token).call('hydro/flow', body: {'ids': ['2016', '2030']});
      final f = jm(jm(r)['flow']);
      expect([jm(f['2016'])['dm'], jm(f['2016'])['hm'], jm(f['2016'])['h12']], [1.35, 1.5, [1.04, 1.8]]);
      expect([jm(f['2030'])['dm'], jm(f['2030'])['hm'], jm(f['2030'])['h12']], [1.35, null, null]);
    }, () => client);
  });

  test('Vorgabe des Abfangplans wie Server und Web-App, Mitte steht im Vertrag', () {
    expect([abfDrift.tief, abfDrift.hoch], [.696, 1.2]);
    final s = ((jsonDecode(File('api/swiftwater.json').readAsStringSync()) as Map)['components'] as Map)['schemas'] as Map;
    expect(((s['DriftspanneDto'] as Map)['properties'] as Map).keys, containsAll(['tief', 'hoch', 'mitte']));
  });
}
