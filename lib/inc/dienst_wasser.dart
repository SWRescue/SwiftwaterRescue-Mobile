// Sicherungsdienst am Wasser, Teile des Fensters «Posten»: Wind und Messung, laufende Zählung, Räumung «Teilnehmende ans Ufer»,
// Richtung zeigen und Einstellungen der Leitung. Zustand: store_dienst.dart und store_see.dart, Regeln: wasser_regeln.dart.
// Ausgeschaltetes erscheint nirgends. Die Räumung löst nur die Leitung aus und beendet nur sie; die App räumt nie von selbst.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../i18n.dart';
import 'ctx.dart';
import 'dienst_regeln.dart';
import 'heading.dart';
import 'rueckzug.dart';
import 'store.dart';
import 'util.dart';
import 'wasser_regeln.dart';

/// Gemeinsames der Teile: eine Aktion nach der anderen, grosse Knöpfe, Titel und Warnung
mixin DienstTeil<T extends StatefulWidget> on State<T> {
  bool busy = false;

  Future<bool> tun(Future<bool> Function() f) async {
    if (busy) return false;
    setState(() => busy = true);
    try {
      return await f();
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  VoidCallback? knopf(Future<bool> Function() f) => busy ? null : () => unawaited(tun(f));
}

Widget dTitel(String t, {Color? farbe}) =>
    Padding(padding: const EdgeInsets.only(top: 18, bottom: 4), child: Text(t, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: farbe)));
Widget dWarn(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('⚠ ${tr(t)}', style: const TextStyle(color: accRed, fontWeight: FontWeight.w700)));

Widget dGross(String key, String text, VoidCallback? f, {bool voll = true, Color? farbe, Color? schrift}) {
  const g = Size.fromHeight(56);
  return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: voll
          ? FilledButton(key: Key(key), style: FilledButton.styleFrom(minimumSize: g, backgroundColor: farbe, foregroundColor: schrift), onPressed: f, child: Text(text, textAlign: TextAlign.center))
          : OutlinedButton(key: Key(key), style: OutlinedButton.styleFrom(minimumSize: g), onPressed: f, child: Text(text, textAlign: TextAlign.center)));
}

/// Eine Zahl mit − und + zum Antippen, auch mit Handschuhen
class _Zaehler extends StatelessWidget {
  const _Zaehler({required this.art, required this.text, this.zusatz, required this.n, required this.gesperrt, required this.los, this.schrift});
  final String art, text;
  final String? zusatz;
  final int n;
  final bool gesperrt;
  final void Function(int) los;
  final Color? schrift;

  @override
  Widget build(BuildContext context) {
    final st = TextStyle(color: schrift);
    Widget taste(String k, IconData icon, int d, bool zu) => IconButton.filledTonal(
        key: Key('zahl-$k-$art'), tooltip: '${tr(text)} ${d > 0 ? '+1' : '−1'}', constraints: const BoxConstraints(minWidth: 52, minHeight: 52), onPressed: zu ? null : () => los(d), icon: Icon(icon));
    return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(text, style: st.copyWith(fontWeight: FontWeight.w600)),
            if (zusatz != null) Text(zusatz!, style: st.copyWith(fontSize: 13)),
          ])),
          taste('minus', Icons.remove, -1, gesperrt || n < 1),
          SizedBox(width: 44, child: m.Text('$n', textAlign: TextAlign.center, style: st.copyWith(fontSize: 20, fontWeight: FontWeight.w800))),
          taste('plus', Icons.add, 1, gesperrt),
        ]));
  }
}

J? _posten(J d, Object? id) => id == null ? null : jl(d['posten']).where((p) => p['id'] == id).firstOrNull;

// ---------- Räumung ----------

class RaeumungTeil extends StatefulWidget {
  const RaeumungTeil({super.key, required this.s, required this.map, this.hinweis = false});
  final IncStore s;
  final MapCtl map;

  /// Im Ernstfall fragt die App die Leitung; auslösen tut sie nie selbst
  final bool hinweis;
  @override
  State<RaeumungTeil> createState() => _RaeumungTeilState();
}

class _RaeumungTeilState extends State<RaeumungTeil> with DienstTeil {
  IncStore get s => widget.s;

