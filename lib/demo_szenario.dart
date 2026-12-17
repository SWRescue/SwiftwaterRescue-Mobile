// Demo-Szenarien (Issue #135): JSON-Dateien in assets/demo/, die Web-App und native App gemeinsam lesen. ablaufplan berechnet daraus
// den Ablauf in Sekunden nach dem Alarm: wann jeder Schritt fällig ist (auch Schritte, die auf eine Ankunft oder einen anderen Schritt
// warten) und wo jede Person wann ist. Gleiche Rechnung wie web/src/app/features/demo/szenario.ts; **Änderungen in beiden Dateien nachführen.**
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Daten eines Szenarios wie in der Datei
typedef SzDaten = Map<String, dynamic>;

/// Tempo in m/s: zu Fuss, im Laufschritt, schwimmend, Boot, Auto in der Stadt und über Land
const tempo = {'fuss': 1.4, 'lauf': 3.0, 'schwimm': 1.2, 'boot': 3.0, 'stadt': 8.0, 'auto': 12.0};

/// Ab diesem Tempo gilt ein Abschnitt als Fahrt (Status «Unterwegs», Abbremsen vor dem Ziel)
const fahrtAbMs = 4.0;

/// Vorgabe der nativen App (wie bisher: Nadelwehr bis Reusszopf)
const standardSzenario = 'luzern-nadelwehr';

double _dist(List<double> a, List<double> b) {
  const r = 6371000.0;
  double rad(double x) => x * math.pi / 180;
  final x = rad(b[0] - a[0]), y = rad(b[1] - a[1]);
  final h = math.pow(math.sin(x / 2), 2) + math.cos(rad(a[0])) * math.cos(rad(b[0])) * math.pow(math.sin(y / 2), 2);
  return 2 * r * math.asin(math.sqrt(h));
}

List<double> _pt(dynamic p) => [(p[0] as num).toDouble(), (p[1] as num).toDouble()];

/// Punkt eines Wegs: Zeit (s nach dem Alarm), Lage und ob der Abschnitt bis hierher eine Fahrt ist
class Routenpunkt {
  Routenpunkt(this.t, this.p, this.fahrt);
  final double t;
  final List<double> p;
  final bool fahrt;
}

class PlanSchritt {
  PlanSchritt(this.i, this.t, this.s);
  final int i; // Stelle im Ablauf
  final double t;
  final SzDaten s;
}

class Plan {
  Plan(this.schritte, this.routen, this.dauer);
  final List<PlanSchritt> schritte;
  final Map<String, List<Routenpunkt>> routen;
  final double dauer; // letzter Schritt ohne «ende» in Sekunden
}

/// Ein Szenario aus seiner Datei
class Szenario {
  Szenario(this.d);
  final SzDaten d;
  String get id => '${d['id']}';
  String get name => '${d['name']}';
  String get sprache => '${d['sprache'] ?? 'de'}';
  String get beschreibung => '${d['beschreibung'] ?? ''}';
  String get meldung => '${d['meldung'] ?? ''}';
  bool get uebung => d['typ'] == 'uebung';
  /// Ausserhalb der Schweiz und Liechtensteins: swisstopo deckt den Ort nicht ab (OSM-Karte, WGS84)
  bool get ausland => !['CH', 'LI'].contains(d['land']);
  List<double> get pls => _pt(d['pls']);
  List<SzDaten> get personen => (d['personen'] as List).cast<SzDaten>();
  List<SzDaten> get ablauf => (d['ablauf'] as List).cast<SzDaten>();
  Map<String, dynamic> get wege => (d['wege'] as Map?)?.cast<String, dynamic>() ?? {};
  Plan? _plan;
  Plan get plan => _plan ??= ablaufplan(this);
}

/// Alle Szenarien (beim Start der App aus assets/demo geladen, in Tests aus den Dateien)
List<Szenario> szenarien = [];

