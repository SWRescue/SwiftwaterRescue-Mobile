// Demo: Hochwasser (SWRescue/SwiftwaterRescue#248), Gegenstück zu demo-hochwasser.ts der Web-App. Teil von demo.dart.
// _Inc.hw trägt die Angaben in der Form des Servers; Stand, Bilanz, betroffene Orte und Fälligkeiten rechnet die Ausgabe wie dieser.
// Aufträge kennt das Demo der App nicht: Die des Szenarios stehen nur hier, damit Stellen «zugeteilt» und «vor Ort» zeigen.
part of 'demo.dart';

const _hwTiefen = [
  {'name': 'bis 0,5 m', 'farbe': '#7cc4ee'},
  {'name': 'bis 1 m', 'farbe': '#2f8fd6'},
  {'name': 'über 1 m', 'farbe': '#123f8c'},
];
const _pegelMin = 30, _sofortMin = 5, _nachfrageMin = 120;

/// Erfundene Strassen mit Versatz der ersten Hausnummer zum Szenario (Grad), wie in der Web-App
const _hwStrassen = [('Musterstrasse', 0.0021, -0.0035), ('Musterweg', -0.0018, -0.0022), ('Beispielgasse', 0.0012, 0.0031)];

/// Kennung einer Zahl des Demos als GUID, wie sie der Server schicken würde
String _hwGuid(int n) {
  final g = '00000000-0000-4000-8000-${n.toRadixString(16).padLeft(12, '0')}';
  Ids.zahl(g);
  return g;
}

String _hwIso(num t) => DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true).toIso8601String();
String? _hwText(dynamic x) => '${x ?? ''}'.trim().isEmpty ? null : '$x'.trim();
_J _hwJ(dynamic x) => x is Map ? x.cast<String, dynamic>() : <String, dynamic>{};

extension DemoHochwasser on Demo {
  /// Hat das Szenario Schritte zum Hochwasser?
  bool get _hwSzenario => sz?.ablauf.any((x) => x['art'] == 'hochwasser') ?? false;

  static _J _hwNeu() => {for (final k in const ['stellen', 'bewegungen', 'gebiete', 'haeuser', 'sperren', 'gefahren', 'pegel', 'staende', 'kontakte', 'auftraege']) k: <_J>[]};

  List<_J> _hwL(_Inc i, String k) => i.hw![k] as List<_J>;

  List<double> get _hwMitte => sz?.pls ?? _pls;

  /// Erfundenes Adressverzeichnis rund um den Einsatzort des Szenarios
  List<({String strasse, String adresse, double lat, double lon})> get _hwAdressen => [
        for (final (s, a, o) in _hwStrassen)
          for (var j = 0; j < 8; j++)
            (strasse: s, adresse: 'Musterort, $s ${2 + j * 2}', lat: _hwMitte[0] + a + j * .0001, lon: _hwMitte[1] + o + j * .0003),
      ];

  /// Adresssuche: der Text muss irgendwo in der Adresse vorkommen
  List<_J> _hwSuchen(String text) => [
        for (final a in _hwAdressen)
          if (a.adresse.toLowerCase().contains(text.trim().toLowerCase()))
            {'adr': a.adresse, 'region': '', 'nr': 1, 'lat': a.lat, 'lon': a.lon, 'off': 0, 'own': 1},
      ].take(8).toList();

  _J _hwNaechste(double lat, double lon) {
    final l = [for (final a in _hwAdressen) (a.adresse, _hav(a.lat, a.lon, lat, lon))]..sort((a, b) => a.$2.compareTo(b.$2));
    return {'adr': l.first.$1, 'm': l.first.$2.round()};
  }

  // ---------- Ausgabe ----------

  List<_J> _hwAuftraege(_Inc i, String feld, Object? id) => [
        for (final a in _hwL(i, 'auftraege'))
          if (a['fertig'] != true && (a[feld] == id || (a[feld] is List && (a[feld] as List).contains(id)))) a,
      ];
  bool _hwMeine(List<_J> l) => l.any((a) => (a['an'] as List).contains(_meId));

