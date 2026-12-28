// Zustand der nativen Einsatz-App: Suchgebiet und eigener Standort. Teil von store.dart (Extension auf IncStore; Felder und Overrides bleiben in der Klasse).
part of 'store.dart';

extension IncPos on IncStore {
  // ---------- Suchgebiet ----------
  /// Alle PLS (plsList): der des Einsatzes und die eigenen der Rettlinge; on = zählt fürs Suchgebiet
  List<({double lat, double lon, num? at, String label, bool on, J? res})> plsList() {
    final i = inc;
    if (i == null) return [];
    final src = jl(st?['sources']), l = <({double lat, double lon, num? at, String label, bool on, J? res})>[];
    if (jd(i['lat']) != null) l.add((lat: jd(i['lat'])!, lon: jd(i['lon'])!, at: jn(i['pls_at']), label: '{LS} des Einsatzes', on: src.any((s) => !jb(s['own'])), res: null));
    for (final r in rescuees.where((r) => jd(r['pls_lat']) != null)) {
      l.add((lat: jd(r['pls_lat'])!, lon: jd(r['pls_lon'])!, at: jn(r['pls_at']), label: '{LS} «${js(r['name'])}»', on: resSt(r) == 'miss', res: r));
    }
    return l;
  }

  String resSt(J r) => r['rescued_at'] != null ? 'ok' : (r['lat'] != null ? 'loc' : 'miss');

  void _calcArea() {
    final i = inc;
    if (i == null) {
      area = null;
      return;
    }
    final id = ji(i['id']);
    if (_netsInc != id) {
      nets.clear();
      _netsInc = id;
    }
    if (!feat('area')) {
      area = null;
      return;
    }
    final posts = <({LatLng p, String name})>[];
    for (final p in [...participants.where((p) => p['lat'] != null && p['left_at'] == null), ...externals.where((x) => x['lat'] != null)]) {
      if (jb(roleOf(p['role_id'])?['is_post'])) posts.add((p: llOf(p)!, name: js(p['name'])));
    }
    // ETA (Issue #258): Gewässernetz bis zu Markierungen, Bereichen, Linien und Externen (höchstens 30 km vom PLS) und festen Standorten bis place_near_km laden
    final nearM = (jd(st?['place_near_km']) ?? 10) * 1000;
    final far = <({LatLng p, double max})>[
      for (final p in pois) for (final q in poiPts(p)) (p: q, max: 30000.0),
      for (final x in externals) if (llOf(x) != null) (p: llOf(x)!, max: 30000.0),
      for (final f in places) for (final q in [?llOf(f), ...placePts(f)]) (p: q, max: nearM),
    ];
    area = searchArea(jl(st?['sources']), nets, jd(i['flow_ms']), now, posts, (s, r) => overpassNet(api, {'around': [r, s.latitude, s.longitude]}), () {
      _calcArea();
      _changed();
    }, rescuees, jl(st?['stops']), far, st?['flow_area'] is Map ? (st!['flow_area'] as Map).cast<String, dynamic>() : null, seeBei, seeRadius); // Flusssperren (Issue #182), Geschwindigkeit je Abschnitt
    _calcSwept(); // abgesuchte Strecken (Issue #243)
  }

  void _checkArea() {
    final i = inc, a = area, m = myPart;
    if (i == null || a == null || a.polys.isEmpty || !joined || m == null) return;
    final id = ji(i['id'])!;
    if (_areaLogged.contains(id)) return;
    final pos = _lastPos ?? llOf(m);
    if (pos == null) return;
    if (a.polys.any((pl) => inPoly(pos, pl))) {
      _areaLogged.add(id);
      api.call('incident/event', body: {'kind': 'area'}).catchError((_) {
        _areaLogged.remove(id);
        return <String, dynamic>{};
      });
    }
  }

  // ---------- eigener Standort ----------
  /// Im Einsatz mit Einrückoption ohne Standortfreigabe: kein blauer Punkt, keine Abfrage (selfHidden)
  bool get selfHidden {
    final m = myInc; // Issue #167: nach der eigenen Teilnahme, auch wenn ein anderer Einsatz angezeigt wird
    return m != null && !shares(js(m['mode']));
  }

  /// teilt den Standort: nach der eigenen Teilnahme, auch wenn ein anderer Einsatz angezeigt wird (Issue #167)
  bool get sharing => myInc != null && shares(js(myInc!['mode']));

  LatLng? get selfPartPos {
    if (inc == null) return null;
    final m = participants.where((p) => ji(p['user_id']) == uid && p['lat'] != null && p['left_at'] == null && p['mode'] != 'declined').firstOrNull;
    return m == null ? null : llOf(m);
  }

