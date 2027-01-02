// Schichten geplanter Einsätze und Übungen (nur neuer Server, nicht im Demo): «Meine Schichten» mit Posten, Treffpunkt, Aufträgen und
// veröffentlichtem Plan (bestätigen, absagen, «Ich bin da») und die Schichten einer Planung zum Anmelden und Rückmelden. Routen shift/* der
// Brücke (Form der neuen API). Einteilen und veröffentlichen kann nur die Leitung in der Web-App.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../ausgang.dart' show AusgangPrefs, AusgangSpeicher, voruebergehend;
import '../i18n.dart';
import '../neu/ausbildungsmangel.dart';
import '../monitor.dart' show schichtStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText;
import 'pois.dart' show symPic;
import 'raenge.dart';
import 'store.dart';
import 'util.dart';
import 'verfuegbarkeit.dart' show anfrageZeit;

/// «Ich bin da» gibt es ab zwei Stunden vor der Schicht bis zu ihrem Ende (wie in der Web-App)
const eintreffenVorher = Duration(hours: 2);

const _ichStand = {
  'angemeldet': 'Du bist angemeldet',
  'angefragt': 'Bitte bestätigen',
  'fest': 'Du bist fest eingeteilt',
  'warteliste': 'Du stehst auf der Warteliste',
};
const _sperren = {'ausbildung': 'Ausbildung fehlt', 'gleichzeitig': 'Schon eingeteilt', 'nur_leitung': 'Besetzt die Leitung', 'rang': 'Rang zu tief'};
const _warnungen = {
  'verfuegbarkeit': 'Du bist dann nicht verfügbar gemeldet.',
  'dienst_lang': 'Das ergibt einen langen Dienst.',
  'pause_kurz': 'Zwischen deinen Schichten bleibt wenig Pause.',
};
const _antworten = {'kann': 'Kann', 'notfalls': 'Wenn nötig', 'nein': 'Nein'};
const _seiten = {'beide': 'beide Ufer', 'links': 'linkes Ufer', 'rechts': 'rechtes Ufer', 'wasser': 'auf dem Wasser', 'alles': 'Ufer und Wasser'};
const _reihe = [Color(0xFF1D7FD1), Color(0xFFE67E00), Color(0xFF2E9E5B), Color(0xFFA64AC9), Color(0xFFD6336C), Color(0xFF00897B)];

/// Farbe des n-ten Abschnitts
Color abschnittFarbe(int i) => _reihe[i % _reihe.length];

/// «Anmelden» und «Abmelden» heissen im Wörterbuch sonst Login und Logout; für Schichten gibt es eigene Einträge «… (Schicht)».
String _schichtWort(String w) {
  final k = '$w (Schicht)', t = tr(k);
  return t == k ? w : t;
}

DateTime? _dt(Object? iso) => iso is String ? DateTime.tryParse(iso)?.toLocal() : null;
String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Zeitraum, z. B. «Sa 26.12. 08:00 – 12:00», über Mitternacht mit dem Tag des Endes
String schichtZeit(Object? von, Object? bis) {
  final v = _dt(von), b = _dt(bis);
  if (v == null) return '';
  if (b == null) return anfrageZeit(v);
  return '${anfrageZeit(v)} – ${v.year == b.year && v.month == b.month && v.day == b.day ? _hm(b) : anfrageZeit(b)}';
}

/// Darf ich mich als eingetroffen melden?
bool eintreffenMoeglich(J d, DateTime jetzt) {
  final v = _dt(d['von']), b = _dt(d['bis']);
  return d['stand'] == 'fest' && d['eingetroffen'] == null && v != null && b != null && !jetzt.isBefore(v.subtract(eintreffenVorher)) && jetzt.isBefore(b);
}

/// Belegt die Person den Posten (auch angefragt oder auf der Warteliste)?
bool schichtBelegt(Object? stand) => js(stand).isNotEmpty && stand != 'abgesagt';

