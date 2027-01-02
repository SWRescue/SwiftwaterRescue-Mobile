// Regeln des Funkplans (SWRescue/SwiftwaterRescue#432), ohne Oberfläche: Einstellung am Funkgerät je Kanal, Rufnamen und die Meldung,
// wenn die Einsatzleitung den Kanal am Gerät wechselt. Die App ersetzt das Funkgerät nicht, sie zeigt, was daran einzustellen ist.
// Form der Brücke: Kanal {id, name, speak, fg: {kanal, ausweich, zone, gruppe, hinweis}, nur, gw}, Rufnamen rn, Zeitpunkt stand.
// Ältere Server liefern nichts davon, dann bleibt alles wie bisher.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../i18n.dart';
import 'util.dart';

/// Einstellung am Funkgerät eines Kanals, null ohne Angaben
J? fgVon(Object? kanal) {
  final g = kanal is Map ? kanal['fg'] : null;
  return g is Map && g.values.any((x) => js(x).isNotEmpty) ? jm(g) : null;
}

/// Kanal besteht nur am Funkgerät: in der App weder Durchsagen noch Live-Konferenz noch Links für Externe
bool nurFunkgeraet(Object? kanal) => kanal is Map && jb(kanal['nur']);

/// «Kanal 3 · Ausweichkanal 5 · Zone 2 · Sprechgruppe A»; die Werte bleiben, wie die Organisation sie eingetragen hat
String geraetText(J? g, {bool kurz = false}) => [
      for (final (k, n) in [('kanal', 'Kanal'), if (!kurz) ('ausweich', 'Ausweichkanal'), ('zone', 'Zone'), if (!kurz) ('gruppe', 'Sprechgruppe')])
        if (js(g?[k]).isNotEmpty) '${tr(n)} ${js(g![k])}',
    ].join(' · ');

/// Lohnt sich die Ansicht «Funkplan»? Die Leitung setzt dort Rufnamen und Kanäle; alle anderen sehen sie erst mit Angaben.
bool hatFunkplan(J? v) {
  if (v == null || v['rn'] is! List) return false;
  return v['all_ch'] != null || jl(v['ch']).any((k) => fgVon(k) != null || nurFunkgeraet(k)) || jl(v['rn']).any((r) => js(r['q']) != 'Name');
}

// ---------- Kanalwechsel ----------

/// Art der Meldung, gleich wie im Push des Servers
const fwArt = 'funk_kanalwechsel';

/// Meldung des Geräts: je Einsatz und Kanal eine, damit App, Überwachung und Push dieselbe ersetzen. Der Push nennt den Kanal nur im Titel.
String fwTag(int inc, String kanal) => '$fwArt:$inc:${Uri.encodeComponent(kanal)}';
bool istKanalwechsel(String tag) => tag.startsWith('$fwArt:');

/// Name des Kanals aus dem Titel der Meldung («…», “…”), sonst der ganze Titel
String fwKanal(String titel) => RegExp(r'[«“]\s*(.+)\s*[»”]').firstMatch(titel)?.group(1)?.trim() ?? titel;

class Kanalwechsel {
  const Kanalwechsel(this.ch, this.name, this.alt, this.neu);
  final int ch;
  final String name, alt, neu;
  String get titel => _mit('Funkgerät: «{0}» wechselt', [name]);
  String get text => _mit('Am Funkgerät neu Kanal {0} statt Kanal {1}.', [neu, alt]);

  /// Zuerst übersetzen, dann einsetzen: Namen und Kanäle bleiben so, wie sie am Gerät stehen («Boot» wird nie «Boat»)
  static String _mit(String vorlage, List<String> werte) => tr(vorlage).replaceAllMapped(RegExp(r'\{(\d)\}'), (m) => werte[int.parse(m.group(1)!)]);
}

/// Was sich die App je Kanal merkt: Kanal, Zone, im Einsatz gewechselt
List<Object> _merkmal(J k) => [js(fgVon(k)?['kanal']), js(fgVon(k)?['zone']), jb(k['gw']) ? 1 : 0];

/// Wechsel gegenüber dem gemerkten Stand. Wie auf dem Server zählen Kanal und Zone, und nur, was die Einsatzleitung für diesen Einsatz
/// gewechselt oder zurückgesetzt hat; ein Kanal, den man neu hört, ist kein Wechsel.
List<Kanalwechsel> kanalwechsel(Map? alt, List<J> kanaele) {
  final r = <Kanalwechsel>[];
  for (final k in kanaele) {
    final a = alt?['${ji(k['id'])}'], n = _merkmal(k);
    if (a is! List || a.length < 3 || (a[0] == n[0] && a[1] == n[1]) || (a[2] != 1 && n[2] != 1)) continue;
    final mitZone = a[1] != n[1]; // die Zone steht nur dabei, wenn sie wechselt
    String text(List x) => '${js(x[0]).isEmpty ? '–' : x[0]}${mitZone && js(x[1]).isNotEmpty ? ' · Zone ${x[1]}' : ''}';
    r.add(Kanalwechsel(ji(k['id'])!, js(k['name']), text(a), text(n)));
  }
  return r;
}

String funkStandSchluessel(String acc) => 'funkgeraet_$acc';

/// Stand mit dem zuletzt gemerkten vergleichen und merken. App und Überwachung teilen sich den Merker, damit jeder Wechsel einmal
/// erscheint, auch wenn er kam, während die App geschlossen war.
Future<List<Kanalwechsel>> kanalwechselPruefen(String acc, int inc, Object? voice) async {
  if (voice is! Map || voice['rn'] is! List) return const []; // älterer Server
  final p = SharedPreferencesAsync(), key = funkStandSchluessel(acc), kanaele = jl(voice['ch']);
  Map<String, dynamic> alle = {};
  try {
    alle = jm(jsonDecode(await p.getString(key) ?? '{}'));
  } catch (_) {}
  final alt = alle['$inc'], neu = {for (final k in kanaele) '${ji(k['id'])}': _merkmal(k)};
  if (jsonEncode(alt) == jsonEncode(neu)) return const [];
  alle.remove('$inc'); // zuletzt gesehener Einsatz am Schluss, höchstens fünf
  while (alle.length > 4) {
    alle.remove(alle.keys.first);
  }
  await p.setString(key, jsonEncode({...alle, '$inc': neu}));
  return kanalwechsel(alt is Map ? alt : null, kanaele);
}