  Future<bool> _ausloesen(J d) async {
    final grund = TextEditingController();
    var fehlt = false;
    StateSetter? neu;
    final ok = await formDlg(
        context,
        raeumTitel,
        (c, setzen) {
          neu = setzen;
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(dSee(d)
                  ? 'Alle Boote erhalten den Auftrag «Zone räumen» mit der nächsten Ausstiegsstelle.'
                  : 'Der Start lässt niemanden mehr ins Wasser, die Posten nehmen auf, was flussabwärts kommt.'),
              if (dAn(d, 'betrieb')) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Der Betrieb wird dabei gesperrt.', style: TextStyle(fontWeight: FontWeight.w800))),
              TextField(key: const Key('raeumung-grund'), controller: grund, autofocus: true, maxLength: 200, decoration: InputDecoration(labelText: tr('Grund'), errorText: fehlt && grund.text.trim().isEmpty ? tr('Bitte einen Grund angeben.') : null), onChanged: (_) => setzen(() {})),
            ]);
        },
        ok: 'Teilnehmende ans Ufer holen',
        valid: () {
          if (grund.text.trim().isNotEmpty) return true;
          neu?.call(() => fehlt = true);
          return false;
        });
    return ok && await s.raeumungStart(grund.text);
  }

  /// Ist noch jemand im Wasser oder eine Zone offen, fragt die App nach
  Future<bool> _beenden(J d, J r) async {
    final rest = ji(r['rest']) ?? 0, offen = nichtLeer(d), unklar = rest != 0 || offen > 0;
    if (unklar &&
        !await confirmDlg(context, [if (rest != 0) '${tr('Noch im Wasser')}: $rest.', if (offen > 0) tr('$offen Zonen sind nicht leer gemeldet.')].join('\n'),
            title: 'Trotzdem beenden?', ok: 'Räumung beenden', danger: true)) {
      return false;
    }
    return s.raeumungEnde(trotzdem: unklar);
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst, r = dRaeumung(d);
    if (d == null) return const SizedBox.shrink();
    final lead = jb(d['lead']);
    if (r == null) {
      if (!lead || !dAn(d, 'raeumung')) return const SizedBox.shrink();
      return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (widget.hinweis) const Mut('Müssen die Teilnehmenden aus dem Wasser? Die App räumt nie von selbst.'),
            dGross('raeumung-oeffnen', '${tr(raeumTitel)} …', knopf(() => _ausloesen(d)), farbe: raeumGelb, schrift: Colors.black),
          ]));
    }
    const schwarz = TextStyle(color: Colors.black);
    const fett = TextStyle(color: Colors.black, fontWeight: FontWeight.w800, fontSize: 17);
    final p = meineRaeumung(d), mein = _posten(d, s.dienstMe?['posten']), boot = mein?['boot'] is Map ? jm(mein!['boot']) : null, posten = jl(r['posten']), rest = ji(r['rest']);
    final auf = s.eigeneZahl('aufgenommen'), weg = s.eigeneZahl('abgegeben'), frei = freiePlaetze(boot, auf, weg);
    String oben(J x) => [for (final o in (x['oben'] as List? ?? const [])) '$o'].join(', ');
    final rand = OutlinedButton.styleFrom(foregroundColor: Colors.black, side: const BorderSide(color: Colors.black));
    return Container(
        key: const Key('raeumung'),
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: raeumGelb, borderRadius: BorderRadius.circular(10)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text(raeumTitel, style: TextStyle(color: Colors.black, fontWeight: FontWeight.w900, fontSize: 20)),
          if (rest != null)
            Text.rich(
                key: const Key('raeumung-rest'),
                TextSpan(children: [
                  const TextSpan(text: 'Noch im Wasser'),
                  TextSpan(text: '  $rest', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: rest == 0 ? Colors.black : const Color(0xFFB3261E))),
                ]),
                style: schwarz),
          m.Text('${tr('Ausgelöst ${fmtHM(jn(r['at']))} durch')} ${js(r['von'])}${js(r['grund']).isEmpty ? '' : ' · ${js(r['grund'])}'}', style: schwarz),
          if (p != null) ...[
            const SizedBox(height: 10),
            const Text('Dein Auftrag', style: schwarz),
            Text(raeumAuftrag[p['auf']] ?? js(p['auf']), key: const Key('raeumung-auftrag'), style: fett),
            if (js(p['aus']).isNotEmpty)
              m.Text('${tr(dSee(d) ? 'Kürzester Weg:' : 'Nächste Stelle flussabwärts:')} ${js(p['aus'])}${p['aus_m'] == null ? '' : ', ${ji(p['aus_m'])} m'}', style: schwarz),
            if (boot != null || p['auf'] == 'aufnehmen') ...[
              for (final a in ['aufgenommen', if (boot != null) 'abgegeben'])
                _Zaehler(
                    art: a,
                    text: boot == null ? 'Hier aufgenommen' : zaehlArten[a]!.$2,
                    zusatz: a == 'aufgenommen' && frei != null ? 'noch $frei Plätze' : null,
                    n: a == 'aufgenommen' ? auf : weg,
                    gesperrt: busy,
                    schrift: Colors.black,
                    los: (n) => unawaited(tun(() => s.dienstZaehlen(a, n)))),
              if (boot != null)
                OutlinedButton(
                    key: const Key('raeumung-boot-voll'),
                    style: rand,
                    // als Nachricht an die Leitung, so steht sie auch im Log
                    onPressed: knopf(() async => await s.act('incident/message', {'text': '${mein == null ? '' : '${dPosten(mein)}: '}${tr('Boot voll, fahre ans Ufer')}', 'to': const <int>[], 'lead': 1}, 'Gemeldet') != null || s.vorgemerkt),
                    child: const Text('Boot voll, fahre ans Ufer')),
            ],
            if (oben(p).isNotEmpty) m.Text('⚠ ${tr('Oberhalb noch nicht leer:')} ${oben(p)}', key: const Key('raeumung-oben'), style: fett),
            const SizedBox(height: 6),
            if (s.meineLeer)
              Row(children: [
                const Expanded(child: Text('✓ Zone leer', style: fett)),
                OutlinedButton(key: const Key('raeumung-doch-nicht'), style: rand, onPressed: knopf(() => s.raeumungLeer(false)), child: const Text('Doch nicht leer')),
              ])
            else
              dGross('raeumung-leer', '✓ ${tr('Meine Zone ist leer')}', knopf(() => s.raeumungLeer(true)), farbe: Colors.black, schrift: raeumGelb),
          ],
          const SizedBox(height: 12),
          Text('${posten.length - nichtLeer(d)} von ${posten.length} Zonen leer', key: const Key('raeumung-zonen'), style: fett),
          for (final x in posten)
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(children: [
                  Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    m.Text('${x['leer'] == null ? '○' : '✓'} ${js(x['name'])}', style: schwarz.copyWith(fontWeight: FontWeight.w600)),
                    m.Text(
                        [
                          x['leer'] == null ? tr('noch nicht leer') : '${tr('Zone leer')} ${fmtHM(jn(x['leer']))}',
                          if (x['leer'] != null && oben(x).isNotEmpty) '⚠ ${tr('Oberhalb noch nicht leer:')} ${oben(x)}',
                        ].join(' · '),
                        style: schwarz.copyWith(fontSize: 13)),
                  ])),
                  if (lead && x['id'] != s.dienstMe?['posten'])
                    OutlinedButton(
                        key: Key('raeumung-funk-${x['id']}'),
                        style: rand,
                        onPressed: knopf(() => s.raeumungLeer(x['leer'] == null, posten: x['id'])),
                        child: Text(x['leer'] == null ? 'Per Funk leer' : 'Doch nicht leer')),
                ])),
          if (lead) ...[
            const SizedBox(height: 10),
            const Text('Müssen auch die Einsatzkräfte vom Wasser? Dafür gibt es den Rückzugsalarm. Für die Räumung werden die Boote gebraucht.', style: schwarz),
            ?rzAusWarnung(s, widget.map, 'anderer'),
            dGross('raeumung-beenden', 'Räumung beenden', knopf(() => _beenden(d, r)), farbe: Colors.black, schrift: raeumGelb),
          ],
        ]));
  }
}

