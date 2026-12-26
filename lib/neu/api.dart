// Datenschicht der App für die neue API (ASP.NET Core).
// Bewusst getrennt von lib/api.dart (PHP-Server): Die Oberfläche stellt Bereich für Bereich um.
// Anmeldung mit Zugriffs- und Erneuerungstoken (Authorization: Bearer), Fehler als ProblemDetails mit «code».
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ausbildungsmangel.dart';

/// Fehler der API: HTTP-Status und Fehlercode («bereich.fall»), Übersetzungsschlüssel `fehler.<code>`.
class ApiFehler implements Exception {
  ApiFehler(this.status, this.code, [this.titel, this.rang, this.mangel]);

  /// 0 = keine Verbindung.
  final int status;
  final String code;
  final String? titel;

  /// Nötiger Rang bei rang.bestaetigen und ausbildung.bestaetigen
  final String? rang;

  /// Fehlende Ausbildungen, wenn der Server sie nennt
  final Ausbildungsmangel? mangel;

  String get schluessel => 'fehler.$code';

  @override
  String toString() => 'ApiFehler($status, $code)';
}

/// Tokens einer Sitzung (KO-08: je Gerät eine Sitzung).
class Tokens {
  Tokens({
    required this.zugriff,
    required this.gueltigBis,
    required this.erneuerung,
    required this.sitzung,
  });

  factory Tokens.ausJson(Map<String, dynamic> j) => Tokens(
    zugriff: j['zugriffstoken'] as String,
    gueltigBis: DateTime.parse(j['zugriffstokenGueltigBis'] as String),
    erneuerung: j['erneuerungstoken'] as String,
    sitzung: j['sitzungId'] as String,
  );

  final String zugriff;
  final DateTime gueltigBis;
  final String erneuerung;
  final String sitzung;

  Map<String, dynamic> alsJson() => {
    'zugriffstoken': zugriff,
    'zugriffstokenGueltigBis': gueltigBis.toUtc().toIso8601String(),
    'erneuerungstoken': erneuerung,
    'sitzungId': sitzung,
  };
}

/// Ergebnis des ersten Anmeldeschritts: Tokens oder ein Vorgang für den Zwei-Faktor-Code.
class Anmeldung {
  Anmeldung({this.tokens, this.zweiFaktorVorgang});

  final Tokens? tokens;
  final String? zweiFaktorVorgang;

  bool get brauchtCode => tokens == null && zweiFaktorVorgang != null;
}

/// Organisation des angemeldeten Kontos (Mitgliedschaft oder offene Einladung).
class MeineOrganisation {
  MeineOrganisation({
    required this.id,
    required this.kennung,
    required this.name,
    required this.eingeladen,
    required this.zweiFaktorNoetig,
  });

  factory MeineOrganisation.ausJson(Map<String, dynamic> j) =>
      MeineOrganisation(
        id: j['id'] as String,
        kennung: j['kennung'] as String,
        name: j['name'] as String,
        eingeladen: j['eingeladen'] == true,
        zweiFaktorNoetig: j['zweiFaktorNoetig'] == true,
      );

  final String id;
  final String kennung;
  final String name;
  final bool eingeladen;
  final bool zweiFaktorNoetig;

  /// Wählbar ist eine Organisation mit angenommener Mitgliedschaft, ohne fehlende Zwei-Faktor-Anmeldung.
  bool waehlbar(bool zweiFaktorAktiv) =>
      !eingeladen && (!zweiFaktorNoetig || zweiFaktorAktiv);
}

/// Angemeldetes Konto.
class Ich {
  Ich({
    required this.id,
    required this.anmeldename,
    required this.name,
    required this.zweiFaktorAktiv,
    required this.passwortWechselNoetig,
    required this.sprache,
    required this.organisationen,
  });

  factory Ich.ausJson(Map<String, dynamic> j) => Ich(
    id: j['id'] as String,
    anmeldename: j['anmeldename'] as String,
    name: j['name'] as String,
    zweiFaktorAktiv: j['zweiFaktorAktiv'] == true,
    passwortWechselNoetig: j['passwortWechselNoetig'] == true,
    sprache: j['sprache'] as String?,
    organisationen: [
      for (final o in (j['organisationen'] as List? ?? []))
        MeineOrganisation.ausJson(o as Map<String, dynamic>),
    ],
  );

