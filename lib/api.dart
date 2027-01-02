// Zugriff auf die JSON-API eines Backends (web/api/index.php, Routen über ?r=<route>, Token im Header X-Token).
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'demo.dart';
import 'neu/ausbildungsmangel.dart';
import 'neu/bruecke.dart';
import 'neu/sitzung.dart';
import 'version.dart';
import 'i18n.dart';

/// Kennung der App im User-Agent (auch in der WebView): Die Web-App erkennt daran die App-Hülle (NATIVE in common.js).
const appUa = 'SwiftwaterRescueApp/$appVersion';

class ApiError implements Exception {
  ApiError(this.message, [this.status = 0, this.data, this.code, this.mangel]);
  final String message;
  final int status;

  /// ganze Antwort des Servers (z. B. query und servers bei 502 der Route overpass)
  final Map<String, dynamic>? data;

  /// Stabiler Fehlercode des neuen Servers, z. B. fahrt.ausbildung
  final String? code;

  /// Fehlende Ausbildungen zu [code], mit dem nötigen Rang, wenn auch er fehlt
  final Ausbildungsmangel? mangel;
  bool get unauth => status == 401;

  /// Nicht gekauft oder für die ganze Organisation ausgeschaltet
  bool get umfangFehlt => code == 'lizenz.modul_fehlt' || code == 'funktion.ausgeschaltet';
  bool get offline => status == 0;
  @override
  String toString() => message;
}

/// Adresse des Web-Ordners vereinheitlichen: https ergänzen, index.html/admin.html/api/… entfernen, mit «/» am Ende.
String normBase(String raw) {
  var s = raw.trim();
  if (s.isEmpty) return s;
  if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) s = 'https://$s';
  final u = Uri.parse(s);
  var p = u.path;
  p = p.replaceFirst(RegExp(r'(api/(index\.php)?|[^/]*\.html?)$'), '');
  if (!p.endsWith('/')) p = '$p/';
  return u.replace(path: p, query: '', fragment: '').toString().replaceAll(RegExp(r'[?#]+$'), '');
}

/// Unverschlüsselt (http) nur für die lokale Entwicklung: Sonst gingen Passwort und Tokens im Klartext über das Netz.
bool baseErlaubt(String base) {
  final u = Uri.tryParse(base);
  if (u == null || u.host.isEmpty) return false;
  if (u.scheme == 'https') return true;
  return u.scheme == 'http' && const {'localhost', '127.0.0.1', '::1', '10.0.2.2'}.contains(u.host);
}

/// Host einer Server-Adresse für die Anzeige vor der Anmeldung; null, solange die Eingabe keine Adresse ist.
String? baseHost(String base) {
  final u = Uri.tryParse(base);
  return u == null || u.host.isEmpty || !u.host.contains('.') && u.host != 'localhost' ? null : u.host;
}

/// Kurzform für die Anzeige und für den Abgleich mit dem Feld srv der Push-Nachrichten: Host plus Pfad, ohne Schema.
String hostPath(String base) {
  final u = Uri.parse(base);
  return '${u.host}${u.hasPort && u.port != 80 && u.port != 443 ? ':${u.port}' : ''}${u.path}';
}

class Api {
  Api(this.base, [this.token]);
  final String base;
  String? token;

  /// Konto auf einem neuen Server (ADR 0043), dort gibt es z. B. den Nachtrag von Standorten
  bool get neu => istNeu(token) && !isDemoBase(base);

  /// Parallele Einsätze (Issue #167): in der Einsatz-App angezeigter Einsatz, geht als X-Inc mit (0 = der Server wählt: der eigene, sonst der neuste).
  /// Nur die Einsatz-App (IncStore) setzt ihn; Überwachung und Standortdienst fragen ohne.
  int inc = 0;
  static final _client = http.Client();

  Uri uri(String route, [Map<String, String>? q]) => Uri.parse('${base}api/index.php').replace(queryParameters: {'r': route, ...?q});