/// Schliesst die Seite samt offener Dialoge, sobald ein Alarm auf der Karte steht: Nichts darf ihn verdecken.
mixin AlarmSchliesst<T extends StatefulWidget> on State<T> {
  IncStore get store;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    store.addListener(_alarm);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    store.removeListener(_alarm);
    super.dispose();
  }

  void _alarm() {
    final r = _route;
    if (store.alarm == null || !mounted || r == null || !r.isActive || r.isFirst) return;
    Navigator.of(context)
      ..popUntil((x) => identical(x, r))
      ..pop();
  }
}

/// Karte im Menü: ohne Einsatz und in einem Sekundäreinsatz; nur mit dem Modul «Planungen»
Widget? schichtenKarte(BuildContext c, IncStore s) => !s.api.neu || s.demo || !s.modul('planungen') || !s.funktion('planungen.schichtplan')
    ? null
    : MCard(title: 'Meine Schichten', buttons: [
        OutlinedButton(onPressed: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MeineSchichtenSeite(s: s))), child: const Text('🗓 Meine Schichten öffnen')),
      ], children: const [
        Mut('Posten, Treffpunkt und Aufträge deiner Schichten; bestätigen und vor Ort melden, dass du da bist.'),
      ]);

/// Letzter Stand von «Meine Schichten» (verschlüsselt), damit Treffpunkt und Aufträge auch ohne Netz da sind; aufraeumen.dart löscht ihn
String schichtenSchluessel(String konto) => 'schichten_$konto';

class SchichtenAblage {
  SchichtenAblage(this.konto, {AusgangSpeicher? speicher}) : _speicher = speicher ?? AusgangPrefs(klartextErlaubt: false);
  final String konto;
  final AusgangSpeicher _speicher;

  Future<void> merken(List<J> l, DateTime jetzt) async {
    try {
      await _speicher.schreiben(schichtenSchluessel(konto), jsonEncode({'at': jetzt.millisecondsSinceEpoch, 'data': l}));
    } catch (_) {}
  }

  /// Gemerkte Schichten, die noch nicht vorbei sind, mit der Zeit des Stands
  Future<(List<J>, DateTime)?> lesen(DateTime jetzt) async {
    try {
      final t = await _speicher.lesen(schichtenSchluessel(konto));
      if (t == null) return null;
      final j = jsonDecode(t) as Map;
      return ([for (final d in jl(j['data'])) if (_dt(d['bis'])?.isAfter(jetzt) ?? true) d], DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()));
    } catch (_) {
      return null;
    }
  }
}

/// Grosser Knopf über die ganze Breite: mit Handschuhen zu treffen
Widget _gross(String text, VoidCallback? f, {IconData? icon, Color? farbe, bool rand = false, Key? key}) {
  final kind = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
    if (icon != null) ...[Icon(icon, size: 26), const SizedBox(width: 8)],
    Flexible(child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
  ]);
  const groesse = Size.fromHeight(64);
  return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: rand
          ? OutlinedButton(key: key, onPressed: f, style: OutlinedButton.styleFrom(minimumSize: groesse), child: kind)
          : FilledButton(
              key: key,
              onPressed: f,
              style: FilledButton.styleFrom(minimumSize: groesse, backgroundColor: farbe, foregroundColor: farbe == null ? null : fgOn(farbe)),
              child: kind));
}

Widget _titel(String t) => Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));

/// Bezeichnung mit Inhalt der Leitung (wird nicht übersetzt)
class _Zeile extends StatelessWidget {
  const _Zeile(this.name, this.wert, {this.eigen = false});
  final String name, wert;

  /// Auch die Bezeichnung ist Inhalt (Posten)
  final bool eigen;
  @override
  Widget build(BuildContext context) {
    if (wert.isEmpty) return const SizedBox.shrink();
    final t = Theme.of(context), stil = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: eigen ? m.Text(name, style: stil) : Text(name, style: stil)),
          Expanded(child: m.Text(wert, style: t.textTheme.bodyMedium)),
        ]));
  }
}

class MeineSchichtenSeite extends StatefulWidget {
  const MeineSchichtenSeite({super.key, required this.s, this.ablage, this.uhr});
  final IncStore s;

  /// im Test ersetzbar
  final SchichtenAblage? ablage;
  final DateTime Function()? uhr;

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<MeineSchichtenSeite> createState() => _MeineSchichtenSeiteState();
}

