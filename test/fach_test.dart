// Fachkarten von geo.admin.ch (Issue #184): Liste vom Server, Abfrage beim Antippen und Werte im Infoblatt
import 'package:flutter_test/flutter_test.dart';
import 'package:swiftwater_rescue/inc/fach.dart';

Map<String, dynamic> ebene(String k, {String gruppe = 'gewaesser', List<Map<String, dynamic>> felder = const [], bool abfragbar = true, String? url}) => {
      'schluessel': k,
      'name': k,
      'gruppe': gruppe,
      'url': url ?? 'https://wmts.geo.admin.ch/1.0.0/$k/default/current/3857/{z}/{x}/{y}.png',
      'quellenangabe': '© BAFU',
      'nativZoom': 18,
      'abdeckung': [45.7, 5.8, 47.9, 10.6],
      'deckkraft': 0.45,
      'abfragbar': abfragbar,
      'legende': 'https://api3.geo.admin.ch/static/images/legends/${k}_{lang}.png',
      'felder': felder,
    };

final absturz = ebene('ch.bafu.oekomorphologie-f_abstuerze', felder: [
  {'attribut': 'absttyp_{lang}', 'bezeichnung': 'typ', 'faktor': 1, 'einheit': ''},
  {'attribut': 'absthoehe', 'bezeichnung': 'hoehe', 'faktor': 0.01, 'einheit': 'm'},
]);
final auen = ebene('ch.bafu.bundesinventare-auen', gruppe: 'schutz', felder: [
  {'attribut': 'name', 'bezeichnung': 'name', 'faktor': 1, 'einheit': ''},
]);
final drohnen = ebene('ch.bazl.einschraenkungen-drohnen', gruppe: 'luft', abfragbar: false);

void main() {
  test('liest die Liste vom Server, nur Kacheln von geo.admin.ch, jede Kennung einmal', () {
    final l = fachListe([absturz, absturz, auen, ebene('fremd', url: 'https://boese.example/{z}/{x}/{y}.png'), 'kaputt', drohnen]);
    expect(l.map((e) => e.k), ['ch.bafu.oekomorphologie-f_abstuerze', 'ch.bafu.bundesinventare-auen', 'ch.bazl.einschraenkungen-drohnen']);
    expect(l.first.deck, 0.45);
    expect(l.first.felder.last.faktor, 0.01);
    expect(l.first.raum.north, 47.9);
    expect(fachListe(null), isEmpty);
  });

  test('Legende in der Sprache, sonst Deutsch, nur von geo.admin.ch', () {
    final e = FachEbene.of(auen)!;
    expect(e.legendeIn('it'), 'https://api3.geo.admin.ch/static/images/legends/ch.bafu.bundesinventare-auen_it.png');
    expect(e.legendeIn('rm'), endsWith('_de.png'));
    expect(FachEbene.of({...auen, 'legende': 'https://boese.example/x.png'})!.legendeIn('de'), isNull);
  });

  test('Deckkraft 20 bis 100 %', () {
    expect(fachDeckkraft(5), 20);
    expect(fachDeckkraft(150), 100);
    expect(fachDeckkraft(null), 75);
  });

  test('fragt nur abfragbare Ebenen und immer mit dem aktuellen Jahr', () {
    final l = fachListe([absturz, drohnen]);
    final u = fachUri(l, 47.5, 8.1, (w: 8, s: 47.4, e: 8.2, n: 47.6), (x: 400, y: 800), 'fr', 2026)!;
    expect(u.host, 'api3.geo.admin.ch');
    expect(u.queryParameters['layers'], 'all:ch.bafu.oekomorphologie-f_abstuerze');
    expect(u.queryParameters['timeInstant'], '2026');
    expect(u.queryParameters['lang'], 'fr');
    expect(u.queryParameters['geometry'], '8.100000,47.500000');
    expect(fachUri(fachListe([drohnen]), 47.5, 8.1, (w: 8, s: 47.4, e: 8.2, n: 47.6), (x: 1, y: 1), 'de', 2026), isNull);
  });

  test('Werte in der Sprache, sonst Deutsch, Zahlen umgerechnet', () {
    final f = FachEbene.of(absturz)!.felder;
    expect(fachWert({'absttyp_fr': 'Seuil'}, f[0], 'fr'), 'Seuil');
    expect(fachWert({'absttyp_de': 'Schwelle'}, f[0], 'fr'), 'Schwelle');
    expect(fachWert({'absthoehe': 150}, f[1], 'de'), '1.5 m');
    expect(fachWert({'absthoehe': 200}, f[1], 'de'), '2 m');
    expect(fachWert({'absthoehe': 0}, f[1], 'de'), '');
    expect(fachWert({'absttyp_de': 'x' * 400}, f[0], 'de').length, 301);
  });

  test('Treffer nur aus der Liste, ohne Doppel, höchstens fünf', () {
    final l = fachListe([auen]);
    Map<String, dynamic> r(String n, [String k = 'ch.bafu.bundesinventare-auen']) => {'layerBodId': k, 'attributes': {'name': n}};
    final t = fachTreffer({
      'results': [r('A'), r('A'), r('X', 'fremd'), r('B'), r('C'), r('D'), r('E'), r('F')],
    }, l, 'de');
    expect(t.map((x) => x.$2.first.$2), ['A', 'B', 'C', 'D', 'E']);
    expect(t.first.$2.first.$1, 'name');
    expect(fachTreffer({'error': 1}, l, 'de'), isEmpty);
    expect(fachTreffer('kaputt', l, 'de'), isEmpty);
  });
}
