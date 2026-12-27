// Reiter «Pegel» im Fenster «Hochwasser» (SWRescue/SwiftwaterRescue#248, Gegenstück zu pegelpunkte-teil.ts der Web-App): eigene
// Pegelpunkte setzen, ablesen und überwachen. Setzen und Ablesen gehen auch ohne Netz.
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;

import '../i18n.dart';
import 'ctx.dart';
import 'hochwasser_bausteine.dart';
import 'hochwasser_regeln.dart';
import 'photos.dart';
import 'rueckzug.dart';
import 'stellen.dart';
import 'stellen_regeln.dart';
import 'store.dart';
import 'util.dart';

const _schritte = [-10, -5, 5, 10, 20];

class PegelpunkteTeil extends StatefulWidget {
  const PegelpunkteTeil({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<PegelpunkteTeil> createState() => _PegelpunkteTeilState();
}

class _PegelpunkteTeilState extends State<PegelpunkteTeil> {
  IncStore get s => widget.s;
  MapCtl get map => widget.map;
  bool _busy = false;

  String _name(Object? konto) => konto == null ? '' : js(s.participants.where((p) => ji(p['user_id']) == kennung(konto)).firstOrNull?['name']);
  String _zeit(Object? t) => zeitText(zeitS(t), s.now);

  Future<bool> _tun(String route, J body, String ok) async {
    setState(() => _busy = true);
    final gut = await s.hwAct(route, body, ok);
    if (mounted) setState(() => _busy = false);
    return gut;
  }

  Future<void> _setzen(Pegelentwurf e) async {
    final p = await map.pickPoint('Tippe auf den Pegelpunkt. Der Stand jetzt gilt als 0.');
    if (p != null &&
        await s.hwAct('incident/hw/pegelpunkt', {
          'anfrage': {'id': e.neu, 'breite': p.latitude, 'laenge': p.longitude, 'standortId': null, 'angaben': e.angaben},
        }, 'Pegelpunkt gesetzt, der Stand jetzt ist 0.')) {
      s.hwWahl.pegel = null;
    }
    map.openPanel('hw');
  }

  Widget _zahl(String titel, TextEditingController t, String schluessel, int von, int bis) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
          key: Key(schluessel),
          controller: t,
          keyboardType: TextInputType.number,
          maxLength: 4,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
              labelText: trn(titel), counterText: '', errorText: Pegelentwurf.gueltig(t, von, bis) ? null : trn(erlaubtText(von, bis)), border: const OutlineInputBorder())));

  Widget _formular(Pegelentwurf e) {
    final wer = [for (final p in s.participants) if (p['left_at'] == null && p['mode'] != 'declined' || ji(p['user_id']) == e.zustaendig) p];
    final ok = e.name.text.trim().isNotEmpty && e.bereit && !_busy;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      HwTitel(e.id == null ? 'Neuer Pegelpunkt' : 'Pegelpunkt ändern'),
      TextField(
          key: const Key('pegel-name'), controller: e.name, maxLength: 80, onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: trn('Name, z. B. Holzbrücke'), border: const OutlineInputBorder())),
      _zahl('Warnen ab (cm)', e.schwelle, 'pegel-schwelle', 1, 2000),
      _zahl('Warnen ab (cm pro Stunde)', e.anstieg, 'pegel-anstieg', 1, 2000),
      const Mut('Beides ist freiwillig. Wird ein Wert erreicht, erhalten alle im Einsatz eine Warnung. Einen Rückzugsalarm löst immer die Einsatzleitung aus.', size: 12),
      _zahl('Ablesen alle (Minuten)', e.intervall, 'pegel-intervall', 5, 720),
      const SizedBox(height: 12),
      DropdownButtonFormField<int>(
          initialValue: wer.any((p) => ji(p['user_id']) == e.zustaendig) ? e.zustaendig : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: trn('Erinnerung an'), border: const OutlineInputBorder()),
          items: [for (final p in wer) DropdownMenuItem(value: ji(p['user_id']), child: Text(js(p['name'])))],
          onChanged: (v) => setState(() => e.zustaendig = v)),
      HwTasten([
        if (e.id == null)
          HwTaste('Stelle antippen', key: const Key('pegel-setzen'), ok ? () => _setzen(e) : null, primaer: true)
        else
          HwTaste('Speichern', key: const Key('pegel-aendern-speichern'), ok
              ? () async {
                  if (await _tun('incident/hw/pegelpunkt/aendern', {'punkt': e.id, 'anfrage': e.angaben}, 'Gespeichert')) s.hwWahl.pegel = null;
                }
              : null, primaer: true),
        HwTaste('Abbrechen', () => setState(() => s.hwWahl.pegel = null)),
      ]),
    ]);
  }

  /// Ablesen: Der letzte Stand steht schon im Feld, meist genügen die Schritte
  Widget _ablesen(J p) {
    final w = s.hwWahl, cm = w.cm ?? 0;
    void setze(int v) => setState(() => w.cm = v.clamp(-2000, 2000));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Mut('Stand in cm gegenüber der ersten Ablesung', size: 12),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton.outlined(tooltip: trn('1 cm weniger'), iconSize: 30, padding: const EdgeInsets.all(12), onPressed: () => setze(cm - 1), icon: const Icon(Icons.remove)),
        SizedBox(width: 120, child: Text('${vorzeichen(cm)} cm', key: const Key('pegel-wert'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold))),
        IconButton.outlined(tooltip: trn('1 cm mehr'), iconSize: 30, padding: const EdgeInsets.all(12), onPressed: () => setze(cm + 1), icon: const Icon(Icons.add)),
      ]),
      Wrap(alignment: WrapAlignment.center, spacing: 6, children: [
        for (final x in _schritte) ActionChip(key: Key('pegel-schritt-$x'), label: Text(vorzeichen(x)), onPressed: () => setze(cm + x)),
      ]),
      HwTasten([
        HwTaste('Speichern', key: const Key('pegel-speichern'), _busy
            ? null
            : () async {
                final id = w.ablesung ??= neueKennung();
                if (await _tun('incident/hw/ablesung', {'punkt': p['id'], 'anfrage': {'id': id, 'zentimeter': cm}}, 'Ablesung gespeichert.')) w.lesenEnde();
              }, primaer: true),
        HwTaste('Abbrechen', () => setState(w.lesenEnde)),
      ]),
    ]);
  }

  Widget _punkt(J p) {
    final w = s.hwWahl, stand = pegelstand(p, s.now), auf = w.punkt == p['id'] || p['warnung'] != null, l = jl(p['ablesungen']), id = p['id'];
    final ueber = ((s.now - (zeitS(p['faellig']) ?? s.now)) / 60).floor(), trend = jn(p['cmProStunde']), zust = _name(p['zustaendigId']), wer = _name(l.lastOrNull?['kontoId']);
    return HwZeile(key: Key('pegelpunkt-$id'), farbe: stand.farbe, onTap: () => setState(() => w.punkt = w.punkt == id ? null : js(id)), children: [
      HwKopf('${js(p['kuerzel'])} · ${js(p['name'])}', '${vorzeichen(jn(p['zentimeter']))} cm ${pegelPfeil(p)}'.trim(), farbe: stand.farbe),
      if (ueber > 0) Text(['⏰ ${tr('Ablesen fällig seit $ueber min')}', if (zust.isNotEmpty) zust].join(' · ')),
      Mut([
        tr('abgelesen ${_zeit(p['zeit'])}'),
        if (wer.isNotEmpty) wer,
        tr(trend == null
            ? 'noch kein Verlauf'
            : trend == 0
                ? 'gleichbleibend'
                : (trend > 0 ? 'steigt rund ${trend.round()} cm/h' : 'sinkt rund ${-trend.round()} cm/h')),
      ].join(' · '), size: 12),
      if (p['warnung'] != null)
        Text('⚠ ${tr(p['warnung'] == 'schwelle' ? 'Schwelle erreicht' : 'Wasser steigt rasch')}', key: Key('pegel-warnung-$id'), style: const TextStyle(fontWeight: FontWeight.bold)),
      if (auf) ...[
        if (l.length > 1)
          Semantics(
              label: trn('Verlauf von ${js(p['name'])}'),
              child: SizedBox(height: 90, child: CustomPaint(key: Key('pegel-verlauf-$id'), painter: _Verlauf(l, jn(p['schwelleCm']), Theme.of(context).colorScheme, _zeit)))),
        if (w.lesen == id)
          _ablesen(p)
        else ...[
          if (s.hwOffen)
            HwTasten([
              HwTaste('Ablesen', key: Key('pegel-ablesen-$id'), () => setState(() => w
                ..punkt = js(id)
                ..lesen = js(id)
                ..ablesung = null
                ..cm = jn(p['zentimeter'])?.round()), primaer: true, breit: !s.phOn),
              if (s.phOn) HwTaste('📷 ${tr('Foto')}', () => phCapture(map.ctx, s)),
            ]),
          if (p['warnung'] != null) ?rzAusWarnung(s, map, 'pegel'),
          Wrap(spacing: 8, children: [
            smallBtn('Auf der Karte', () => hwZeigen(map, [?punktVon(p)])),
            if (s.hwOffen && jb(p['aenderbar'])) ...[
              smallBtn('Bearbeiten', key: Key('pegel-aendern-$id'), () => setState(() => w.pegel = Pegelentwurf.von(p))),
              smallBtn('Entfernen', key: Key('pegel-entfernen-$id'), _busy
                  ? null
                  : () async {
                      if (await confirmDlg(context, 'Pegelpunkt ${js(p['kuerzel'])} mit allen Ablesungen entfernen?', ok: 'Entfernen')) {
                        await _tun('incident/hw/pegelpunkt/weg', {'punkt': id}, 'Pegelpunkt entfernt.');
                      }
                    }),
            ],
          ]),
        ],
        if (l.length > 1)
          for (final a in l.reversed.take(8))
            HwPosten([_zeit(a['zeit']), if (_name(a['kontoId']) case final n when n.isNotEmpty) n].join(' · '), '${vorzeichen(jn(a['zentimeter']))} cm',
                nach: s.hwOffen && a['id'] != l.first['id'] && a['wartet'] == null && (s.canManage || kennung(a['kontoId']) == s.uid)
                    ? IconButton(
                        key: Key('ablesung-weg-${a['id']}'),
                        tooltip: trn('Ablesung von ${_zeit(a['zeit'])} entfernen'),
                        icon: const Icon(Icons.close),
                        onPressed: _busy
                            ? null
                            : () async {
                                if (await confirmDlg(context, 'Ablesung von ${_zeit(a['zeit'])} entfernen?', ok: 'Entfernen')) {
                                  await _tun('incident/hw/ablesung/weg', {'punkt': id, 'ablesung': a['id']}, 'Ablesung entfernt.');
                                }
                              })
                    : null),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (s.hwWahl.pegel case final e? when s.hwOffen) return _formular(e);
    final l = pegelfolge(s.pegelpunkte, s.now), wartet = s.pegelWartend, feste = s.pegelVorschlaege;
    return ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
      for (final p in l) _punkt(p),
      for (final x in wartet)
        HwZeile(key: const Key('pegelpunkt-wartet'), farbe: Pegelstand.gut.farbe, children: [
          Text(js(jm(x['angaben'])['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
          const Mut(hwWartetText, size: 12),
        ]),
      if (l.isEmpty && wartet.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Mut('Noch keine Pegelpunkte gesetzt.')),
      const Mut('Werte in cm gegenüber der ersten Ablesung. Amtliche Stationen stehen weiterhin unter «Messstationen».', size: 12),
      if (s.hwOffen) ...[
        if (feste.isNotEmpty) const HwTitel('Vorbereitete Pegelpunkte'),
        for (final v in feste)
          HwZeile(
              key: Key('pegel-vorschlag-${v['standortId']}'),
              farbe: Pegelstand.gut.farbe,
              onTap: _busy
                  ? null
                  : () => _tun('incident/hw/pegelpunkt', {
                        'anfrage': {
                          'id': neueKennung(), 'breite': v['breite'], 'laenge': v['laenge'], 'standortId': v['standortId'], //
                          'angaben': {'name': js(v['name']).characters.take(80).toString(), 'schwelleCm': null, 'anstiegCmProStunde': null, 'intervallMinuten': null, 'zustaendigId': null},
                        },
                      }, 'Pegelpunkt gesetzt, der Stand jetzt ist 0.'),
              children: [
                Text('+ ${js(v['name'])}', style: const TextStyle(fontWeight: FontWeight.bold)),
                if (v['distanzM'] != null) Mut('${jn(v['distanzM'])!.round()} m entfernt', size: 12),
              ]),
        HwTasten([
          HwTaste('+ Pegelpunkt setzen', key: const Key('pegel-neu'), () => setState(() => s.hwWahl.pegel = Pegelentwurf('', intervallMin: s.pegelIntervall, zustaendig: s.uid)), primaer: true, breit: true),
        ]),
      ],
    ]);
  }
}

/// Verlauf der Ablesungen mit Nulllinie und Schwelle
class _Verlauf extends CustomPainter {
  _Verlauf(this.l, this.schwelle, this.farben, this.zeit);
  final List<J> l;
  final num? schwelle;
  final ColorScheme farben;
  final String Function(Object?) zeit;

  @override
  void paint(Canvas c, Size g) {
    const rand = 8.0, unten = 18.0;
    final werte = [0, ?schwelle, for (final a in l) jn(a['zentimeter']) ?? 0], von = werte.reduce(math.min), bis = math.max(werte.reduce(math.max), von + 1);
    final t0 = zeitS(l.first['zeit']) ?? 0, dauer = math.max((zeitS(l.last['zeit']) ?? 0) - t0, 1), hoehe = g.height - unten - rand * 2, breite = g.width - rand * 2;
    double y(num cm) => rand + hoehe * (bis - cm) / (bis - von);
    void text(String t, Offset o, {bool rechts = false, Color? farbe}) {
      final p = TextPainter(text: TextSpan(text: t, style: TextStyle(fontSize: 11, color: farbe ?? farben.onSurfaceVariant)), textDirection: TextDirection.ltr)..layout();
      p.paint(c, Offset(rechts ? o.dx - p.width : o.dx, o.dy));
    }

    c.drawLine(Offset(rand, y(0)), Offset(g.width - rand, y(0)), Paint()..color = farben.outlineVariant);
    if (schwelle case final x?) {
      const rot = Color(0xFFC62828);
      for (var i = rand; i < g.width - rand; i += 10) {
        c.drawLine(Offset(i, y(x)), Offset(math.min(i + 6, g.width - rand), y(x)), Paint()..color = rot);
      }
      text(tr('Schwelle +${x.round()} cm'), Offset(rand, math.max(0, y(x) - 14)), farbe: rot);
    }
    final punkte = [for (final a in l) Offset(rand + breite * ((zeitS(a['zeit']) ?? 0) - t0) / dauer, y(jn(a['zentimeter']) ?? 0))], blau = Paint()..color = const Color(0xFF1D6FC4)..strokeWidth = 2.5;
    for (var i = 1; i < punkte.length; i++) {
      c.drawLine(punkte[i - 1], punkte[i], blau);
    }
    for (final p in punkte) {
      c.drawCircle(p, 3, blau);
    }
    text(zeit(l.first['zeit']), Offset(rand, g.height - unten + 2));
    text(zeit(l.last['zeit']), Offset(g.width - rand, g.height - unten + 2), rechts: true);
  }

  @override
  bool shouldRepaint(_Verlauf o) => o.l.length != l.length || o.l.last['id'] != l.last['id'] || o.l.last['zentimeter'] != l.last['zentimeter'] || o.schwelle != schwelle || o.farben != farben;
}