class _MeineSchichtenSeiteState extends State<MeineSchichtenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  late final SchichtenAblage _ablage = widget.ablage ?? SchichtenAblage(store.acc.id);
  late final AppLifecycleListener _leben;
  List<J>? _liste;
  DateTime? _stand; // gesetzt = gemerkter Stand ohne Netz
  String? _err;
  bool _busy = false;
  int _lauf = 0;
  final _plan = <String>{};

  DateTime get _jetzt => (widget.uhr ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    MeineSchichtenSeite.offen = store;
    schichtStand.addListener(_laden);
    _leben = AppLifecycleListener(onResume: _laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(MeineSchichtenSeite.offen, store)) MeineSchichtenSeite.offen = null;
    schichtStand.removeListener(_laden);
    _leben.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = jl((await store.api.call('shift/mine'))['data']);
      if (!mounted || lauf != _lauf) return;
      setState(() => (_liste = l, _stand = null, _err = null));
      await _ablage.merken(l, _jetzt);
    } catch (e) {
      final alt = voruebergehend(e) ? await _ablage.lesen(_jetzt) : null;
      if (!mounted || lauf != _lauf) return;
      setState(() {
        if (alt != null) {
          _liste = alt.$1;
          _stand = alt.$2;
          _err = null;
        } else {
          _err = fehlerText(e);
        }
      });
    }
  }

  Future<void> _tun(String route, J d, J body, String ok) async {
    setState(() => _busy = true);
    try {
      await store.api.call(route, body: {'id': d['planungId'], 'schichtId': d['schichtId'], ...body});
      if (mounted) _melden(context, ok);
    } catch (e) {
      if (mounted) _melden(context, fehlerText(e), fehler: true);
    }
    await _laden();
    if (mounted) setState(() => _busy = false);
  }

  /// «Ich bin da»: im Funkloch vorgemerkt, es zählt der Zeitpunkt der Eingabe
  Future<void> _eintreffen(J d) async {
    setState(() => _busy = true);
    final ok = await store.act('shift/arrived', {'id': d['planungId'], 'schichtId': d['schichtId'], 'da': true}, null, true) != null, wartet = store.vorgemerkt, f = store.letzterFehler;
    if (mounted) _melden(context, ok ? 'Als eingetroffen gemeldet.' : (wartet ? 'Kein Netz: wird gesendet, sobald die Verbindung zurück ist.' : f ?? 'Unerwarteter Fehler'), fehler: !ok && !wartet);
    await _laden();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _kannNicht(J d) async {
    if (!await confirmDlg(context, 'Die Leitung erfährt, dass du diese Schicht nicht übernimmst.', title: 'Wirklich absagen?', ok: 'Kann nicht', cancel: 'Zurück', danger: true)) return;
    if (mounted) await _tun('shift/confirm', d, {'ja': false}, 'Die Leitung weiss, dass du nicht kannst.');
  }

  Widget _dienst(J d) {
    final id = js(d['schichtId']), stand = js(d['stand']), da = _dt(d['eingetroffen']);
    final abschnitte = jl(d['abschnitte']), karte = jl(d['karte']), offen = _plan.contains(id);
    final ab = {for (final a in abschnitte) js(a['id']): js(a['name'])};
    return MCard(key: ValueKey('dienst-$id'), children: [
      m.Text(schichtZeit(d['von'], d['bis']), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      m.Text(js(d['posten']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
      m.Text('${js(d['titel'])}, ${js(d['schicht'])}', style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      if (stand != 'fest' && _ichStand[stand] != null)
        Padding(padding: const EdgeInsets.only(top: 6), child: Align(alignment: Alignment.centerLeft, child: Chip2(_ichStand[stand]!, color: stand == 'angefragt' ? accOrange : null))),
      if (js(d['ausbildungFehlt']) case final t when t.isNotEmpty)
        RangHinweis('⚠ ${trMit('Dir fehlt: {0}', [t])}. ${tr('Dein Platz gilt als offen, bis die Leitung ihn bestätigt.')}', farbe: accRed),
      if (stand == 'angefragt') _gross('Bestätigen', _busy ? null : () => _tun('shift/confirm', d, {'ja': true}, 'Bestätigt.'), icon: Icons.check, farbe: okGreen, key: ValueKey('ja-$id')),
      if (eintreffenMoeglich(d, _jetzt)) _gross('Ich bin da', _busy ? null : () => _eintreffen(d), icon: Icons.place, farbe: okGreen, key: ValueKey('da-$id')),
      if (da != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text('✓ ${tr('eingetroffen')} ${_hm(da)}', style: const TextStyle(fontWeight: FontWeight.bold)))
      else
        _gross('Kann nicht', _busy ? null : () => _kannNicht(d), rand: true, key: ValueKey('nein-$id')),
      const SizedBox(height: 10),
      _Zeile('Treffpunkt', js(d['treffpunkt'])),
      _Zeile('Funk', js(d['funk'])),
      for (final a in jl(d['auftraege']))
        _Zeile('Auftrag', '${ab[js(a['abschnittId'])] == null ? '' : '${ab[js(a['abschnittId'])]}: '}${js(a['titel'])}${js(a['bemerkung']).isEmpty ? '' : ' – ${js(a['bemerkung'])}'}'),
      _Zeile('Abbruchkriterien', js(d['abbruch'])),
      _Zeile('Bemerkung', js(d['bemerkung'])),
      Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
              onPressed: () => setState(() => offen ? _plan.remove(id) : _plan.add(id)),
              icon: Icon(offen ? Icons.expand_less : Icons.map),
              label: Text(offen ? 'Einsatzplan schliessen' : 'Einsatzplan ansehen'))),
      if (offen) ...[
        if (js(d['auftrag']).isNotEmpty) ...[_titel('Auftrag und Ziel'), m.Text(js(d['auftrag']))],
        if (abschnitte.isNotEmpty || karte.isNotEmpty) ...[
          _titel('Karte'),
          SizedBox(height: 240, child: ClipRRect(borderRadius: BorderRadius.circular(8), child: PlanKarte(s: store, abschnitte: abschnitte, formen: karte, bedienbar: false))),
          _gross('Karte gross öffnen',
              () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PlanKarteSeite(s: store, titel: js(d['titel']), abschnitte: abschnitte, formen: karte))),
              icon: Icons.open_in_full, rand: true),
          for (final (i, a) in abschnitte.indexed)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(width: 14, height: 14, margin: const EdgeInsets.only(top: 3, right: 8), color: abschnittFarbe(i)),
                  Expanded(
                      child: m.Text('${js(a['name'])}: ${_laenge(jd(a['laengeMeter']))}, ${tr(_seiten[a['seite']] ?? 'beide Ufer')}${js(a['bemerkung']).isEmpty ? '' : ' – ${js(a['bemerkung'])}'}')),
                ])),
        ],
        if (jl(d['plan']).isNotEmpty) ...[
          _titel('Schichtplan'),
          for (final p in jl(d['plan'])) _Zeile(js(p['name']), (p['personen'] as List? ?? const []).isEmpty ? '–' : (p['personen'] as List).join(', '), eigen: true),
        ],
        if (jl(d['unterlagen']).isNotEmpty) ...[
          _titel('Checklisten und Dokumente'),
          for (final u in jl(d['unterlagen'])) m.Text('${u['art'] == 'dokument' ? '📄' : '☑'} ${js(u['titel'])}'),
        ],
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste, stand = _stand;
    return Scaffold(
        appBar: AppBar(title: const Text('Meine Schichten'), actions: [IconButton(onPressed: _laden, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren'))]),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (stand != null) MCard(children: [Text(tr('Keine Verbindung. Stand: {0}').replaceAll('{0}', anfrageZeit(stand)), style: const TextStyle(fontWeight: FontWeight.w600))]),
                  if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
                  if (l == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                  if (l != null && l.isEmpty) const Mut('Du bist für keine Schicht eingeteilt. Anmelden kannst du dich im Übungsplan im Menü.'),
                  for (final d in l ?? const <J>[]) _dienst(d),
                ]))));
  }
}

