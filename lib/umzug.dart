// Übergangs-App (ADR 0012): Der alte PHP-Server meldet nach der Umstellung einer Organisation in der Route
// «version» das Feld umzug = {"url": "https://neu.example.ch/", "mandant": "seeland"}. Die App zeigt dann beim
// Konto einen Hinweis und öffnet die neue Web-App. Die vollständige native Anbindung an die neue API (lib/neu/)
// folgt später; bis dahin ist die neue Web-App bzw. PWA der Weg auf den neuen Server.
import 'package:url_launcher/url_launcher.dart';

/// Ziel eines Umzugs: Adresse des neuen Servers und Kurzname der Organisation (Mandant) dort.
class Umzugsziel {
  const Umzugsziel(this.url, this.mandant);
  final Uri url;
  final String mandant;

  /// Adresse zum Öffnen: Organisationsseite der neuen Web-App (`/o/{mandant}`); ohne Anmeldung leitet sie zuerst dorthin.
  Uri get anmeldung {
    final basis = url.path.endsWith('/') ? url : url.replace(path: '${url.path}/');
    return mandant.isEmpty ? basis : basis.resolve('o/$mandant');
  }
}

/// Feld umzug aus einer Antwort lesen; nur https-Adressen (lokal auch http://localhost) werden angenommen.
Umzugsziel? umzugAus(Map<String, dynamic>? antwort) {
  final u = antwort?['umzug'];
  if (u is! Map) return null;
  final roh = u['url'];
  if (roh is! String || roh.trim().isEmpty) return null;
  final url = Uri.tryParse(roh.trim());
  if (url == null || url.host.isEmpty) return null;
  final lokal = url.host == 'localhost' || url.host == '127.0.0.1';
  if (url.scheme != 'https' && !(lokal && url.scheme == 'http')) return null;
  final m = u['mandant'];
  final mandant = m is String && RegExp(r'^[a-z0-9-]{1,40}$').hasMatch(m) ? m : '';
  return Umzugsziel(url, mandant);
}

/// Neue Web-App im Browser öffnen (dort als App installierbar, PWA).
Future<void> umzugOeffnen(Umzugsziel z) async {
  try {
    await launchUrl(z.anmeldung, mode: LaunchMode.externalApplication);
  } catch (_) {}
}
