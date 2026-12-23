// «Bist du verfügbar?» (nur neuer Server, nicht im Demo; Gegenstück zum gleichnamigen Baustein der Web-App): Anfragen der Organisation an die
// angemeldete Person mit Ja, teilweise (Zeitraum wählen) oder Nein beantworten. Bei einer Zusage nimmt der Server den Zeitraum aus den eigenen
// Abwesenheiten aus. Steht im Profil vor den Abwesenheiten und als eigene Seite nach dem Antippen der Meldung.
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show anfragenStand;
import 'ctx.dart';
import 'store.dart';
import 'util.dart';

const _wt = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
const _zeitraumFehler = 'Der Zeitraum muss innerhalb der Anfrage liegen.';

String _z2(int n) => n.toString().padLeft(2, '0');

/// Zeitpunkt in Ortszeit, z. B. «Fr 25.12. 08:00»
String anfrageZeit(DateTime d) => '${tr(_wt[d.weekday - 1])} ${_z2(d.day)}.${_z2(d.month)}. ${_z2(d.hour)}:${_z2(d.minute)}';

String _zeit(Object? iso) => switch (DateTime.tryParse(js(iso))) { null => '', final d => anfrageZeit(d.toLocal()) };

DateTime _minute(DateTime d) => DateTime(d.year, d.month, d.day, d.hour, d.minute);

/// Grenze einer Teilzusage: Die Auswahl kennt nur Minuten. Unverändert gilt die genaue Grenze der Anfrage, sonst die Eingabe.
String anfrageGrenze(DateTime eingabe, String original) =>
    _minute(eingabe) == _minute(DateTime.parse(original).toLocal()) ? original : eingabe.toUtc().toIso8601String();

/// Liegt die Teilzusage in der Anfrage?
bool teilGueltig(String von, String bis, J anfrage) {
  final v = DateTime.parse(von), b = DateTime.parse(bis);
  return v.isBefore(b) && !v.isBefore(DateTime.parse(js(anfrage['von']))) && !b.isAfter(DateTime.parse(js(anfrage['bis'])));
}

class Verfuegbarkeitsanfragen extends StatefulWidget {
  const Verfuegbarkeitsanfragen({super.key, required this.api, this.onZugesagt, this.seite = false});
  final Api api;

  /// Eine Zusage hat die eigenen Abwesenheiten geändert.
  final Future<void> Function()? onZugesagt;

  /// Eigene Seite: auch ohne Anfragen etwas zeigen (im Profil bleibt der Baustein dann leer)
  final bool seite;
  @override
  State<Verfuegbarkeitsanfragen> createState() => _VerfuegbarkeitsanfragenState();
}

class _VerfuegbarkeitsanfragenState extends State<Verfuegbarkeitsanfragen> {
  late final AppLifecycleListener _leben;
  List<J>? _liste; // null = noch nicht geladen
  String? _ladefehler;
  (String text, bool fehler)? _meldung;
  bool _laeuft = false;
  int _lauf = 0; // nur die neuste Antwort zählt
  ({String id, DateTime von, DateTime bis})? _teil; // offene Auswahl «teilweise»

  @override
  void initState() {
    super.initState();
    anfragenStand.addListener(_laden); // Meldung bei offener App oder an anderer Stelle beantwortet
    _leben = AppLifecycleListener(onResume: _laden);
    _laden();
  }

  @override
  void dispose() {
    anfragenStand.removeListener(_laden);
    _leben.dispose();
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    try {
      final l = jl((await widget.api.call('avail/requests'))['data']);
      if (mounted && lauf == _lauf) setState(() => (_liste = l, _ladefehler = null));
    } on ApiError catch (e) {
      // älterer Server ohne Anfragen: wie keine
      final fehlt = e.status == 404 || e.status == 501;
      if (mounted && lauf == _lauf) setState(() => (_liste = fehlt ? [] : _liste, _ladefehler = fehlt ? null : e.message));
    } catch (_) {
      if (mounted && lauf == _lauf) setState(() => _ladefehler = 'Unerwarteter Fehler');
    }
  }

  Future<void> _antworten(J a, String antwort) async {
    if (_laeuft) return;
    final w = _teil;
    String? von, bis;
    if (antwort == 'teilweise') {
      if (w == null) return;
      von = anfrageGrenze(w.von, js(a['von']));
      bis = anfrageGrenze(w.bis, js(a['bis']));
      if (!teilGueltig(von, bis, a)) {
        setState(() => _meldung = (_zeitraumFehler, true));
        return;
      }
    }
    setState(() => (_laeuft = true, _meldung = null));
    try {
      await widget.api.call('avail/answer', body: {'id': a['id'], 'antwort': antwort, 'von': von, 'bis': bis});
      if (mounted) setState(() => (_teil = null, _meldung = ('Antwort gespeichert.', false)));
      anfragenStand.value++; // lädt hier und im Profil neu
      if (antwort != 'nein') await widget.onZugesagt?.call();
    } on ApiError catch (e) {
      if (mounted) setState(() => _meldung = (e.message, true));
      if (!e.offline) await _laden(); // z. B. schon vorbei oder an einem anderen Gerät beantwortet
    } catch (_) {
      if (mounted) setState(() => _meldung = ('Unerwarteter Fehler', true));
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _waehlen(J a, bool beginn) async {
    final w = _teil;
    if (w == null) return;
    final jetzt = beginn ? w.von : w.bis;
    final d = await showDatePicker(
        context: context, initialDate: jetzt, firstDate: DateTime.parse(js(a['von'])).toLocal(), lastDate: DateTime.parse(js(a['bis'])).toLocal());
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(jetzt));
    if (t == null || !mounted || _teil?.id != w.id) return;
    final neu = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    setState(() => (_teil = (id: w.id, von: beginn ? neu : w.von, bis: beginn ? w.bis : neu), _meldung = null));
  }

  Widget _feld(J a, String name, DateTime wert, bool beginn) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(name),
      subtitle: m.Text(anfrageZeit(wert)),
      trailing: const Icon(Icons.edit_calendar),
      onTap: _laeuft ? null : () => _waehlen(a, beginn));

