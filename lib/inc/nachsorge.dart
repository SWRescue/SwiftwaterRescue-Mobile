// Nachsorge nach belastenden Einsätzen (Issue #127; nur neuer Server, nicht im Demo, je Organisation einschaltbar): Rückfrage beim Beenden mit
// dem Feld «Belastender Einsatz», eigene Einsätze der letzten 30 Tage nachträglich kennzeichnen und die Seite «Unterstützung» mit den Kontakten
// der Organisation. Routen nachsorge/* und unterstuetzung der Brücke (Form der neuen API).
// Nichts davon protokollieren, vormerken oder auf dem Gerät ablegen: Niemand soll sehen, wer kennzeichnet oder Hilfe sucht.
import 'dart:async';

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/material.dart' as m show Text;
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../i18n.dart';
import '../monitor.dart' show nachsorgeStand;
import 'ctx.dart';
import 'fahrten.dart' show fehlerText;
import 'schichten.dart' show AlarmSchliesst;
import 'store.dart';
import 'util.dart';

const _titel = 'Nachsorge', _unterstuetzung = 'Unterstützung';
const _ohneKontakt = 'Ohne Kontakt gehen keine Hinweise hinaus. Kontakte erfasst die Verwaltung unter «Nachsorge».';

/// So lange wartet das Beenden auf den Stand der Nachsorge; danach fragt es ohne das Feld.
const nachsorgeWarten = Duration(milliseconds: 1500);

String _z2(int n) => n.toString().padLeft(2, '0');
String _datum(DateTime d) => '${_z2(d.day)}.${_z2(d.month)}.${d.year}';
String _tag(Object? iso) => switch (DateTime.tryParse(js(iso))) { null => '', final d => _datum(d.toLocal()) };

/// Nummer für die Telefon-App: mindestens drei Ziffern (z. B. 143), sonst steht sie nur als Text da
bool nummerWaehlbar(String n) => RegExp(r'\d{3,}').hasMatch(n.replaceAll(RegExp(r'[^0-9]'), ''));

/// Website eines Kontakts, nur verschlüsselt; sonst null
Uri? kontaktLink(Object? link) => switch (Uri.tryParse(js(link).trim())) { final u? when u.scheme == 'https' && u.host.isNotEmpty => u, _ => null };

/// Was sich jetzt kennzeichnen lässt: der ganze Einsatz (id null) und einzelne Schichten. Eine offene Anfrage hat ihre eigenen Knöpfe.
List<({String? id, String name})> nachsorgeOffen(J n) => [
      if (jb(n['moeglich']) && jm(n['leitung'])['anfrage'] == null) (id: null, name: ''),
      if (!jb(n['gekennzeichnet']))
        for (final x in jl(n['schichten']))
          if (!jb(x['gekennzeichnet'])) (id: js(x['id']), name: js(x['name'])),
    ];

/// Rückfrage beim Beenden des Einsatzes [inc]. Das Feld ist anfangs leer und fehlt, wenn sich der Einsatz nicht kennzeichnen lässt. Ist der
/// Stand nicht erreichbar, hält das niemanden vom Beenden ab: Kennzeichnen geht auch danach. null = abgebrochen, sonst der Inhalt der Anfrage.
Future<J?> beendenFrage(BuildContext c, IncStore s, int? inc) async {
  J? stand;
  if (s.api.neu && !s.demo && inc != null) {
    try {
      stand = await s.api.call('nachsorge/stand', body: {'inc': inc}).timeout(nachsorgeWarten);
    } catch (_) {} // ohne das Feld fragen
    if (!c.mounted) return null;
  }
  var belastend = false;
  final feld = stand != null && jb(stand['kennzeichenbar']);
  final ok = await showDialog<bool>(
      context: c,
      builder: (d) => StatefulBuilder(
          builder: (d, setzen) => AlertDialog(
                  title: const Text('Bitte bestätigen'),
                  scrollable: true,
                  content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Einsatz für alle beenden?'),
                    if (feld)
                      CheckboxListTile(
                          key: const Key('belastend'),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: belastend,
                          title: const Text('Belastender Einsatz'),
                          subtitle: Text(jb(stand!['kontakteVorhanden']) ? 'Alle Teilnehmenden erhalten später leise Hinweise auf die Kontakte für Unterstützung.' : _ohneKontakt),
                          onChanged: (v) => setzen(() => belastend = v == true)),
                  ]),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Abbrechen')),
                    FilledButton(style: FilledButton.styleFrom(backgroundColor: accRed), onPressed: () => Navigator.pop(d, true), child: const Text('Einsatz beenden')),
                  ])));
  if (ok != true) return null;
  return {'inc': ?inc, if (feld) 'belastend': belastend};
}