  _J _hwStelle(_Inc i, _J s, int t) {
    final l = _hwAuftraege(i, 'stellen', s['id']), zu = s['abgeschlossen'] != null;
    final dort = l.expand((a) => a['an'] as List).any((u) => _hwDort(i, u as int, s, t));
    final stand = zu ? 'erledigt' : (dort ? 'vor_ort' : (l.isNotEmpty ? 'zugeteilt' : (s['zurueck'] == true ? 'zurueckgestellt' : 'offen')));
    final b = [for (final x in _hwL(i, 'bewegungen')) if (x['stelle'] == s['id']) x], x = b.where((y) => y['nach'] == 'bleibt').lastOrNull;
    final r = mitWartenden({
      ...s,
      'stand': stand, 'auftraege': const <String>[], 'meine': _hwMeine(l), //
      'hervorhebenAb': stand == 'offen' && s['sofortSeit'] != null ? _hwIso((s['sofortSeit'] as num) + _sofortMin * 60) : null,
      'personenstand': {'offen': s['personen'], 'sicher': 0, 'bleibt': 0, 'vermisst': 0, 'tiereSicher': 0, 'verbleib': const <_J>[]},
    }, b);
    final p = _hwJ(r['personenstand']), bleibt = (p['bleibt'] as num? ?? 0) > 0 && x != null;
    p['informiertUm'] = bleibt ? _hwIso(x['t'] as num) : null;
    p['nachfrageUm'] = bleibt ? _hwIso((x['t'] as num) + _nachfrageMin * 60) : null;
    p['verbleib'] = [for (final v in (p['verbleib'] as List).cast<_J>()) {...v, 'name': i.pois.where((m) => _hwGuid(m['id'] as int) == v['sammelstelleId']).firstOrNull?['name']}];
    return {...r, 'personenstand': p}..remove('sofortSeit')..remove('zurueck');
  }

  bool _hwDort(_Inc i, int uid, _J s, int t) {
    final p = i.parts.where((x) => x['user_id'] == uid).firstOrNull;
    return p != null && p['lat'] != null && s['breite'] != null && _hav(p['lat'] as double, p['lon'] as double, _d(s['breite']), _d(s['laenge'])) < 60;
  }

  _J _hwGebiet(_Inc i, _J g) {
    final h = [for (final x in _hwL(i, 'haeuser')) if (x['gebietId'] == g['id']) x], zahlen = <String, int>{};
    for (final x in h) {
      if (x['stand'] != null) zahlen['${x['stand']}'] = (zahlen['${x['stand']}'] ?? 0) + 1;
    }
    return {...g, 'haeuser': h.length, 'zahlen': zahlen, 'auftraege': const <String>[], 'meine': _hwMeine(_hwAuftraege(i, 'gebiet', g['id']))};
  }

  /// st['hw'], wie die Brücke es liefert
  _J? _hwOut(_Inc i, int t) {
    if (i.hw == null) return null;
    for (final m in i.pois) {
      _hwGuid(m['id'] as int); // Sammelstellen müssen als Verbleib wählbar sein
    }
    const rang = ['sofort', 'dringend', 'normal'];
    final stellen = [for (final s in _hwL(i, 'stellen')) _hwStelle(i, s, t)]
      ..sort((a, b) {
        final z = (a['abgeschlossen'] == null ? 0 : 1) - (b['abgeschlossen'] == null ? 0 : 1), r = rang.indexOf('${a['dringlichkeit']}') - rang.indexOf('${b['dringlichkeit']}');
        return z != 0 ? z : (r != 0 ? r : '${a['gemeldet']}'.compareTo('${b['gemeldet']}'));
      });
    int summe(num? Function(_J s) f) => stellen.fold(0, (n, s) => n + (f(s)?.round() ?? 0));
    num? st(_J s, String k) => _hwJ(s['personenstand'])[k] as num?;
    final verbleib = <_J>[];
    for (final s in stellen) {
      for (final v in (_hwJ(s['personenstand'])['verbleib'] as List).cast<_J>()) {
        final da = verbleib.where((x) => x['art'] == v['art'] && x['sammelstelleId'] == v['sammelstelleId']).firstOrNull;
        da == null ? verbleib.add({...v}) : da['anzahl'] = (da['anzahl'] as int) + (v['anzahl'] as int);
      }
    }
    final offen = summe((s) => st(s, 'offen')), sicher = summe((s) => st(s, 'sicher')), bleibt = summe((s) => st(s, 'bleibt'));
    final leitung = _canManage(), kontakte = _hwL(i, 'kontakte');
    return {
      'lage': {
        'doppeltMeter': 50,
        'stellen': stellen,
        'kontrollgebiete': [for (final g in _hwL(i, 'gebiete')) _hwGebiet(i, g)],
        'sichtung': const <String>[],
        'betroffen': _hwBetroffen(i, stellen, t),
        'bilanz': {
          'gemeldet': offen + sicher + bleibt, 'offen': offen, 'sicher': sicher, 'bleibt': bleibt, 'vermisst': summe((s) => st(s, 'vermisst')), //
          'unbekannteStellen': stellen.where((s) => st(s, 'offen') == null && s['abgeschlossen'] == null && mitPersonen('${s['art']}')).length,
          'verbleib': verbleib, 'sichtung': const <_J>[],
          'tiere': summe((s) => math.max(s['tiere'] as num? ?? 0, st(s, 'tiereSicher') ?? 0)), 'tiereSicher': summe((s) => st(s, 'tiereSicher')), //
        },
      },
      'haeuser': [..._hwL(i, 'haeuser')],
      'karte': {'flaechenstand': '${_hwL(i, 'staende').length}', 'sperren': [..._hwL(i, 'sperren')], 'gefahren': [..._hwL(i, 'gefahren')]},
      'flut': {'staende': [..._hwL(i, 'staende')], 'tiefen': _hwTiefen},
      'pegel': {
        'punkte': [for (final p in _hwL(i, 'pegel')) {...p, 'aenderbar': leitung || p['erfasstVon'] == _hwGuid(_meId)}],
        'vorschlaege': const <_J>[], 'intervallMinuten': _pegelMin, //
      },
      'schmutz': {'kontakte': [for (final k in kontakte) if (leitung || k['kontoId'] == _hwGuid(_meId)) k], 'checklisteId': null, 'checkliste': null},
    };
  }