  Widget _anfrage(J a) {
    final id = js(a['id']), bezug = js(a['bezug']), antwort = js(a['antwort']), w = _teil?.id == id ? _teil : null;
    const fett = TextStyle(fontWeight: FontWeight.bold);
    return Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
        decoration: const BoxDecoration(border: Border(left: BorderSide(color: accRed, width: 4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          m.Text('${_zeit(a['von'])} – ${_zeit(a['bis'])}', style: fett),
          // Der Bezug ist Inhalt der Organisation und wird nicht übersetzt
          Wrap(spacing: 4, children: [const Text('Es fehlt:'), bezug.isEmpty ? const Text('Einsatzkräfte', style: fett) : m.Text(bezug, style: fett)]),
          const SizedBox(height: 4),
          if (a['zusageVon'] != null) ...[
            const Text('✓ Du hast zugesagt.', style: TextStyle(color: okGreen, fontWeight: FontWeight.bold)),
            if (antwort == 'teilweise') m.Text('${_zeit(a['zusageVon'])} – ${_zeit(a['zusageBis'])}'),
          ] else ...[
            if (antwort == 'nein') const Mut('Du hast abgesagt. Du kannst es dir noch anders überlegen.'),
            if (w != null) ...[
              _feld(a, 'Von', w.von, true),
              _feld(a, 'Bis', w.bis, false),
              Wrap(spacing: 8, runSpacing: 6, children: [
                FilledButton(onPressed: _laeuft ? null : () => _antworten(a, 'teilweise'), child: const Text('Zusagen')),
                OutlinedButton(onPressed: _laeuft ? null : () => setState(() => (_teil = null, _meldung = null)), child: const Text('Abbrechen')),
              ]),
            ] else
              Wrap(spacing: 8, runSpacing: 6, children: [
                FilledButton(onPressed: _laeuft ? null : () => _antworten(a, 'ja'), child: const Text('Ja, ganze Zeit')),
                OutlinedButton(
                    onPressed: _laeuft
                        ? null
                        : () => setState(() => (
                              _teil = (id: id, von: DateTime.parse(js(a['von'])).toLocal(), bis: DateTime.parse(js(a['bis'])).toLocal()),
                              _meldung = null
                            )),
                    child: const Text('Ja, teilweise …')),
                if (antwort != 'nein') OutlinedButton(onPressed: _laeuft ? null : () => _antworten(a, 'nein'), child: const Text('Nein')),
              ]),
          ],
        ]));
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste ?? const <J>[], meldung = _meldung;
    if (!widget.seite && l.isEmpty && meldung == null && _ladefehler == null) return const SizedBox.shrink();
    return MCard(title: 'Bist du verfügbar?', children: [
      if (meldung != null) Text(meldung.$1, style: TextStyle(color: meldung.$2 ? accRed : okGreen, fontWeight: FontWeight.bold)),
      if (_ladefehler != null) ...[
        Text(_ladefehler!, style: const TextStyle(color: accRed)),
        Align(alignment: Alignment.centerLeft, child: smallBtn('Erneut versuchen', _laden)),
      ] else if (_liste == null)
        const Mut('Wird geladen …')
      else if (l.isEmpty)
        const Mut('Keine offenen Anfragen.'),
      ...l.map(_anfrage),
      if (l.isNotEmpty)
        const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Mut(
                'Freiwillig. Bei «Ja» passt die App deine Abwesenheit an, nur für diese Organisation und diese Zeit. Die Verwaltung sieht nur deine Antwort, nicht den Grund deiner Abwesenheit.',
                size: 12)),
    ]);
  }
}

/// Antwortseite nach dem Antippen der Meldung
class AnfragenSeite extends StatefulWidget {
  const AnfragenSeite({super.key, required this.s});
  final IncStore s;

  /// Einsatz-App, deren Antwortseite offen ist: dort nicht doppelt öffnen (die eines anderen Kontos schliesst sich vielleicht gerade erst)
  static IncStore? offen;
  @override
  State<AnfragenSeite> createState() => _AnfragenSeiteState();
}

class _AnfragenSeiteState extends State<AnfragenSeite> {
  IncStore get s => widget.s;

  @override
  void initState() {
    super.initState();
    AnfragenSeite.offen = s;
    s.addListener(_alarm);
  }

  @override
  void dispose() {
    if (identical(AnfragenSeite.offen, s)) AnfragenSeite.offen = null;
    s.removeListener(_alarm);
    super.dispose();
  }

  /// Ein Alarm steht auf der Karte: Seite schliessen, damit er sichtbar ist (wie das Profil)
  void _alarm() {
    if (s.alarm != null && mounted && ModalRoute.of(context)?.isCurrent == true) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Verfügbarkeit')),
      body: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
        Verfuegbarkeitsanfragen(api: s.api, seite: true, onZugesagt: () => zugesagt(s)),
      ])));
}

/// Nach einer Zusage: eigener Stand (Einsatzfähigkeit) und Lage neu laden
Future<void> zugesagt(IncStore s) async {
  await s.reloadMe();
  await s.poll();
}