// ---------- Zählung ----------

class ZaehlTeil extends StatefulWidget {
  const ZaehlTeil({super.key, required this.s});
  final IncStore s;
  @override
  State<ZaehlTeil> createState() => _ZaehlTeilState();
}

class _ZaehlTeilState extends State<ZaehlTeil> with DienstTeil {
  IncStore get s => widget.s;
  final _anzahl = TextEditingController();
  String _art = 'gestartet';

  @override
  void dispose() {
    _anzahl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst, z = d?['zahl'] is Map ? jm(d!['zahl']) : null;
    if (d == null || z == null) return const SizedBox.shrink();
    final id = s.dienstMe?['posten'], boot = _posten(d, id)?['boot'] is Map, offen = jb(z['offen']), wasser = ji(z['wasser']) ?? 0;
    // Aufgenommen und abgegeben zählt, wer ein Boot hat; ohne eigenen Posten (Leitung) alles
    final arten = [for (final a in zaehlArten.keys) if (boot || id == null || (a != 'aufgenommen' && a != 'abgegeben')) a];
    final art = arten.contains(_art) ? _art : arten.first, n = int.tryParse(_anzahl.text) ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      KeyedSubtree(key: const Key('zahl-wasser'), child: dTitel('${tr(z['was'] == 'boote' ? 'Boote auf dem See' : 'Im Wasser')}: $wasser', farbe: offen ? accRed : null)),
      m.Text(
          [
            tr('${ji(z['start'])} gestartet, ${ji(z['ziel'])} im Ziel, ${ji(z['ab'])} abgemeldet'),
            if (dSee(d) && (ji(z['bord']) ?? 0) != 0) tr('${ji(z['bord'])} in den Booten'),
          ].join(' · '),
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      if (offen) ...[
        dWarn('Die Zahl geht nicht auf.'),
        if (jb(d['lead'])) Align(alignment: Alignment.centerLeft, child: smallBtn('$wasser ist geklärt', key: const Key('zahl-klaeren'), knopf(() => s.dienstZahlKlaeren(wasser)))),
      ],
      if (jb(d['dabei']) || jb(d['lead']))
        ExpansionTile(key: const Key('zaehlen'), tilePadding: EdgeInsets.zero, title: const Text('Zählen'), children: [
          const Mut('Zähle nur, was an deinem Posten geschieht. Nur Zahlen, keine Namen und keine Startnummern.'),
          for (final a in arten)
            _Zaehler(
                art: a, text: zaehlArten[a]!.$2, zusatz: 'mein Posten: ${s.eigeneZahl(a)}', n: s.eigeneZahl(a), gesperrt: busy, los: (n) => unawaited(tun(() => s.dienstZaehlen(a, n)))),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
                flex: 3,
                child: DropdownButtonFormField<String>(
                    key: const Key('zahl-art'),
                    isExpanded: true,
                    initialValue: art,
                    decoration: InputDecoration(labelText: tr('Mehrere auf einmal')),
                    items: [for (final a in arten) DropdownMenuItem(value: a, child: Text(zaehlArten[a]!.$2, overflow: TextOverflow.ellipsis))],
                    onChanged: (v) => setState(() => _art = v ?? art))),
            const SizedBox(width: 8),
            Expanded(
                flex: 2,
                child: TextField(
                    key: const Key('zahl-anzahl'),
                    controller: _anzahl,
                    keyboardType: const TextInputType.numberWithOptions(signed: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'-?\d{0,4}'))],
                    decoration: InputDecoration(labelText: tr('Anzahl')),
                    onChanged: (_) => setState(() {}))),
          ]),
          dGross(
              'zahl-erfassen',
              'Erfassen',
              n == 0
                  ? null
                  : knopf(() async {
                      final ok = await s.dienstZaehlen(art, n);
                      if (ok && mounted) _anzahl.clear();
                      return ok;
                    }),
              voll: false),
          const SizedBox(height: 8),
        ]),
    ]);
  }
}

