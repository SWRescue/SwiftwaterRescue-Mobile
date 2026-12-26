// Demo: Sicherungsdienst. Teil von demo.dart, gleich wie die Demo der Web-App: Wer im Umkreis eines Postens steht oder bestätigt ist, zählt.
// Der Ernstfall ist ein zweiter Einsatz; [Demo._inc] ist immer der angezeigte, [Demo._neben] der andere.
part of 'demo.dart';

const _umkreis = 40;
const _skriptErnstfall = 'ef';

extension DemoDienst on Demo {
  _J? get _dienstPlan => sz?.d['dienst'] as _J?;
  _Inc? _mitSkript(String s) => [_inc, _neben].nonNulls.where((i) => i.script == s).firstOrNull;
  _Inc? get _dienstInc => _dienstPlan == null ? null : _mitSkript('bsp');

  /// Mit einem anderen Einsatz als dem angezeigten rechnen
  T _in<T>(_Inc i, T Function() f) {
    final a = _inc;
    _inc = i;
    try {
      return f();
    } finally {
      _inc = a;
    }
  }

  /// Angezeigten Einsatz nach der Wahl der App wechseln
  void _waehlen(int id) {
    final n = _neben;
    if (n == null || n.id != id) return;
    _neben = _inc;
    _inc = n;
  }

  /// Ablauf beider Einsätze nachführen; endet dabei einer, bleibt der andere
  void _simBeide(int t) {
    final n = _neben;
    if (n == null) return _simRun(t);
    _neben = null;
    _simRun(t);
    final a = _inc;
    _inc = n;
    _simRun(t);
    final b = _inc;
    _inc = a ?? b;
    _neben = a == null ? null : b;
    final d = _dienstInc, e = _mitSkript(_skriptErnstfall);
    if (d == null || e == null) return;
    // ein Standort je Person, gleich in welchem der beiden Einsätze er eintraf
    for (final p in e.parts.where(_da)) {
      final q = d.parts.where((x) => x['user_id'] == p['user_id']).firstOrNull;
      if (q == null) continue;
      final neuer = ((p['loc_at'] as num?) ?? 0) > ((q['loc_at'] as num?) ?? 0) ? p : q, alt = identical(neuer, p) ? q : p;
      for (final k in ['lat', 'lon', 'loc_at']) {
        alt[k] = neuer[k];
      }
    }
  }

  Set<int> _ernstfallLeute(_Inc? e) => {for (final p in e?.parts ?? const <_J>[]) if (_da(p)) p['user_id'] as int};

  /// Laufende Einsätze und eigene Teilnahme; nur im Sicherungsdienst, sonst gibt es im Demo nur einen Einsatz
  _J _dienstStand(int t) {
    if (_dienstPlan == null) return const {};
    final l = [_dienstInc, _mitSkript(_skriptErnstfall)].nonNulls.toList();
    bool dabei(_Inc i) => _in(i, _active);
    final meiner = dabei(_inc!) ? _inc : l.reversed.where(dabei).firstOrNull;
    return {
      'dienst': _dienstOut(t),
      'incidents': [
        for (final i in l)
          {
            'id': i.id, 'message': i.message, 'kind_id': i.kindId, 'kind_name': _kindOf(i)['name'], 'kind_color': _kindOf(i)['color'], 'alarm_at': i.alarmAt, 'ort': i.ort, //
            'dienst': i.script == _skriptErnstfall ? _dienstInc?.id : null, 'mine': dabei(i) ? 1 : 0, 'joined': dabei(i) ? 1 : 0, 'alarm': i.createdBy == _meId ? 0 : 1,
            'level': _kindOf(i)['alarm'], 'end_level': _kindOf(i)['end_lvl'], 'reply': i.reply,
          },
      ],
      'my_inc': meiner == null ? null : {'id': meiner.id, 'mode': _in(meiner, () => _part()!['mode']), 'message': meiner.message, 'kind_name': _kindOf(meiner)['name']},
    };
  }