  /// Offene Stellen und Gebiete im Wasser; bei Gebieten genügt im Demo eine Ecke oder ein Haus
  List<_J> _hwBetroffen(_Inc i, List<_J> stellen, int t) {
    final staende = _hwL(i, 'staende'), lagen = [beobachtet(staende).lastOrNull, erwarteterStand(staende, t)], l = <_J>[];
    void ort(String art, _J x, List<LatLng> punkte) {
      for (final (n, stand) in lagen.indexed) {
        final f = [for (final p in punkte) ?tiefste(stand, p)]..sort((a, b) => (b['rang'] as int) - (a['rang'] as int));
        if (f.isEmpty) continue;
        return l.add({'art': art, 'id': x['id'], 'name': x['kuerzel'], 'tiefe': f.first['tiefe'], 'rang': f.first['rang'], 'stroemung': f.first['stroemung'], 'erwartet': n == 1});
      }
    }

    for (final s in stellen) {
      if (s['abgeschlossen'] == null) ort('stelle', s, [?punktVon(s)]);
    }
    for (final g in _hwL(i, 'gebiete')) {
      ort('gebiet', g, [...punkteVon(g['flaeche']), for (final h in _hwL(i, 'haeuser')) if (h['gebietId'] == g['id']) ?punktVon(h)]);
    }
    return l;
  }

  /// Pendenzen der Einsatzleitung
  List<_J> _hwPendenzen(_Inc i, int t) {
    if (i.hw == null) return const [];
    _J neu(String art, _J x, num seit, {String stufe = 'faellig', num? due, _J v = const {}, List<_J> wer = const []}) =>
        {'id': '$art:${x['id']}', 'kind': art, 'lvl': stufe, 'since': seit, 'due': due, 'ref': Ids.zahl('${x['id']}'), 'people': wer, 'v': {'kuerzel': x['kuerzel'], ...v}};
    num? z(dynamic x) => zeitS(x);
    return [
      for (final s in _hwL(i, 'stellen').map((s) => _hwStelle(i, s, t))) ...[
        if (z(s['hervorhebenAb']) case final num um when um <= t) neu('stelle_sofort', s, um, stufe: 'dringend'),
        if (z(_hwJ(s['personenstand'])['nachfrageUm']) case final num um when um <= t) neu('nachfragen', s, um, due: um),
      ],
      for (final p in _hwL(i, 'pegel'))
        if (z(p['faellig']) case final num um when um < t)
          neu('pegel_ablesung', p, um, due: um, v: {'name': p['name']}, wer: [if (Ids.zahl(p['zustaendigId'] as String?) case final int u) {'id': u, 'name': _uname(u), 'st': null}]),
      for (final g in _hwL(i, 'gebiete'))
        if ([for (final h in _hwL(i, 'haeuser')) if (h['gebietId'] == g['id'] && nochmalsHin(h)) if (z(h['nochmalsUm']) case final num um when um <= t) um] case final l when l.isNotEmpty)
          neu('kontrolle_nochmals', g, l.reduce(math.min), due: l.reduce(math.min), v: {'n': '${l.length}'}),
    ];
  }

