// Fenster «Suche am See»: letzte Sichtung aus Peilungen, Suchkreis der Leitung, abgesuchte Felder, Räumung und Tauchgruppe.
// Dazu Peilungen und Suchfelder auf der Karte. Rechnung: see.dart, Zustand: store_see.dart.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../i18n.dart';
import 'ctx.dart';
import 'dienst_regeln.dart';
import 'dienst_wasser.dart';
import 'rd.dart' show durS;
import 'res.dart' show plsPick;
import 'rueckzug.dart' show rzRot;
import 'see.dart';
import 'store.dart';
import 'suchangaben.dart';
import 'suchqualitaet.dart';
import 'util.dart';
import 'wasser_regeln.dart';

const _peilFarbe = Color(0xFFFFD60A), _sichtFarbe = Color(0xFFE63946);

/// So lang ist eine Peilung ohne Schnittpunkt und ohne geschätzte Entfernung (m)
const _peilLaenge = 800.0;

/// Suchkreise am See mit der Wasserfläche und die Suchfelder darin, unter allem anderen
List<Widget> seeLayers(IncStore s) {
  final l = s.seeteile, jetzt = s.now, h = s.swFade;
  Polygon feld(Suchfeld f) {
    final st = s.feldStufe(f), an = s.feldwahl.contains(f.k);
    return Polygon(
        points: f.ecken,
        color: f.at == null
            ? const Color(0xFF8A8F98).withValues(alpha: .22)
            : st != null
                ? stufenfarbe(st).withValues(alpha: .55)
                : const Color(0xFF1E9E4A).withValues(alpha: (.6 * (1 - (jetzt - f.at!) / h)).clamp(.25, .6)),
        borderColor: Colors.white.withValues(alpha: an ? 1 : .7),
        borderStrokeWidth: an ? 3 : 1);
  }

  return [
    if (s.vis('area')) ...[
      PolygonLayer(polygons: [
        for (final p in l)
          for (final f in p.see)
            if (f.isNotEmpty) Polygon(points: f.first, holePointsList: f.length > 1 ? f.sublist(1) : null, color: accRed.withValues(alpha: .14), borderColor: accRed, borderStrokeWidth: 1),
      ]),
      PolygonLayer(polygons: [
        for (final p in l)
          if (p.radius! > 0) Polygon(points: kreisring(p.at, p.radius!), color: Colors.transparent, borderColor: accRed, borderStrokeWidth: 2, pattern: StrokePattern.dashed(segments: const [8, 6])),
      ]),
    ],
    // gewählte Felder zuletzt, damit ihr Rand ganz zu sehen ist
    if (s.vis('sw') && s.seeFelder.isNotEmpty)
      PolygonLayer(polygons: [for (final an in [false, true]) for (final f in s.seeFelder) if (s.feldwahl.contains(f.k) == an) feld(f)]),
  ];
}

/// Peilungen und die letzte Sichtung, nur solange der Einsatz läuft
List<Widget> peilungLayers(IncStore s) {
  final l = s.inc?['ended_at'] == null ? s.peilungenAn : const <Peilung>[], x = s.sichtung, p = x?.punkt;
  if (l.isEmpty) return const [];
  return [
    PolylineLayer(polylines: [
      // gelb auf dunklem Grund, damit die Linie auf Karte und Luftbild zu sehen ist
      for (final q in l)
        for (final (farbe, breite, muster) in [(Colors.black87, 6.0, const StrokePattern.solid()), (_peilFarbe, 3.0, StrokePattern.dashed(segments: const [12, 6]))])
          Polyline(points: [q.von, p ?? seeZiel(q.von, q.richtung, q.entfernung ?? _peilLaenge)], color: farbe, strokeWidth: breite, pattern: muster),
    ]),
    if (p != null) CircleLayer(circles: [CircleMarker(point: p, radius: (x!.genau ?? 0).toDouble(), useRadiusInMeter: true, color: _sichtFarbe.withValues(alpha: .12), borderColor: _sichtFarbe, borderStrokeWidth: 2)]),
    MarkerLayer(markers: [
      for (final q in l) _schild(q.von, '${q.titel} · ${tr('Peilung ${q.richtung.round()}°')}', _peilFarbe, Colors.black),
      if (p != null) ...[
        Marker(point: p, width: 16, height: 16, child: IgnorePointer(child: Container(decoration: BoxDecoration(color: _sichtFarbe, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2))))),
        _schild(p, tr('Letzte Sichtung, ± ${x!.genau} m'), _sichtFarbe, Colors.white),
      ],
    ]),
  ];
}

Marker _schild(LatLng p, String text, Color farbe, Color schrift) => Marker(
    point: p,
    width: 220,
    height: 44,
    alignment: Alignment.topCenter,
    child: IgnorePointer(
        child: Align(
            alignment: Alignment.topCenter,
            child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(color: farbe, borderRadius: BorderRadius.circular(6)),
                child: m.Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: schrift, fontSize: 12, fontWeight: FontWeight.w700))))));