/// Ob die Organisation die Nachsorge verwendet, je offener Einsatz-App und nur im Arbeitsspeicher
final _aktiv = Expando<bool>();

/// Karte im Menü, mit und ohne Einsatz; bleibt unsichtbar, solange die Organisation die Nachsorge nicht verwendet
class UnterstuetzungKarte extends StatefulWidget {
  const UnterstuetzungKarte({super.key, required this.s, required this.openPrefs});
  final IncStore s;
  final VoidCallback openPrefs; // Profil öffnen (Abwesenheiten)
  @override
  State<UnterstuetzungKarte> createState() => _UnterstuetzungKarteState();
}

class _UnterstuetzungKarteState extends State<UnterstuetzungKarte> {
  IncStore get s => widget.s;

  @override
  void initState() {
    super.initState();
    unawaited(_laden());
  }

  Future<void> _laden() async {
    if (!s.api.neu || s.demo || !s.funktion('org.nachsorge')) return;
    try {
      final an = jb((await s.api.call('unterstuetzung', query: {'sprache': I18n.lang}))['aktiv']);
      _aktiv[s] = an;
      if (mounted) setState(() {});
    } catch (_) {} // älterer Server oder kein Netz: es bleibt beim letzten Stand
  }

  void _oeffnen(Widget seite) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => seite));

  @override
  Widget build(BuildContext context) => _aktiv[s] != true || !s.funktion('org.nachsorge')
      ? const SizedBox.shrink()
      : MCard(title: _unterstuetzung, buttons: [
          OutlinedButton(onPressed: () => _oeffnen(UnterstuetzungSeite(s: s, openPrefs: widget.openPrefs)), child: const Text('Kontakte ansehen')),
          OutlinedButton(onPressed: () => _oeffnen(NachsorgeSeite(s: s, openPrefs: widget.openPrefs)), child: const Text('Als belastend kennzeichnen')),
        ], children: const [
          Mut('Einsätze können nachwirken. Hier findest du Stellen, an die du dich jederzeit wenden kannst.'),
        ]);
}

/// Fehler beim Laden mit Knopf, sonst die Anzeige, dass geladen wird
Widget _ladestand(String? fehler, VoidCallback erneut) => fehler == null
    ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(fehler, style: const TextStyle(color: accRed)),
        const SizedBox(height: 6),
        smallBtn('Erneut versuchen', erneut),
      ]);

/// Seite «Unterstützung»: Kontakte der Organisation, für alle Mitglieder und jederzeit; auch Ziel des Hinweises (Push «nachsorge»)
class UnterstuetzungSeite extends StatefulWidget {
  const UnterstuetzungSeite({super.key, required this.s, required this.openPrefs});
  final IncStore s;
  final VoidCallback openPrefs; // Profil öffnen (Abwesenheiten)

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<UnterstuetzungSeite> createState() => _UnterstuetzungSeiteState();
}