String _laenge(double? meter) => meter == null ? '' : (meter < 1000 ? '${meter.round()} m' : '${(meter / 1000).toStringAsFixed(1)} km');

void _melden(BuildContext c, String text, {bool fehler = false}) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(text), backgroundColor: fehler ? accRed : null));

List<LatLng> _punkte(Object? l) => [
      for (final p in (l is List ? l : const []))
        if (p is List && p.length >= 2 && jd(p[0]) != null && jd(p[1]) != null) LatLng(jd(p[0])!, jd(p[1])!),
    ];

/// Abschnitte und Zeichnungen einer Planung auf der Grundkarte
class PlanKarte extends StatelessWidget {
  const PlanKarte({super.key, required this.s, required this.abschnitte, required this.formen, this.bedienbar = true});
  final IncStore s;
  final List<J> abschnitte, formen;
  final bool bedienbar;

  @override
  Widget build(BuildContext context) {
    final linien = <Polyline>[
      for (final (i, a) in abschnitte.indexed)
        if (_punkte(a['linie']).length > 1) Polyline(points: _punkte(a['linie']), color: abschnittFarbe(i), strokeWidth: 6),
      for (final f in formen)
        if (f['form'] == 'Linie' && _punkte(f['punkte']).length > 1) Polyline(points: _punkte(f['punkte']), color: hexColor(f['farbe'], accOrange), strokeWidth: 4),
    ];
    final bereiche = <Polygon>[
      for (final f in formen)
        if (f['form'] == 'Bereich' && _punkte(f['punkte']).length > 2)
          Polygon(
              points: _punkte(f['punkte']),
              color: hexColor(f['farbe'], accOrange).withValues(alpha: .2),
              borderColor: hexColor(f['farbe'], accOrange),
              borderStrokeWidth: 3),
    ];
    Marker schild(LatLng p, String name, Color farbe) => Marker(
        point: p,
        width: 130,
        height: 26,
        child: Center(
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: farbe, borderRadius: BorderRadius.circular(6)),
                child: m.Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: fgOn(farbe))))));
    final marken = <Marker>[
      for (final (i, a) in abschnitte.indexed)
        if (_punkte(a['linie']) case final p when p.isNotEmpty) schild(p[p.length ~/ 2], js(a['name']), abschnittFarbe(i)),
      for (final f in formen)
        if (_punkte(f['punkte']) case final p when p.isNotEmpty)
          if (f['form'] == 'Linie' || f['form'] == 'Bereich')
            schild(f['form'] == 'Bereich' ? centerOf(p) : p[p.length ~/ 2], js(f['name']), hexColor(f['farbe'], accOrange))
          else ...[
            Marker(
                point: p.first,
                width: 34,
                height: 34,
                child: js(f['symbol']).isEmpty
                    ? DecoratedBox(
                        decoration: BoxDecoration(color: hexColor(f['farbe'], accOrange), shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)))
                    : symPic(s, js(f['symbol']), size: 34)),
            Marker(
                point: p.first,
                width: 130,
                height: 70,
                child: Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        color: Colors.white.withValues(alpha: .85),
                        child: m.Text(js(f['name']), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.black))))),
          ],
    ];
    final alle = [for (final a in abschnitte) ..._punkte(a['linie']), for (final f in formen) ..._punkte(f['punkte'])];
    final prov = s.prov;
    return FlutterMap(
        options: MapOptions(
            initialCenter: alle.isEmpty ? const LatLng(46.8, 8.2) : alle.first,
            initialZoom: alle.isEmpty ? 8 : 15,
            initialCameraFit: alle.toSet().length < 2 ? null : CameraFit.coordinates(coordinates: alle, padding: const EdgeInsets.all(40), maxZoom: 17),
            maxZoom: 19,
            interactionOptions: InteractionOptions(flags: bedienbar ? InteractiveFlag.all & ~InteractiveFlag.rotate : InteractiveFlag.none)),
        children: [
          TileLayer(
              urlTemplate: prov.url,
              subdomains: prov.sub.isEmpty ? const ['a', 'b', 'c'] : prov.sub,
              tileBounds: prov.bounds,
              userAgentPackageName: 'ch.swiftwaterrescue.app',
              maxNativeZoom: prov.nat,
              maxZoom: 19),
          if (bereiche.isNotEmpty) PolygonLayer(polygons: bereiche),
          if (linien.isNotEmpty) PolylineLayer(polylines: linien),
          MarkerLayer(markers: marken),
          Align(
              alignment: Alignment.bottomRight,
              child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  color: Colors.white.withValues(alpha: .7),
                  child: m.Text(prov.attrText, style: const TextStyle(fontSize: 10, color: Colors.black)))),
        ]);
  }
}