Szenario? szenarioVon(String? id) =>
    szenarien.where((s) => s.id == id).firstOrNull ?? szenarien.where((s) => s.id == standardSzenario).firstOrNull ?? szenarien.firstOrNull;

/// Vorschlag nach der Sprache der Oberfläche: erstes Szenario in dieser Sprache, sonst die Vorgabe
String vorschlag(String sprache) => szenarien.where((s) => s.sprache == sprache && sprache != 'de').firstOrNull?.id ?? standardSzenario;

/// Szenarien aus den Assets laden (einmal beim Start der App)
Future<void> szenarienLaden() async {
  try {
    final m = await AssetManifest.loadFromAssetBundle(rootBundle);
    final l = <Szenario>[];
    for (final a in m.listAssets().where((a) => a.startsWith('assets/demo/') && a.endsWith('.json'))) {
      l.add(Szenario(jsonDecode(await rootBundle.loadString(a)) as SzDaten));
    }
    l.sort((a, b) => a.name.compareTo(b.name));
    szenarien = l;
  } catch (_) {
    // ohne Szenarien startet das Demo ohne Daten
  }
}

/// Lage auf einem Weg zur Zeit t (linear zwischen den Punkten)
List<double> lageAuf(List<Routenpunkt> r, num t) {
  if (t <= r.first.t) return [...r.first.p];
  for (var j = 1; j < r.length; j++) {
    if (t <= r[j].t) {
      final a = r[j - 1], b = r[j], f = (t - a.t) / math.max(1e-9, b.t - a.t);
      return [a.p[0] + (b.p[0] - a.p[0]) * f, a.p[1] + (b.p[1] - a.p[1]) * f];
    }
  }
  return [...r.last.p];
}

/// Noch eine Fahrt vor sich (Status «Unterwegs»)
bool faehrtNoch(List<Routenpunkt> r, num t) => r.any((x) => x.fahrt && x.t > t);

/// Ende der letzten Fahrt (Ankunft für den Status), sonst Beginn des Wegs
double fahrtEnde(List<Routenpunkt> r) => r.lastWhere((x) => x.fahrt, orElse: () => r.first).t;

List<List<double>> _punkte(Szenario sz, SzDaten a) {
  final p = (a['weg'] != null ? sz.wege[a['weg']] : a['punkte']) as List? ?? const [];
  final l = p.map(_pt).toList();
  return a['umgekehrt'] == true ? l.reversed.toList() : l;
}

/// Hängt Abschnitte an einen Weg an (Fahrten bremsen auf den letzten 12 Sekunden Fahrstrecke ab)
void _anhaengen(Szenario sz, List<Routenpunkt> r, List abschnitte) {
  for (final a in abschnitte.cast<SzDaten>()) {
    final von = r.last;
    if (a['warten_bis'] != null) {
      r.add(Routenpunkt(math.max(von.t, (a['warten_bis'] as num).toDouble()), [...von.p], false));
      continue;
    }
    final pts = _punkte(sz, a), kum = <double>[];
    var l = 0.0;
    var vor = von.p;
    for (final q in pts) {
      l += _dist(vor, q);
      kum.add(l);
      vor = q;
    }
    if (a['bis'] != null) {
      final dauer = math.max(0.0, (a['bis'] as num) - von.t);
      for (var j = 0; j < pts.length; j++) {
        r.add(Routenpunkt(von.t + (l > 0 ? dauer * kum[j] / l : dauer), pts[j], a['fahrt'] == true));
      }
      continue;
    }
    final ms = tempo[a['tempo'] ?? 'fuss'] ?? tempo['fuss']!, fahrt = ms >= fahrtAbMs;
    // Bremsen: die letzten (12 × Tempo) Meter mit Tempo / 2.5
    final bremsAb = fahrt ? math.max(0.0, l - 12 * ms) : l;
    double zeit(double d) => d <= bremsAb ? d / ms : bremsAb / ms + (d - bremsAb) / (ms / 2.5);
    var d0 = 0.0;
    var p0 = von.p;
    for (var j = 0; j < pts.length; j++) {
      final d1 = kum[j], q = pts[j];
      if (fahrt && d0 < bremsAb && d1 > bremsAb) {
        final f = (bremsAb - d0) / (d1 - d0);
        r.add(Routenpunkt(von.t + zeit(bremsAb), [p0[0] + (q[0] - p0[0]) * f, p0[1] + (q[1] - p0[1]) * f], fahrt));
      }
      r.add(Routenpunkt(von.t + zeit(d1), q, fahrt));
      d0 = d1;
      p0 = q;
    }
  }
}