// ---------- Wind und Messung ----------

class WindTeil extends StatefulWidget {
  const WindTeil({super.key, required this.s});
  final IncStore s;
  @override
  State<WindTeil> createState() => _WindTeilState();
}

class _WindTeilState extends State<WindTeil> with DienstTeil {
  IncStore get s => widget.s;

  Future<bool> _messen(J d) async {
    final e = js(jm(d['wind'] ?? const {})['einheit']), see = dSee(d), k = windKuerzel(e);
    final f = {for (final a in ['mittelwind', 'boeen', 'wassertemperatur', 'sicht']) a: TextEditingController()};
    int? richtung, leuchte;
    double? wellen;
    Map<String, num> werte() => {
          for (final x in f.entries) x.key: ?ausEingabe(x.key, x.value.text, e),
          'richtung': ?richtung,
          'wellen': ?wellen,
          'leuchte': ?leuchte,
        };
    final ok = await formDlg(context, 'Messung', (c, setzen) {
      Widget feld(String a, String t) => Expanded(
          child: TextField(
              key: Key('messung-$a'),
              controller: f[a],
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]'))],
              decoration: InputDecoration(labelText: t),
              onChanged: (_) => setzen(() {})));
      Widget wahl(String titel, List<(Object, String)> l, Object? wert, void Function(Object?) setze, String key) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titel, style: const TextStyle(fontWeight: FontWeight.w600)),
            Wrap(spacing: 6, children: [
              for (final (i, (v, t)) in l.indexed) ChoiceChip(key: Key('messung-$key-$i'), label: Text(t), selected: wert == v, onSelected: (an) => setzen(() => setze(an ? v : null))),
            ]),
          ]));
      return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [feld('mittelwind', '${tr('Mittelwind')} ($k)'), const SizedBox(width: 12), feld('boeen', '${tr('Böen')} ($k)')]),
        wahl('Wind aus', [for (var i = 0; i < 8; i++) (i * 45, windrose(i * 45))], richtung, (v) => richtung = v as int?, 'richtung'),
        Row(children: [feld('wassertemperatur', tr('Wasser (°C)')), const SizedBox(width: 12), feld('sicht', '${tr('Sicht')} (m)')]),
        if (see) wahl('Wellen', [for (final (v, t) in wellenStufen) (v, t)], wellen, (v) => wellen = v as double?, 'wellen'),
        if (see && dAn(d, 'wetter')) ...[
          wahl('Sturmwarnleuchte', [for (final (i, t) in leuchteBlitz.indexed) (i, t)], leuchte, (v) => leuchte = v as int?, 'leuchte'),
          const Mut('Melde, was du siehst. Die Leuchte kann erst kurz vor den ersten Böen angehen und warnt nicht vor Blitzen.', size: 12),
        ],
        const Padding(padding: EdgeInsets.only(top: 8), child: Mut('Alles freiwillig. Ohne Netz vorgemerkt.')),
      ]);
    }, valid: () => werte().isNotEmpty);
    return ok && await s.dienstMessung(werte());
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst, w = d?['wind'] is Map ? jm(d!['wind']) : null;
    if (d == null) return const SizedBox.shrink();
    final e = js(w?['einheit']), r = jn(w?['r']), leuchte = jn(w?['leuchte']);
    Widget wert(String t, String art, num? v) {
      final ueber = dStufe(d, art) > 0;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Mut(t),
        // ein fehlender Wert gilt nie als in Ordnung
        Text(v == null ? 'kein aktueller Wert' : '${ueber ? '⚠ ' : ''}${windText(v, e)}',
            style: TextStyle(fontSize: v == null ? 14 : 20, fontWeight: FontWeight.w800, color: ueber || v == null ? accRed : null)),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (w != null) ...[
        dTitel('Wind und Wetter'),
        Wrap(key: const Key('wind'), spacing: 24, runSpacing: 8, children: [
          wert('Mittelwind', 'mittelwind', jn(w['mittel'])),
          wert('Böen', 'boeen', jn(w['boeen'])),
          if (r != null)
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Mut('Wind aus'),
              Row(mainAxisSize: MainAxisSize.min, children: [
                // der Pfeil zeigt, wohin der Wind weht
                Transform.rotate(angle: deg2rad(r.toDouble() + 180), child: const Icon(Icons.arrow_upward, size: 20)),
                const SizedBox(width: 4),
                m.Text(windrose(r), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              ]),
              if (zurStrecke[w['zur']] case final z?) Mut(z),
            ]),
        ]),
        if (w['at'] != null) Mut('Stand ${fmtHM(jn(w['at']))}'),
        if (dSee(d) && dAn(d, 'wetter'))
          Padding(
              padding: const EdgeInsets.only(top: 4),
              child: m.Text('${tr('Sturmwarnleuchte')}: ${leuchteText(leuchte)}${w['leuchte_at'] == null ? '' : ' · ${fmtHM(jn(w['leuchte_at']))}'}',
                  key: const Key('leuchte'), style: TextStyle(fontWeight: FontWeight.w700, color: (leuchte ?? 0) > 0 ? accRed : null))),
        ExpansionTile(key: const Key('windverlauf'), tilePadding: EdgeInsets.zero, title: const Text('Verlauf und Quellen'), children: _verlauf(d, w, e)),
      ],
      if (dAn(d, 'messung') && (jb(d['dabei']) || jb(d['lead']))) dGross('messung-neu', '+ ${tr('Messung')}', knopf(() => _messen(d)), voll: false),
    ]);
  }

  List<Widget> _verlauf(J d, J w, String e) {
    final mess = [...jl(d['mess'])]..sort((a, b) => (jn(b['at']) ?? 0).compareTo(jn(a['at']) ?? 0));
    final bild = windbild(d, jn(s.inc?['alarm_at']) ?? s.now - 3600, s.now), dunkel = Theme.of(context).brightness == Brightness.dark;
    return [
      if (bild == null)
        const Align(alignment: Alignment.centerLeft, child: Mut('Noch keine Windwerte.'))
      else ...[
        Wrap(spacing: 14, children: [
          for (final (t, c) in [('Mittelwind', windFarbe(false, dunkel)), ('Böen', windFarbe(true, dunkel))])
            Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 16, height: 3, color: c), const SizedBox(width: 5), Text(t, style: const TextStyle(fontSize: 13))]),
          m.Text('◆ ${tr('von Hand')}', style: const TextStyle(fontSize: 13)),
          m.Text(windKuerzel(e), style: const TextStyle(fontSize: 13)),
        ]),
        const SizedBox(height: 6),
        Semantics(
            label: tr('Verlauf und Quellen'),
            child: SizedBox(height: 160, child: CustomPaint(size: Size.infinite, painter: WindMaler(bild, dunkel, tr(dAn(d, 'betrieb') ? 'Einschränken' : 'Achtung'), tr(dAn(d, 'betrieb') ? 'Sperren' : 'Kritisch'))))),
      ],
      for (final x in mess.take(12))
        Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 52, child: m.Text(fmtHM(jn(x['at'])), style: const TextStyle(fontWeight: FontWeight.w700))),
              Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                m.Text(messungText(jm(x['w']), e)),
                m.Text(x['q'] == 'station' ? js(w['station']) : [tr('von Hand'), if (_posten(d, x['posten']) case final p?) dPosten(p)].join(' · '),
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ])),
            ])),
      if (js(w['station']).isNotEmpty) const Mut('Quelle Messstation: MeteoSchweiz. Es gilt der höhere aktuelle Wert, nach 30 Minuten gilt keiner mehr.', size: 12),
      const SizedBox(height: 8),
    ];
  }
}