class PlanKarteSeite extends StatefulWidget {
  const PlanKarteSeite({super.key, required this.s, required this.titel, required this.abschnitte, required this.formen});
  final IncStore s;
  final String titel;
  final List<J> abschnitte, formen;
  @override
  State<PlanKarteSeite> createState() => _PlanKarteSeiteState();
}

class _PlanKarteSeiteState extends State<PlanKarteSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  @override
  Widget build(BuildContext context) =>
      Scaffold(appBar: AppBar(title: m.Text(widget.titel)), body: PlanKarte(s: store, abschnitte: widget.abschnitte, formen: widget.formen));
}

/// Schichten einer Planung: freie Plätze je Posten (ohne Namen), anmelden, wechseln, abmelden und rückmelden, wann man kann
class SchichtenSeite extends StatefulWidget {
  const SchichtenSeite({super.key, required this.s, required this.planungId, required this.titel});
  final IncStore s;
  final String planungId, titel;
  @override
  State<SchichtenSeite> createState() => _SchichtenSeiteState();
}

class _SchichtenSeiteState extends State<SchichtenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  J? _d;
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    schichtStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    schichtStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    try {
      final d = await store.api.call('shift/plan', query: {'id': widget.planungId});
      if (mounted) setState(() => (_d = d, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = fehlerText(e));
    }
  }

  Future<void> _tun(String route, J schicht, J body) async {
    setState(() => _busy = true);
    try {
      final r = await store.api.call(route, body: {'id': widget.planungId, 'schichtId': schicht['id'], ...body});
      if (r['schichten'] is List) {
        if (mounted) setState(() => (_d = r, _err = null));
      } else {
        await _laden();
      }
    } catch (e) {
      if (mounted) _melden(context, fehlerText(e), fehler: true);
      await _laden(); // z. B. war der letzte Platz schon weg
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _kannNicht(J x) async {
    if (!await confirmDlg(context, 'Die Leitung erfährt, dass du diese Schicht nicht übernimmst.', title: 'Wirklich absagen?', ok: 'Kann nicht', cancel: 'Zurück', danger: true)) return;
    if (mounted) await _tun('shift/confirm', x, {'ja': false});
  }

  Future<void> _bemerken(J x) async {
    final t = await inputDlg(context, 'Bemerkung für die Leitung', value: js(x['bemerkung']), ok: 'Speichern', laenge: 200);
    if (t != null && mounted) await _tun('shift/reply', x, {'wert': x['rueckmeldung'], 'bemerkung': t});
  }

  Widget _posten(J d, J x, J p) {
    final stand = js(x['stand']), frei = ji(p['frei']) ?? 0, dabei = schichtBelegt(stand), meiner = dabei && x['postenId'] == p['id'];
    final offen = jb(x['offen']), sperre = js(p['sperre']);
    final andere = jl(d['schichten']).any((y) => y['id'] != x['id'] && schichtBelegt(y['stand']));
    final ab = store.raenge.rang(p['mindestrangId']);
    final text = meiner
        ? (stand == 'warteliste' ? tr('Warteliste, Platz {0}').replaceAll('{0}', js(x['wartelistenplatz'])) : '${stand == 'angefragt' ? '' : '✓ '}${tr(_ichStand[stand] ?? stand)}')
        : frei > 0
            ? tr('Freie Plätze: {0}').replaceAll('{0}', '$frei')
            : tr('voll');
    final Widget? knopf;
    if (meiner) {
      knopf = !offen
          ? smallBtn('Kann nicht', _busy ? null : () => _kannNicht(x))
          : stand == 'angefragt'
              ? null
              : smallBtn(_schichtWort('Abmelden'), _busy ? null : () => _tun('shift/signup', x, {'postenId': null}));
    } else if (!jb(d['darf']) || !jb(d['selbstAnmelden']) || !offen) {
      knopf = null;
    } else if (sperre.isNotEmpty) {
      knopf = Chip2(_sperren[sperre] ?? sperre);
    } else if (jb(d['mehrereSchichten']) || !andere) {
      knopf = smallBtn(frei < 1 ? 'Warteliste' : (dabei ? 'Wechseln' : _schichtWort('Anmelden')), _busy ? null : () => _tun('shift/signup', x, {'postenId': p['id']}), primary: frei > 0);
    } else {
      knopf = null;
    }
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            m.Text(js(p['name']), style: const TextStyle(fontWeight: FontWeight.w600)),
            if (sperre == 'ausbildung' && !meiner && js(p['ausbildungFehlt']).isNotEmpty) RangHinweis('⚠ ${trMit('Dir fehlt: {0}', [js(p['ausbildungFehlt'])])}'),
            m.Text('$text${js(p['ausbildung']).isEmpty ? '' : ' · ${js(p['ausbildung'])}'}${ab == null ? '' : ' · ${rangAb(ab)}'}', style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ])),
          const SizedBox(width: 8),
          ?knopf,
        ]));
  }

  Widget _schicht(J d, J x) {
    final posten = jl(x['posten']).where((p) => p['id'] == x['postenId'] || (jb(d['selbstAnmelden']) && p['sperre'] != 'nur_leitung'));
    final antwort = js(x['rueckmeldung']), fragen = jb(d['darf']) && jb(d['rueckmelden']) && jb(x['offen']) && !schichtBelegt(x['stand']);
    return MCard(key: ValueKey('schicht-${x['id']}'), children: [
      m.Text(js(x['name']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      m.Text(schichtZeit(x['von'], x['bis'])),
      for (final w in (x['warnungen'] as List? ?? const [])) Mut('⚠ ${tr(_warnungen[w] ?? '$w')}'),
      for (final p in posten) _posten(d, x, p),
      if (fragen) ...[
        _titel('Wann kannst du?'),
        Row(children: [
          for (final a in _antworten.entries)
            Expanded(
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ChoiceChip(
                        key: ValueKey('${a.key}-${x['id']}'),
                        label: SizedBox(width: double.infinity, height: 32, child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: Text(a.value)))),
                        showCheckmark: false,
                        selected: antwort == a.key,
                        // nochmals antippen nimmt die Antwort zurück
                        onSelected: _busy ? null : (_) => _tun('shift/reply', x, antwort == a.key ? {'wert': null, 'bemerkung': null} : {'wert': a.key, 'bemerkung': x['bemerkung']})))),
        ]),
        if (antwort.isNotEmpty)
          Row(children: [
            Expanded(child: js(x['bemerkung']).isEmpty ? const Mut('Keine Bemerkung') : m.Text(js(x['bemerkung']))),
            smallBtn('Bemerkung', _busy ? null : () => _bemerken(x)),
          ]),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, l = jl(d?['schichten']);
    return Scaffold(
        appBar: AppBar(title: m.Text(widget.titel), actions: [IconButton(onPressed: _laden, icon: const Icon(Icons.refresh), tooltip: trn('Aktualisieren'))]),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (_err != null) Text(_err!, style: const TextStyle(color: accRed)),
                  if (d == null && _err == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                  if (d != null) ...[
                    if (_dt(d['schluss']) case final z?) Mut('${tr('Anmeldeschluss')} ${anfrageZeit(z)}'),
                    if (!jb(d['darf']) && l.isNotEmpty) const Mut('Hier können sich nur bestimmte Einsatzgruppen anmelden.'),
                    if (jb(d['darf']) && jb(d['rueckmelden']) && l.any((x) => jb(x['offen'])))
                      const Mut('Gib an, wann du kannst. Das ist noch keine Einteilung; bei «Kann» darf dich die Leitung aber direkt fest einteilen.'),
                    if (l.isEmpty) const Mut('Keine kommenden Schichten.'),
                    for (final x in l) _schicht(d, x),
                  ],
                ]))));
  }
}
