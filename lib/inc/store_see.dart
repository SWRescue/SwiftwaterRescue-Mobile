// Zustand der nativen Einsatz-App: Suche am See. Teil von store.dart (Extension auf IncStore; Felder bleiben in der Klasse).
// Rechnung: see.dart, Fenster: see_fenster.dart. Der Radius kommt von der Leitung und wächst nie von selbst; eine Drift rechnet niemand.
part of 'store.dart';

/// So lange wartet die App nach einem Fehler, bis sie die Seeflächen nochmals lädt (ms)
const _seenPause = 30000;

extension IncSee on IncStore {
  // ---------- Seeflächen ----------
  /// Geladene Seeflächen um eine Stelle; null, solange sie fehlen (lädt nach)
  List<Seeflaeche>? _seenUm(LatLng q) {
    final a = seeausschnitt(q), k = '${a.sued},${a.west},${a.nord},${a.ost}', jetzt = DateTime.now().millisecondsSinceEpoch;
    final da = _seen[k];
    if (da != null || _seenLaedt.contains(k) || (_seenWieder[k] ?? 0) > jetzt || closed) return da;
    _seenLaedt.add(k);
    unawaited(() async {
      try {
        final r = await api.call('geo/seen', body: {'s': a.sued, 'w': a.west, 'n': a.nord, 'o': a.ost});
        _seen[k] = Seeflaeche.liste(r['seen']);
      } catch (_) {
        _seenWieder[k] = DateTime.now().millisecondsSinceEpoch + _seenPause;
      } finally {
        _seenLaedt.remove(k);
      }
      if (closed || _seen[k] == null) return;
      _calcArea();
      _changed();
    }());
    return null;
  }

  /// Stand am See an einer Stelle; null, wenn sie nicht am See liegt
  Seestand? seeBei(LatLng q) => seestand(q, dienst, dienst != null && !dSee(dienst) ? null : _seenUm(q));

  /// Sicherungsdienst am See oder sein Ernstfall, solange die {LS} nicht am Fluss liegt: ohne alles, was nur am Fluss etwas aussagt
  bool get amSee {
    final d = dienst, i = inc;
    if (d == null || i == null || !dSee(d)) return false;
    final p = jd(i['lat']) == null ? null : llOf(i);
    return ji(d['inc']) == ji(i['id']) || p == null || seeBei(p) != null;
  }

  // ---------- Fenster ----------
  List<AreaPart> get seeteile => [for (final p in area?.parts ?? const <AreaPart>[]) if (p.amSee) p];

  /// Knopf «Suche am See»: {LS} am See, Peilungen oder ein Ernstfall aus einem Sicherungsdienst am See
  bool get seeAn => inc != null && inc!['ended_at'] == null && feat('area') && (seeteile.isNotEmpty || jl(st?['peil']).isNotEmpty || (dSee(dienst) && ji(dienst!['inc']) != ji(inc!['id'])));

  /// Ohne bekannte Seefläche ist der Kreis nicht beschnitten; dann hilft ein gezeichnetes Wassergebiet
  bool get seeOhneFlaeche => seeteile.any((p) => p.flaechen == null);

  double? get seeRadius => switch (jd(st?['see_r'])) { final r? when r > 0 => r, _ => null };

  // ---------- Peilungen ----------
  List<Peilung> get peilungen => geltendePeilungen([for (final p in jl(st?['peil'])) ?Peilung.ausJson(p)]);
  List<Peilung> get peilungenAn => [for (final p in peilungen) if (!peilungenAus.contains(p.id)) p];
  Sichtung? get sichtung => sichtungAus(peilungenAn);

  /// Eine Peilung weglassen oder wieder dazunehmen, nur auf diesem Gerät
  void peilungUmschalten(String id) {
    if (!peilungenAus.remove(id)) peilungenAus.add(id);
    _changed();
  }

  /// Einsatz, zu dem eine Peilung gehört: der angezeigte Ernstfall, sonst der laufende des Dienstes, sonst der angezeigte Einsatz
  Object? get peilEinsatz {
    final hier = Ids.guid(inc?['id']) ?? inc?['id'], e = imErnstfall ? null : dErnstfall(dienst);
    return e == null ? hier : e['g'] ?? hier;
  }

  Future<bool> peilungSenden(LatLng von, double? genau, double richtung, int? entfernung) async =>
      await act('incident/peilung', {
        'inc': peilEinsatz, 'id': geraeteId(), 'lat': von.latitude, 'lon': von.longitude, //
        'acc': genau?.round(), 'r': richtung.round() % 360, 'd': entfernung,
      }, 'Richtung gesendet.') !=
          null ||
      vorgemerkt;

  num? get lsZeit => (jd(inc?['lat']) == null ? null : jn(inc?['pls_at'])) ?? jn(inc?['alarm_at']);

  /// Sichtung als {LS}: Die Zeit der bisherigen bleibt, sonst gilt der Alarm
  Future<bool> sichtungAlsLs(LatLng p) async =>
      await act('incident/pls', {'lat': p.latitude, 'lon': p.longitude, 'at': lsZeit}, '{LS} gesetzt') != null;

  Future<bool> suchradius(int? meter) async => await act('incident/suchradius', {'m': meter}, 'Gespeichert') != null;

  // ---------- Suchfelder ----------
  /// aus _calcSwept: Felder der Suchkreise mit ihrem Stand
  void _calcFelder() {
    final kreise = <Seekreis>[for (final p in seeteile) if (p.radius! > 0) (mitte: p.at, radius: p.radius!, flaechen: p.flaechen)];
    final l = kreise.isEmpty ? const <Suchfeld>[] : felderIm(kreise);
    zuVieleFelder = l == null;
    seeFelder = l == null || !swOn ? const [] : l;
    if (seeFelder.isEmpty) {
      feldwahl.clear();
      return;
    }
    final b = _bewertungNeu(), flaechen = [for (final k in kreise) ...?k.flaechen];
    suchfelderRechnen(seeFelder, _sqPunkte(), _sqMarken(), _sqDurchgaenge(), jd(jm(st!['swept'])['m']) ?? 30, b, flaechen.isEmpty ? null : flaechen);
    if (b != null) swBewertung = b;
    final da = {for (final f in seeFelder) f.k};
    feldwahl.removeWhere((k) => !da.contains(k));
  }

  void feldWaehlen(String k) {
    if (!feldwahl.remove(k)) feldwahl.add(k);
    _changed();
  }

  void feldwahlLeeren() {
    feldwahl.clear();
    _changed();
  }

  Future<void> felderMelden(bool abgesucht, [Suchangaben? suche]) async {
    if (feldwahl.isEmpty) return;
    if (await sweptMark(feldwahl.toList(), abgesucht ? 1 : 0, 0, null, suche)) feldwahlLeeren();
  }

  Suchstufe? feldStufe(Suchfeld f) => f.stufe == null ? null : swBewertung?.stufen[f.stufe!];
}