Color windFarbe(bool boeen, bool dunkel) => boeen ? (dunkel ? const Color(0xFFD9861A) : const Color(0xFFC77700)) : (dunkel ? const Color(0xFF4C93E0) : const Color(0xFF1565C0));

/// Verlauf von Mittelwind und Böen: Linien der Station mit Lücken, Rauten von Hand, Grenzwerte der Böen gestrichelt
class WindMaler extends CustomPainter {
  WindMaler(this.b, this.dunkel, this.achtung, this.kritisch);
  final Windbild b;
  final bool dunkel;
  final String achtung, kritisch;

  @override
  void paint(Canvas c, Size g) {
    const links = 28.0, oben = 12.0, unten = 20.0;
    final tinte = dunkel ? Colors.white70 : Colors.black54, breit = g.width - links - 4, hoch = g.height - oben - unten;
    double x(num z) => links + breit * (z - b.von) / (b.bis - b.von);
    double y(double v) => oben + hoch * (1 - v / b.hoch);
    void text(String t, Offset p, {bool rechts = false, bool mitte = false}) {
      final m = TextPainter(text: TextSpan(text: t, style: TextStyle(color: tinte, fontSize: 11)), textDirection: TextDirection.ltr)..layout();
      m.paint(c, Offset(rechts ? p.dx - m.width : (mitte ? (p.dx - m.width / 2).clamp(0, g.width - m.width) : p.dx), p.dy));
    }

    final gitter = Paint()..color = tinte.withValues(alpha: .25);
    for (var v = 0.0; v <= b.hoch + 1e-6; v += b.schritt) {
      c.drawLine(Offset(links, y(v)), Offset(g.width - 4, y(v)), gitter);
      text(v.toStringAsFixed(0), Offset(links - 5, y(v) - 7), rechts: true);
    }
    for (var i = 0; i <= 3; i++) {
      final z = b.von + (b.bis - b.von) * i / 3;
      text(fmtHM(z), Offset(x(z), g.height - unten + 4), mitte: true);
    }
    final strich = Paint()
      ..color = accRed
      ..strokeWidth = 1.5;
    for (final r in b.grenzen) {
      for (var p = links; p < g.width - 4; p += 9) {
        c.drawLine(Offset(p, y(r.wert)), Offset(math.min(p + 5, g.width - 4), y(r.wert)), strich);
      }
      text('${r.kritisch ? kritisch : achtung} ${r.wert.toStringAsFixed(r.wert == r.wert.roundToDouble() ? 0 : 1)}', Offset(g.width - 4, y(r.wert) - 14), rechts: true);
    }
    for (final boeen in [false, true]) {
      final farbe = windFarbe(boeen, dunkel), pfad = Path();
      final linie = Paint()
        ..color = farbe
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round;
      num? vor;
      for (final p in b.punkte.where((p) => p.boeen == boeen && !p.hand)) {
        final o = Offset(x(p.zeit), y(p.wert));
        if (vor == null || p.zeit - vor > windLuecke) {
          pfad.moveTo(o.dx, o.dy);
          c.drawCircle(o, 1.5, Paint()..color = farbe); // auch ein einzelner Wert ist zu sehen
        } else {
          pfad.lineTo(o.dx, o.dy);
        }
        vor = p.zeit;
      }
      c.drawPath(pfad, linie);
      for (final p in b.punkte.where((p) => p.boeen == boeen && p.hand)) {
        final o = Offset(x(p.zeit), y(p.wert)), raute = Path()..addPolygon([o.translate(0, -6), o.translate(6, 0), o.translate(0, 6), o.translate(-6, 0)], true);
        c.drawPath(raute, Paint()..color = farbe);
        c.drawPath(
            raute,
            Paint()
              ..color = dunkel ? Colors.black : Colors.white
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
      }
    }
  }

  @override
  bool shouldRepaint(WindMaler alt) => alt.b != b || alt.dunkel != dunkel;
}

/// Wind auf der Karte: Pfeil in Windrichtung (dreht mit der Karte) und Werte. Antippen öffnet das Fenster.
Widget? windAnzeige(IncStore s, MapCtl map, double drehung) {
  final d = s.dienst, w = d?['wind'] is Map ? jm(d!['wind']) : null;
  if (w == null || !s.vis('posten')) return null;
  final r = jn(w['r']), mittel = jn(w['mittel']), boeen = jn(w['boeen']), e = js(w['einheit']);
  if (r == null && mittel == null && boeen == null) return null;
  final ueber = dStufe(d, 'mittelwind') > 0 || dStufe(d, 'boeen') > 0;
  return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
          key: const Key('windanzeige'),
          color: ueber ? const Color(0xFFC62828) : Colors.black.withValues(alpha: .72),
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
              onTap: () => map.openPanel('dienst'),
              child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (r != null) ...[Transform.rotate(angle: deg2rad(r + 180 + drehung), child: const Icon(Icons.navigation, color: Colors.white, size: 18)), const SizedBox(width: 6)],
                    Flexible(
                        child: m.Text(
                            [
                              if (r != null) '${tr('Wind aus')} ${windrose(r)}',
                              if (mittel != null) 'Ø ${windText(mittel, e)}',
                              if (boeen != null) '${tr('Böen')} ${windText(boeen, e)}',
                            ].join(' · '),
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13))),
                  ])))));
}