/// Ablaufplan: Schritte in der Reihenfolge ihrer Fälligkeit, dazu die Wege aller Personen mit Zeiten. Ein Schritt mit «wenn» wartet
/// auf die Ankunft der genannten Personen und auf die genannten Schritte («spaetestens» begrenzt das Warten).
Plan ablaufplan(Szenario sz) {
  final routen = <String, List<Routenpunkt>>{}, erledigt = <String, double>{}, schritte = <PlanSchritt>[];
  final ablauf = sz.ablauf, offen = [for (var i = 0; i < ablauf.length; i++) i];
  double ankunft(String p) => routen[p]?.last.t ?? double.infinity;
  double faellig(SzDaten s) {
    var t = (s['t'] as num).toDouble();
    final w = (s['wenn'] as Map?) ?? const {};
    for (final p in (w['angekommen'] as List? ?? const [])) {
      t = math.max(t, ankunft('$p'));
    }
    for (final n in (w['nach'] as List? ?? const [])) {
      t = math.max(t, erledigt['$n'] ?? double.infinity);
    }
    if (s['spaetestens'] != null) t = math.min(t, math.max((s['t'] as num).toDouble(), (s['spaetestens'] as num).toDouble()));
    return t;
  }

  while (offen.isNotEmpty) {
    var beste = -1;
    var bestT = double.infinity;
    for (var k = 0; k < offen.length; k++) {
      final t = faellig(ablauf[offen[k]]);
      if (t < bestT) {
        bestT = t;
        beste = k;
      }
    }
    if (beste < 0) break;
    final i = offen.removeAt(beste), s = ablauf[i];
    schritte.add(PlanSchritt(i, bestT, s));
    if (s['id'] != null) erledigt['${s['id']}'] = bestT;
    final p = s['p'] as String?;
    if (p == null) continue;
    if (s['art'] == 'annahme' && !routen.containsKey(p)) {
      final weg = (s['weg'] as List?) ?? const [];
      final start = s['start'] != null
          ? _pt(s['start'])
          : weg.isNotEmpty
          ? (_punkte(sz, weg.first as SzDaten).firstOrNull ?? sz.pls)
          : sz.pls;
      final r = [Routenpunkt(bestT, start, false)];
      _anhaengen(sz, r, weg);
      routen[p] = r;
    } else if (s['art'] == 'gehe' && routen.containsKey(p)) {
      final alt = routen[p]!, jetzt = lageAuf(alt, bestT), r = alt.where((x) => x.t <= bestT).toList();
      if (r.last.t < bestT) r.add(Routenpunkt(bestT, jetzt, false));
      if (s['ueber'] != null) {
        final ziel = _pt(s['ueber']), k = alt.indexWhere((x) => x.t > bestT && _dist(x.p, ziel) < 5);
        if (k >= 0) r.addAll(alt.sublist(alt.indexWhere((x) => x.t > bestT), k + 1));
      }
      _anhaengen(sz, r, (s['weg'] as List?) ?? const []);
      routen[p] = r;
    }
  }
  final dauer = schritte.where((x) => x.s['art'] != 'ende').fold(0.0, (a, x) => math.max(a, x.t));
  return Plan(schritte, routen, dauer);
}
