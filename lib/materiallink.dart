// Adresse hinter QR-Code und NFC-Tag des Materials: `<server>/o/<organisation>/material/q/<kennung>` (Einzelstück, Set) bzw.
// `…/material/ort/<kennung>` (Standort, Fahrzeug, Fach). Der Browser übergibt sie der App im Link
// `swiftwaterrescue://material?adresse=<Adresse>`. Tag und Link sind nicht vertrauenswürdig: Sie öffnen nur eine Ansicht, und die App
// fragt nur Server an, für die es ein Konto gibt.
import 'accounts.dart';
import 'api.dart';
import 'neu/sitzung.dart';

enum MatZiel { stueck, ort }

class MaterialLink {
  const MaterialLink(this.base, this.organisation, this.ziel, this.kennung);

  /// Server-Adresse mit «/» am Ende, wie im Konto
  final String base;
  final String organisation, kennung;
  final MatZiel ziel;

  String get adresse => '${base}o/${Uri.encodeComponent(organisation)}/material/${ziel == MatZiel.ort ? 'ort' : 'q'}/${Uri.encodeComponent(kennung)}';

  /// Gleicher Server und gleiche Organisation?
  bool gehoertZu(String server, String? org) => _gleich(base, server) && org != null && org.toLowerCase() == organisation.toLowerCase();

  @override
  bool operator ==(Object other) => other is MaterialLink && other.adresse == adresse;
  @override
  int get hashCode => adresse.hashCode;
  @override
  String toString() => adresse;
}

final _kennung = RegExp(r'^[A-Za-z0-9_-]{1,64}$'), _org = RegExp(r'^[A-Za-z0-9-]{1,64}$');

/// Adresse lesen; null, wenn sie nicht zu Material führt. Unverschlüsselt gilt nur für die lokale Entwicklung.
MaterialLink? materialLinkAus(String? roh) {
  final s = (roh ?? '').trim();
  if (s.isEmpty || s.length > 1000 || s.contains(RegExp(r'\s'))) return null;
  final u = Uri.tryParse(s);
  if (u == null || u.userInfo.isNotEmpty) return null;
  final List<String> t;
  try {
    t = List.of(u.pathSegments);
  } on FormatException {
    return null;
  }
  if (t.isNotEmpty && t.last.isEmpty) t.removeLast();
  final n = t.length;
  if (n < 5 || t[n - 5] != 'o' || t[n - 3] != 'material' || !const {'q', 'ort'}.contains(t[n - 2])) return null;
  if (!_org.hasMatch(t[n - 4]) || !_kennung.hasMatch(t[n - 1])) return null;
  final base = '${u.scheme}://${u.host.contains(':') ? '[${u.host}]' : u.host}${u.hasPort ? ':${u.port}' : ''}/${t.take(n - 5).map((x) => '${Uri.encodeComponent(x)}/').join()}';
  if (!baseErlaubt(base)) return null;
  return MaterialLink(base, t[n - 4], t[n - 2] == 'ort' ? MatZiel.ort : MatZiel.stueck, t[n - 1]);
}

/// Link aus dem Browser (`swiftwaterrescue://material?adresse=…`) oder direkt die Adresse eines Tags
MaterialLink? materialLinkAusApp(String? roh) {
  final u = Uri.tryParse((roh ?? '').trim());
  if (u == null || u.scheme != 'swiftwaterrescue') return materialLinkAus(roh);
  if (u.host != 'material') return null;
  try {
    return materialLinkAus(u.queryParameters['adresse']);
  } on FormatException {
    return null;
  }
}

bool _gleich(String a, String b) {
  String n(String x) {
    final u = Uri.tryParse(normBase(x));
    return u == null ? x : '${u.scheme}://${u.host}:${u.port}${u.path}'.toLowerCase();
  }

  try {
    return n(a) == n(b);
  } on FormatException {
    return false;
  }
}

/// Konten, die zu einem Link passen: angemeldete dieser Organisation, sonst abgemeldete am selben Server. Beim Abmelden verschwindet mit
/// dem Schlüssel auch die Organisation; ob sie stimmt, zeigt sich dann erst nach der Anmeldung.
({List<Account> angemeldet, List<Account> abgemeldet}) kontenZu(MaterialLink l, List<Account> alle) {
  final an = <Account>[], ab = <Account>[];
  for (final a in alle) {
    if (!_gleich(l.base, a.base)) continue;
    final org = NeuToken.aus(a.token)?.mandant;
    if (!a.loggedOut) {
      if (l.gehoertZu(a.base, org)) an.add(a);
    } else if (org == null || l.gehoertZu(a.base, org)) {
      ab.add(a);
    }
  }
  return (angemeldet: an, abgemeldet: ab);
}
