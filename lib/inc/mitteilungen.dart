// Mitteilungen der Organisation (nur neuer Server, nicht im Demo): lesen und «Zur Kenntnis genommen», ohne Antworten. Karte im Menü ohne
// Einsatz, eigene Seite (auch nach dem Antippen der Meldung) und Schalter für die Meldung im Profil. Immer leise, nie wie ein Alarm.
// Routen news, news/gelesen, news/bestaetigen und news/meldung der Brücke (Form der neuen API).
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show mitteilungStand;
import '../neu/ids.dart';
import 'ctx.dart';
import 'docs.dart' show docOpen;
import 'fahrten.dart' show fehlerText;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const _titel = 'Mitteilungen';

/// So viele Titel stehen auf der Karte im Menü.
const _hoechstens = 3;

String _z2(int n) => n.toString().padLeft(2, '0');
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
DateTime? _zeit(Object? iso) => DateTime.tryParse(js(iso))?.toLocal();
String _tag(Object? iso) => switch (_zeit(iso)) { null => '', final d => _datum(d) };
String _tagZeit(Object? iso) => switch (_zeit(iso)) { null => '', final d => '${_datum(d)}, ${_z2(d.hour)}:${_z2(d.minute)}' };

/// Noch zu tun: bestätigen, sofern verlangt, sonst lesen
bool mitteilungOffen(J m) => jb(m['kenntnisnahme']) ? m['bestaetigt'] == null : m['gelesen'] == null;

void _oeffnen(BuildContext c, IncStore s) => Navigator.of(c).push(MaterialPageRoute(builder: (_) => MitteilungenSeite(s: s)));

/// Karte im Menü ohne Einsatz: führt immer zur Seite
Widget? mitteilungenKarte(BuildContext c, IncStore s) => !s.api.neu || s.demo || !s.funktion('org.mitteilungen')
    ? null
    : MCard(title: _titel, buttons: [
        OutlinedButton(onPressed: () => _oeffnen(c, s), child: const Text('Mitteilungen lesen')),
      ], children: const [
        Mut('Organisatorisches von deiner Organisation. Kein Alarm.'),
      ]);

/// Ungelesene und noch nicht bestätigte Mitteilungen zuoberst im Menü; ohne offene steht hier nichts
class MitteilungenHinweis extends StatefulWidget {
  const MitteilungenHinweis({super.key, required this.s});
  final IncStore s;
  @override
  State<MitteilungenHinweis> createState() => _MitteilungenHinweisState();
}

class _MitteilungenHinweisState extends State<MitteilungenHinweis> {
  IncStore get s => widget.s;
  List<J> _offen = const [];

  @override
  void initState() {
    super.initState();
    mitteilungStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    mitteilungStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    if (!s.api.neu || s.demo || !s.funktion('org.mitteilungen')) return;
    try {
      final l = jl((await s.api.call('news'))['mitteilungen']).where(mitteilungOffen).toList();
      if (mounted) setState(() => _offen = l);
    } catch (_) {} // älterer Server oder kein Netz: es bleibt beim letzten Stand
  }

  @override
  Widget build(BuildContext context) => _offen.isEmpty || !s.funktion('org.mitteilungen')
      ? const SizedBox.shrink()
      : MCard(title: 'Neue Mitteilungen (${_offen.length})', buttons: [
          FilledButton(onPressed: () => _oeffnen(context, s), child: const Text('Mitteilungen lesen')),
        ], children: [
          for (final x in _offen.take(_hoechstens))
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  // Titel ist Inhalt der Organisation und wird nicht übersetzt
                  m.Text(js(x['titel']), style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (jb(x['kenntnisnahme'])) const Chip2('zu bestätigen', color: accOrange),
                ])),
        ]);
}

/// Leseseite: Öffnen heisst gelesen, das erfährt niemand sonst; zur Kenntnis genommen ist eine Mitteilung erst mit dem Knopf.
class MitteilungenSeite extends StatefulWidget {
  const MitteilungenSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<MitteilungenSeite> createState() => _MitteilungenSeiteState();
}