// ---------- Richtung zeigen ----------

/// Mit dem Handy in die Richtung zeigen, wo die Person zuletzt war. Ohne Kompass stellt man die Richtung von Hand ein.
class RichtungZeigen extends StatefulWidget {
  const RichtungZeigen({super.key, required this.s});
  final IncStore s;
  @override
  State<RichtungZeigen> createState() => _RichtungZeigenState();
}

class _RichtungZeigenState extends State<RichtungZeigen> with DienstTeil {
  IncStore get s => widget.s;
  bool _offen = false;
  double? _hand;
  int? _weit;

  void _peilen(bool an) {
    headingNoetig = an;
    headingWatch(an);
  }

  @override
  void dispose() {
    if (_offen) _peilen(false);
    super.dispose();
  }

  void _schalten(bool an) {
    setState(() {
      _offen = an;
      _hand = null;
      _weit = null;
    });
    _peilen(an);
  }

  Future<bool> _senden(LatLng p, double grad) async {
    // Genauigkeit nur zum Ort des Geräts, nicht zu einem von Hand gesetzten
    final ok = await s.peilungSenden(p, s.manualPos == null ? s.devPos?.accuracy : null, grad, _weit);
    if (ok && mounted) _schalten(false);
    return ok;
  }

  @override
  Widget build(BuildContext context) {
    if (!_offen) return dGross('richtung-zeigen', '🧭 ${tr('Richtung zeigen')}', () => _schalten(true), voll: false);
    return ValueListenableBuilder<double?>(
        valueListenable: headingN,
        builder: (context, kompass, _) {
          final gemessen = kompass ?? gpsHeading(s.devPos), roh = _hand ?? gemessen, grad = ((roh ?? 0) % 360).roundToDouble() % 360, ort = s.selfAt;
          return Column(key: const Key('richtung-form'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            dTitel('Richtung zeigen'),
            const Mut('Handy dorthin richten, wo du die Person zuletzt gesehen hast.'),
            Center(
                child: Semantics(
                    label: '${grad.round()}°',
                    child: SizedBox.square(dimension: 170, child: CustomPaint(painter: _Rose(grad, Theme.of(context).colorScheme.onSurface), child: Align(alignment: const Alignment(0, .45), child: m.Text('${grad.round()}°', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900))))))),
            if (_hand != null || gemessen == null) ...[
              const Text('Richtung von Hand einstellen'),
              Slider(key: const Key('peilung-grad'), inactiveColor: Theme.of(context).colorScheme.outline, min: 0, max: 359, divisions: 359, value: grad.clamp(0, 359), label: '${grad.round()}°', onChanged: (v) => setState(() => _hand = v)),
            ],
            const Text('Entfernung geschätzt'),
            Wrap(spacing: 6, children: [
              for (final e in const [100, 200, 300, null])
                ChoiceChip(key: Key('peilung-weit-${e ?? 'offen'}'), label: m.Text(e == null ? '?' : '$e m'), selected: _weit == e, onSelected: (_) => setState(() => _weit = e)),
            ]),
            if (ort == null) dWarn('Dein Standort fehlt. Schalte die Ortung ein.'),
            dGross('peilung-senden', 'Richtung senden', ort == null || roh == null ? null : knopf(() => _senden(ort, grad)), farbe: const Color(0xFFB3261E), schrift: Colors.white),
            const SizedBox(height: 4),
            const Mut('Zwei Richtungen ergeben die letzte Sichtung.'),
            Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => _schalten(false), child: const Text('Abbrechen'))),
          ]);
        });
  }
}

