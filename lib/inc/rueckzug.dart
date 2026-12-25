// Rückzugsalarm «Alle aus dem Wasser» bzw. «Gebiet räumen»: Vollbild mit Antwort, Band auf der Karte, Knopf zum Auslösen (gedrückt halten)
// und das Fenster der Einsatzleitung mit allen, die noch fehlen. Zustand und Ton: store_rueckzug.dart, Regeln: rueckzug_regeln.dart.
// Eine Pegel- oder Unwetterwarnung bietet den Rückzug nur an, sie löst ihn nie selbst aus.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import 'ctx.dart';
import 'rueckzug_regeln.dart';
import 'sos.dart';
import 'store.dart';
import 'util.dart';
import '../i18n.dart';
import '../rueckzug_merker.dart';

const rzRot = Color(0xFFB3261E), _rzDunkel = Color(0xFF8E0F0F), _rzGruen = Color(0xFF17663A), _rzGelb = Color(0xFFFFD54F);

/// Vollbild, bis die Person geantwortet hat. Der wichtigste Knopf ist weiss und gross genug für nasse Handschuhe.
class RueckzugVollbild extends StatefulWidget {
  const RueckzugVollbild({super.key, required this.s});
  final IncStore s;
  @override
  State<RueckzugVollbild> createState() => _RueckzugVollbildState();
}

class _RueckzugVollbildState extends State<RueckzugVollbild> with SingleTickerProviderStateMixin {
  late final AnimationController _puls = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);
  bool _sos = false; // erster Tipp auf SOS
  Timer? _sosUhr;

  IncStore get s => widget.s;

  @override
  void dispose() {
    _sosUhr?.cancel();
    _puls.dispose();
    super.dispose();
  }

  void _sosTipp() {
    if (_sos) {
      _sosUhr?.cancel();
      unawaited(s.rzSos());
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _sos = true);
    _sosUhr = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _sos = false);
    });
  }

  Widget _haupt(String text, String antwort) => FilledButton(
      key: Key('rz-$antwort'),
      style: FilledButton.styleFrom(
          backgroundColor: Colors.white, foregroundColor: _rzDunkel, minimumSize: const Size.fromHeight(112), padding: const EdgeInsets.all(12), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
      onPressed: () => unawaited(s.rzAntwort(antwort)),
      child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)));

  Widget _zweit(String text, String antwort) => OutlinedButton(
      key: Key('rz-$antwort'),
      style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white, side: const BorderSide(color: Colors.white, width: 2), minimumSize: const Size.fromHeight(72), padding: const EdgeInsets.all(10), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      onPressed: () => unawaited(s.rzAntwort(antwort)),
      child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)));

  List<Widget> _knoepfe(J r, J m) {
    if (jb(m['way'])) return [_haupt('Verstanden', rzGesehen)];
    if (jb(m['water']) || r['art'] == 'gebiet') {
      return [_haupt('Ich bin sicher', rzSicher), _zweit(r['art'] == 'gebiet' ? 'Gesehen, verlasse das Gebiet' : 'Gesehen, bin unterwegs ans Ufer', rzGesehen)];
    }
    return [_haupt('Verstanden, ich bin am Ufer', rzGesehen), _zweit('Ich bin noch im Wasser', rzImWasser)];
  }

  @override
  Widget build(BuildContext context) {
    final r = s.rz, m = s.rzIch;
    if (r == null || m == null) return const SizedBox.shrink();
    final sos = sosMay(s) && !jb(m['way']) && m['st'] != 'sos' && sosMine(s) == null && !s.sosWartet;
    const weiss = TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w600);
    return AnimatedBuilder(
        animation: _puls,
        builder: (_, kind) => Material(color: Color.lerp(_rzDunkel, rzRot, _puls.value), child: kind),
        child: SafeArea(
            child: LayoutBuilder(
                builder: (_, b) => SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: (b.maxHeight - 32).clamp(0, double.infinity)),
                        child: Column(mainAxisAlignment: MainAxisAlignment.spaceBetween, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Semantics(
                              liveRegion: true,
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                const Icon(Icons.warning_rounded, color: Colors.white, size: 56),
                                Text(rzArtName[r['art']] ?? 'Rückzugsalarm',
                                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 36, height: 1.1, fontWeight: FontWeight.w900)),
                                const SizedBox(height: 10),
                                Text(rzGrundName[r['grund']] ?? 'Anderer Grund', textAlign: TextAlign.center, style: weiss.copyWith(fontSize: 22)),
                                if (js(r['text']).isNotEmpty) Text(js(r['text']), textAlign: TextAlign.center, style: weiss),
                                if (js(r['signal']).isNotEmpty) Text('${tr('Signal')}: ${js(r['signal'])}', textAlign: TextAlign.center, style: weiss),
                                if (jb(m['way'])) Padding(padding: const EdgeInsets.only(top: 10), child: Text(rzAnfahrtHinweis, textAlign: TextAlign.center, style: weiss)),
                              ])),
                          Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                if (s.rzFehler != null)
                                  Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: Text('Antwort nicht angenommen: ${s.rzFehler}', textAlign: TextAlign.center, style: const TextStyle(color: _rzGelb, fontSize: 17, fontWeight: FontWeight.w700))),
                                for (final k in _knoepfe(r, m)) Padding(padding: const EdgeInsets.only(bottom: 12), child: k),
                                if (sos)
                                  Padding(
                                      padding: const EdgeInsets.only(top: 12, bottom: 8),
                                      child: FilledButton(
                                          key: const Key('rz-sos'),
                                          style: FilledButton.styleFrom(backgroundColor: _rzGelb, foregroundColor: Colors.black, minimumSize: const Size.fromHeight(64)),
                                          onPressed: _sosTipp,
                                          child: Text(_sos ? 'Nochmals tippen: SOS senden' : 'Ich brauche Hilfe (SOS)',
                                              textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)))),
                                const Text('Ton und Vibration laufen, bis du antwortest.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
                              ])),
                        ]))))));
  }
}