  // ---------- Anfragen ----------

  /// incident/hw/… der App; [uid] und [leitung] gelten für Schritte des Szenarios
  dynamic _hwRoute(String r, _J b, int t, {int uid = _meId, bool? leitung}) {
    final i = leitung == null ? _needPart() : _inc!, lead = leitung ?? _canManage();
    if (i.hw == null) _fail('Diese Funktion gibt es in diesem Demo-Einsatz nicht.', 404);
    final a = _hwJ(b['anfrage']);
    _J von(String liste, String feld) => _hwL(i, liste).where((x) => x['id'] == b[feld]).firstOrNull ?? _fail('Der Eintrag ist nicht mehr da.', 404);
    void nurLeitung() => lead ? null : _fail('Nur die Einsatzleitung kann das', 403);
    void darf(bool meine) => lead || meine ? null : _fail('Das kann nur das zugeteilte Team oder die Einsatzleitung.', 403);
    void log(String text, [String art = 'hochwasser']) => _logev(uid, art, text, t);
    final zeit = '${a['zeit'] ?? a['seit'] ?? a['gemeldet'] ?? _hwIso(t)}', id = '${a['id'] ?? neueKennung()}', ich = _hwGuid(uid);
    bool schon(String liste) => _hwL(i, liste).any((x) => x['id'] == id); // nochmals gesendet, z. B. nach einem Funkloch
    const ok = {'ok': true};

    switch (r) {
      case 'incident/hw/stelle' || 'incident/hw/aendern':
        if (schon('stellen')) return ok;
        final f = {for (final k in const ['adresse', 'objekt', 'zusatz', 'bemerkung']) k: _hwText(a[k]), for (final k in const ['breite', 'laenge', 'personen', 'tiere']) k: a[k], 'art': a['art'] ?? 'personen', 'bedarf': [...?(a['bedarf'] as List?)]};
        if (f['adresse'] == null && f['objekt'] == null && f['breite'] == null) _fail('Es fehlt der Ort der Einsatzstelle.');
        final d = '${a['dringlichkeit'] ?? 'dringend'}';
        if (r.endsWith('aendern')) {
          final s = von('stellen', 'stelle');
          darf(_hwJ(s['gemeldetVon'])['kontoId'] == ich || _hwMeine(_hwAuftraege(i, 'stellen', s['id'])));
          s.addAll({...f, 'dringlichkeit': lead ? d : s['dringlichkeit'], 'sofortSeit': (lead ? d : s['dringlichkeit']) == 'sofort' ? s['sofortSeit'] ?? t : null});
          log('hat Einsatzstelle ${s['kuerzel']} geändert');
          return ok;
        }
        final zu = a['zuStelleId'] == null ? null : _hwL(i, 'stellen').where((s) => s['id'] == a['zuStelleId'] && s['abgeschlossen'] == null).firstOrNull;
        if (zu != null) {
          num? hoechste(String k) => zu[k] == null || f[k] == null ? (zu[k] ?? f[k]) as num? : math.max(zu[k] as num, f[k] as num);
          zu.addAll({
            'meldungen': (zu['meldungen'] as int) + 1, 'personen': hoechste('personen'), 'tiere': hoechste('tiere'), 'art': artZusammen('${zu['art']}', '${f['art']}'), //
            'bedarf': {...zu['bedarf'] as List, ...f['bedarf'] as List}.toList(), 'bemerkung': _hwText([zu['bemerkung'], f['bemerkung']].nonNulls.join(' / ')),
          });
          log('hat Einsatzstelle ${zu['kuerzel']} nochmals gemeldet (Personen: ${f['personen'] ?? '?'})');
          return ok;
        }
        final s = _hwStelleNeu(i, id, f, d, uid, t);
        log('hat Einsatzstelle ${s['kuerzel']} gemeldet (${dringlichkeiten[d]}, Personen: ${s['personen'] ?? '?'})');
      case 'incident/hw/personen':
        final s = von('stellen', 'stelle');
        if (schon('bewegungen')) return ok;
        darf(_hwMeine(_hwAuftraege(i, 'stellen', s['id'])));
        _hwZaehlen(i, s, id, a, t);
        final n = a['anzahl'], k = s['kuerzel'];
        log(switch ((a['tiere'] == true, a['nach'])) {
          (true, 'sicher') => 'hat bei $k Tiere in Sicherheit gezählt: $n',
          (true, _) => 'hat die Zählung der Tiere bei $k berichtigt: $n',
          (_, 'sicher') => 'hat bei $k in Sicherheit gezählt: $n',
          (_, 'bleibt') => 'hat bei $k gezählt, wer bleiben will: $n',
          (_, 'vermisst') => 'sucht bei $k als vermisst: $n',
          _ => 'hat die Zählung bei $k berichtigt, wieder offen: $n',
        });
      case 'incident/hw/erledigen' || 'incident/hw/stand':
        final s = von('stellen', 'stelle'), aktion = r.endsWith('erledigen') ? 'erledigen' : '${b['aktion']}';
        aktion == 'erledigen' ? darf(_hwMeine(_hwAuftraege(i, 'stellen', s['id']))) : nurLeitung();
        if (aktion == 'erledigen') {
          final p = _hwJ(_hwStelle(i, s, t)['personenstand']);
          if ((p['offen'] as num? ?? 0) > 0) {
            if (b['berichtigen'] != 1) _fail('Es sind noch nicht alle gemeldeten Personen gezählt.', 409);
            s['personen'] = (p['sicher'] as num) + (p['bleibt'] as num) + (p['vermisst'] as num);
          }
        }
        s
          ..['abgeschlossen'] = aktion == 'erledigen' ? _hwIso(t) : null
          ..['zurueck'] = aktion == 'zurueckstellen';
        for (final x in _hwAuftraege(i, 'stellen', s['id'])) {
          if (_hwL(i, 'stellen').every((y) => !(x['stellen'] as List).contains(y['id']) || y['abgeschlossen'] != null)) x['fertig'] = true;
        }
        log('hat Einsatzstelle ${s['kuerzel']} ${switch (aktion) { 'erledigen' => 'erledigt', 'zurueckstellen' => 'zurückgestellt', _ => 'wieder geöffnet' }}');
      case 'incident/hw/gebiet':
        nurLeitung();
        if (b['gebiet'] != null) {
          final g = von('gebiete', 'gebiet');
          g
            ..['name'] = _hwText(a['name'])
            ..['geaendert'] = _hwIso(t);
          return ok;
        }
        final f = a['flaeche'] ?? const [], l = punkteVon(f);
        if (l.length < 3) _fail('Ein Kontrollgebiet braucht mindestens drei Ecken.');
        final da = {for (final h in _hwL(i, 'haeuser')) h['adresse']}, treffer = [for (final x in _hwAdressen) if (inPoly(LatLng(x.lat, x.lon), l) && !da.contains(x.adresse)) x];
        final g = <String, dynamic>{
          'id': id, 'kuerzel': _hwKuerzel(i, 'gebiete', 'K'), 'name': _hwText({for (final x in treffer) x.strasse}.take(2).join(' / ')), 'flaeche': f, 'ohneVerzeichnis': treffer.isEmpty, 'geaendert': _hwIso(t), //
        };
        _hwL(i, 'gebiete').add(g);
        for (final x in treffer) {
          _hwL(i, 'haeuser').add({...neuesHaus(id, {'id': neueKennung(), 'adresse': x.adresse, 'breite': x.lat, 'laenge': x.lon}), 'vonHand': false});
        }
        log('hat Kontrollgebiet ${g['kuerzel']} gezeichnet (Häuser: ${treffer.length})');
      case 'incident/hw/gebiet/weg':
        nurLeitung();
        final g = von('gebiete', 'gebiet');
        _hwL(i, 'gebiete').remove(g);
        _hwL(i, 'haeuser').removeWhere((h) => h['gebietId'] == g['id']);
        log('hat Kontrollgebiet ${g['kuerzel']} entfernt');
      case 'incident/hw/haus':
        final g = von('gebiete', 'gebiet');
        darf(_hwMeine(_hwAuftraege(i, 'gebiet', g['id'])));
        if (!schon('haeuser')) _hwL(i, 'haeuser').add(neuesHaus(g['id'], {...a, 'id': id}));
      case 'incident/hw/ergebnis':
        final h = von('haeuser', 'haus');
        darf(_hwMeine(_hwAuftraege(i, 'gebiet', h['gebietId'])));
        final neu = mitErgebnis(h, {...a, 'id': id}, zeit);
        if (identical(neu, h)) return ok;
        final e = (neu['ergebnisse'] as List).cast<_J>().last;
        // Angetroffene Personen werden eine Einsatzstelle; wer bleiben will, zählt in der Bilanz
        if ((a['ergebnis'] == 'personen' || a['ergebnis'] == 'bleibt') && e['stelleId'] == null) {
          final s = _hwStelleNeu(i, neueKennung(), {'adresse': h['adresse'], 'breite': h['breite'], 'laenge': h['laenge'], 'zusatz': _hwText(a['zusatz']), 'bemerkung': _hwText(a['bemerkung']), 'personen': a['anzahl'], 'art': 'kontrolle'}, 'dringend', uid, t);
          e['stelleId'] = s['id'];
          if (a['ergebnis'] == 'bleibt') {
            if (a['anzahl'] != null) _hwZaehlen(i, s, neueKennung(), {'nach': 'bleibt', 'anzahl': a['anzahl']}, t);
            s['abgeschlossen'] = _hwIso(t);
          }
        }
        _hwL(i, 'haeuser')[_hwL(i, 'haeuser').indexOf(h)] = neu;
      case 'incident/hw/flaeche':
        nurLeitung();
        final erwartet = a['erwartet'] == true, um = zeitS(a['zeit']) ?? t;
        if (erwartet && um <= t) _fail('Eine erwartete Fläche braucht eine Zeit in der Zukunft.');
        var ha = 0.0;
        final flaechen = [
          for (final f in (a['flaechen'] as List? ?? const []).cast<_J>())
            if (_hwTiefen.indexWhere((x) => x['name'] == f['tiefe']) case final rang when rang >= 0)
              {'punkte': f['punkte'], 'tiefe': f['tiefe'], 'stroemung': f['stroemung'] == true, 'rang': rang, 'farbe': _hwTiefen[rang]['farbe']},
        ];
        for (final f in flaechen) {
          ha += _hwHektaren(punkteVon(f['punkte']));
        }
        final s = <String, dynamic>{'id': id, 'erwartet': erwartet, 'zeit': _hwIso(erwartet ? um : math.min(um, t)), 'erfasst': _hwIso(t), 'erfasstVon': ich, 'hektaren': (ha * 10).round() / 10, 'flaechen': flaechen};
        _hwL(i, 'staende').add(s);
        final hm = zeitText(zeitS(s['zeit']), t);
        log(erwartet ? 'hat eine erwartete überflutete Fläche gezeichnet (Annahme für $hm, ${s['hektaren']} ha)' : 'hat die überflutete Fläche gezeichnet (Stand $hm, ${s['hektaren']} ha)');
      case 'incident/hw/flaeche/weg':
        nurLeitung();
        _hwL(i, 'staende').remove(von('staende', 'stand'));
        log('hat einen Stand der überfluteten Fläche entfernt');
      case 'incident/hw/sperre':
        if (schon('sperren')) return ok;
        _hwL(i, 'sperren').insert(0, {'id': id, 'form': (a['punkte'] as List).length == 1 ? 'Punkt' : 'Linie', 'punkte': a['punkte'], 'grund': a['grund'], 'fuer': a['fuer'], 'seit': zeit, 'bemerkung': _hwText(a['bemerkung']), 'erfasstVon': ich});
        log('hat eine Sperre gemeldet (${sperrGruende[a['grund']]}, gesperrt für: ${sperrGeltung[a['fuer']]})');
      case 'incident/hw/sperre/weg':
        nurLeitung();
        final s = von('sperren', 'sperre');
        _hwL(i, 'sperren').remove(s);
        log('hat eine Sperre aufgehoben (${sperrGruende[s['grund']]})');
      case 'incident/hw/gefahr':
        if (schon('gefahren')) return ok;
        _hwL(i, 'gefahren').insert(0, {'id': id, for (final k in const ['art', 'breite', 'laenge', 'abstandM']) k: a[k], 'bemerkung': _hwText(a['bemerkung']), 'gemeldet': zeit, 'erfasstVon': ich});
        log('hat eine Gefahr gemeldet (${gefahrenArten[a['art']]})');
      case 'incident/hw/gefahr/weg':
        nurLeitung();
        final g = von('gefahren', 'gefahr');
        _hwL(i, 'gefahren').remove(g);
        log('hat eine Gefahr aufgehoben (${gefahrenArten[g['art']]})');
      case 'incident/hw/pegelpunkt':
        if (schon('pegel')) return ok;
        final p = mitAblesungen(
            {'id': id, 'kuerzel': _hwKuerzel(i, 'pegel', 'P'), ..._hwAngaben(_hwJ(a['angaben']), ich), 'breite': a['breite'], 'laenge': a['laenge'], 'standortId': a['standortId'], 'erfasstVon': ich, 'ablesungen': <_J>[], 'warnung': null},
            [{'id': neueKennung(), 'zeit': zeit, 'zentimeter': 0, 'kontoId': ich}]);
        _hwL(i, 'pegel').add(p);
        log('hat den Pegelpunkt ${p['kuerzel']} gesetzt');
      case 'incident/hw/pegelpunkt/aendern' || 'incident/hw/pegelpunkt/weg' || 'incident/hw/ablesung' || 'incident/hw/ablesung/weg':
        final p = von('pegel', 'punkt'), l = _hwL(i, 'pegel'), n = l.indexOf(p), alle = (p['ablesungen'] as List).cast<_J>();
        if (r.endsWith('ablesung')) {
          if (alle.any((x) => x['id'] == id)) return ok;
          final neu = l[n] = mitAblesungen(p, [{'id': id, 'zeit': zeit, 'zentimeter': a['zentimeter'], 'kontoId': ich}]);
          log('hat Pegelpunkt ${p['kuerzel']} abgelesen: ${vorzeichen(a['zentimeter'] as num)} cm');
          if (neu['warnung'] != null && neu['warnung'] != p['warnung'] && p['warnung'] != 'schwelle') log('Warnung Pegelpunkt ${p['kuerzel']}: ${vorzeichen(neu['zentimeter'] as num)} cm');
          return ok;
        }
        // Neu rechnen: ohne Ablesungen anfangen und alle wieder hinzufügen
        _J mit(_J x, List<_J> ablesungen) => mitAblesungen({...x, 'ablesungen': <_J>[]}, ablesungen);
        if (r.endsWith('ablesung/weg')) {
          final x = alle.where((y) => y['id'] == b['ablesung']).firstOrNull ?? _fail('Der Eintrag ist nicht mehr da.', 404);
          darf(x['kontoId'] == ich);
          if (identical(x, alle.first)) _fail('Die erste Ablesung ist der Nullpunkt und lässt sich nicht entfernen.', 409);
          l[n] = mit(p, [...alle]..remove(x));
          log('hat eine Ablesung von Pegelpunkt ${p['kuerzel']} entfernt: ${vorzeichen(x['zentimeter'] as num)} cm');
          return ok;
        }
        darf(p['erfasstVon'] == ich);
        if (r.endsWith('aendern')) {
          l[n] = mit({...p, ..._hwAngaben(a, ich)}, alle);
        } else {
          l.removeAt(n);
          log('hat den Pegelpunkt ${p['kuerzel']} entfernt');
        }
      case 'incident/hw/schmutz' || 'incident/hw/schmutz/rein' || 'incident/hw/schmutz/weg':
        final wer = b['person'] is num ? (b['person'] as num).toInt() : uid, k = _hwGuid(wer), l = _hwL(i, 'kontakte');
        darf(wer == uid);
        l.removeWhere((x) => x['kontoId'] == k);
        if (!r.endsWith('weg')) l.add({'kontoId': k, 'name': _uname(wer), 'gemeldet': _hwIso(t), 'offen': !r.endsWith('rein'), 'imEinsatz': true});
        log('${r.endsWith('schmutz') ? 'hat Kontakt mit verschmutztem Wasser erfasst' : (r.endsWith('rein') ? 'hat die Reinigung nach verschmutztem Wasser bestätigt' : 'hat den Kontakt mit verschmutztem Wasser entfernt')}: ${_uname(wer)}');
      default:
        _fail('Im Demo-Modus nicht verfügbar.', 404);
    }
    return ok;
  }

