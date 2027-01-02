// Gliederung des ☰-Menüs im Einsatz (SWRescue/SwiftwaterRescue#352): eine Liste der Funktionen mit eigenem Fenster für Menü und
// Kartenknöpfe, dazu die Bausteine Gruppe und Zeile und die Wahl der nächsten Status.
import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'abloesung.dart';
import 'dienst_regeln.dart';
import 'docs.dart';
import 'flow.dart' show faSt;
import 'fuehrungsuhr.dart';
import 'material.dart';
import 'photos.dart';
import 'rueckzug_regeln.dart' show rzFehlen;
import 'stellen.dart';
import 'store.dart';
import 'tasks.dart';
import 'util.dart';

/// Platz einer Funktion im Menü: Reiter und Gruppe
enum MenuePlatz { menschen, ort, umwelt, imEinsatz, karte, nachschlagen, fuehren, suche }

/// Funktion mit eigenem Fenster. Menüzeile und Kartenknopf zeichnen beide daraus, damit Name und Zahl übereinstimmen.
class Einsatzfunktion {
  const Einsatzfunktion(this.fenster, this.name, this.bild, this.platz, {this.zahl = 0, this.dringend = true});
  final String fenster; // Seitenfenster der Karte (MapCtl.openPanel)
  final String name;
  final Widget bild;
  final MenuePlatz platz;
  final int zahl;
  final bool dringend; // rote Zahl, sonst grau

  /// Code beim Server, wenn sich die Funktion an die Karte heften lässt; null = steht immer auf der Karte
  String? get code => _codes[fenster];
}

const _codes = {
  'hw': 'hochwasser',
  'cmd': 'fuehrung',
  'see': 'see',
  'abf': 'abfangplan',
  'abl': 'abloesungen',
  'mat': 'material',
  'vx': 'funk',
  'pois': 'markierungen',
  'photos': 'fotos',
  'docs': 'dokumente',
  'hyd': 'messstationen',
  'rd': 'distanz',
};

int kraefteZahl(IncStore s) => s.participants.where((p) => p['left_at'] == null && p['mode'] != 'declined' && jb(s.modeOf(js(p['mode']))['counts'])).length;
int vermisstZahl(IncStore s) => s.rescuees.where((r) => r['rescued_at'] == null && r['removed'] != 1 && r['removed'] != true).length;

/// Funktionen, die im laufenden Einsatz da sind, in der Reihenfolge der Kartenknöpfe
List<Einsatzfunktion> einsatzfunktionen(IncStore s) => [
      Einsatzfunktion('people', 'Einsatzkräfte', const Icon(Icons.groups), MenuePlatz.menschen, zahl: kraefteZahl(s), dringend: false),
      if (s.feat('res')) Einsatzfunktion('res', 'Rettlinge', const Text('R', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)), MenuePlatz.menschen, zahl: vermisstZahl(s)),
      if (s.taskOn) Einsatzfunktion('task', 'Aufträge', const Icon(Icons.assignment_turned_in), MenuePlatz.menschen, zahl: taskMineOpen(s.tasks).length), // SWRescue/SwiftwaterRescue#117
      if (s.stellenOn) Einsatzfunktion('stellen', 'Einsatzstellen', const Icon(Icons.home_work), MenuePlatz.ort, zahl: stellenZahl(s)), // SWRescue/SwiftwaterRescue#248
      if (s.hwOn) Einsatzfunktion('hw', 'Hochwasser', const Icon(Icons.flood), MenuePlatz.umwelt, zahl: s.hwZahl),
      if (fuhrVon(s) != null) Einsatzfunktion('cmd', 'Führung', const Icon(Icons.fact_check), MenuePlatz.fuehren, zahl: fuhrPendenzen(s).length), // SWRescue/SwiftwaterRescue#213
      if (s.dienst != null) Einsatzfunktion('dienst', 'Posten', const Icon(Icons.shield), MenuePlatz.menschen, zahl: dOffen(s.dienst)), // Sicherungsdienst
      if (s.seeAn) Einsatzfunktion('see', 'Suche am See', const Icon(Icons.sailing), MenuePlatz.ort, zahl: s.peilungen.length, dringend: false),
      if (s.rzLeitung) Einsatzfunktion('rz', 'Rückzug', const Icon(Icons.logout), MenuePlatz.fuehren, zahl: s.rz == null ? 0 : rzFehlen(s.rz!)),
      if (s.abf != null) const Einsatzfunktion('abf', 'Abfangplan', Icon(Icons.timer_outlined), MenuePlatz.suche), // SWRescue/SwiftwaterRescue#212
      if (ablLeitung(s)) Einsatzfunktion('abl', 'Ablösungen', const Icon(Icons.swap_horiz), MenuePlatz.fuehren, zahl: ablOffen(s.participants)), // SWRescue/SwiftwaterRescue#216
      if (matOn(s)) const Einsatzfunktion('mat', 'Material', Icon(Icons.inventory_2), MenuePlatz.imEinsatz), // SWRescue/SwiftwaterRescue#200
      if (s.feat('msg')) Einsatzfunktion('msgs', 'Nachrichten', const Icon(Icons.chat), MenuePlatz.menschen, zahl: s.unread),
      if (s.vx.on) Einsatzfunktion('vx', 'Funk', const Icon(Icons.mic), MenuePlatz.imEinsatz, zahl: s.vx.unheard(null)),
      if (s.feat('poi') || s.places.isNotEmpty) const Einsatzfunktion('pois', 'Markierungen', Icon(Icons.place), MenuePlatz.ort),
      if (s.phOn) Einsatzfunktion('photos', 'Fotos', const Icon(Icons.photo_camera), MenuePlatz.ort, zahl: s.phNew), // Fotos (Issue #305)
      if (docBtn(s)) Einsatzfunktion('docs', 'Dokumente', const Text('📚', style: TextStyle(fontSize: 16)), MenuePlatz.nachschlagen, zahl: docAcks(s).length), // Dokumente (Issue #229)
      if (s.hyBtn) const Einsatzfunktion('hyd', 'Messstationen', Text('💧', style: TextStyle(fontSize: 16)), MenuePlatz.umwelt),
      if (s.feat('rd')) const Einsatzfunktion('rd', 'Flussdistanz', Icon(Icons.straighten), MenuePlatz.karte),
    ];