/// Tippt die Leitung ein Suchfeld an, ist es gewählt; true, wenn eines getroffen ist
bool seeTippen(IncStore s, LatLng p) {
  if (!s.canManage || !s.swOn || !s.vis('sw')) return false;
  final f = s.seeFelder.where((f) => inPoly(p, f.ecken)).firstOrNull;
  if (f == null) return false;
  s.feldWaehlen(f.k);
  return true;
}

class SeePanel extends StatefulWidget {
  const SeePanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<SeePanel> createState() => _SeePanelState();
}

class _SeePanelState extends State<SeePanel> with DienstTeil {
  IncStore get s => widget.s;
  final _eigen = TextEditingController();
  Suchangaben? _suche;

  @override
  void dispose() {
    _eigen.dispose();
    super.dispose();
  }

  Widget _karte(String key, List<Widget> kinder, {Color? rand}) => Padding(
      key: Key(key),
      padding: const EdgeInsets.only(top: 10),
      child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          shape: Border(left: BorderSide(color: rand ?? Colors.transparent, width: 5)),
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 10), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: kinder))));

  Widget _kopf(String t, [String? rechts]) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(children: [
        Expanded(child: Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        if (rechts != null) m.Text(rechts, style: const TextStyle(fontWeight: FontWeight.w800)),
      ]));

  // ---------- letzte Sichtung ----------
  Widget _sichtung(bool hatLs) {
    final x = s.sichtung, l = s.peilungen;
    return _karte('see-sichtung', rand: _peilFarbe, [
      _kopf(x == null ? 'Letzte Sichtung' : 'Letzte Sichtung aus ${x.aus.length} Peilungen'),
      switch (x?.art) {
        null => const Text('Noch keine Peilung. Wer die Person zuletzt gesehen hat, zeigt mit dem Handy in die Richtung.'),
        SichtungArt.eine => const Text('Erst eine Peilung. Es braucht eine zweite von einem anderen Ort oder die geschätzte Entfernung.'),
        SichtungArt.parallel => dWarn('Die Peilungen liegen fast parallel. Es braucht eine weitere von der Seite oder die geschätzte Entfernung.'),
        SichtungArt.keinSchnitt => dWarn('Die Peilungen treffen sich nicht. Bitte nachfragen und eine davon weglassen.'),
        final art => m.Text([tr('Genauigkeit rund ${x!.genau} m'), if (art == SichtungArt.geschaetzt) tr('mit geschätzter Entfernung')].join(' · '), key: const Key('see-genau')),
      },
      for (final p in l)
        CheckboxListTile(
            key: Key('peilung-${p.id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: !s.peilungenAus.contains(p.id),
            title: m.Text(p.titel, style: const TextStyle(fontSize: 15)),
            subtitle: m.Text(['${p.richtung.round()}°', if (p.entfernung != null) tr('etwa ${p.entfernung!.round()} m'), fmtHM(p.zeit)].join(' · ')),
            onChanged: (_) => s.peilungUmschalten(p.id)),
      if (s.canManage)
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (x?.punkt case final p?) FilledButton(key: const Key('see-als-ls'), onPressed: knopf(() => s.sichtungAlsLs(p)), child: const Text('Als {LS} übernehmen')),
          OutlinedButton(key: const Key('see-ls'), onPressed: () => unawaited(plsPick(widget.map.ctx, s, widget.map)), child: Text(hatLs ? '{LS} ändern' : '{LS} setzen')),
        ]),
      if (s.joined) RichtungZeigen(s: s),
    ]);
  }

  // ---------- Suchkreis ----------
  Widget _kreis(bool hatLs) {
    final r = s.seeRadius, eigen = int.tryParse(_eigen.text);
    final wind = windAnzeige(s, widget.map, 0);
    return _karte('see-kreis', rand: accRed, [
      _kopf('Suchkreis', r == null ? null : '${r.round()} m'),
      if (s.canManage) ...[
        Wrap(spacing: 6, children: [
          for (final x in seeRadien)
            ChoiceChip(key: Key('radius-$x'), label: m.Text('$x m'), selected: r == x, onSelected: busy ? null : (an) => unawaited(tun(() => s.suchradius(an ? x : null)))),
        ]),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
              child: TextField(
                  key: const Key('radius-eigen'),
                  controller: _eigen,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(5)],
                  decoration: InputDecoration(labelText: tr('Anderer Radius (m)')),
                  onChanged: (_) => setState(() {}))),
          const SizedBox(width: 8),
          OutlinedButton(
              key: const Key('radius-setzen'),
              onPressed: eigen == null || eigen < seeRadiusMin || eigen > seeRadiusMax ? null : knopf(() => s.suchradius(eigen)),
              child: const Text('Speichern')),
        ]),
        const SizedBox(height: 6),
      ],
      if (!hatLs) const Text('Noch keine {LS} gesetzt.') else if (r == null) const Text('Noch kein Radius gewählt.', key: Key('see-ohne-radius')),
      const Mut('Am See ohne Fliessgeschwindigkeit. Den Radius setzt die Leitung, er wächst nicht von selbst. Der Wind steht nur daneben, eine Drift rechnet die App nicht.'),
      if (s.seeOhneFlaeche)
        const Mut('Die Seefläche ist nicht bekannt, der Kreis reicht deshalb über das Ufer. Im Sicherungsdienst lässt sich das Wassergebiet von Hand zeichnen.'),
      if (wind != null) Align(alignment: Alignment.centerLeft, child: wind),
    ]);
  }

  // ---------- abgesuchte Felder ----------
  Widget _felder() {
    final st = felderstand(s.seeFelder), b = s.swBewertung, bewertet = b != null && s.seeFelder.any((f) => f.stufe != null), n = s.feldwahl.length;
    return _karte('see-felder', rand: const Color(0xFF1E9E4A), [
      _kopf('Abgesucht', tr('Felder ${seeFeldM.round()} × ${seeFeldM.round()} m')),
      if (st == null)
        Mut(s.zuVieleFelder ? 'Der Kreis ist zu gross für Suchfelder (höchstens $seeFelderMax).' : 'Im Kreis liegt kein Feld auf dem Wasser.')
      else ...[
        LinearProgressIndicator(value: st.prozent / 100, minHeight: 10, color: const Color(0xFF1E9E4A), semanticsLabel: tr('Abgesucht')),
        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('${st.abgesucht} von ${st.gesamt} Feldern', key: const Key('felder-stand'))),
        if (bewertet) ...[
          StufenLegende(b: b),
          for (final (i, x) in b.stufen.indexed)
            Row(children: [Expanded(child: m.Text(x.name)), m.Text('${s.seeFelder.where((f) => f.stufe == i).length}')]),
        ],
        if (s.canManage)
          if (n > 0) ...[
            const SizedBox(height: 6),
            Text('Gewählte Felder: $n', style: const TextStyle(fontWeight: FontWeight.w800)),
            SuchangabenFeld(onChanged: (a) => _suche = a),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton(key: const Key('felder-abgesucht'), onPressed: knopf(() => _melden(true)), child: const Text('Als abgesucht melden')),
              OutlinedButton(key: const Key('felder-zurueck'), onPressed: knopf(() => _melden(false)), child: const Text('Zurücksetzen')),
              TextButton(onPressed: s.feldwahlLeeren, child: const Text('Abbrechen')),
            ]),
          ] else
            const Text('Felder auf der Karte antippen, um sie von Hand zu melden.'),
        const Mut('Abgesucht gilt ein Feld durch die Spur auf dem Wasser, einen erledigten Auftrag im Wasser oder von Hand. Standorte am Ufer zählen nicht.'),
      ],
    ]);
  }

  Future<bool> _melden(bool abgesucht) async {
    await s.felderMelden(abgesucht, abgesucht ? _suche : null);
    if (s.feldwahl.isEmpty) _suche = null;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final i = s.inc, d = s.dienst, hatLs = jd(i?['lat']) != null, r = dRaeumung(d), z = d?['zahl'] is Map ? jm(d!['zahl']) : null, wasser = ji(r?['rest'] ?? z?['wasser']);
    if (i == null) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PanelHead('Suche am See', onClose: () => widget.map.openPanel(null)),
      Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 24), children: [
        if (s.offline) dWarn('Kein Netz: Der Stand kann veraltet sein. Per Funk klären.'),
        if (dErnstfall(d) case final e?)
          _karte('see-ernstfall', rand: rzRot, [
            m.Text(js(e['text']), style: const TextStyle(color: rzRot, fontSize: 17, fontWeight: FontWeight.w800)),
            m.Text('${tr('seit ${durS((s.now - (jn(e['at']) ?? s.now)).toDouble())}')} · ${fmtHM(jn(e['at']))}'),
          ]),
        _sichtung(hatLs),
        _kreis(hatLs),
        if (s.swOn && s.seeRadius != null && hatLs && s.seeteile.isNotEmpty) _felder(),
        if (dAn(d, 'raeumung'))
          _karte('see-raeumung', rand: raeumGelb, [
            _kopf(wasser == null ? raeumTitel : '${tr('Noch im Wasser')}: $wasser', r == null ? null : tr('Räumung läuft')),
            if (r == null) const Text('Sind noch Teilnehmende im Wasser? Die App löst die Räumung nicht selbst aus.'),
            dGross('see-zur-raeumung', r == null ? '${tr(raeumTitel)} …' : 'Räumung ansehen', () => widget.map.openPanel('dienst'), farbe: raeumGelb, schrift: Colors.black),
          ]),
        if (s.canManage)
          _karte('see-gruppen', [
            _kopf('Tauchgruppe'),
            const Text('Die App alarmiert sie nicht von selbst und ruft weder 144 noch 117 an.'),
            dGross('see-nachbieten', '${tr('Weitere Gruppen aufbieten')} …', () {
              final sc = Scaffold.maybeOf(context); // vor dem Schliessen des Fensters
              widget.map.openPanel(null);
              sc?.openDrawer();
            }, voll: false),
          ]),
      ])),
    ]);
  }
}