  String _hwKuerzel(_Inc i, String liste, String b) => '$b${_hwL(i, liste).fold(0, (n, x) => math.max(n, int.tryParse('${x['kuerzel']}'.substring(1)) ?? 0)) + 1}';

  _J _hwStelleNeu(_Inc i, String id, _J f, String dringlichkeit, int uid, int t) {
    final k = _hwKuerzel(i, 'stellen', 'E');
    final s = <String, dynamic>{
      'objekt': null, 'tiere': null, 'bedarf': const <String>[], ...f, 'id': id, 'nummer': int.parse(k.substring(1)), 'kuerzel': k, 'dringlichkeit': dringlichkeit, //
      'sofortSeit': dringlichkeit == 'sofort' ? t : null, 'gemeldetVon': {'kontoId': _hwGuid(uid), 'name': _uname(uid)}, 'gemeldet': _hwIso(t), 'meldungen': 1, 'abgeschlossen': null, 'partner': null, //
    };
    _hwL(i, 'stellen').add(s);
    return s;
  }

  void _hwZaehlen(_Inc i, _J s, String id, _J a, int t) =>
      _hwL(i, 'bewegungen').add({'id': id, 'stelle': s['id'], 't': t, for (final k in const ['von', 'nach', 'anzahl', 'verbleib', 'sammelstelleId', 'tiere']) k: a[k]});