/// Band oben auf der Karte, solange der Alarm läuft: eigener Stand, für die Einsatzleitung wie viele noch fehlen
Widget? rzBand(BuildContext c, IncStore s, MapCtl map, String? panel) {
  final r = s.rz;
  if (r == null) return null;
  final m = s.rzIch, leitung = s.rzLeitung, fehlen = rzFehlen(r), gut = leitung ? fehlen == 0 : jb(m?['ok']);
  const weiss = TextStyle(color: Colors.white);
  final knopf = FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, minimumSize: const Size(48, 48));
  return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
          key: const Key('rz-band'),
          color: gut ? _rzGruen : rzRot,
          elevation: 4,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('⚠ ${tr(rzArtName[r['art']] ?? 'Rückzugsalarm')}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                if (leitung) Text('${tr('${ji(r['safe'])} von ${ji(r['all'])} sicher')} · ${rzDauer(s.now - (jn(r['at']) ?? s.now))}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                if (m != null)
                  Text(jb(m['way']) ? rzAnfahrtHinweis : (jb(m['ok']) ? 'Deine Antwort ist erfasst. Warte auf Weisung der Einsatzleitung.' : 'Melde dich, sobald du in Sicherheit bist.'), style: weiss),
                if (s.rzWartet) const Text('Kein Netz: Die Antwort wird laufend wiederholt.', style: TextStyle(color: _rzGelb, fontWeight: FontWeight.w700)),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  if (m != null && !jb(m['ok']) && m['st'] != 'keine') FilledButton(key: const Key('rz-band-sicher'), style: knopf, onPressed: () => unawaited(s.rzAntwort(rzSicher)), child: const Text('Ich bin sicher')),
                  if (leitung && panel != 'rz') OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white), minimumSize: const Size(48, 48)), onPressed: () => map.openPanel('rz'), child: const Text('Übersicht')),
                ]),
              ]))));
}

/// Knopf «Rückzug …» bei einer Warnung: öffnet das Fenster mit dem passenden Grund, ausgelöst wird erst dort
Widget? rzAusWarnung(IncStore s, MapCtl map, String grund) {
  if (!s.rzLeitung || s.rz != null) return null;
  return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
          key: Key('rz-warnung-$grund'),
          style: OutlinedButton.styleFrom(foregroundColor: rzRot, side: const BorderSide(color: rzRot)),
          onPressed: () {
            s.rzGrund = grund;
            map.closeMenu();
            map.openPanel('rz');
          },
          icon: const Icon(Icons.logout),
          label: const Text('Rückzug …')));
}