class _UnterstuetzungSeiteState extends State<UnterstuetzungSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  J? _d;
  String? _err;

  @override
  void initState() {
    super.initState();
    UnterstuetzungSeite.offen = store;
    nachsorgeStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(UnterstuetzungSeite.offen, store)) UnterstuetzungSeite.offen = null;
    nachsorgeStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    if (_err != null) setState(() => _err = null);
    try {
      final d = await store.api.call('unterstuetzung', query: {'sprache': I18n.lang});
      _aktiv[store] = jb(d['aktiv']);
      if (mounted) setState(() => (_d = d, _err = null));
    } catch (e) {
      if (mounted) setState(() => _err = fehlerText(e));
    }
  }

  Future<void> _start(Uri u) async {
    var ok = false;
    try {
      ok = await launchUrl(u, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) store.toast('Keine passende App gefunden', 'err');
  }

  // Angaben der Organisation werden nicht übersetzt (m.Text); der Server liefert sie in der gewünschten Sprache
  Widget _kontakt(J k) {
    final tel = js(k['telefon']), mail = js(k['eMail']), link = kontaktLink(k['link']);
    // MCard zeigt «buttons» unter «children»
    // ignore: sort_child_properties_last
    return MCard(key: ValueKey('kontakt-${k['id']}'), children: [
      m.Text(js(k['name']), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
      if (js(k['beschreibung']).isNotEmpty) m.Text(js(k['beschreibung'])),
      if (js(k['erreichbarkeit']).isNotEmpty) m.Text(js(k['erreichbarkeit']), style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      if (tel.isNotEmpty && !nummerWaehlbar(tel)) m.Text(tel),
    ], buttons: [
      if (nummerWaehlbar(tel)) FilledButton(onPressed: () => telAnruf(store, tel), child: m.Text('📞 $tel')),
      if (mail.isNotEmpty) OutlinedButton(onPressed: () => _start(Uri(scheme: 'mailto', path: mail)), child: m.Text('✉ $mail')),
      if (link != null) OutlinedButton(onPressed: () => _start(link), child: m.Text('${tr('Website')} ↗')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d, kontakte = jl(d?['kontakte']), einleitung = js(d?['einleitung']);
    return Scaffold(
        appBar: AppBar(title: const Text(_unterstuetzung)),
        body: SafeArea(
            child: RefreshIndicator(
                onRefresh: _laden,
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                  if (d == null || _err != null) _ladestand(_err, _laden),
                  if (d != null && !jb(d['aktiv']))
                    const Mut('Deine Organisation verwendet die Nachsorge nicht.')
                  else if (d != null) ...[
                    if (einleitung.isNotEmpty)
                      m.Text(einleitung)
                    else
                      const Text(
                          'Einsätze können nachwirken, manchmal erst nach Tagen. Das ist normal. Du kannst dich jederzeit an diese Stellen wenden. Die App hält nicht fest, ob du diese Seite öffnest oder anrufst.'),
                    const SizedBox(height: 6),
                    if (kontakte.isEmpty) const Mut('Deine Organisation hat noch keine Kontakte erfasst.'),
                    ...kontakte.map(_kontakt),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                            onPressed: widget.openPrefs,
                            child: const Text('Pause nötig? Verfügbarkeit und Abwesenheit'))),
                  ],
                ]))));
  }
}

/// Eigene Einsätze der letzten 30 Tage: kennzeichnen, für die Leitung auch Termine, Anfragen von Partnerorganisationen (Push
/// «nachsorge_anfrage») und Zurücknehmen. Wer gekennzeichnet hat, weiss auch der Server nicht.
class NachsorgeSeite extends StatefulWidget {
  const NachsorgeSeite({super.key, required this.s, required this.openPrefs});
  final IncStore s;
  final VoidCallback openPrefs; // Profil öffnen (Abwesenheiten)

  /// Einsatz-App, deren Seite offen ist: nach einer weiteren Meldung nur neu laden
  static IncStore? offen;
  @override
  State<NachsorgeSeite> createState() => _NachsorgeSeiteState();
}

class _NachsorgeSeiteState extends State<NachsorgeSeite> with AlarmSchliesst {
  @override
  IncStore get store => widget.s;
  List<J>? _liste;
  String? _err;
  (String text, bool fehler)? _meldung;
  bool _laeuft = false;
  int _lauf = 0; // nur die neuste Antwort zählt

  @override
  void initState() {
    super.initState();
    NachsorgeSeite.offen = store;
    nachsorgeStand.addListener(_laden);
    unawaited(_laden());
  }

  @override
  void dispose() {
    if (identical(NachsorgeSeite.offen, store)) NachsorgeSeite.offen = null;
    nachsorgeStand.removeListener(_laden);
    super.dispose();
  }

  Future<void> _laden() async {
    final lauf = ++_lauf;
    if (_err != null) setState(() => _err = null);
    try {
      final l = jl((await store.api.call('nachsorge/einsaetze'))['data']);
      if (mounted && lauf == _lauf) setState(() => (_liste = l, _err = null));
    } catch (e) {
      if (mounted && lauf == _lauf) setState(() => _err = fehlerText(e));
    }
  }

  Future<void> _senden(String route, J e, String? schicht, String ok) async {
    if (_laeuft) return;
    setState(() => (_laeuft = true, _meldung = null));
    try {
      final n = await store.api.call(route, body: {'id': e['einsatzId'], 'schichtId': schicht});
      _lauf++; // eine noch laufende Abfrage kennt diese Änderung nicht
      if (mounted) {
        setState(() {
          _liste = [for (final x in _liste ?? const <J>[]) x['einsatzId'] == e['einsatzId'] ? {...x, 'nachsorge': n} : x];
          _meldung = (ok, false);
        });
      }
    } catch (f) {
      if (mounted) setState(() => _meldung = (fehlerText(f), true));
      if (f is ApiError && !f.offline) await _laden(); // z. B. inzwischen ausgeschaltet oder Frist vorbei
    } finally {
      if (mounted) setState(() => _laeuft = false);
    }
  }

  Future<void> _kennzeichnen(J e, String? schicht) => _senden('nachsorge/kennzeichnen', e, schicht, 'Gekennzeichnet. Die Hinweise sind geplant.');

  Future<void> _zuruecknehmen(J e, String? schicht) async {
    if (!await confirmDlg(context, 'Wirklich zurücknehmen?', ok: 'Kennzeichnung zurücknehmen') || !mounted) return;
    await _senden('nachsorge/zuruecknehmen', e, schicht, 'Die Kennzeichnung ist zurückgenommen.');
  }

  Widget _knopf(String text, VoidCallback f, {Key? key, String name = ''}) =>
      OutlinedButton(key: key, onPressed: _laeuft ? null : f, child: m.Text(name.isEmpty ? tr(text) : '${tr(text)} «$name»'));

  static const _fett = TextStyle(fontWeight: FontWeight.bold);

  Widget _hinweis(J h) {
    final n = ji(h['nummer']) ?? 0, t = DateTime.tryParse(js(h['termin']))?.toLocal();
    return Mut(jb(h['gesendet']) || t == null ? '$n. Hinweis gesendet' : '$n. Hinweis ${_datum(t)}, ab ${_z2(t.hour)}:${_z2(t.minute)}');
  }

  /// Sicht der Leitung auf eine Kennzeichnung
  List<Widget> _leitung(J e, J k, bool kontakte) {
    final schicht = k['schichtId'] == null ? null : js(k['schichtId']);
    List<String> namen(Object? l) => [for (final x in l is List ? l : const []) js(x)];
    final persoenlich = namen(k['persoenlichInformieren']), nicht = namen(k['nichtZugestellt']);
    return [
      const SizedBox(height: 8),
      const Text('Als belastend gekennzeichnet', style: _fett),
      if (js(k['schicht']).isNotEmpty) m.Text(js(k['schicht'])),
      ...jl(k['hinweise']).map(_hinweis),
      Mut('Gekennzeichnet am ${_tag(k['tag'])}. Wer gekennzeichnet hat, speichert die App nicht.'),
      if (!kontakte) const Text(_ohneKontakt, style: TextStyle(color: accRed)),
      if (persoenlich.isNotEmpty) ...[const Text('Bitte persönlich informieren (ohne Konto):', style: _fett), m.Text(persoenlich.join(' · '))],
      if (nicht.isNotEmpty) ...[
        const Text('Anfrage nicht zugestellt, bitte selbst informieren:', style: TextStyle(color: accRed, fontWeight: FontWeight.bold)),
        m.Text(nicht.join(' · ')),
      ],
      Align(alignment: Alignment.centerLeft, child: _knopf('Kennzeichnung zurücknehmen', () => _zuruecknehmen(e, schicht), key: ValueKey('zurueck-${schicht ?? e['einsatzId']}'))),
    ];
  }

  Widget _einsatz(J e) {
    final n = jm(e['nachsorge']), leitung = n['leitung'] is Map ? jm(n['leitung']) : null, anfrage = js(leitung?['anfrage']);
    final offen = nachsorgeOffen(n), kontakte = jb(n['kontakteVorhanden']);
    return MCard(key: ValueKey('nachsorge-${e['einsatzId']}'), children: [
      Row(children: [
        Icon(Icons.circle, size: 12, color: hexColor(e['typfarbe'])),
        const SizedBox(width: 6),
        // Einsatztyp und Meldung sind Inhalte der Organisation und werden nicht übersetzt
        Expanded(child: m.Text([js(e['typname']), js(e['meldung'])].where((x) => x.isNotEmpty).join(' · '), style: _fett)),
      ]),
      m.Text(_tag(e['alarmzeit'])),
      if (anfrage.isNotEmpty) ...[
        const SizedBox(height: 8),
        const Text('Partnerorganisation hat den Einsatz als belastend gekennzeichnet', style: _fett),
        m.Text(anfrage),
        Wrap(spacing: 8, runSpacing: 6, children: [
          _knopf('Auch kennzeichnen', () => _kennzeichnen(e, null)),
          _knopf('Nein', () => _senden('nachsorge/zuruecknehmen', e, null, 'Der Einsatz bleibt bei euch ohne Kennzeichnung.')),
        ]),
      ],
      for (final k in jl(leitung?['kennzeichnungen'])) ..._leitung(e, k, kontakte),
      if (leitung == null && jb(n['gekennzeichnet'])) const Mut('Hinweise sind geplant'),
      if (leitung == null && !jb(n['gekennzeichnet']))
        for (final x in jl(n['schichten']))
          if (jb(x['gekennzeichnet'])) m.Text('${js(x['name'])}: ${tr('Hinweise sind geplant')}'),
      if (offen.isNotEmpty) ...[
        const SizedBox(height: 8),
        const Text('War dieser Einsatz belastend?', style: _fett),
        const Mut('Kennzeichnest du ihn, erhalten alle Teilnehmenden leise Hinweise auf die Kontakte für Unterstützung. Dein Name wird dabei nicht gespeichert, auch die Leitung sieht ihn nicht.'),
        if (leitung != null && !kontakte) const Text(_ohneKontakt, style: TextStyle(color: accRed)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          for (final o in offen)
            o.id == null
                ? _knopf('Als belastend kennzeichnen', () => _kennzeichnen(e, null))
                : _knopf('Nur Schicht kennzeichnen:', () => _kennzeichnen(e, o.id), name: o.name),
        ]),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = _liste, meldung = _meldung;
    return Scaffold(
        appBar: AppBar(title: const Text(_titel)),
        body: SafeArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // über der Liste, damit die Rückmeldung auch nach dem Blättern sichtbar ist
          if (meldung != null)
            Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: Text(meldung.$1, style: TextStyle(color: meldung.$2 ? accRed : okGreen, fontWeight: FontWeight.bold))),
          Expanded(
              child: RefreshIndicator(
                  onRefresh: _laden,
                  child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
                    if (l == null || _err != null) _ladestand(_err, _laden),
                    if (l != null && l.isEmpty) const Mut('Keine Einsätze der letzten 30 Tage, die sich kennzeichnen lassen.'),
                    ...?l?.map(_einsatz),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => UnterstuetzungSeite(s: store, openPrefs: widget.openPrefs))), child: const Text('Kontakte ansehen'))),
                  ]))),
        ])));
  }
}