  _J _hwAngaben(_J a, String ich) => {
        'name': _hwText(a['name']) ?? _fail('Es fehlt der Name des Pegelpunkts.'), 'schwelleCm': a['schwelleCm'], 'anstiegCmProStunde': a['anstiegCmProStunde'], //
        'intervallMinuten': a['intervallMinuten'] ?? _pegelMin, 'zustaendigId': a['zustaendigId'] ?? ich,
      };

  double _hwHektaren(List<LatLng> p) {
    if (p.isEmpty) return 0;
    final k = 111320 * 111320 * math.cos(p.first.latitudeInRad);
    var s = 0.0;
    for (var j = 0; j < p.length; j++) {
      final a = p[j], b = p[(j + 1) % p.length];
      s += (b.longitude * a.latitude - a.longitude * b.latitude) * k;
    }
    return s.abs() / 20000;
  }

  // ---------- Szenario ----------

  static const _hwRouten = {
    'POST stellen': ('stelle', ''),
    'POST stellen/x/personen': ('personen', 'stelle'),
    'POST stellen/x/status': ('erledigen', 'stelle'),
    'POST kontrollgebiete': ('gebiet', ''),
    'POST kontrollhaeuser/x/ergebnis': ('ergebnis', 'haus'),
    'POST ueberflutung': ('flaeche', ''),
    'POST sperren': ('sperre', ''),
    'POST gefahren': ('gefahr', ''),
    'POST pegelpunkte': ('pegelpunkt', ''),
    'POST pegelpunkte/x/ablesungen': ('ablesung', 'punkt'),
  };