/// Kompassrose: Der Pfeil zeigt vom Handy weg, Norden dreht mit
class _Rose extends CustomPainter {
  _Rose(this.grad, this.farbe);
  final double grad;
  final Color farbe;

  @override
  void paint(Canvas c, Size g) {
    final r = g.width / 2, mitte = Offset(r, r), strich = Paint()..color = farbe..strokeWidth = 2;
    c.drawCircle(mitte, r - 2, Paint()..color = farbe..style = PaintingStyle.stroke..strokeWidth = 2);
    c.save();
    c.translate(r, r);
    c.rotate(deg2rad(-grad));
    for (var i = 0; i < 24; i++) {
      c.drawLine(Offset(0, -r + 4), Offset(0, -r + (i % 6 == 0 ? 16 : 10)), strich);
      c.rotate(deg2rad(15));
    }
    final n = TextPainter(text: TextSpan(text: 'N', style: TextStyle(color: farbe, fontSize: 18, fontWeight: FontWeight.w900)), textDirection: TextDirection.ltr)..layout();
    n.paint(c, Offset(-n.width / 2, -r + 17));
    c.restore();
    c.drawPath(Path()..addPolygon([Offset(r, r - 46), Offset(r + 13, r + 8), Offset(r, r - 2), Offset(r - 13, r + 8)], true), Paint()..color = const Color(0xFFB3261E));
  }

  @override
  bool shouldRepaint(_Rose alt) => alt.grad != grad || alt.farbe != farbe;
}

// ---------- Einstellungen der Leitung ----------