  _J? _dienstOut(int t) {
    final plan = _dienstPlan, i = _dienstInc;
    if (plan == null || i == null) return null;
    final d = _dienstDaten, e = _mitSkript(_skriptErnstfall), imErnstfall = _ernstfallLeute(e), best = d['best'] as Map<int, String?>;
    final pl = (plan['posten'] as List).cast<_J>(), kraefte = i.parts.where(_da).toList();
    String pid(_J p) => 'demo-posten-${p['nummer']}';
    final soll = {for (final p in pl) for (final x in p['personen'] as List) _uid('$x'): pid(p), _meId: 'demo-posten-0'};
    final steht = <int, String?>{
      for (final k in kraefte)
        k['user_id'] as int: best.containsKey(k['user_id'])
            ? best[k['user_id']]
            : pl
                  .where((p) => p['ort'] != null && k['lat'] != null && _hav(_d(k['lat']), _d(k['lon']), _d((p['ort'] as List)[0]), _d((p['ort'] as List)[1])) <= _umkreis)
                  .map(pid)
                  .firstOrNull,
    };
    final posten = [
      for (final p in pl)
        () {
          final leute = [
            for (final k in kraefte)
              if (steht[k['user_id']] == pid(p) || soll[k['user_id']] == pid(p))
                {
                  'id': k['user_id'], 'name': _uname(k['user_id'] as int), 'unb': 0, 'ka': 0, 'kon': null, //
                  'da': steht[k['user_id']] == pid(p) && !imErnstfall.contains(k['user_id']) ? 1 : 0, 'ef': imErnstfall.contains(k['user_id']) ? 1 : 0,
                },
          ];
          final n = leute.where((x) => x['da'] == 1).length, ort = p['ort'] as List?;
          return <String, dynamic>{
            'id': pid(p), 'nr': p['nummer'], 'name': p['name'], 'lat': ort?[0], 'lon': ort?[1], 'um': _umkreis, 'n': n, 'soll': 1, //
            'st': ort == null ? 'reserve' : (n > 0 ? 'besetzt' : 'unbesetzt'), 'people': leute, 'frei': <_J>[], 'wechsel': null, 'auftrag': p['auftrag'],
          };
        }(),
    ];
    const rang = ['unbesetzt', 'besetzt', 'reserve'];
    posten.sort((a, b) => a['st'] != b['st'] ? rang.indexOf('${a['st']}') - rang.indexOf('${b['st']}') : (a['nr'] as int) - (b['nr'] as int));
    final station = _hy.firstOrNull;
    final werte = [
      for (final g in (plan['grenzwerte'] as List).cast<_J>())
        () {
          final kalt = g['art'] == 'wassertemperatur', w = station?[g['art'] == 'abfluss' ? 'flow' : (kalt ? 'temp' : '')] as num?;
          bool ab(Object? x) => w != null && (kalt ? w <= (x as num) : w >= (x as num));
          return {'art': g['art'], 'wert': w, 'at': null, 'st': ab(g['sperren']) ? 2 : (ab(g['einschraenken']) ? 1 : 0), 'e': g['einschraenken'], 's': g['sperren']};
        }(),
    ];
    final stufe = werte.fold(0, (m, w) => math.max(m, w['st'] as int));
    const zustaende = ['offen', 'eingeschraenkt', 'gesperrt'];
    final dabei = _in(i, _active), leitung = _in(i, _canManage), da = steht[_meId] == soll[_meId] && !imErnstfall.contains(_meId);
    final meiner = posten.firstWhere((p) => p['id'] == soll[_meId]), nr = meiner['nr'] as int, frage = d['kontrolle'] as int?, ernst = d['ef'] as _J?;
    return {
      'inc': i.id, 'g': i.id, 'titel': i.message, 'dabei': dabei ? 1 : 0, 'lead': leitung ? 1 : 0, 'fue': i.fueId == null ? null : _uname(i.fueId!), 'funk': plan['funk'], //
      'betrieb': {...d['betrieb'] as _J, 'vor': stufe > zustaende.indexOf('${(d['betrieb'] as _J)['st']}') ? zustaende[stufe] : null},
      'posten': posten,
      'me': dabei
          ? {
              'posten': meiner['id'], 'name': nr == 0 ? meiner['name'] : '$nr ${meiner['name']}', 'da': da ? 1 : 0, 'auftrag': meiner['auftrag'], //
              'ko': da && frage != null && t >= frage ? frage : null, 'ku': da && frage != null && t < frage ? frage : null, 'ef': imErnstfall.contains(_meId) ? 1 : 0,
            }
          : null,
      'plan': [
        for (final (n, z) in (plan['zeitplan'] as List).cast<_J>().indexed)
          {'id': 'demo-zeile-$n', 'at': i.alarmAt + (z['t'] as int), 'text': z['text'], 'zk': z['zaehlkontrolle'] == true ? 1 : 0, 'z': (d['zaehl'] as Map)['demo-zeile-$n']},
      ],
      'gw': {'station': station?['name'], 'werte': werte},
      'arten': plan['hilfearten'],
      'hilfe': d['hilfe'],
      'ef': [
        if (ernst != null)
          {...ernst, 'run': e == null ? 0 : 1, 'dabei': imErnstfall.contains(_meId) ? 1 : 0, 'may': e == null ? 0 : 1, 'people': imErnstfall.toList()},
      ],
      'ef_may': dabei ? 1 : 0,
      'anlass': plan['anlass'],
      'people': <_J>[],
    };
  }

  void _ernstfallKraefte(_Inc e, Iterable<int> hin, Iterable<int> zurueck, int t) => _in(e, () {
    for (final u in hin) {
      if (!_active(u)) _addPart(u, 'direct', t);
    }
    for (final u in zurueck) {
      final p = _part(u);
      if (p == null || !_da(p)) continue;
      p['left_at'] = t;
      p['role_id'] = null;
      _logev(u, 'leave', 'ist zurück am Posten', t);
    }
  });