  final String id;
  final String anmeldename;
  final String name;
  final bool zweiFaktorAktiv;
  final bool passwortWechselNoetig;
  final String? sprache;
  final List<MeineOrganisation> organisationen;

  List<MeineOrganisation> get waehlbar =>
      organisationen.where((o) => o.waehlbar(zweiFaktorAktiv)).toList();
}

/// Eintrag der Einsatzliste.
class EinsatzKurz {
  EinsatzKurz({
    required this.id,
    required this.typname,
    required this.typfarbe,
    required this.kategorie,
    required this.meldung,
    required this.alarmzeit,
    required this.beendet,
    required this.teilnehmend,
    required this.aufgeboten,
    required this.teilnehmende,
  });

  factory EinsatzKurz.ausJson(Map<String, dynamic> j) => EinsatzKurz(
    id: j['id'] as String,
    typname: j['typname'] as String,
    typfarbe: j['typfarbe'] as String,
    kategorie: j['kategorie'] as String,
    meldung: j['meldung'] as String,
    alarmzeit: DateTime.parse(j['alarmzeit'] as String),
    beendet: j['beendet'] == null
        ? null
        : DateTime.parse(j['beendet'] as String),
    teilnehmend: j['teilnehmend'] == true,
    aufgeboten: j['aufgeboten'] == true,
    teilnehmende:
        (j['teilnehmende'] as num?)?.toInt() ??
        int.tryParse('${j['teilnehmende']}') ??
        0,
  );

  final String id;
  final String typname;
  final String typfarbe;
  final String kategorie;
  final String meldung;
  final DateTime alarmzeit;
  final DateTime? beendet;
  final bool teilnehmend;
  final bool aufgeboten;
  final int teilnehmende;

  bool get laufend => beendet == null;
}

/// Zugriff auf die neue API eines Servers. Erneuert das Zugriffstoken selbst, wenn es abläuft oder der Server 401 meldet.
class NeueApi {
  NeueApi(
    String basis, {
    http.Client? client,
    this.tokens,
    this.gespeichert,
    this.nachladen,
    this.sprache,
    this.appVersion,
    this.geraetLesen,
    this.geraetMerken,
    DateTime Function()? uhr,
  }) : basis = Uri.parse(basis.endsWith('/') ? basis : '$basis/'),
       _client = client ?? http.Client(),
       _uhr = uhr ?? DateTime.now;

  /// Adresse des Servers, z. B. https://swiftwater.example.ch/
  final Uri basis;
  final http.Client _client;
  final DateTime Function() _uhr;

  /// Aktuelle Tokens; null = abgemeldet.
  Tokens? tokens;

  /// Wird nach jeder Anmeldung und Erneuerung aufgerufen (Ablage im sicheren Speicher); null nach der Abmeldung.
  final void Function(Tokens?)? gespeichert;

  /// Vor einer Erneuerung: neuere Tokens derselben Sitzung aus dem sicheren Speicher (ein anderer Teil der App,
  /// z. B. der Hintergrunddienst, hat vielleicht schon erneuert; das alte Erneuerungstoken gälte sonst als gestohlen).
  final Future<Tokens?> Function()? nachladen;

  /// Sprache der Oberfläche (Accept-Language); null = Deutsch.
  final String Function()? sprache;

  /// Version der App (Header X-App-Version, VE-05).
  final String? appVersion;

  /// Kennung dieses Geräts für einen Anmeldenamen aus einer früheren Anmeldung (sicherer Speicher). Der Server
  /// nimmt ein bekanntes Gerät von den Sperren nach Fehlversuchen anderer aus.
  final Future<String?> Function(String anmeldename)? geraetLesen;

  /// Legt die Kennung ab, die der Server nach der Anmeldung von einem neuen Gerät vergibt. Sie bleibt beim
  /// Abmelden erhalten.
  final Future<void> Function(String anmeldename, String kennung)? geraetMerken;

  Future<void>? _erneuerung;

  /// Anmeldename des laufenden Anmeldevorgangs (für die Kennung nach dem zweiten Schritt).
  String? _anmeldename;

  Uri _url(String pfad) =>
      basis.resolve(pfad.startsWith('/') ? pfad.substring(1) : pfad);

