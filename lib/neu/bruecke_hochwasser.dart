// Hochwasser (SWRescue/SwiftwaterRescue#248) in der Brücke: Einsatzstellen, Kontrolle, Fläche, Sperren, Gefahren, Pegelpunkte und
// Schmutzwasser. Anders als die übrigen Teile bleiben die Antworten in der Form des Servers (Regeln in stellen_regeln.dart usw.),
// die Inhalte (anfrage) schon in der Form der Anfrage. Teil von bruecke.dart.
part of 'bruecke.dart';

Object? _hwAnfrage(J body) => body['anfrage'];

/// Anfrage mit dem Zeitpunkt der Erfassung, wenn sie im Funkloch gewartet hat (erfasst_um)
J _hwErfasst(J body, String feld) => {...(_hwAnfrage(body) as Map).cast<String, dynamic>(), feld: ?body['erfasst_um']};

/// Was nicht mit jedem Stand neu geholt wird: Ein Gebiet kann 2000 Häuser haben, eine Fläche viele Punkte.
class _HwStand {
  _HwStand(this.einsatz);
  final String? einsatz;
  final haeuser = <String, J>{};
  List<J> haeuserListe = const []; // dieselbe Liste, solange sich nichts ändert
  String? haeuserStand;
  Object? flut;
  String? flutStand;
  Object? pegel;
  DateTime pegelZeit = DateTime(2000);
}

/// Pegelpunkte höchstens so oft holen, nach einer eigenen Meldung sofort
const _pegelAlle = Duration(seconds: 15);

extension BrueckeHochwasser on Bruecke {
  /// st['hw']; null, wenn der Server nichts davon liefert. Fehlt ein Teil vorübergehend, gilt der letzte Stand.
  Future<J?> _hochwasser(J lage, J bild, {required bool pegel, Object? schmutz}) async {
    final h = _hw.einsatz == einsatz ? _hw : _hw = _HwStand(einsatz);
    final l = lage['hochwasser'], k = bild['hochwasser'];
    Future<void> holen(Future<void> Function() f) async {
      try {
        await f();
      } on ApiFehler catch (f) {
        if (f.status != 403 && f.status != 404) rethrow;
      }
    }

    if (l is Map) {
      num wann(Object? x) => DateTime.tryParse('$x')?.microsecondsSinceEpoch ?? 0;
      final neuste = [0, for (final g in (l['kontrollgebiete'] as List? ?? const [])) wann((g as Map)['geaendert'])].reduce(max);
      if (neuste > 0 && (h.haeuserStand == null || neuste > wann(h.haeuserStand))) {
        await holen(() async {
          final r = await _get(_e('kontrollhaeuser${h.haeuserStand == null ? '' : '?seit=${Uri.encodeQueryComponent(h.haeuserStand!)}'}')) as J;
          for (final x in (r['haeuser'] as List? ?? const [])) {
            h.haeuser['${(x as Map)['id']}'] = x.cast<String, dynamic>();
          }
          h
            ..haeuserListe = h.haeuser.values.toList()
            ..haeuserStand = '${r['stand']}';
        });
      }
    }
    if (k is Map && h.flutStand != '${k['flaechenstand']}') {
      await holen(() async {
        h
          ..flut = await _get(_e('ueberflutung'))
          ..flutStand = '${k['flaechenstand']}';
      });
    }
    if (pegel && DateTime.now().difference(h.pegelZeit) > _pegelAlle) {
      await holen(() async {
        h
          ..pegel = await _get(_e('pegelpunkte'))
          ..pegelZeit = DateTime.now();
      });
    }
    if (l is! Map && k is! Map && !pegel && schmutz == null) return null;
    return {
      if (l is Map) ...{'lage': l, 'haeuser': h.haeuserListe},
      if (k is Map) ...{'karte': k, 'flut': h.flut},
      if (pegel) 'pegel': h.pegel,
      'schmutz': schmutz,
    };
  }
}

