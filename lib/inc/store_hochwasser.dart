// Zustand der nativen Einsatz-App: Hochwasser (SWRescue/SwiftwaterRescue#248). Einsatzstellen, Kontrolle von Gebäuden, überflutete
// Fläche, Sperren, Gefahren, Pegelpunkte und Schmutzwasser. Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse).
//
// st['hw'] trägt die Antworten des Servers unverändert: lage (Einsatzstellen), karte (Sperren, Gefahren), flut, haeuser, pegel, schmutz.
// Was fehlt, kennt der Server nicht, ist beim Einsatztyp aus oder darf die Person nicht sehen.
part of 'store.dart';

/// Meldungen, die im Funkloch warten. Jede trägt eine eigene Kennung, damit nochmaliges Senden nichts verdoppelt.
const hwAusgang = {
  'incident/hw/stelle', 'incident/hw/erledigen', 'incident/hw/personen', 'incident/hw/haus', 'incident/hw/ergebnis', //
  'incident/hw/sperre', 'incident/hw/gefahr', 'incident/hw/pegelpunkt', 'incident/hw/ablesung', 'incident/hw/schmutz',
};

/// Neue Kennung (GUID v4) für eine Meldung dieses Geräts
String neueKennung() {
  final r = math.Random.secure(), b = List.generate(16, (_) => r.nextInt(256));
  b[6] = b[6] & 0x0f | 0x40;
  b[8] = b[8] & 0x3f | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Ziel für die Navigations-App
typedef Naviziel = ({LatLng p, String name});

/// Angefangener Stand der überfluteten Fläche; lebt ausserhalb des Fensters, weil es sich zum Zeichnen schliesst
class Flaechenentwurf {
  Flaechenentwurf(this.erwartet, this.zeit, this.flaechen);
  final bool erwartet;
  DateTime? zeit; // null = jetzt
  final List<J> flaechen;
  String? tiefe;
  bool stroemung = false;
}

/// Angefangene Meldung einer Sperre
class Sperrentwurf {
  final String id = neueKennung();
  String grund = 'ueberflutet', fuer = 'alle';
  final bemerkung = TextEditingController();
}

/// Angefangene Meldung einer oder mehrerer Gefahren am selben Ort
class Gefahrentwurf {
  Gefahrentwurf(this.arten, int? meter, String text)
      : abstand = TextEditingController(text: '${meter ?? ''}'),
        bemerkung = TextEditingController(text: text);
  Set<String> arten;
  final TextEditingController abstand, bemerkung;
}

/// Neuer (id == null) oder geänderter Pegelpunkt
class Pegelentwurf {
  Pegelentwurf(String name, {this.id, num? schwelleCm, num? anstiegCm, num? intervallMin, this.zustaendig})
      : name = TextEditingController(text: name),
        schwelle = TextEditingController(text: '${schwelleCm?.round() ?? ''}'),
        anstieg = TextEditingController(text: '${anstiegCm?.round() ?? ''}'),
        intervall = TextEditingController(text: '${intervallMin?.round() ?? ''}');
  Pegelentwurf.von(J p)
      : this(js(p['name']), id: js(p['id']), schwelleCm: jn(p['schwelleCm']), anstiegCm: jn(p['anstiegCmProStunde']), intervallMin: jn(p['intervallMinuten']), zustaendig: kennung(p['zustaendigId']));
  final String? id;
  final String neu = neueKennung();
  final TextEditingController name, schwelle, anstieg, intervall;
  int? zustaendig;

  /// Leer ist erlaubt, sonst eine ganze Zahl im Bereich
  static bool gueltig(TextEditingController t, int von, int bis) {
    final n = int.tryParse(t.text.trim());
    return t.text.trim().isEmpty || (n != null && n >= von && n <= bis);
  }

  bool get bereit => gueltig(schwelle, 1, 2000) && gueltig(anstieg, 1, 2000) && gueltig(intervall, 5, 720);

  J get angaben => {
        'name': name.text.trim(),
        'schwelleCm': int.tryParse(schwelle.text.trim()),
        'anstiegCmProStunde': int.tryParse(anstieg.text.trim()),
        'intervallMinuten': int.tryParse(intervall.text.trim()),
        'zustaendigId': Ids.guid(zustaendig),
      };
}

/// Was in den Fenstern gewählt ist; bleibt stehen, während sie für die Karte schliessen
class HwWahl {
  Object? einsatz;
  String reiter = 'stellen', filter = 'laufend';
  String? stelle, gebiet, haus;
  List<String>? gewaehlt; // Stellen für einen gemeinsamen Auftrag, in der Reihenfolge der Wahl
  String hw = 'flaeche'; // Reiter im Fenster «Hochwasser»
  String? stand; // am Regler gewählter Stand der Fläche, null = der geltende
  Flaechenentwurf? entwurf;
  Sperrentwurf? sperre;
  Gefahrentwurf? gefahr;
  Pegelentwurf? pegel;
  String? punkt, lesen; // aufgeklappter und gerade abgelesener Pegelpunkt
  String? ablesung; // Kennung der Ablesung, bei einem zweiten Versuch dieselbe
  int? cm;
  void lesenEnde() => lesen = ablesung = cm = null;
  Verbleib? verbleib; // bleibt für die nächste Stelle stehen

  /// Erfasste Häuser und Ergebnisse, sofort gezeigt, bis sie der Server liefert: (Gebiet oder null, Haus, Anfrage, Zeit)
  final kontrolle = <({Object? gebiet, Object? haus, J a, String zeit})>[];
  List<J>? _haeuser; // Zwischenstand von haeuser: Die Karte fragt bei jeder Bewegung
  Object? _haeuserAus;
}

extension IncHochwasser on IncStore {
  J? _hw(String k) {
    final h = st?['hw'];
    return inc != null && h is Map && h[k] is Map ? jm(h[k]) : null;
  }

  /// Auswahl in den Fenstern; mit einem anderen Einsatz beginnt sie neu
  HwWahl get hwWahl {
    if (_hwWahl.einsatz != inc?['id']) _hwWahl = HwWahl()..einsatz = inc?['id'];
    return _hwWahl;
  }

  bool get stellenOn => _hw('lage') != null;
  J get stellenLage => _hw('lage') ?? const {};

  /// Melden und bearbeiten: im laufenden Einsatz, Teilnehmende und Einsatzleitung
  bool get hwOffen => inc != null && inc!['ended_at'] == null && (joined || canManage);

  /// Wartende Aktionen einer Route zu diesem Einsatz, älteste zuerst; zeit in Serverzeit (ISO 8601)
  List<({J b, String zeit})> hwWartet(String route) {
    final id = Ids.guid(inc?['id']);
    return [
      for (final e in ausgang.eintraege)
        if (e.route == route && e.body['inc'] == id) (b: e.body, zeit: js(e.body['erfasst_um'])),
    ];
  }

  /// Aktion senden, ohne Netz vormerken; true = angekommen oder vorgemerkt. Der Einsatz steht im Inhalt, falls inzwischen ein anderer gezeigt wird.
  Future<bool> hwAct(String route, J body, [String? ok]) async => await act(route, {'inc': ?Ids.guid(inc?['id']), ...body}, ok) != null || vorgemerkt;

  /// Einsatzstellen; Zählungen, die noch auf das Netz warten, sind mitgerechnet
  List<J> get stellen {
    final w = hwWartet('incident/hw/personen');
    return [
      for (final s in jl(stellenLage['stellen']))
        mitWartenden(s, [for (final x in w) if (x.b['stelle'] == s['id']) jm(x.b['anfrage'])]),
    ];
  }

  /// Noch nicht gesendete Meldungen dieses Geräts; das Kürzel vergibt der Server
  List<J> get stellenWartend => [for (final x in hwWartet('incident/hw/stelle')) jm(x.b['anfrage'])];

  // ---------- Kontrolle von Gebäuden ----------

  List<J> get kontrollgebiete => jl(stellenLage['kontrollgebiete']);

  /// Gewähltes Gebiet, sonst das eigene, sonst das erste
  J? get kontrollgebiet {
    final l = kontrollgebiete;
    return l.where((g) => g['id'] == hwWahl.gebiet).firstOrNull ?? l.where((g) => jb(g['meine'])).firstOrNull ?? l.firstOrNull;
  }

  bool kontrollierbar(J g) => hwOffen && (canManage || jb(g['meine']));

  /// Häuser aller Gebiete samt dem, was noch nicht gesendet oder noch nicht vom Server bestätigt ist
  List<J> get haeuser {
    final w = hwWahl, h = _hwListe('haeuser'), aus = (st?['hw'], w.kontrolle.length, ausgang.anzahl);
    if (w._haeuser != null && w._haeuserAus == aus) return w._haeuser!;
    final gebiete = {for (final g in kontrollgebiete) g['id']}, m = {for (final x in h) x['id']: x};
    void ein(Object? gebiet, Object? haus, J a, String zeit) {
      if (gebiet != null) {
        m[a['id']] ??= neuesHaus(gebiet, a);
      } else if (m[haus] case final x?) {
        m[haus] = mitErgebnis(x, a, zeit);
      }
    }

    for (final x in hwWartet('incident/hw/haus')) {
      ein(x.b['gebiet'], null, jm(x.b['anfrage']), x.zeit);
    }
    for (final x in hwWartet('incident/hw/ergebnis')) {
      ein(null, x.b['haus'], jm(x.b['anfrage']), x.zeit);
    }
    for (final x in w.kontrolle) {
      ein(x.gebiet, x.haus, x.a, x.zeit);
    }
    w._haeuserAus = aus;
    return w._haeuser = [for (final x in m.values) if (gebiete.contains(x['gebietId'])) x];
  }

  List<J> haeuserIn(Object? gebiet) => [for (final h in haeuser) if (h['gebietId'] == gebiet) h];

  int get kontrolleWartend => hwWartet('incident/hw/ergebnis').length + hwWartet('incident/hw/haus').length;

  /// Ergebnis erfassen: sofort sichtbar, das Senden läuft weiter; false = der Server hat abgelehnt
  Future<bool> kontrollieren(Object? haus, J anfrage) => _kontrolle((gebiet: null, haus: haus, a: anfrage, zeit: _jetztIso), 'incident/hw/ergebnis', {'haus': haus, 'anfrage': anfrage});

  Future<bool> hausErgaenzen(Object? gebiet, J anfrage) => _kontrolle((gebiet: gebiet, haus: null, a: anfrage, zeit: _jetztIso), 'incident/hw/haus', {'gebiet': gebiet, 'anfrage': anfrage});

  String get _jetztIso => tsDate(now).toUtc().toIso8601String();

  Future<bool> _kontrolle(({Object? gebiet, Object? haus, J a, String zeit}) x, String route, J body) async {
    final w = hwWahl;
    w.kontrolle.add(x);
    ping();
    if (await hwAct(route, body)) return true;
    w.kontrolle.remove(x);
    ping();
    return false;
  }

  /// Schon kontrollierte Häuser eines Gebiets, die das Wasser erst danach erreicht hat
  List<J> hausImWasser(Object? gebiet) => [for (final h in haeuserIn(gebiet)) if (!nochmalsHin(h) && neuImWasser(h, flutStaende)) h];

  // ---------- Fläche und Sperren ----------

  /// Knopf «Hochwasser» und sein Zähler
  bool get hwOn => flutAn || pegelAn;
  int get hwZahl => sperren.length + gefahrstellen.length + pegelpunkte.where((p) => p['warnung'] != null).length;

  bool get flutAn => _hw('karte') != null;
  List<J> get flutStaende => jl(_hw('flut')?['staende']);
  List<J> get flutTiefen => jl(_hw('flut')?['tiefen']);
  J? get flutAktuell => beobachtet(flutStaende).lastOrNull;
  J? get flutErwartet => erwarteterStand(flutStaende, now);

  /// Regler: alle beobachteten Stände, zuletzt die geltende Annahme
  List<J> get flutVerlauf => [...beobachtet(flutStaende), ?flutErwartet];
  J? get flutGezeigt => flutVerlauf.where((x) => x['id'] == hwWahl.stand).firstOrNull ?? flutAktuell ?? flutErwartet;

  List<J> get sperren => jl(_hw('karte')?['sperren']);

  /// Noch nicht gesendete Sperren; auch sie warnen vor dem Navigieren
  List<J> get sperrenWartend => _wartendNeu('incident/hw/sperre', sperren, 'seit');

  // ---------- Gefahren und Schmutzwasser ----------

  List<J> get gefahrstellen => jl(_hw('karte')?['gefahren']);
  List<J> get gefahrstellenWartend => _wartendNeu('incident/hw/gefahr', gefahrstellen, 'gemeldet');

  /// Kontakte mit verschmutztem Wasser: Die Leitung sieht alle, die übrigen nur den eigenen
  J? get schmutz => _hw('schmutz');
  bool get schmutzWartet => hwWartet('incident/hw/schmutz').any((x) => x.b['person'] == null);

  /// Steht die eigene Reinigung noch aus?
  bool get schmutzOffen => schmutzWartet || jl(schmutz?['kontakte']).any((k) => jb(k['offen']) && kennung(k['kontoId']) == uid);

  // ---------- Eigene Pegelpunkte ----------

  bool get pegelAn => _hw('pegel') != null;
  int get pegelIntervall => ji(_hw('pegel')?['intervallMinuten']) ?? 30;
  List<J> get pegelVorschlaege => jl(_hw('pegel')?['vorschlaege']);

  /// Pegelpunkte; Ablesungen, die noch auf das Netz warten, sind mitgerechnet
  List<J> get pegelpunkte {
    final w = hwWartet('incident/hw/ablesung');
    return [
      for (final p in jl(_hw('pegel')?['punkte']))
        mitAblesungen(p, [for (final x in w) if (x.b['punkt'] == p['id']) {...jm(x.b['anfrage']), 'zeit': x.zeit, 'kontoId': Ids.guid(uid), 'wartet': 1}]),
    ];
  }

  List<J> get pegelWartend => _wartendNeu('incident/hw/pegelpunkt', jl(_hw('pegel')?['punkte']), 'zeit');

  List<J> _wartendNeu(String route, List<J> da, String zeit) => [
        for (final x in hwWartet(route))
          if (jm(x.b['anfrage']) case final a when !da.any((y) => y['id'] == a['id'])) {...a, zeit: a[zeit] ?? x.zeit},
      ];

  List<J> _hwListe(String k) {
    final h = st?['hw'];
    return inc != null && h is Map && h[k] is List ? jl(h[k]) : const [];
  }

  /// Zugeteiltes Team oder Einsatzleitung
  bool stelleBearbeitbar(J s) => hwOffen && (canManage || jb(s['meine']));

  /// Ändern darf auch, wer sie gemeldet hat
  bool stelleAenderbar(J s) => stelleBearbeitbar(s) || (hwOffen && kennung(jm(s['gemeldetVon'])['kontoId']) == uid);
}
