// Vorwarnung ohne Einsatz (nur neuer Server, nicht im Demo; Gegenstück zum gleichnamigen Baustein der Web-App): Der Server beobachtet Pegel,
// Abfluss und Unwetter und meldet still. Laufende Vorwarnungen stehen ohne Einsatz als Zeile auf der Karte und als eigene Seite nach dem
// Antippen der Meldung; dort antwortet man freiwillig. Eigene (persönliche) Vorwarnungen kommen ohne Antwort. Das Abschalten steht im Profil.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show vorwarnStand;
import 'ctx.dart';
import 'store.dart';
import 'util.dart';
import 'verfuegbarkeit.dart' show anfrageZeit;

/// So oft lädt eine offene Ansicht von sich aus neu; dazwischen meldet Push jede Änderung.
const _nachladen = Duration(minutes: 5);

/// Nochmals auf dieselbe Antwort tippen nimmt sie zurück.
bool? neueAntwort(Object? bisher, bool gewaehlt) => bisher == gewaehlt ? null : gewaehlt;

class Vorwarnungen extends StatefulWidget {
  const Vorwarnungen({super.key, required this.api, this.onOeffnen});
  final Api api;

  /// Gesetzt: nur eine Zeile für die Karte, Antippen öffnet die Seite. Ohne: Karten mit Text und Antwort.
  final VoidCallback? onOeffnen;
  @override
  State<Vorwarnungen> createState() => _VorwarnungenState();
}

class _VorwarnungenState extends State<Vorwarnungen> {
  late final AppLifecycleListener _leben;
  late final Timer _takt;
  List<J>? _liste; // null = noch nicht geladen
  String? _ladefehler, _fehler;
  bool _laeuft = false;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    vorwarnStand.addListener(_laden); // Meldung bei offener App oder an anderer Stelle beantwortet
    _leben = AppLifecycleListener(onResume: _laden);
    _takt = Timer.periodic(_nachladen, (_) {
      if (WidgetsBinding.instance.lifecycleState case null || AppLifecycleState.resumed) _laden();
    });
    _laden();
  }

  @override
  void dispose() {
    vorwarnStand.removeListener(_laden);
    _takt.cancel();
    _leben.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = jl((await widget.api.call('vorwarn/laufend'))['data']);
      if (mounted && lauf == _lauf) setState(() => (_liste = l, _ladefehler = null));
    } on ApiError catch (e) {
      // älterer Server ohne Vorwarnungen: wie keine
      final fehlt = e.status == 404 || e.status == 501;
      if (mounted && lauf == _lauf) setState(() => (_liste = fehlt ? [] : _liste, _ladefehler = fehlt ? null : e.message));
    } catch (_) {
      if (mounted && lauf == _lauf) setState(() => _ladefehler = 'Unerwarteter Fehler');
    }
  }

  Future<void> _antworten(J v, bool bereit) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _fehler = null));
    try {
      await widget.api.call('vorwarn/antwort', body: {'id': v['id'], 'bereit': neueAntwort(v['meineAntwort'], bereit)});
    } on ApiError catch (e) {
      if (mounted) setState(() => _fehler = e.message);
    } catch (_) {
      if (mounted) setState(() => _fehler = 'Unerwarteter Fehler');
    } finally {
      vorwarnStand.value++; // auch nach einem Fehler: Die Vorwarnung kann inzwischen beendet sein
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Widget _knopf(J v, String text, bool wert) {
    final an = v['meineAntwort'] == wert;
    final tippen = _laeuft ? null : () => _antworten(v, wert);
    return Semantics(selected: an, child: an ? FilledButton(onPressed: tippen, child: Text('✓ ${tr(text)}')) : OutlinedButton(onPressed: tippen, child: Text(text)));
  }

  Widget _karte(J v) {
    final zeit = DateTime.tryParse(js(v['gemeldet']))?.toLocal(), eigen = jb(v['persoenlich']);
    return Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: accRed, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Name und Text kommen fertig (und in der eigenen Sprache) vom Server
          m.Text(js(v['name']), style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          m.Text(js(v['text'])),
          const SizedBox(height: 4),
          Wrap(spacing: 6, children: [
            if (zeit != null) m.Text('${anfrageZeit(zeit)} ·', style: const TextStyle(fontSize: 12)),
            Mut(eigen ? 'persönlich' : '${ji(v['bereit']) ?? 0} bereit, ${ji(v['nichtVerfuegbar']) ?? 0} nicht verfügbar', size: 12),
          ]),
          if (!eigen)
            Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(spacing: 8, runSpacing: 6, children: [_knopf(v, 'Ich bin bereit', true), _knopf(v, 'Heute nicht verfügbar', false)])),
        ]));
  }

  Widget _zeile(List<J> l) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Material(
          color: const Color(0xF216323F),
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
              onTap: widget.onOeffnen,
              child: Container(
                  decoration: const BoxDecoration(border: Border(left: BorderSide(color: accRed, width: 4))),
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Text('⚠', style: TextStyle(color: Colors.white)),
                    const SizedBox(width: 6),
                    Flexible(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      const Text('Vorwarnung', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      m.Text(l.map((v) => js(v['name'])).join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
                    ])),
                    const Icon(Icons.chevron_right, color: Colors.white),
                  ])))));

  @override
  Widget build(BuildContext context) {
    final l = _liste ?? const <J>[];
    if (widget.onOeffnen != null) return l.isEmpty ? const SizedBox.shrink() : _zeile(l);
    return MCard(title: 'Laufende Vorwarnungen', children: [
      if (_fehler != null) Text(_fehler!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold)),
      if (_ladefehler != null) ...[
        Text(_ladefehler!, style: const TextStyle(color: accRed)),
        Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
      ] else if (_liste == null)
        const Mut('Wird geladen …')
      else if (l.isEmpty)
        const Mut('Zurzeit läuft keine Vorwarnung.'),
      ...l.map(_karte),
      if (l.any((v) => !jb(v['persoenlich'])))
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Mut(
                'Freiwillig. Deine Verfügbarkeit im Kalender ändert sich nicht, Alarme kommen weiterhin. Die Verwaltung sieht deinen Namen, die anderen nur die Zahl.',
                size: 12)),
    ]);
  }
}

