// Attrappen und Beispieldaten für die Tests zum Hochwasser (SWRescue/SwiftwaterRescue#248), in der Form des Servers
import 'package:flutter/material.dart' hide Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:swiftwater_rescue/accounts.dart';
import 'package:swiftwater_rescue/api.dart';
import 'package:swiftwater_rescue/inc/ctx.dart';
import 'package:swiftwater_rescue/inc/store.dart';
import 'package:swiftwater_rescue/inc/util.dart';
import 'package:swiftwater_rescue/neu/ids.dart';

const t0 = 1790000000;
String iso(num s) => DateTime.fromMillisecondsSinceEpoch((s * 1000).round(), isUtc: true).toIso8601String();

/// Kennung für Beispiele
/// Konto mit der Nummer n, wie sie Ids.zahl liefert
String konto(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';
String gid(int n) => '0190a000-0000-7000-8000-${n.toString().padLeft(12, '0')}';

class HwKarte implements MapCtl {
  HwKarte(this.c);
  final BuildContext Function() c;
  String? offen;
  LatLng? punkt;
  int gewaehlt = 0;
  List<LatLng>? flaeche;
  final gezeigt = <LatLng>[];
  @override
  BuildContext get ctx => c();
  @override
  void openPanel(String? p) => offen = p;
  @override
  void centerOn(LatLng p, {double? zoom}) => gezeigt.add(p);
  @override
  void fitPts(List<LatLng> pts) => gezeigt.addAll(pts);
  @override
  Future<LatLng?> pickPoint(String hint) async {
    gewaehlt++;
    return punkt;
  }

  @override
  dynamic noSuchMethod(Invocation i) => i.memberName == #drawArea ? Future<List<LatLng>?>.value(flaeche) : null;
}

/// Nimmt Aktionen entgegen statt sie zu senden
class HwApi extends Api {
  HwApi() : super('https://example.invalid/');
  final gesendet = <(String, J?)>[];
  ApiError? fehler;
  @override
  Future<J> call(String route, {J? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (fehler != null) throw fehler!;
    if (route.startsWith('adresse/')) return {'adr': null, 'm': null};
    gesendet.add((route, body));
    return {'ok': true};
  }
}

class _Konto extends Account {
  _Konto(this._a) : super(id: 'k', base: 'https://example.invalid/', username: 'a', token: 't');
  final HwApi _a;
  @override
  Api get api => _a;
}

class HwStore extends IncStore {
  HwStore(this.netz) : super(_Konto(netz)) {
    Ids.zahl(konto(1));
  }
  final HwApi netz;
  @override
  Future<void> poll() async {}
  void neu(J stand) {
    st = stand;
    ping();
  }
}

J stelle(int n, {String stand = 'offen', String d = 'dringend', String art = 'personen', int? personen = 3, int sicher = 0, int bleibt = 0, int vermisst = 0, int? tiere, double lat = 47, double lon = 8, bool meine = false, J mehr = const {}}) => {
      'id': gid(n), 'nummer': n, 'kuerzel': 'E$n', 'adresse': 'Demoweg $n', 'objekt': null, 'breite': lat, 'laenge': lon, 'zusatz': null, 'art': art, 'dringlichkeit': d,
      'hervorhebenAb': null, 'personen': personen, 'tiere': tiere, 'bedarf': <String>[], 'bemerkung': null, 'stand': stand, 'auftraege': <Object>[], 'meine': meine,
      'gemeldetVon': {'kontoId': gid(901), 'name': 'Alex Demo'}, 'gemeldet': iso(t0 - 600), 'meldungen': 1, 'abgeschlossen': null, 'partner': null,
      'personenstand': {
        'offen': personen == null ? null : personen - sicher - bleibt - vermisst, 'sicher': sicher, 'bleibt': bleibt, 'vermisst': vermisst, 'tiereSicher': 0, 'informiertUm': null, 'nachfrageUm': null, //
        'verbleib': sicher > 0 ? [{'art': 'spital', 'sammelstelleId': null, 'name': null, 'anzahl': sicher}] : <J>[], //
      },
      ...mehr, //
    };

final gebiet = {
  'id': gid(50), 'kuerzel': 'K1', 'name': 'Unterdorf', 'flaeche': [[46.9, 7.9], [46.9, 8.1], [47.1, 8.1], [47.1, 7.9]], 'ohneVerzeichnis': false, 'auftraege': <Object>[], 'meine': true, 'geaendert': iso(t0), //
};

J haus(int n, {String? stand, num? nochmals, double lat = 47, double lon = 8, num kontrolliert = t0 - 300}) => {
      'id': gid(100 + n), 'gebietId': gid(50), 'adresse': 'Demoweg $n', 'breite': lat, 'laenge': lon, 'vonHand': false, 'stand': stand, 'kontrolliert': stand == null ? null : iso(kontrolliert),
      'nochmalsUm': nochmals == null ? null : iso(nochmals), 'ergebnisse': <J>[if (stand != null) {'id': gid(200 + n), 'ergebnis': stand, 'zusatz': null, 'zeit': iso(kontrolliert), 'nochmalsUm': nochmals == null ? null : iso(nochmals)}], //
    };

/// Quadrat ab (lat, lon) mit der Seite [g] in Grad
J flaeche(int rang, double g, {bool stroemung = false, double lat = 47, double lon = 8}) => {
      'punkte': [[lat, lon], [lat, lon + g], [lat + g, lon + g], [lat + g, lon]], 'rang': rang, 'tiefe': ['knöcheltief', 'knietief'][rang], 'farbe': '#74c0fc', 'stroemung': stroemung, //
    };
J stand(int n, num zeit, List<J> flaechen, {bool erwartet = false, num ha = 1}) =>
    {'id': gid(400 + n), 'erwartet': erwartet, 'zeit': iso(zeit), 'erfasst': iso(t0 - 1000 + n), 'erfasstVon': null, 'hektaren': ha, 'flaechen': flaechen};
J sperre(int n, List<List<double>> punkte) => {'id': gid(500 + n), 'form': 'Linie', 'punkte': punkte, 'grund': 'ueberflutet', 'fuer': 'alle', 'seit': iso(t0 - 60), 'bemerkung': null, 'erfasstVon': null};

J gefahr(int n, String art, {double lat = 47, double lon = 8, int? abstand}) =>
    {'id': gid(600 + n), 'art': art, 'breite': lat, 'laenge': lon, 'abstandM': abstand, 'bemerkung': null, 'gemeldet': iso(t0 - 60), 'erfasstVon': null};
J ablesung(int n, num zeit, int cm) => {'id': gid(800 + n), 'zeit': iso(zeit), 'zentimeter': cm, 'kontoId': konto(1)};
J pegelpunkt(int n, List<J> ablesungen, {String? warnung, num? faellig, int? schwelle, int? anstieg, bool aenderbar = true}) => {
      'id': gid(700 + n), 'kuerzel': 'P$n', 'name': 'Holzbrücke', 'breite': 47, 'laenge': 8, 'standortId': null, 'schwelleCm': schwelle, 'anstiegCmProStunde': anstieg, 'intervallMinuten': 30, //
      'zustaendigId': konto(1), 'erfasstVon': konto(1), 'zentimeter': ablesungen.last['zentimeter'], 'zeit': ablesungen.last['zeit'], 'cmProStunde': null, 'faellig': iso(faellig ?? t0 + 600), //
      'warnung': warnung, 'warnungSeit': null, 'aenderbar': aenderbar, 'ablesungen': ablesungen,
    };

HwStore flutStore(List<J> staende, {bool leitung = true, List<J> sperren = const [], List<J> gefahren = const [], J hw = const {}}) => hwStore(hwStand(leitung: leitung, hw: {
      'karte': {'flaechenstand': 'x', 'sperren': sperren, 'gefahren': gefahren},
      'flut': {'staende': staende, 'tiefen': [{'name': 'knöcheltief', 'farbe': '#74c0fc'}, {'name': 'knietief', 'farbe': '#1c7ed6'}]},
      ...hw, //
    }));

J hwStand({List<J> stellen = const [], bool leitung = true, J lage = const {}, J hw = const {}, List<J> tasks = const [], J mehr = const {}}) => {
      'now': t0,
      'incident': {'id': 7, 'message': 'Hochwasser', 'kind_name': 'Einsatz', 'kind_color': '#ff4d2e'},
      'me': {'mode': 'direct', 'left_at': null},
      'can_manage': leitung,
      'features': {'msg': 1, 'task': 1, 'rd': 1, 'esite': 1, 'house': 1, 'flood': 1, 'gauge': 1, 'nav': 1},
      'participants': [{'user_id': 1, 'name': 'Alex Demo', 'mode': 'direct', 'left_at': null}, {'user_id': 2, 'name': 'Beat', 'mode': 'direct', 'left_at': null}],
      'tasks': tasks,
      'hw': {
        'lage': {
          'stellen': stellen, 'doppeltMeter': 50, 'sichtung': <String>[], 'kontrollgebiete': <J>[], 'betroffen': <J>[],
          'bilanz': {'gemeldet': 8, 'offen': 4, 'sicher': 3, 'bleibt': 1, 'vermisst': 0, 'unbekannteStellen': 1, 'verbleib': [{'art': 'spital', 'name': null, 'anzahl': 3}], 'sichtung': <J>[], 'tiere': 0, 'tiereSicher': 0},
          ...lage, //
        },
        ...hw, //
      },
      ...mehr, //
    };

/// Zustand mit angemeldeter Person 1
HwStore hwStore(J stand) => HwStore(HwApi())
  ..me = {'id': 1, 'name': 'Alex Demo'}
  ..st = stand;

/// Fenster auf hoher Fläche zeigen; liefert die Karte
Future<HwKarte> zeige(WidgetTester t, Widget Function(HwKarte k) f, {Size groesse = const Size(420, 2400)}) async {
  t.view.physicalSize = groesse;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext c;
  final k = HwKarte(() => c);
  await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (x) {
    c = x;
    return f(k);
  }))));
  await t.pump();
  return k;
}

Future<void> tippe(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.tap(f.first);
  await t.pumpAndSettle();
}