/// Ohne Fliessgeschwindigkeit gibt es weder Suchgebiet noch Abfangplan; das Menü zeigt es rot, bis sie jemand setzt.
/// Kommt sie aus den Messstationen, lässt sie sich nicht eingeben.
bool fliessFehlt(IncStore s) => s.feat('area') && jb(s.st?['can_flow']) && !s.amSee && s.inc != null && s.inc!['flow_ms'] == null && !faSt(s);

/// Rote Zahl an den Reitern: Summe der roten Zahlen ihrer Zeilen
({int lage, int werkzeuge, int leitung}) reiterZahlen(IncStore s) {
  final f = einsatzfunktionen(s).where((x) => x.dringend).toList(), fehlt = fliessFehlt(s) ? 1 : 0;
  int summe(Set<MenuePlatz> p) => f.where((x) => p.contains(x.platz)).fold(0, (n, x) => n + x.zahl);
  return (
    lage: summe({MenuePlatz.menschen, MenuePlatz.ort, MenuePlatz.umwelt}) + s.mtInc.length,
    werkzeuge: summe({MenuePlatz.imEinsatz, MenuePlatz.karte, MenuePlatz.nachschlagen}) + fehlt,
    leitung: summe({MenuePlatz.fuehren, MenuePlatz.suche}) + fehlt, // steht dort unter «Jetzt zu tun»
  );
}

/// Übungselemente, die noch niemand freigegeben hat (rote Zahl am Reiter «Übung»)
int uebungOffen(IncStore s) => jl(s.st?['ex_injects']).where((j) => j['released'] == null || j['released'] == 0).length;

/// Summe der roten Zahlen an den sichtbaren Reitern, für den ☰-Knopf. Die fehlende Fliessgeschwindigkeit steht in zweien, zählt aber einmal.
int menueZahl(IncStore s) {
  final z = reiterZahlen(s);
  return z.lage + z.werkzeuge + (s.canManage ? z.leitung - (fliessFehlt(s) ? 1 : 0) : 0) + uebungOffen(s);
}

/// Status, die nach dem jetzigen am wahrscheinlichsten folgen; Codes der eingebauten Status (sys)
const _naechste = {
  'travel': ['site', 'base'],
  'base': ['travel', 'site'],
  'site': ['water', 'task'],
  'task': ['water', 'site'],
  'water': ['task'],
  'pause': ['site', 'task'],
  'relieved': ['site', 'travel'],
};