/// Knopf, der erst nach [rzHaltenS] Sekunden Halten auslöst; Loslassen bricht ab
class HalteKnopf extends StatefulWidget {
  const HalteKnopf({super.key, required this.text, required this.onAusloesen, this.gesperrt = false});
  final String text;
  final VoidCallback onAusloesen;
  final bool gesperrt;
  @override
  State<HalteKnopf> createState() => _HalteKnopfState();
}

class _HalteKnopfState extends State<HalteKnopf> with SingleTickerProviderStateMixin {
  late final AnimationController _ac = AnimationController(vsync: this, duration: const Duration(seconds: rzHaltenS))
    ..addStatusListener((st) {
      if (st != AnimationStatus.completed) return;
      _ac.reset();
      HapticFeedback.heavyImpact();
      widget.onAusloesen();
    });

  @override
  void dispose() {
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
      button: true,
      enabled: !widget.gesperrt,
      label: '${trn(widget.text)}. ${tr('Zum Auslösen $rzHaltenS s gedrückt halten.')}',
      excludeSemantics: true,
      // Listener statt Geste: Eine Liste, die beim Halten leicht verrutscht, darf das Auslösen nicht abbrechen
      child: Listener(
          onPointerDown: (_) {
            if (widget.gesperrt) return;
            HapticFeedback.selectionClick();
            _ac.forward(from: 0);
          },
          onPointerUp: (_) => _ac.reset(),
          onPointerCancel: (_) => _ac.reset(),
          child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                  constraints: const BoxConstraints(minHeight: 76),
                  color: widget.gesperrt ? Colors.grey : rzRot,
                  child: Stack(alignment: Alignment.center, children: [
                    Positioned.fill(
                        child: AnimatedBuilder(
                            animation: _ac,
                            builder: (_, _) => FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: _ac.value, child: const ColoredBox(color: Colors.black38)))),
                    Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(widget.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w900)),
                          const Text('Zum Auslösen $rzHaltenS s gedrückt halten.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white)),
                        ])),
                  ])))));
}

/// Seitenfenster der Einsatzleitung: auslösen, Übersicht der Fehlenden, bestätigen, ausweiten, aufheben
class RueckzugPanel extends StatefulWidget {
  const RueckzugPanel({super.key, required this.s, required this.map});
  final IncStore s;
  final MapCtl map;
  @override
  State<RueckzugPanel> createState() => _RueckzugPanelState();
}

class _RueckzugPanelState extends State<RueckzugPanel> {
  IncStore get s => widget.s;
  final _text = TextEditingController();
  String _art = 'wasser';
  bool _busy = false, _laedt = false;
  List<J>? _partner;
  int? _partnerFuer;
  Timer? _uhr;

  @override
  void initState() {
    super.initState();
    unawaited(_partnerLaden());
    _uhr = Timer.periodic(const Duration(seconds: 10), (_) => unawaited(_partnerLaden()));
  }