class _MitteilungenSeiteState extends State<MitteilungenSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  List<J>? _liste;
  String? _err, _meldung;
  bool _laeuft = false;
  int _lauf = 0; // nur die neuste Antwort zählt
  final _gemerkt = <String>{}; // schon als gelesen gesendet

  @override
  void initState() {
    super.initState();
    MitteilungenSeite.offen = store;
    mitteilungStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(MitteilungenSeite.offen, store)) MitteilungenSeite.offen = null;
    mitteilungStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = jl((await store.api.call('news'))['mitteilungen']);
      if (!mounted || lauf != _lauf) return;
      setState(() => (_liste = l, _err = null));
      await _gelesen(l);
    } on ApiError catch (e) {
      final fehlt = e.status == 404 || e.status == 501; // älterer Server ohne Mitteilungen: wie keine
      if (mounted && lauf == _lauf) setState(() => (_liste = fehlt ? [] : _liste, _err = fehlt ? null : e.message));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  /// Ohne Netz bleiben sie ungelesen; der nächste Besuch holt es nach
  Future<void> _gelesen(List<J> l) async {
    final ids = [for (final x in l) if (x['gelesen'] == null && !_gemerkt.contains(js(x['id']))) js(x['id'])];
    if (ids.isEmpty) return;
    try {
      await store.api.call('news/gelesen', body: {'ids': ids});
      _gemerkt.addAll(ids);
      mitteilungStand.value++; // Karte im Menü und diese Seite; danach ist nichts mehr ungelesen
    } catch (_) {}
  }

  Future<void> _bestaetigen(J x) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _meldung = null));
    try {
      final d = await store.api.call('news/bestaetigen', body: {'id': x['id']});
      _lauf++; // eine noch laufende Abfrage kennt die Bestätigung nicht
      if (mounted) setState(() => _liste = jl(d['mitteilungen']));
      mitteilungStand.value++;
    } catch (e) {
      if (mounted) setState(() => _meldung = fehlerText(e));
      if (e is ApiError && !e.offline) await _laden(); // z. B. inzwischen zurückgezogen
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  // Titel, Text, Name und Dokument sind Inhalte der Organisation und werden nicht übersetzt (m.Text)
  Widget _karte(J x) {
    final t = Theme.of(context), von = js(x['von']), bearbeitet = _tagZeit(x['bearbeitet']);
    final dok = x['dokument'] is Map ? jm(x['dokument']) : null, dokId = Ids.zahl(dok?['id'] as String?);
    return MCard(key: ValueKey('mitteilung-${x['id']}'), children: [
      m.Text(js(x['titel']), style: t.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
      m.Text(
          [
            von.isEmpty ? tr('Ehemaliges Mitglied') : von,
            _tagZeit(x['gesendet']),
            tr('sichtbar bis ${_tag(x['sichtbarBis'])}'),
            if (bearbeitet.isNotEmpty) tr('bearbeitet $bearbeitet'),
          ].join(' · '),
          style: TextStyle(fontSize: 12, color: t.colorScheme.onSurfaceVariant)),
      const SizedBox(height: 6),
      m.Text(js(x['text'])),
      if (dok != null && dokId != null)
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => docOpen(context, store, dokId), child: m.Text('📎 ${js(dok['titel'])}'))),
      if (jb(x['kenntnisnahme'])) ...[
        const SizedBox(height: 8),
        if (x['bestaetigt'] != null)
          Text('✓ bestätigt am ${_tag(x['bestaetigt'])}', style: const TextStyle(color: okGreen, fontWeight: FontWeight.bold))
        else ...[
          Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: _laeuft ? null : () => _bestaetigen(x), child: const Text('✓ Zur Kenntnis genommen'))),
          Mut(jb(x['namenSichtbar']) ? 'Wer sendet, sieht die Namen aller, die noch nicht bestätigt haben.' : 'Wer sendet, sieht nur, wie viele bestätigt haben.', size: 12),
        ],
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel)),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (_meldung != null) Text(_meldung!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold)),
                  if (_err != null) ...[
                    Text(_err!, style: const TextStyle(color: accRed)),
                    Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
                  ] else if (l == null)
                    const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                  if (l != null && l.isEmpty) const Mut('Zurzeit gibt es keine Mitteilungen.'),
                  ...?l?.map(_karte),
                ]))));
  }
}

/// Meldung bei neuen Mitteilungen im Profil ein- und ausschalten, sofern die Organisation es zulässt; die Liste bleibt immer
class MitteilungenSchalter extends StatefulWidget {
  const MitteilungenSchalter({super.key, required this.api});
  final Api api;
  @override
  State<MitteilungenSchalter> createState() => _MitteilungenSchalterState();
}

class _MitteilungenSchalterState extends State<MitteilungenSchalter> {
  J? _wahl;
  bool _laeuft = false;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    try {
      final w = await widget.api.call('news/meldung');
      if (mounted) setState(() => _wahl = w);
    } catch (_) {} // älterer Server oder kein Netz: kein Schalter, statt einen falschen Stand zu zeigen
  }

  Future<void> _setzen(bool an) async {
    setState(() => (_laeuft = true, _fehler = null));
    try {
      final w = await widget.api.call('news/meldung', body: {'an': an});
      if (mounted) setState(() => _wahl = w);
    } catch (e) {
      if (mounted) setState(() => _fehler = fehlerText(e));
      await _laden(); // z. B. inzwischen von der Organisation gesperrt
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = _wahl;
    if (w == null) return const SizedBox.shrink();
    final erlaubt = jb(w['abschaltenErlaubt']);
    return MCard(title: _titel, children: [
      SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bei neuen Mitteilungen eine Meldung erhalten'),
          value: jb(w['eingeschaltet']),
          onChanged: _laeuft || !erlaubt ? null : _setzen),
      if (_fehler != null) Text(_fehler!, style: const TextStyle(color: accRed, fontWeight: FontWeight.bold)),
      Mut(
          erlaubt
              ? 'Immer leise, nur von 7 bis 21 Uhr. Gilt auch für E-Mails. In der App stehen die Mitteilungen in jedem Fall.'
              : 'Immer leise, nur von 7 bis 21 Uhr. Deine Organisation lässt das Abschalten nicht zu.',
          size: 12),
    ]);
  }
}