  /// Erster Schritt der Anmeldung (KO-01): Tokens oder Vorgang für den Zwei-Faktor-Code.
  Future<Anmeldung> anmelden(
    String anmeldename,
    String passwort, {
    String? geraet,
    String? appVersion,
  }) async {
    _anmeldename = anmeldename;
    final j = await senden('POST', 'api/konto/anmelden', {
      'anmeldename': anmeldename,
      'passwort': passwort,
      'geraeteart': 'App',
      'geraet': geraet,
      'appVersion': appVersion,
      'geraetekennung': await _kennung(anmeldename),
    }, ohneToken: true) as Map<String, dynamic>;
    final t = j['token'];
    if (t is Map<String, dynamic>) {
      _setzen(Tokens.ausJson(t));
      await _kennungMerken(t);
    }
    return Anmeldung(
      tokens: tokens,
      zweiFaktorVorgang: j['zweiFaktorVorgang'] as String?,
    );
  }

  /// Zweiter Schritt (KO-14): sechsstelliger Code oder Wiederherstellungscode.
  Future<Tokens> zweiFaktor(String vorgang, String code) async {
    final j = await senden('POST', 'api/konto/anmelden/zwei-faktor', {
      'vorgang': vorgang,
      'code': code.replaceAll(' ', ''),
    }, ohneToken: true);
    final t = Tokens.ausJson(j as Map<String, dynamic>);
    _setzen(t);
    await _kennungMerken(j);
    return t;
  }

  Future<String?> _kennung(String anmeldename) async {
    try {
      return await geraetLesen?.call(anmeldename);
    } catch (_) {
      // Ohne Kennung gilt das Gerät als neu; die Anmeldung geht trotzdem.
      return null;
    }
  }

  Future<void> _kennungMerken(Map<String, dynamic> token) async {
    final kennung = token['geraetekennung'];
    final name = _anmeldename;
    if (kennung is! String || kennung.isEmpty || name == null) return;
    try {
      await geraetMerken?.call(name, kennung);
    } catch (_) {
      // Die Anmeldung ist gelungen; ohne Ablage vergibt der Server beim nächsten Mal eine neue Kennung.
    }
  }

  /// Sitzung auf dem Server beenden und Tokens verwerfen; Fehler beim Server zählen nicht.
  Future<void> abmelden() async {
    if (tokens != null) {
      try {
        await senden('POST', 'api/konto/abmelden', null);
      } on ApiFehler {
        // Die Sitzung gilt lokal trotzdem als beendet.
      }
    }
    _setzen(null);
  }

  Future<Ich> ich() async => Ich.ausJson(
    await senden('GET', 'api/konto/ich', null) as Map<String, dynamic>,
  );

  /// Name einer Organisation ohne Anmeldung (für den Einladungslink, Issue #179); null, wenn unbekannt.
  Future<String?> organisationsname(String mandant) async {
    final j = await senden(
      'GET',
      'api/t/${Uri.encodeComponent(mandant)}/info',
      null,
      ohneToken: true,
    );
    final n = j is Map ? j['name'] : null;
    return n is String && n.trim().isNotEmpty ? n.trim() : null;
  }

  /// Einsätze einer Organisation (EI-01): laufende und kürzlich beendete.
  Future<List<EinsatzKurz>> einsaetze(String mandant) async {
    final j = await senden(
      'GET',
      'api/t/${Uri.encodeComponent(mandant)}/einsaetze',
      null,
    ) as List;
    return [for (final e in j) EinsatzKurz.ausJson(e as Map<String, dynamic>)];
  }

  void _setzen(Tokens? t) {
    tokens = t;
    gespeichert?.call(t);
  }

  Future<void> _erneuern() {
    return _erneuerung ??= () async {
      try {
        final t = tokens;
        if (t == null) {
          throw ApiFehler(401, 'anmeldung.noetig');
        }
        final n = await nachladen?.call();
        if (n != null &&
            n.erneuerung != t.erneuerung &&
            n.gueltigBis.isAfter(_uhr().add(const Duration(seconds: 30)))) {
          tokens = n;
          return;
        }
        try {
          final j = await senden('POST', 'api/konto/erneuern', {
            'erneuerungstoken': t.erneuerung,
          }, ohneToken: true);
          _setzen(Tokens.ausJson(j as Map<String, dynamic>));
        } on ApiFehler catch (f) {
          if (f.status == 400 || f.status == 401) {
            _setzen(null);
          }
          rethrow;
        }
      } finally {
        _erneuerung = null;
      }
    }();
  }