String _art(J? d) => js(d?['sys']).isNotEmpty ? js(d?['sys']) : js(d?['code']);

/// Zwei Status mit einem Tippen, alle übrigen unter «Andere». Fehlt einer der vorgesehenen, rücken die ersten der Liste nach.
/// `ausWasser` ist «Vor Ort», wenn man im Wasser ist; ein automatisch gesetzter Status lässt sich unter «Andere» bestätigen.
({J? ausWasser, List<J> direkt, List<J> andere}) statuswahl(J? jetzt, List<J> waehlbar, {bool automatisch = false}) {
  final aus = _art(jetzt) == 'water' ? waehlbar.where((x) => _art(x) == 'site').firstOrNull : null;
  final frei = waehlbar.where((x) => x['code'] != jetzt?['code'] && !identical(x, aus)).toList();
  final vor = [for (final c in _naechste[_art(jetzt)] ?? const <String>[]) ?frei.where((x) => _art(x) == c).firstOrNull];
  final direkt = [...vor, ...frei.where((x) => !vor.contains(x))].take(aus == null ? 2 : 1).toList();
  return (
    ausWasser: aus,
    direkt: direkt,
    andere: waehlbar.where((x) => !direkt.contains(x) && !identical(x, aus) && (x['code'] != jetzt?['code'] || automatisch)).toList(),
  );
}

/// Gruppe von Zeilen mit sichtbarem Titel; ohne Zeilen fehlt sie
class MGruppe extends StatelessWidget {
  const MGruppe(this.titel, this.zeilen, {super.key});
  final String titel;
  final List<Widget> zeilen;
  @override
  Widget build(BuildContext context) {
    if (zeilen.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 2),
          child: Semantics(header: true, child: Text(titel, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant)))),
      Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (n, z) in zeilen.indexed) ...[if (n > 0) const Divider(height: 1), z],
          ])),
    ]);
  }
}

/// Zeile des Menüs: Bild, Name, Stand, Zahl. Mit [inhalt] klappt sie auf, sonst öffnet sie über [tippen] etwas.
class MZeile extends StatelessWidget {
  const MZeile(this.name, this.bild, {super.key, this.tippen, this.inhalt, this.offen = false, this.stand = '', this.zahl = 0, this.dringend = true, this.farbe});
  final String name;
  final Widget bild;
  final VoidCallback? tippen;
  final List<Widget>? inhalt;
  final bool offen;
  final String stand;
  final int zahl;
  final bool dringend;
  final Color? farbe;
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), blass = t.colorScheme.onSurfaceVariant;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(
          button: true,
          expanded: inhalt == null ? null : offen,
          child: InkWell(
              onTap: tippen,
              child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(children: [
                        SizedBox(width: 26, child: Center(child: IconTheme.merge(data: IconThemeData(size: 20, color: farbe ?? blass), child: bild))),
                        const SizedBox(width: 10),
                        Expanded(child: Text(name, style: TextStyle(color: tippen == null ? t.disabledColor : farbe, fontWeight: farbe == null ? null : FontWeight.w600))),
                        if (stand.isNotEmpty) ConstrainedBox(constraints: const BoxConstraints(maxWidth: 130), child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(stand, textAlign: TextAlign.end, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: blass)))),
                        if (zahl > 0) Padding(padding: const EdgeInsets.only(left: 8), child: MZahl(zahl, dringend: dringend)),
                        if (farbe == null) Icon(inhalt == null ? Icons.chevron_right : (offen ? Icons.expand_less : Icons.expand_more), size: 20, color: blass),
                      ]))))),
      if (inhalt != null && offen) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: inhalt!)),
    ]);
  }
}

class MZahl extends StatelessWidget {
  const MZahl(this.n, {super.key, this.dringend = true, this.farbe, this.rand = false});
  final int n;
  final bool dringend, rand;
  final Color? farbe;
  @override
  Widget build(BuildContext context) => Container(
      constraints: const BoxConstraints(minWidth: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
          color: farbe ?? (dringend ? const Color(0xFFCF3818) : const Color(0xFF546E7A)), borderRadius: BorderRadius.circular(10), border: rand ? Border.all(color: Colors.white, width: 1.5) : null),
      child: Text(n > 99 ? '99+' : '$n', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)));
}