  Future<Map<String, dynamic>> call(String route, {Map<String, dynamic>? body, Map<String, String>? query, Duration timeout = const Duration(seconds: 20)}) async {
    if (isDemoBase(base)) return Demo.i.call(route, body: body, query: query, inc: inc); // Demo-Modus (Issue #74): kein Netz
    // Konto auf einem neuen Server (ADR 0043): die Brücke beantwortet die Route über die neue API
    if (istNeu(token)) {
      final b = Bruecke.fuer(base, token);
      if (b == null) throw ApiError('Bitte neu anmelden', 401);
      return b.call(route, body: body, query: query, inc: inc);
    }
    // X-App-Version (Issue #175): der Server führt die Version je Gerätesitzung nach (Verwaltung → System → «Versionen»)
    final h = {'X-Token': token ?? '', 'User-Agent': appUa, 'X-App-Version': appVerHeader, 'X-Lang': I18n.lang, if (inc > 0) 'X-Inc': '$inc', if (body != null) 'Content-Type': 'application/json'};
    http.Response r;
    try {
      r = body != null
          ? await _client.post(uri(route, query), headers: h, body: jsonEncode(body)).timeout(timeout)
          : await _client.get(uri(route, query), headers: h).timeout(timeout);
    } on SocketException {
      throw ApiError('Keine Verbindung zum Server');
    } on HandshakeException {
      throw ApiError('Sichere Verbindung zum Server fehlgeschlagen');
    } on http.ClientException {
      throw ApiError('Keine Verbindung zum Server');
    } catch (e) {
      throw ApiError('Keine Verbindung zum Server (${e.runtimeType})');
    }
    dynamic j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      // Antwort ohne JSON, z. B. weil IIS den Inhalt einer 401 durch eine eigene Fehlerseite ersetzt
      throw ApiError(r.statusCode == 404 ? 'Unter dieser Adresse läuft kein Swiftwater-Rescue-Server' : r.statusCode == 401 && route == 'login' ? 'Benutzername oder Passwort falsch' : r.statusCode == 403 ? 'Keine Berechtigung' : 'Ungültige Antwort vom Server (${r.statusCode})', r.statusCode);
    }
    if (j is Map && j['error'] != null) throw ApiError('${j['error']}', r.statusCode, j is Map<String, dynamic> ? j : null);
    if (r.statusCode >= 400) throw ApiError('Fehler ${r.statusCode}', r.statusCode);
    return j is Map<String, dynamic> ? j : {'data': j};
  }

  /// Datei einer Route (photo/get, doc/get, voice/get): Inhalt und Content-Type; Fehler als [ApiError].
  /// Konten auf einem neuen Server laden über die Brücke (ADR 0043).
  Future<({List<int> daten, String typ})> datei(String route, Map<String, String> query, {Duration timeout = const Duration(seconds: 60)}) async {
    if (isDemoBase(base)) return Demo.i.datei(route, query);
    if (istNeu(token)) {
      final b = Bruecke.fuer(base, token);
      if (b == null) throw ApiError('Bitte neu anmelden', 401);
      return b.datei(route, query, inc: inc, timeout: timeout);
    }
    final http.Response r;
    try {
      r = await _client.get(uri(route, query), headers: {'X-Token': token ?? '', 'User-Agent': appUa, 'X-App-Version': appVerHeader, if (inc > 0) 'X-Inc': '$inc'}).timeout(timeout);
    } catch (_) {
      throw ApiError('Keine Verbindung zum Server');
    }
    if (r.statusCode != 200) {
      var m = 'Fehler ${r.statusCode}';
      try {
        m = '${jsonDecode(utf8.decode(r.bodyBytes))['error']}';
      } catch (_) {}
      throw ApiError(m, r.statusCode);
    }
    return (daten: r.bodyBytes, typ: r.headers['content-type'] ?? '');
  }

  /// Anmeldung mit eigener Gerätesitzung (device): meldet weder den Browser noch andere Geräte ab.
  /// otp = Code der Zwei-Faktor-Anmeldung (Issue #284); fehlt er, obwohl nötig, wirft der Server 401 mit data['otp']
  Future<String> login(String user, String pass, String device, {String? otp}) async {
    final j = await call('login', body: {'username': user, 'password': pass, 'device': device, 'platform': Platform.isIOS ? 'ios' : 'android', 'app_ver': appVerHeader, 'otp': ?otp});
    final t = j['token'];
    if (t is! String || t.isEmpty) throw ApiError('Anmeldung fehlgeschlagen');
    return token = t;
  }

  Future<void> logout() async {
    try {
      await call('logout', body: {}, timeout: const Duration(seconds: 8));
    } catch (_) {}
  }
}