  /// Anfrage an die API; Antwort als JSON (null bei 204). Wirft [ApiFehler].
  Future<dynamic> senden(
    String methode,
    String pfad,
    Object? body, {
    bool ohneToken = false,
    bool wiederholt = false,
    ({List<int> daten, String typ})? roh,
  }) async {
    if (!ohneToken) {
      final t = tokens;
      if (t == null) {
        throw ApiFehler(401, 'anmeldung.noetig');
      }
      // Eine halbe Minute Reserve, damit das Token unterwegs nicht abläuft.
      if (!wiederholt &&
          t.gueltigBis.isBefore(_uhr().add(const Duration(seconds: 30)))) {
        await _erneuern();
      }
    }
    final anfrage = http.Request(methode, _url(pfad))
      ..headers['Accept'] = 'application/json'
      ..headers['Accept-Language'] = sprache?.call() ?? 'de';
    if (appVersion != null) {
      anfrage.headers['X-App-Version'] = appVersion!;
    }
    if (!ohneToken && tokens != null) {
      anfrage.headers['Authorization'] = 'Bearer ${tokens!.zugriff}';
    }
    if (roh != null) {
      anfrage.headers['Content-Type'] = roh.typ;
      anfrage.bodyBytes = roh.daten;
    } else if (body != null) {
      anfrage.headers['Content-Type'] = 'application/json';
      anfrage.body = jsonEncode(body);
    }
    final http.Response antwort;
    try {
      antwort = await http.Response.fromStream(
        await _client.send(anfrage).timeout(Duration(seconds: roh != null ? 60 : 30)),
      );
    } on ApiFehler {
      rethrow;
    } catch (_) {
      throw ApiFehler(0, 'allgemein.offline');
    }
    if (antwort.statusCode == 401 && !ohneToken && !wiederholt) {
      await _erneuern();
      return senden(methode, pfad, body, wiederholt: true, roh: roh);
    }
    if (antwort.statusCode >= 400) {
      throw _fehler(antwort);
    }
    if (antwort.statusCode == 204 || antwort.body.isEmpty) {
      return null;
    }
    return jsonDecode(utf8.decode(antwort.bodyBytes));
  }

  /// Datei laden (Bild, Audio, Dokument): Inhalt und Content-Type. Wirft [ApiFehler].
  Future<({List<int> daten, String typ})> laden(
    String pfad, {
    bool wiederholt = false,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final t = tokens;
    if (t == null) {
      throw ApiFehler(401, 'anmeldung.noetig');
    }
    if (!wiederholt &&
        t.gueltigBis.isBefore(_uhr().add(const Duration(seconds: 30)))) {
      await _erneuern();
    }
    final anfrage = http.Request('GET', _url(pfad))
      ..headers['Accept-Language'] = sprache?.call() ?? 'de'
      ..headers['Authorization'] = 'Bearer ${tokens!.zugriff}';
    if (appVersion != null) {
      anfrage.headers['X-App-Version'] = appVersion!;
    }
    final http.Response antwort;
    try {
      antwort = await http.Response.fromStream(
        await _client.send(anfrage).timeout(timeout),
      );
    } catch (_) {
      throw ApiFehler(0, 'allgemein.offline');
    }
    if (antwort.statusCode == 401 && !wiederholt) {
      await _erneuern();
      return laden(pfad, wiederholt: true, timeout: timeout);
    }
    if (antwort.statusCode >= 400) {
      throw _fehler(antwort);
    }
    return (
      daten: antwort.bodyBytes,
      typ: antwort.headers['content-type'] ?? '',
    );
  }

  static final _code = RegExp(r'^[a-z_]+\.[a-z_]+$');

  ApiFehler _fehler(http.Response r) {
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map<String, dynamic>) {
        final code = j['code'];
        if (code is String && _code.hasMatch(code)) {
          return ApiFehler(r.statusCode, code, j['title'] as String?, j['rang'] is String ? j['rang'] as String : null, Ausbildungsmangel.ausJson(j));
        }
      }
    } on FormatException {
      // Keine ProblemDetails (z. B. Fehlerseite eines Proxys).
    }
    return ApiFehler(r.statusCode, 'allgemein.unerwartet');
  }
}