  /// Kennung eines Schritts («e1») als GUID, damit Pendenzen und Aufrufe sie wie eine des Servers umrechnen können
  String? _hwSzId(dynamic id) => id == null ? null : _hwGuid('$id'.codeUnits.fold(1, (n, c) => (n * 131 + c) % 0xffffffffff));

  /// Haus eines Schritts: Strasse und Nummer als ganzer Teil der Adresse («Beispielgasse 2,» trifft nie die 20)
  _J? _hwHaus(_Inc i, dynamic strasse) {
    if (strasse == null) return null;
    final s = '$strasse'.replaceFirst(RegExp(r',\s*$'), '');
    return _hwL(i, 'haeuser').where((h) => '${h['adresse']}'.split(', ').contains(s)).firstOrNull;
  }

  /// Schritt «hochwasser»: dieselbe Meldung, die die Person in der App auslösen würde
  void _hwSchritt(_Inc i, _J x, int uid, int t) {
    final r = _hwRouten[x['was']], a = {..._hwJ(x['daten'])};
    if (r == null || i.hw == null) return;
    if (a['vorMinuten'] case final num m) a['zeit'] = _hwIso(t - m * 60);
    if (a['sammelstelle'] case final n?) {
      final m = i.pois.where((p) => p['name'] == n).firstOrNull;
      a['sammelstelleId'] = m == null ? null : _hwGuid(m['id'] as int);
    }
    if (x['id'] != null) a['id'] = _hwSzId(x['id']);
    final haus = _hwHaus(i, x['haus']), ziel = haus == null ? _hwSzId(x['ziel']) : haus['id'];
    try {
      _hwRoute('incident/hw/${r.$1}', {'anfrage': a, if (r.$2.isNotEmpty) r.$2: ziel}, t, uid: uid, leitung: true);
    } on ApiError {
      // Wer selbst mitspielt, kann einem Schritt zuvorkommen (z. B. die Stelle schon erledigen)
    }
  }

  void _hwAuftrag(_Inc i, _J x) {
    if (i.hw == null) return;
    final haus = _hwHaus(i, x['stelleHaus']), stelle = _hwJ((haus?['ergebnisse'] as List?)?.lastOrNull)['stelleId'];
    _hwL(i, 'auftraege').add({
      'an': [for (final p in (x['an'] as List? ?? const [])) _uid('$p')],
      'stellen': [for (final s in (x['stellen'] as List? ?? const [])) _hwSzId(s), ?stelle],
      'gebiet': _hwSzId(x['gebiet']),
    });
  }
}