/// Seite nach dem Antippen der Meldung oder der Zeile auf der Karte
class VorwarnungSeite extends StatefulWidget {
  const VorwarnungSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: dort nicht doppelt öffnen
  static IncStore? offen;
  @override
  State<VorwarnungSeite> createState() => _VorwarnungSeiteState();
}

class _VorwarnungSeiteState extends State<VorwarnungSeite> {
  IncStore get s => widget.s;

  @override
  void initState() {
    super.initState();
    VorwarnungSeite.offen = s;
    s.addListener(_alarm);
  }

  @override
  void dispose() {
    if (identical(VorwarnungSeite.offen, s)) VorwarnungSeite.offen = null;
    s.removeListener(_alarm);
    super.dispose();
  }

  /// Ein Alarm steht auf der Karte: Seite schliessen, damit er sichtbar ist (wie das Profil)
  void _alarm() {
    if (s.alarm != null && mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Vorwarnungen')),
      body: SafeArea(child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [Vorwarnungen(api: s.api)])));
}

/// Profil: Vorwarnungen der Organisation ein- und ausschalten; unsichtbar, solange der Server sie nicht kennt
class VorwarnSchalter extends StatefulWidget {
  const VorwarnSchalter({super.key, required this.api});
  final Api api;
  @override
  State<VorwarnSchalter> createState() => _VorwarnSchalterState();
}

class _VorwarnSchalterState extends State<VorwarnSchalter> {
  bool? _an;
  bool _laeuft = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    _laden();
  }

  Future<void> _laden() async {
    try {
      final an = jb((await widget.api.call('vorwarn/erhalten'))['erhalten']);
      if (mounted) setState(() => _an = an);
    } catch (_) {} // älterer Server oder kein Netz: kein Schalter, statt einen falschen Stand zu zeigen
  }

  Future<void> _setzen(bool an) async {
    setState(() => (_laeuft = true, _fehler = null));
    try {
      await widget.api.call('vorwarn/erhalten', body: {'erhalten': an});
      if (mounted) setState(() => _an = an);
      vorwarnStand.value++; // abgeschaltete Vorwarnungen verschwinden von der Karte
    } on ApiError catch (e) {
      if (mounted) setState(() => _fehler = e.message);
    } catch (_) {
      if (mounted) setState(() => _fehler = 'Unerwarteter Fehler');
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final an = _an;
    if (an == null) return const SizedBox.shrink();
    return MCard(title: 'Vorwarnungen', children: [
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Vorwarnungen ohne Einsatz erhalten'),
          value: an,
          onChanged: _laeuft ? null : _setzen),
      if (_fehler != null) Text(_fehler!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold)),
      const Mut(
          'Stille Meldung, wenn eine von der Organisation festgelegte Bedingung zu Pegel, Abfluss oder Unwetter erfüllt ist. Alarme und deine eigenen Vorwarnungen sind davon nicht betroffen.',
          size: 12),
    ]);
  }
}