  /// eigener Standort für Karte und Anzeige (selfAt)
  LatLng? get selfAt => selfHidden ? null : (manualPos ?? (devPos != null ? LatLng(devPos!.latitude, devPos!.longitude) : selfPartPos));

  Future<void> _syncPos() async {
    if (!(_visible || auto) || selfHidden) {
      _stopPos();
      return;
    }
    if (_posSub != null) return;
    final lvl = await requestLocation();
    if (lvl == locNone) {
      locErr = 'nicht freigegeben (Standort in den Einstellungen der App erlauben)';
      stNoPos(this); // Statusmeldungen (Issue #306): «Kein Standort»
      return;
    }
    locErr = '';
    if (_posSub != null || !(_visible || auto)) return;
    _posSub = Geolocator.getPositionStream(
            // dieselben Einstellungen wie track.dart: unter iOS gibt es nur einen Strom, und wer ihn zuerst öffnet, bestimmt sie (Issue #183)
            locationSettings: locSettings(android: const Duration(seconds: 3)))
        .listen((p) {
      devPos = p;
      _anfOrt(p);
      locErr = '';
      if (manualPos == null) {
        final q = LatLng(p.latitude, p.longitude);
        if (DateTime.now().millisecondsSinceEpoch - _lastSent > 3000) {
          _sendPos(q);
        } else {
          _lastPos = q;
        }
      }
      _changed();
    }, onError: (e) {
      locErr = 'nicht verfügbar ($e)';
      _changed();
    });
    _hb ??= Timer.periodic(const Duration(seconds: 5), (_) {
      final p = manualPos ?? _lastPos;
      if (p != null && DateTime.now().millisecondsSinceEpoch - _lastSent > 10000) _sendPos(p);
    });
  }

  void _stopPos() {
    _posSub?.cancel();
    _posSub = null;
    _hb?.cancel();
    _hb = null;
    if (selfHidden) devPos = null;
  }

  StandortPuffer? get _puffer => demo ? null : pufferFuer(acc.id, api);

  Future<void> _sendPos(LatLng p) async {
    _lastPos = p;
    if (!sharing) return;
    _lastSent = DateTime.now().millisecondsSinceEpoch;
    try {
      final bs = manualPos == null ? await Beacons.forReport(acc) : null; // Fahrzeuge (Issue #177)
      final akku = manualPos == null && !demo ? await Akku.felder() : const <String, Object>{}; // Akkustand für die Einsatzleitung
      await api.call('incident/location', body: {
        'lat': p.latitude,
        'lon': p.longitude,
        'beacons': ?bs,
        if (bs != null) 'batt': ?Beacons.battFor(acc), // Batteriestand (Issue #224)
        if (manualPos == null && devPos != null) 'acc': devPos!.accuracy,
        // Gewässer nur, wenn der angezeigte Einsatz der eigene ist (sonst ist das Gewässernetz eines anderen geladen, Issue #167)
        'water': !otherShown && waterDist(p, nets.values.map((n) => n.net).whereType<RiverNet>()) < waterM ? 1 : 0,
        // Wasserzeit (Issue #241): Abstand zur Gewässerachse, nur mit geladenem Gewässernetz des eigenen Einsatzes
        if (!otherShown && nets.values.any((n) => n.net != null)) 'wd': waterDist(p, nets.values.map((n) => n.net).whereType<RiverNet>()).clamp(0, 9999).round(),
        // Totmann (Issue #242): Gerät hat sich bewegt (Bewegungssensor, nur solange man überwacht wird)
        if (manualPos == null && dmMotion && Motion.take()) 'mv': 1,
        'manual': manualPos != null ? 1 : 0,
        ...akku,
      });
      locStatus = 'Standort wird geteilt (${fmtT(DateTime.now().millisecondsSinceEpoch / 1000)})';
      if (!demo) unawaited(locResult(acc, myIncId));
      if (_puffer case final pf?) unawaited(pf.nachliefern((r, b) => api.call(r, body: b)).catchError((_) => 0)); // Funkloch
    } catch (e) {
      // Funkloch: Gerätestandort mit Zeit merken und später nachtragen
      if (manualPos == null && voruebergehend(e)) unawaited(_puffer?.merken(p.latitude, p.longitude, devPos?.accuracy));
      locStatus = 'Standort senden fehlgeschlagen: $e';
      if (!demo) unawaited(locResult(acc, myIncId, err: e is ApiError ? e.message : '$e'));
    }
    _checkArea();
  }

  /// Standort manuell setzen (Test), null = wieder Gerätestandort
  void setManual(LatLng? p) {
    manualPos = p;
    if (p != null) _sendPos(p);
    _changed();
  }
}