  _J _dienstRoute(String route, _J b, int t) {
    final i = _dienstInc ?? _fail('Dieser Einsatz ist kein Sicherungsdienst.', 404), o = _dienstOut(t)!, d = _dienstDaten;
    void nurLeitung() {
      if (o['lead'] != 1) _fail('Nur die Einsatzleitung kann das', 403);
    }

    if (o['dabei'] != 1 && o['lead'] != 1) _fail('Nur Personen, die den Einsatz angenommen haben, können das', 403);
    void log(String text) => _in(i, () => _logev(_meId, 'dienst', text, t));
    String name(Object? id) => '${(o['posten'] as List).cast<_J>().where((p) => p['id'] == id).firstOrNull?['name'] ?? '–'}';
    final mein = (o['me'] as _J?)?['posten'], was = route.substring('incident/dienst/'.length), e = _mitSkript(_skriptErnstfall);
    switch (was) {
      case 'betrieb':
        nurLeitung();
        d['betrieb'] = <String, dynamic>{'st': b['st'], 'grund': b['grund'], 'at': t};
        log('${dBetriebName[b['st']] ?? b['st']}${b['grund'] == null ? '' : ' (${b['grund']})'}');
      case 'posten':
        final u = (b['user_id'] as int?) ?? _meId, p = b['posten'] ?? mein, da = b['da'] == 1;
        if (u != _meId) nurLeitung();
        (d['best'] as Map<int, String?>)[u] = da ? '$p' : null;
        if (u == _meId) d['kontrolle'] = da ? t + Demo.pkNach : null;
        log('${_uname(u)} ${da ? 'am Posten' : 'verlässt den Posten'} ${name(p)}');
      case 'kontrolle':
        d['kontrolle'] = t + Demo.pkAbstand;
        log('${_uname(_meId)}: alles in Ordnung');
      case 'hilfe':
        final l = d['hilfe'] as List<_J>;
        if (l.any((h) => h['id'] == b['id'])) break;
        l.insert(0, {'id': b['id'], 'posten': mein, 'art': b['art'], 'n': b['n'], 'san': b['san'], 'bem': b['bem'], 'at': t, 'mine': 1});
        log('Hilfeleistung: ${b['n']}× ${b['art']}');
      case 'hilfe/weg':
        (d['hilfe'] as List<_J>).removeWhere((h) => h['id'] == b['id']);
      case 'zaehlung':
        nurLeitung();
        final diff = (b['start'] as int) - (b['ziel'] as int) - (b['ab'] as int);
        (d['zaehl'] as Map)[b['id']] = <String, dynamic>{'start': b['start'], 'ziel': b['ziel'], 'ab': b['ab'], 'diff': diff, 'offen': diff != 0 && b['ok'] != 1 ? 1 : 0};
      case 'zurueck':
        if (e != null) _ernstfallKraefte(e, const [], [_meId], t);
      case 'ernstfall':
        return _ernstfall(i, o, b, t);
      case 'text' || 'fehlalarm' || 'kraefte':
        if (e == null) _fail('Der Ernstfall läuft nicht mehr.', 404);
        if (was == 'text') _in(e, () => _logev(_meId, 'dienst', '${b['text']}', t));
        if (was == 'kraefte') {
          nurLeitung();
          _ernstfallKraefte(e, (b['hin'] as List).cast<int>(), (b['zurueck'] as List).cast<int>(), t);
        }
        if (was == 'fehlalarm') {
          (d['ef'] as _J)['fehl'] = 1;
          _waehlen(e.id);
          _logev(_meId, 'dienst', 'Fehlalarm', t);
          _endInc(_meId, t);
        }
      default:
        _fail('Unbekannte Route', 404);
    }
    return {'ok': true};
  }

  _J _ernstfall(_Inc i, _J o, _J b, int t) {
    final laeuft = _mitSkript(_skriptErnstfall);
    if (laeuft != null) return {'ok': true, 'id': laeuft.id, 'neu': 0};
    final p = (o['posten'] as List).cast<_J>().where((p) => p['id'] == (o['me'] as _J?)?['posten'] && p['lat'] != null).firstOrNull;
    final text = p == null ? 'Ernstfall im Dienst' : 'Ernstfall am Posten ${p['nr']} ${p['name']}';
    final e = _newInc(text, (p?['lat'] as num?)?.toDouble() ?? i.lat, (p?['lon'] as num?)?.toDouble() ?? i.lon, t, _meId, i.kindId, 0, 0, _skriptErnstfall);
    e.pois.addAll([for (final x in i.pois) {...x}]);
    // der andere Einsatz ist der Ernstfall, bis die App ihn anzeigt
    _neben = e;
    _dienstDaten['ef'] = <String, dynamic>{'inc': e.id, 'g': e.id, 'text': text, 'at': t, 'fehl': 0};
    _in(i, () => _logev(_meId, 'dienst', text, t));
    _in(e, () => _logev(_meId, 'start', '$text${b['text'] == null ? '' : ': ${b['text']}'}', t));
    _ernstfallKraefte(e, [_meId], const [], t);
    return {'ok': true, 'id': e.id, 'neu': 1};
  }
}