class EinstellungenTeil extends StatefulWidget {
  const EinstellungenTeil({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<EinstellungenTeil> createState() => _EinstellungenTeilState();
}

class _EinstellungenTeilState extends State<EinstellungenTeil> with DienstTeil {
  IncStore get s => widget.s;
  List<J>? _nahe;
  bool _geladen = false;

  /// Stationen um den ersten Posten mit Ort, sonst um den Start der Strecke
  Future<void> _laden(J d) async {
    if (_geladen || !dAn(d, 'wetter')) return;
    _geladen = true;
    final ort = [for (final p in jl(d['posten'])) ?llOf(p), ...jointPts(jm(d['karte'] ?? const {})['strecke'])].firstOrNull;
    if (ort == null) return;
    try {
      final l = await s.windstationen(ort);
      if (mounted) setState(() => _nahe = l);
    } catch (_) {
      _geladen = false; // beim nächsten Aufklappen nochmals
    }
  }

  Future<bool> _zeichnen() async {
    final l = await widget.map.drawArea('Tippe die Uferlinie ab, mindestens drei Punkte. Diese Fläche geht der geladenen vor.', color: gebietFarbe);
    return l != null && await s.dienstEinstellungen(gebiet: [for (final p in l) [p.latitude, p.longitude]]);
  }

  @override
  Widget build(BuildContext context) {
    final d = s.dienst;
    if (d == null || !jb(d['lead'])) return const SizedBox.shrink();
    final w = jm(d['wind'] ?? const {}), sid = js(w['sid']), gebiet = jointPts(jm(d['karte'] ?? const {})['gebiet']).isNotEmpty;
    final stationen = [
      if (sid.isNotEmpty && !(_nahe ?? const []).any((x) => x['id'] == sid)) <String, dynamic>{'id': sid, 'name': w['station'], 'd': null},
      ...?_nahe,
    ];
    return ExpansionTile(
        key: const Key('dienst-einstellungen'),
        tilePadding: EdgeInsets.zero,
        title: const Text('Funktionen und Messstation', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        onExpansionChanged: (auf) {
          if (auf) unawaited(_laden(d));
        },
        children: [
          const Mut('Ausgeschaltetes verschwindet bei allen, die Daten bleiben. Der Betrieb und die öffentliche Ansicht ändern sich nicht von selbst.'),
          for (final f in dFunktionenFuer(d))
            SwitchListTile(
                key: Key('schalter-$f'),
                contentPadding: EdgeInsets.zero,
                title: Text(dFunktionen[f]!),
                value: dAn(d, f),
                onChanged: busy ? null : (v) => unawaited(tun(() => s.dienstEinstellungen(fkt: [for (final x in dFunktionenFuer(d)) if (x == f ? v : dAn(d, x)) x])))),
          const Mut('🔒 Immer eingeschaltet: Notruf, Ernstfall, Suche im Ernstfall und die allgemeinen Pegel- und Unwetterwarnungen.'),
          if (dAn(d, 'wetter'))
            DropdownButtonFormField<String>(
                key: ValueKey('windstation-$sid-${stationen.length}'),
                isExpanded: true,
                initialValue: sid,
                decoration: InputDecoration(labelText: tr('Messstation für den Wind')),
                items: [
                  const DropdownMenuItem(value: '', child: Text('keine, nur von Hand')),
                  for (final x in stationen)
                    DropdownMenuItem(value: js(x['id']), child: m.Text('${js(x['name'])}${x['d'] == null ? '' : ' (${(jd(x['d'])! / 1000).toStringAsFixed(1)} km)'}', overflow: TextOverflow.ellipsis)),
                ],
                onChanged: busy ? null : (v) => unawaited(tun(() => s.dienstEinstellungen(station: {'id': v ?? '', 'name': js(stationen.where((x) => x['id'] == v).firstOrNull?['name'])})))),
          if (dAn(d, 'wetter') || dAn(d, 'messung'))
            DropdownButtonFormField<String>(
                key: ValueKey('windeinheit-${w['einheit']}'),
                initialValue: windEinheiten.containsKey(w['einheit']) ? js(w['einheit']) : 'kmh',
                decoration: InputDecoration(labelText: tr('Wind in')),
                items: [for (final e in windEinheiten.entries) DropdownMenuItem(value: e.key, child: m.Text(e.value))],
                onChanged: busy ? null : (v) => unawaited(tun(() => s.dienstEinstellungen(einheit: v)))),
          if (dSee(d)) ...[
            const SizedBox(height: 10),
            Row(children: [const Text('Wassergebiet', style: TextStyle(fontWeight: FontWeight.w700)), const SizedBox(width: 8), Expanded(child: Mut(gebiet ? 'von Hand gezeichnet' : 'aus der Karte'))]),
            Wrap(spacing: 8, children: [
              smallBtn('Wassergebiet zeichnen', key: const Key('gebiet-zeichnen'), knopf(_zeichnen)),
              if (gebiet) smallBtn('Entfernen', key: const Key('gebiet-entfernen'), knopf(() => s.dienstEinstellungen(gebiet: const []))),
            ]),
          ],
          const SizedBox(height: 8),
        ]);
  }
}

/// Farben der Karte eines Dienstes
const streckeFarbe = Color(0xFF1565C0), rinneFarbe = Color(0xFF7B1FA2), ausstiegFarbe = Color(0xFF2E7D32), gebietFarbe = Color(0xFF0288D1);
