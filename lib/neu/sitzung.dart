// Konten auf einem neuen Server (ADR 0043): Das Feld token des Kontos trägt «neu:» und JSON mit Mandant und Tokens.
// So bleiben Kontenliste, Überwachung und Push unverändert; Api.call leitet solche Konten an die Brücke weiter.
// Je Sitzung gibt es im Prozess eine NeueApi; erneuerte Tokens gehen sofort in den sicheren Speicher, und vor jeder
// Erneuerung liest die Sitzung dort nach, ob der andere Teil der App (Hintergrunddienst) schon erneuert hat.
import 'dart:convert';

import '../accounts.dart';
import '../i18n.dart';
import '../version.dart';
import 'api.dart';

const neuPrefix = 'neu:';

bool istNeu(String? token) => token != null && token.startsWith(neuPrefix);

/// Inhalt des Feldes token eines Kontos auf dem neuen Server.
class NeuToken {
  NeuToken(this.mandant, this.tokens);
  final String mandant;
  final Tokens tokens;

  static NeuToken? aus(String? token) {
    if (!istNeu(token)) return null;
    try {
      final j = jsonDecode(token!.substring(neuPrefix.length)) as Map<String, dynamic>;
      return NeuToken(j['m'] as String, Tokens.ausJson(j['t'] as Map<String, dynamic>));
    } catch (_) {
      return null;
    }
  }

  /// Kennung des Kontos aus dem Zugriffstoken (Anspruch sub), klein geschrieben; null, wenn sie nicht lesbar ist.
  String? get konto {
    try {
      final t = tokens.zugriff.split('.');
      if (t.length != 3) return null;
      final j = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(t[1])))) as Map<String, dynamic>;
      final s = j['sub'];
      return s is String && s.isNotEmpty ? s.toLowerCase() : null;
    } catch (_) {
      return null;
    }
  }

  String get text => '$neuPrefix${jsonEncode({'m': mandant, 't': tokens.alsJson()})}';
}

/// Schlüssel im sicheren Speicher für die Gerätekennung: je Server und Anmeldename eine, weil der Server sie je
/// Konto vergibt. Sie gehört nicht zum Konto in der Kontenliste und bleibt deshalb beim Abmelden und Entfernen.
String geraetSchluessel(String base, String anmeldename) {
  final b = base.endsWith('/') ? base : '$base/';
  return 'geraet:${b.toLowerCase()}|${anmeldename.trim().toLowerCase()}';
}

/// Laufende Sitzungen dieses Prozesses, je Sitzungs-ID.
class Sitzungen {
  Sitzungen._();
  static final Map<String, NeueApi> _api = {};
  static final Map<String, String> _mandant = {};

  /// NeueApi zur Sitzung eines Kontos (Server-Adresse und Feld token).
  static NeueApi? fuer(String base, String? token) {
    final n = NeuToken.aus(token);
    if (n == null) return null;
    final id = n.tokens.sitzung;
    _mandant[id] = n.mandant;
    final a = _api[id];
    if (a != null) {
      // Ein neueres Token aus dem Speicher übernehmen (z. B. nach einem Neustart des Hintergrunddienstes)
      final t = a.tokens;
      if (t == null || n.tokens.gueltigBis.isAfter(t.gueltigBis)) a.tokens = n.tokens;
      return a;
    }
    return _api[id] = neueApi(base, tokens: n.tokens, mandant: n.mandant);
  }

  static String? mandant(String sitzung) => _mandant[sitzung];

  /// NeueApi mit Ablage der Tokens im Konto (nach Sitzungs-ID).
  static NeueApi neueApi(String base, {Tokens? tokens, String? mandant}) {
    late NeueApi api;
    final sitzung = tokens?.sitzung;
    api = NeueApi(
      base,
      tokens: tokens,
      sprache: () => I18n.lang,
      appVersion: appVerHeader,
      geraetLesen: (name) => storage.read(key: geraetSchluessel(base, name)),
      geraetMerken: (name, kennung) => storage.write(key: geraetSchluessel(base, name), value: kennung),
      gespeichert: (t) {
        final m = mandant ?? (sitzung == null ? null : _mandant[sitzung]);
        if (t == null || m == null || sitzung == null) return;
        _speichern(sitzung, NeuToken(m, t).text);
      },
      nachladen: () async {
        if (sitzung == null) return null;
        for (final a in await Accounts.load()) {
          final n = NeuToken.aus(a.token);
          if (n != null && n.tokens.sitzung == sitzung) return n.tokens;
        }
        return null;
      },
    );
    return api;
  }

  static Future<void> _speichern(String sitzung, String text) async {
    final l = await Accounts.load();
    var geaendert = false;
    for (final a in l) {
      if (NeuToken.aus(a.token)?.tokens.sitzung == sitzung) {
        a.token = text;
        geaendert = true;
      }
    }
    if (geaendert) await Accounts.save(l);
  }

  /// Nach der Abmeldung vergessen.
  static void vergessen(String sitzung) {
    _api.remove(sitzung);
    _mandant.remove(sitzung);
  }
}