final Map<String, Future<J> Function(Bruecke b, J body, Map<String, String> q)> _hochwasserRouten = {
  'incident/hw/stelle': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/stellen'), _hwErfasst(body, 'erfasstUm'));
    return Bruecke._ok;
  },
  'incident/hw/aendern': (b, body, _) async {
    await b._put(b._t('einsaetze/${b._fuer(body)}/stellen/${materialGuid(body['stelle'])}'), _hwAnfrage(body));
    return Bruecke._ok;
  },
  'incident/hw/erledigen': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/stellen/${materialGuid(body['stelle'])}/status'),
        {'aktion': 'erledigen', 'erfasstUm': body['erfasst_um'], 'berichtigen': wahr(body['berichtigen'])});
    return Bruecke._ok;
  },
  // Zurückstellen und wieder öffnen: nur Einsatzleitung, nie nachträglich
  'incident/hw/stand': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/stellen/${materialGuid(body['stelle'])}/status'), {'aktion': body['aktion'], 'erfasstUm': null, 'berichtigen': false});
    return Bruecke._ok;
  },
  'incident/hw/personen': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/stellen/${materialGuid(body['stelle'])}/personen'), _hwErfasst(body, 'erfasstUm'));
    return Bruecke._ok;
  },
  // Kontrollgebiet zeichnen; mit gebiet umbenennen
  'incident/hw/gebiet': (b, body, _) async {
    final pfad = 'einsaetze/${b._fuer(body)}/kontrollgebiete';
    body['gebiet'] == null ? await b._post(b._t(pfad), _hwAnfrage(body)) : await b._put(b._t('$pfad/${materialGuid(body['gebiet'])}'), _hwAnfrage(body));
    return Bruecke._ok;
  },
  'incident/hw/gebiet/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/kontrollgebiete/${materialGuid(body['gebiet'])}'));
    return Bruecke._ok;
  },
  'incident/hw/haus': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/kontrollgebiete/${materialGuid(body['gebiet'])}/haeuser'), _hwAnfrage(body));
    return Bruecke._ok;
  },
  'incident/hw/ergebnis': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/kontrollhaeuser/${materialGuid(body['haus'])}/ergebnis'), _hwErfasst(body, 'erfasstUm'));
    return Bruecke._ok;
  },
  'incident/hw/flaeche': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/ueberflutung'), _hwAnfrage(body));
    return Bruecke._ok;
  },
  'incident/hw/flaeche/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/ueberflutung/${materialGuid(body['stand'])}'));
    return Bruecke._ok;
  },
  'incident/hw/sperre': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/sperren'), _hwErfasst(body, 'seit'));
    return Bruecke._ok;
  },
  'incident/hw/sperre/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/sperren/${materialGuid(body['sperre'])}'));
    return Bruecke._ok;
  },
  'incident/hw/gefahr': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/gefahren'), _hwErfasst(body, 'gemeldet'));
    return Bruecke._ok;
  },
  'incident/hw/gefahr/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/gefahren/${materialGuid(body['gefahr'])}'));
    return Bruecke._ok;
  },
  'incident/hw/schmutz': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/schmutzwasser'), {'kontoId': Ids.guid(body['person'])});
    return Bruecke._ok;
  },
  'incident/hw/schmutz/rein': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/schmutzwasser/${Ids.guid(body['person'])}/bestaetigen'));
    return Bruecke._ok;
  },
  'incident/hw/schmutz/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/schmutzwasser/${Ids.guid(body['person'])}'));
    return Bruecke._ok;
  },
  'incident/hw/pegelpunkt': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/pegelpunkte'), _hwErfasst(body, 'zeit'));
    b._hw.pegelZeit = DateTime(2000);
    return Bruecke._ok;
  },
  'incident/hw/pegelpunkt/aendern': (b, body, _) async {
    await b._put(b._t('einsaetze/${b._fuer(body)}/pegelpunkte/${materialGuid(body['punkt'])}'), _hwAnfrage(body));
    b._hw.pegelZeit = DateTime(2000);
    return Bruecke._ok;
  },
  'incident/hw/pegelpunkt/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/pegelpunkte/${materialGuid(body['punkt'])}'));
    b._hw.pegelZeit = DateTime(2000);
    return Bruecke._ok;
  },
  'incident/hw/ablesung': (b, body, _) async {
    await b._post(b._t('einsaetze/${b._fuer(body)}/pegelpunkte/${materialGuid(body['punkt'])}/ablesungen'), _hwErfasst(body, 'zeit'));
    b._hw.pegelZeit = DateTime(2000);
    return Bruecke._ok;
  },
  'incident/hw/ablesung/weg': (b, body, _) async {
    await b._del(b._t('einsaetze/${b._fuer(body)}/pegelpunkte/${materialGuid(body['punkt'])}/ablesungen/${materialGuid(body['ablesung'])}'));
    b._hw.pegelZeit = DateTime(2000);
    return Bruecke._ok;
  },
};