  @override
  void dispose() {
    _uhr?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _partnerLaden() async {
    final r = s.rz, id = ji(r?['id']);
    if (r == null || !jb(r['joint']) || _laedt) return;
    _laedt = true;
    try {
      final l = jl((await s.api.call('incident/rz/partners'))['list']);
      if (mounted) {
        setState(() {
          _partner = l;
          _partnerFuer = id;
        });
      }
    } catch (_) {
      // der letzte bekannte Stand bleibt, die nächste Abfrage kommt gleich
    } finally {
      _laedt = false;
    }
  }

  Future<bool> _tun(Future<bool> Function() f) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final ok = await f();
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<void> _ausloesen(String art, String grund, String? text) async {
    final ok = await _tun(() => s.rzAusloesen(art, grund, text));
    if (ok) {
      _text.clear();
      unawaited(_partnerLaden());
    } else if (mounted) {
      s.toast('Rückzugsalarm nicht ausgelöst: ${s.letzterFehler ?? 'Unerwarteter Fehler'}', 'err');
    }
  }

  Future<void> _aufheben(J r) async {
    final n = ji(r['tasks']) ?? 0, fehlen = rzFehlen(r);
    var abbrechen = false;
    final ok = await showDialog<bool>(
        context: context,
        builder: (d) => StatefulBuilder(
            builder: (d, setzen) => AlertDialog(
                    title: const Text('Rückzugsalarm aufheben?'),
                    content: SingleChildScrollView(
                        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (fehlen > 0) Text(fehlen == 1 ? '1 Person fehlt noch.' : '$fehlen Personen fehlen noch.', style: const TextStyle(color: accRed, fontWeight: FontWeight.w800)),
                      const Text('Alle werden informiert.'),
                      if (n > 0)
                        RadioGroup<bool>(
                            groupValue: abbrechen,
                            onChanged: (v) => setzen(() => abbrechen = v == true),
                            child: Column(children: [
                              RadioListTile(contentPadding: EdgeInsets.zero, value: false, title: Text('Laufende Aufträge ($n) weiterführen')),
                              const RadioListTile(contentPadding: EdgeInsets.zero, value: true, title: Text('Laufende Aufträge abbrechen')),
                            ])),
                    ])),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Abbrechen')),
                      FilledButton(key: const Key('rz-aufheben-ja'), onPressed: () => Navigator.pop(d, true), child: const Text('Ja, aufheben')),
                    ])));
    if (ok == true) await _tun(() => s.rzAufheben(auftraege: abbrechen));
  }

  List<Widget> _start() => [
        SegmentedButton<String>(
            segments: [for (final a in rzArten) ButtonSegment(value: a, label: Text(rzArtName[a]!, textAlign: TextAlign.center))],
            selected: {_art},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _art = v.first)),
        const SizedBox(height: 6),
        Mut(rzArtHinweis[_art]!),
        const SizedBox(height: 12),
        const Text('Grund', style: TextStyle(fontWeight: FontWeight.bold)),
        Wrap(spacing: 8, children: [
          for (final e in rzGrundName.entries)
            ChoiceChip(key: Key('rz-grund-${e.key}'), label: Text(e.value), selected: s.rzGrund == e.key, onSelected: (_) => setState(() => s.rzGrund = e.key)),
        ]),
        const SizedBox(height: 8),
        TextField(controller: _text, maxLength: 200, decoration: InputDecoration(labelText: tr('Zusatz (freiwillig)'))),
        const SizedBox(height: 4),
        const Text('Der Alarm ergänzt Funk und Pfeife, er ersetzt sie nicht.', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        HalteKnopf(
            key: const Key('rz-ausloesen'),
            text: rzArtName[_art]!,
            gesperrt: _busy,
            onAusloesen: () {
              final t = _text.text.trim();
              unawaited(_ausloesen(_art, s.rzGrund, t.isEmpty ? null : t));
            }),
      ];

  Widget _person(J p) {
    final lat = jd(p['lat']), lon = jd(p['lon']), seit = jn(p['loc_at']), konto = p['art'] == 'kraft' ? s.participants.where((x) => ji(x['user_id']) == ji(p['id'])).firstOrNull : null;
    final ok = jb(p['ok']), sos = p['st'] == 'sos';
    final ort = lat == null || lon == null ? tr('kein Standort') : (seit == null ? '' : tr('Standort vor ${((s.now - seit) / 60).floor().clamp(0, 99999)} min'));
    return Container(
        key: ValueKey('rz-person-${p['id']}'),
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(
            border: Border(left: BorderSide(color: ok ? _rzGruen : (jb(p['way']) ? Colors.blueGrey : rzRot), width: 5)), color: Theme.of(context).colorScheme.surfaceContainerHighest),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(js(p['name']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            Chip2(rzStandText(p), color: ok ? _rzGruen : (sos ? sosRed : (p['st'] == 'keine' ? rzRot : _rzGelb)), fg: !ok && p['st'] == 'gesehen' ? Colors.black : Colors.white),
          ]),
          Mut([
            tr(rzPersonText(p)),
            if (!ok) ort,
            if (js(p['task']).isNotEmpty) '${tr('Auftrag')} ${js(p['task'])}',
            if (js(p['by']).isNotEmpty) tr('per Funk: ${js(p['by'])}'),
          ].where((x) => x.isNotEmpty).join(' · ')),
          if (!ok)
            Wrap(spacing: 8, children: [
              if (!sos) smallBtn('Sicher (per Funk)', _busy ? null : () => unawaited(_tun(() => s.rzBestaetigen(p))), primary: true, color: _rzGruen),
              if (konto != null) ?telBtn(s, konto),
              if (lat != null && lon != null)
                smallBtn('Zeigen', () {
                  if (MediaQuery.of(context).size.width < 760) widget.map.openPanel(null);
                  widget.map.centerOn(LatLng(lat, lon), zoom: 16);
                }),
            ]),
        ]));
  }

  Widget _partnerZeile(J p) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(js(p['org']), style: const TextStyle(fontWeight: FontWeight.w700)),
        if (p['err'] != null)
          const Text('Keine Verbindung: Stand per Funk oder Telefon klären.', style: TextStyle(color: accRed))
        else if (!jb(p['on']))
          const Mut('Dort läuft kein Rückzugsalarm.')
        else ...[
          Text('${ji(p['safe'])} von ${ji(p['all'])} sicher'),
          if (p['missing'] is List && (p['missing'] as List).isNotEmpty) Mut((p['missing'] as List).join(', ')),
        ],
      ]));

  List<Widget> _laeuft(J r) {
    final g = rzGruppen(jl(r['people'])), fehlen = rzFehlen(r), at = jn(r['at']) ?? s.now;
    Widget titel(String t) => Padding(padding: const EdgeInsets.only(top: 14), child: Text(t, style: const TextStyle(fontWeight: FontWeight.bold)));
    return [
      Text(rzArtName[r['art']] ?? 'Rückzugsalarm', style: const TextStyle(color: rzRot, fontSize: 20, fontWeight: FontWeight.w900)),
      Text(rzText(r)),
      Mut('Ausgelöst ${fmtT(at)} · seit ${((s.now - at) / 60).floor().clamp(0, 99999)} min'),
      const SizedBox(height: 8),
      Text('${ji(r['safe'])} von ${ji(r['all'])} sicher', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
      Text(fehlen == 0 ? 'Alle sicher' : (fehlen == 1 ? '1 fehlt' : '$fehlen fehlen'), style: TextStyle(color: fehlen == 0 ? _rzGruen : rzRot, fontWeight: FontWeight.w800)),
      if (s.offline) const Mut('Kein Netz: Stand per Funk klären.'),
      for (final p in g.fehlend) _person(p),
      if (fehlen > 0)
        Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(
                key: const Key('rz-nochmals'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: _busy ? null : () => unawaited(_tun(s.rzNochmals)), child: const Text('Nochmals alarmieren'))),
      if (g.anfahrt.isNotEmpty) ...[titel('Auf der Anfahrt: ${g.anfahrt.length}'), for (final p in g.anfahrt) _person(p)],
      if (g.sicher.isNotEmpty) ...[titel('In Sicherheit: ${g.sicher.length}'), for (final p in g.sicher) _person(p)],
      if (jb(r['joint'])) ...[titel('Partnerorganisationen'), if (_partnerFuer == ji(r['id'])) for (final p in _partner ?? const <J>[]) _partnerZeile(p)],
      if (r['art'] == 'wasser') ...[
        const SizedBox(height: 18),
        const Mut('Weitet den Alarm auf das ganze Gebiet aus; alle antworten neu.'),
        const SizedBox(height: 4),
        HalteKnopf(
            key: const Key('rz-ausweiten'),
            text: rzArtName['gebiet']!,
            gesperrt: _busy,
            onAusloesen: () => unawaited(_ausloesen('gebiet', js(r['grund']), js(r['text']).isEmpty ? null : js(r['text'])))),
      ],
      if (jb(r['may'])) ...[
        const SizedBox(height: 18),
        OutlinedButton(
            key: const Key('rz-aufheben'), style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)), onPressed: _busy ? null : () => unawaited(_aufheben(r)), child: const Text('Aufheben …')),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final r = s.rz;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PanelHead('Rückzug', onClose: () => widget.map.openPanel(null)),
      Expanded(child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: r == null ? _start() : _laeuft(r))),
    ]);
  }
}
